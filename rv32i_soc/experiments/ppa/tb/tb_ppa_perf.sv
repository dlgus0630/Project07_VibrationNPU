//------------------------------------------------------------
// tb_ppa_perf : 두 core 공용 클럭 수 측정 TB
//------------------------------------------------------------
// DUT  : 기본          rv32_reference_core (M1, 여러 클럭에 명령 하나)
//        PPA_CORE_M2   rv32_pipeline_core  (M2, 5단 파이프라인)
//        두 core 모두 같은 rv32_sync_bram IMEM·DMEM과 같은 ppa_wait_gate 대기 창을 본다.
// 입력 : perf_suite.txt = 첫 줄 실행 수, 그 뒤 줄마다
//          <실행> <if_req_period> <if_resp_period> <data_req_period> <data_resp_period> <flags> <프로그램>
//        flags bit 0 : 클럭마다 CYC 줄 하나 (클럭 표용)
//        plusarg +vcd=<파일> : 몇 신호를 VCD 파일로 남긴다.
// 끝   : halted가 오르는 클럭 에지 (trap·EBREAK·ECALL retire도 같은 에지에 저장된다).
//        cycles  = 리셋 해제 뒤 첫 에지부터 그 에지까지(포함)의 에지 수
//        retired = trace_trap이 아닌 trace 수 (마지막 trap은 빼기)
// 출력 : CASE, TRACE, DATA, CYC(flags), STATS(실행마다), 끝나면 "PASS tb_ppa_perf"
//        실행 하나가 MAX_CYCLES 안에 멈추지 않거나, 멈춘 뒤 25클럭에 요청·응답이 남으면 $fatal
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_ppa_perf;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int WORDS = 1024;          // 메모리마다 워드 수
   localparam int MAX_CYCLES = 400000;   // 실행 하나의 최대 클럭 수

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 클럭과 리셋
   logic        clk = 0;                  // 클럭 (10 ns)
   logic        reset = 1;                // 동기 리셋 (active high : '1' = 리셋)

   // 명령 버스 (core 쪽)
   logic        if_req_valid;             // 요청 유효
   logic        if_req_ready;             // 요청 받음
   logic        if_resp_valid;            // 응답 유효
   logic        if_resp_ready;            // 응답 받음
   logic        if_resp_error;            // 응답 오류
   logic [31:0] if_req_addr;              // 명령 주소
   logic [31:0] if_resp_data;             // 명령

   // 데이터 버스 (core 쪽)
   logic        data_req_valid;           // 요청 유효
   logic        data_req_ready;           // 요청 받음
   logic        data_resp_valid;          // 응답 유효
   logic        data_resp_ready;          // 응답 받음
   logic        data_resp_error;          // 응답 오류
   logic [31:0] data_req_addr;            // 바이트 주소
   logic [31:0] data_req_wdata;           // 쓰기 데이터
   logic [31:0] data_resp_data;           // 읽은 데이터
   logic [3:0]  data_req_wstrb;           // 바이트 쓰기 허가 (0이면 읽기)

   // retire trace와 정지
   logic        halted;                   // trap으로 멈춤
   logic        trace_valid;              // 명령 하나 끝남
   logic        trace_trap;               // 그 명령이 trap
   logic [31:0] trace_pc;                 // 명령 주소
   logic [31:0] trace_instruction;        // 명령
   logic [31:0] trace_rd_value;           // rd에 쓴 값
   logic [31:0] trace_store_addr;         // store 주소
   logic [31:0] trace_store_data;         // store 데이터
   logic [3:0]  trace_cause;              // trap 원인
   logic [3:0]  trace_store_mask;         // store 바이트 마스크
   logic [4:0]  trace_rd;                 // 쓴 레지스터

   // 메모리 쪽 (ppa_wait_gate ↔ rv32_sync_bram)
   logic        if_ram_req_valid;
   logic        if_ram_req_ready;
   logic        if_ram_resp_valid;
   logic        if_ram_resp_ready;
   logic        data_ram_req_valid;
   logic        data_ram_req_ready;
   logic        data_ram_resp_valid;
   logic        data_ram_resp_ready;

   // 대기 창 설정과 출력 제어
   int          cycle;                    // 리셋 해제 뒤 클럭 수 (대기 창 계산)
   int          if_req_period = 0;        // 명령 요청 창 주기 (0이면 창 없음)
   int          if_resp_period = 0;       // 명령 응답 창 주기
   int          data_req_period = 0;      // 데이터 요청 창 주기
   int          data_resp_period = 0;     // 데이터 응답 창 주기
   logic        report_events = 0;        // TRACE·DATA 출력 켬 (실행 중)
   logic        cycle_trace = 0;          // CYC 출력 켬 (flags bit 0)


   //---------------------------------------------------------
   // DUT 인스턴스 (PPA_CORE_M2로 고른다, 두 core의 포트는 같다)
   // 왼쪽 = 모듈 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
`ifdef PPA_CORE_M2
   rv32_pipeline_core dut (
`else
   rv32_reference_core dut (
`endif
      .clk               (clk),
      .reset             (reset),
      .if_req_valid      (if_req_valid),
      .if_req_ready      (if_req_ready),
      .if_req_addr       (if_req_addr),
      .if_resp_valid     (if_resp_valid),
      .if_resp_ready     (if_resp_ready),
      .if_resp_data      (if_resp_data),
      .if_resp_error     (if_resp_error),
      .data_req_valid    (data_req_valid),
      .data_req_ready    (data_req_ready),
      .data_req_addr     (data_req_addr),
      .data_req_wdata    (data_req_wdata),
      .data_req_wstrb    (data_req_wstrb),
      .data_resp_valid   (data_resp_valid),
      .data_resp_ready   (data_resp_ready),
      .data_resp_data    (data_resp_data),
      .data_resp_error   (data_resp_error),
      .halted            (halted),
      .trace_valid       (trace_valid),
      .trace_trap        (trace_trap),
      .trace_pc          (trace_pc),
      .trace_instruction (trace_instruction),
      .trace_cause       (trace_cause),
      .trace_rd          (trace_rd),
      .trace_rd_value    (trace_rd_value),
      .trace_store_addr  (trace_store_addr),
      .trace_store_data  (trace_store_data),
      .trace_store_mask  (trace_store_mask)
   );

   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;

   // 대기 창 카운터 : 리셋에서 0, 그 뒤 클럭마다 1씩
   always @(posedge clk) begin : cycle_counter_proc
      if (reset) begin
         cycle <= 0;
      end
      else begin
         cycle <= cycle + 1;
      end
   end

   //---------------------------------------------------------
   // 대기 창과 메모리
   //---------------------------------------------------------
   // if_gate : 명령 포트 대기 창
   ppa_wait_gate if_gate (
      .clk            (clk),
      .reset          (reset),
      .cycle          (cycle),
      .req_period     (if_req_period),
      .resp_period    (if_resp_period),
      .cpu_req_valid  (if_req_valid),
      .cpu_req_ready  (if_req_ready),
      .cpu_resp_valid (if_resp_valid),
      .cpu_resp_ready (if_resp_ready),
      .ram_req_valid  (if_ram_req_valid),
      .ram_req_ready  (if_ram_req_ready),
      .ram_resp_valid (if_ram_resp_valid),
      .ram_resp_ready (if_ram_resp_ready)
   );

   // data_gate : 데이터 포트 대기 창
   ppa_wait_gate data_gate (
      .clk            (clk),
      .reset          (reset),
      .cycle          (cycle),
      .req_period     (data_req_period),
      .resp_period    (data_resp_period),
      .cpu_req_valid  (data_req_valid),
      .cpu_req_ready  (data_req_ready),
      .cpu_resp_valid (data_resp_valid),
      .cpu_resp_ready (data_resp_ready),
      .ram_req_valid  (data_ram_req_valid),
      .ram_req_ready  (data_ram_req_ready),
      .ram_resp_valid (data_ram_resp_valid),
      .ram_resp_ready (data_ram_resp_ready)
   );

   // imem : 명령 메모리 (읽기만, 내용은 실행마다 $readmemh)
   rv32_sync_bram #(
      .WORDS (WORDS)
   ) imem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (if_ram_req_valid),
      .req_ready  (if_ram_req_ready),
      .req_addr   (if_req_addr),
      .req_wdata  (32'b0),
      .req_wstrb  (4'b0),
      .resp_valid (if_ram_resp_valid),
      .resp_ready (if_ram_resp_ready),
      .resp_rdata (if_resp_data),
      .resp_error (if_resp_error)
   );

   // dmem : 데이터 메모리 (실행마다 0으로 지움)
   rv32_sync_bram #(
      .WORDS        (WORDS),
      .BASE_ADDRESS (32'h1000_0000)
   ) dmem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (data_ram_req_valid),
      .req_ready  (data_ram_req_ready),
      .req_addr   (data_req_addr),
      .req_wdata  (data_req_wdata),
      .req_wstrb  (data_req_wstrb),
      .resp_valid (data_ram_resp_valid),
      .resp_ready (data_ram_resp_ready),
      .resp_rdata (data_resp_data),
      .resp_error (data_resp_error)
   );


   //---------------------------------------------------------
   // SVA : 기존 TB의 규약 검사를 그대로 옮긴 것 (기본 점검만)
   //---------------------------------------------------------
   assert property (@(posedge clk) disable iff (reset)
      if_req_valid && !if_req_ready |=> if_req_valid && $stable(if_req_addr))
   else $fatal(1, "IF request changed while stalled");
   assert property (@(posedge clk) disable iff (reset)
      data_req_valid && !data_req_ready |=> data_req_valid &&
      $stable({data_req_addr, data_req_wdata, data_req_wstrb}))
   else $fatal(1, "LSU request changed while stalled");
   assert property (@(posedge clk) disable iff (reset)
      trace_valid && trace_trap |-> trace_rd == 0 && trace_store_mask == 0)
   else $fatal(1, "Trap produced a retire side effect");


   //---------------------------------------------------------
   // 포트 단위 카운터 (두 core에 같음, halted 전까지)
   //---------------------------------------------------------
   int   c_cycles;              // 클럭 수
   int   c_retired;             // trap이 아닌 retire 수
   int   c_if_req;              // 받은 명령 요청 수
   int   c_if_req_wait;         // 명령 요청이 기다린 클럭
   int   c_if_resp_wait;        // 명령 응답을 기다린 클럭
   int   c_if_resp_hold;        // 명령 응답을 core가 붙잡은 클럭
   int   c_data_req;            // 받은 데이터 요청 수
   int   c_data_store;          // 그중 store
   int   c_data_req_wait;       // 데이터 요청이 기다린 클럭
   int   c_data_resp_wait;      // 데이터 응답을 기다린 클럭
   int   c_data_resp_hold;      // 데이터 응답을 core가 붙잡은 클럭
   logic if_outstanding;        // 받은 명령 요청의 응답을 아직 받지 않음
   logic data_outstanding;      // 받은 데이터 요청의 응답을 아직 받지 않음

`ifdef PPA_CORE_M2
   //---------------------------------------------------------
   // M2 내부 관찰 (계층 이름). 다른 M2 RTL도 이 이름을 지켜야 한다.
   //---------------------------------------------------------
   wire        w_ifid_valid = dut.if_id.valid;
   wire [31:0] w_ifid_pc = dut.if_id.pc;
   wire [31:0] w_ifid_ir = dut.if_id.instruction;
   wire        w_idex_valid = dut.id_ex.valid;
   wire [31:0] w_idex_pc = dut.id_ex.pc;
   wire [31:0] w_idex_ir = dut.id_ex.instruction;
   wire        w_exmem_valid = dut.ex_mem.valid;
   wire [31:0] w_exmem_pc = dut.ex_mem.pc;
   wire [31:0] w_exmem_ir = dut.ex_mem.instruction;
   wire        w_memwb_valid = dut.mem_wb.valid;
   wire [31:0] w_memwb_pc = dut.mem_wb.pc;
   wire [31:0] w_memwb_ir = dut.mem_wb.instruction;
   wire        w_ex_issue = dut.ex_issue;
   wire        w_id_issue = dut.id_issue;
   wire        w_load_use_stall = dut.load_use_stall;
   wire        w_mem_ready = dut.mem_ready;
   wire        w_mem_complete = dut.mem_complete;
   wire        w_mem_trap = dut.mem_trap;
   wire        w_redirect = dut.pipeline_redirect;
   wire        w_flush = dut.flush_younger;
   wire        w_fetch_discard = dut.fetch_discarding;
   wire        w_forward_mem = dut.forward_mem;
   wire        w_forward_wb = dut.forward_wb;
   wire        w_redirect_branch = dut.pipeline_redirect && dut.id_ex.kind == OP_BRANCH;

   // EX 자리 클럭 분류 (클럭마다 꼭 하나에 들어간다)와 그 밖의 M2 카운터
   int   m2_ex_issue;           // EX가 명령을 냄
   int   m2_ex_mem_hold;        // EX 명령이 MEM 대기로 붙잡힘
   int   m2_ex_load_use;        // EX 명령이 load-use로 붙잡힘
   int   m2_ex_other_hold;      // EX 명령이 그 밖의 이유로 붙잡힘
   int   m2_ex_empty_startup;   // EX 빔 : 리셋 뒤 첫 명령 전
   int   m2_ex_empty_refill;    // EX 빔 : redirect 뒤 다시 채우는 중
   int   m2_ex_empty_fetch;     // EX 빔 : 명령 읽기 대기
   int   m2_mem_busy;           // MEM 단계가 끝나지 않은 클럭
   int   m2_mem_ops;            // 끝난 load·store 수
   int   m2_redirects;          // redirect 수
   int   m2_redirect_branch;    // 그중 분기
   int   m2_flushed_ifid;       // redirect로 비운 IF/ID 명령 수
   int   m2_fetch_discard;      // 버린 명령 응답 수
   int   m2_ex_forward;         // MEM 단계 값 우회로 실행
   int   m2_wb_forward;         // WB 단계 값 우회로 실행
   int   m2_load_use_mem_wait;  // load-use이면서 MEM 대기인 클럭
   logic m2_startup;            // 리셋 뒤 첫 ID 발행 전
   logic m2_refill;             // redirect 뒤 첫 ID 발행 전
`else
   //---------------------------------------------------------
   // M1 내부 관찰 (계층 이름)
   //---------------------------------------------------------
   wire [2:0]  w_m1_state = dut.state;
   wire [31:0] w_m1_pc = dut.pc;
   wire [31:0] w_m1_ir = dut.instruction;

   // M1 상태별 클럭 수
   int   m1_fetch_req;          // 상태 0 : 명령 요청
   int   m1_fetch_resp;         // 상태 1 : 명령 응답
   int   m1_execute;            // 상태 2 : 실행
   int   m1_data_req;           // 상태 3 : 데이터 요청
   int   m1_data_resp;          // 상태 4 : 데이터 응답
`endif


   //---------------------------------------------------------
   // 카운터 갱신 (상승 에지). 리셋에서 0, halted 전까지 센다.
   //---------------------------------------------------------
   always @(posedge clk) begin : count_proc
      if (reset) begin
         c_cycles <= 0;
         c_retired <= 0;
         c_if_req <= 0;
         c_if_req_wait <= 0;
         c_if_resp_wait <= 0;
         c_if_resp_hold <= 0;
         c_data_req <= 0;
         c_data_store <= 0;
         c_data_req_wait <= 0;
         c_data_resp_wait <= 0;
         c_data_resp_hold <= 0;
         if_outstanding <= 1'b0;
         data_outstanding <= 1'b0;
`ifdef PPA_CORE_M2
         m2_ex_issue <= 0;
         m2_ex_mem_hold <= 0;
         m2_ex_load_use <= 0;
         m2_ex_other_hold <= 0;
         m2_ex_empty_startup <= 0;
         m2_ex_empty_refill <= 0;
         m2_ex_empty_fetch <= 0;
         m2_mem_busy <= 0;
         m2_mem_ops <= 0;
         m2_redirects <= 0;
         m2_redirect_branch <= 0;
         m2_flushed_ifid <= 0;
         m2_fetch_discard <= 0;
         m2_ex_forward <= 0;
         m2_wb_forward <= 0;
         m2_load_use_mem_wait <= 0;
         m2_startup <= 1'b1;
         m2_refill <= 1'b0;
`else
         m1_fetch_req <= 0;
         m1_fetch_resp <= 0;
         m1_execute <= 0;
         m1_data_req <= 0;
         m1_data_resp <= 0;
`endif
      end
      else begin
         // 응답을 기다리는 요청이 있는지 (같은 클럭에 새 요청을 받으면 그것이 이긴다)
         if (if_resp_valid && if_resp_ready) begin
            if_outstanding <= 1'b0;
         end
         if (if_req_valid && if_req_ready) begin
            if_outstanding <= 1'b1;
         end
         if (data_resp_valid && data_resp_ready) begin
            data_outstanding <= 1'b0;
         end
         if (data_req_valid && data_req_ready) begin
            data_outstanding <= 1'b1;
         end
         if (!halted) begin
            c_cycles <= c_cycles + 1;
            if (trace_valid && !trace_trap) begin
               c_retired <= c_retired + 1;
            end
            if (if_req_valid && if_req_ready) begin
               c_if_req <= c_if_req + 1;
            end
            if (if_req_valid && !if_req_ready) begin
               c_if_req_wait <= c_if_req_wait + 1;
            end
            if (if_outstanding && !if_resp_valid) begin
               c_if_resp_wait <= c_if_resp_wait + 1;
            end
            if (if_resp_valid && !if_resp_ready) begin
               c_if_resp_hold <= c_if_resp_hold + 1;
            end
            if (data_req_valid && data_req_ready) begin
               c_data_req <= c_data_req + 1;
               if (data_req_wstrb != 0) begin
                  c_data_store <= c_data_store + 1;
               end
            end
            if (data_req_valid && !data_req_ready) begin
               c_data_req_wait <= c_data_req_wait + 1;
            end
            if (data_outstanding && !data_resp_valid) begin
               c_data_resp_wait <= c_data_resp_wait + 1;
            end
            if (data_resp_valid && !data_resp_ready) begin
               c_data_resp_hold <= c_data_resp_hold + 1;
            end
`ifdef PPA_CORE_M2
            // EX 자리 분류 : 클럭마다 꼭 하나에 들어간다.
            if (w_idex_valid) begin
               if (w_ex_issue) begin
                  m2_ex_issue <= m2_ex_issue + 1;
               end
               else if (!w_mem_ready) begin
                  m2_ex_mem_hold <= m2_ex_mem_hold + 1;
               end
               else if (w_load_use_stall && !w_mem_trap) begin
                  m2_ex_load_use <= m2_ex_load_use + 1;
               end
               else begin
                  m2_ex_other_hold <= m2_ex_other_hold + 1;
               end
            end
            else if (m2_startup) begin
               m2_ex_empty_startup <= m2_ex_empty_startup + 1;
            end
            else if (m2_refill) begin
               m2_ex_empty_refill <= m2_ex_empty_refill + 1;
            end
            else begin
               m2_ex_empty_fetch <= m2_ex_empty_fetch + 1;
            end
            if (w_idex_valid && w_load_use_stall && !w_mem_ready) begin
               m2_load_use_mem_wait <= m2_load_use_mem_wait + 1;
            end
            if (w_exmem_valid && !w_mem_complete) begin
               m2_mem_busy <= m2_mem_busy + 1;
            end
            if (w_mem_complete && w_exmem_valid && !dut.ex_mem.trap &&
                (dut.ex_mem.load || dut.ex_mem.store)) begin
               m2_mem_ops <= m2_mem_ops + 1;
            end
            if (w_redirect) begin
               m2_redirects <= m2_redirects + 1;
               if (w_redirect_branch) begin
                  m2_redirect_branch <= m2_redirect_branch + 1;
               end
               if (w_ifid_valid) begin
                  m2_flushed_ifid <= m2_flushed_ifid + 1;
               end
            end
            if (w_fetch_discard) begin
               m2_fetch_discard <= m2_fetch_discard + 1;
            end
            if (w_ex_issue && w_forward_mem) begin
               m2_ex_forward <= m2_ex_forward + 1;
            end
            if (w_ex_issue && w_forward_wb) begin
               m2_wb_forward <= m2_wb_forward + 1;
            end
            if (w_id_issue) begin
               m2_startup <= 1'b0;
               m2_refill <= 1'b0;
            end
            if (w_redirect) begin
               m2_refill <= 1'b1;
            end
`else
            case (w_m1_state)
               3'd0: m1_fetch_req <= m1_fetch_req + 1;
               3'd1: m1_fetch_resp <= m1_fetch_resp + 1;
               3'd2: m1_execute <= m1_execute + 1;
               3'd3: m1_data_req <= m1_data_req + 1;
               3'd4: m1_data_resp <= m1_data_resp + 1;
               default: ;
            endcase
`endif
         end
      end
   end

   //---------------------------------------------------------
   // CYC 출력 : 클럭마다 한 줄 (에지 앞의 값, 클럭 표용)
   //---------------------------------------------------------
   always @(posedge clk) begin : cycle_trace_proc
      if (cycle_trace && !reset && !halted) begin
`ifdef PPA_CORE_M2
         $display("CYC %0d ifq=%0d%0d ifa=%08x ifr=%0d%0d ifd=%08x disc=%0d id=%0d %08x %08x ex=%0d %08x %08x iss=%0d mem=%0d %08x %08x cpl=%0d wb=%0d %08x %08x lu=%0d mrdy=%0d red=%0d dq=%0d%0d da=%08x dw=%01x dr=%0d%0d tr=%0d %08x",
                  cycle, if_req_valid, if_req_ready, if_req_addr, if_resp_valid, if_resp_ready,
                  if_resp_data, w_fetch_discard, w_ifid_valid, w_ifid_pc, w_ifid_ir,
                  w_idex_valid, w_idex_pc, w_idex_ir, w_ex_issue, w_exmem_valid, w_exmem_pc,
                  w_exmem_ir, w_mem_complete, w_memwb_valid, w_memwb_pc, w_memwb_ir,
                  w_load_use_stall, w_mem_ready, w_redirect,
                  data_req_valid, data_req_ready, data_req_addr, data_req_wstrb,
                  data_resp_valid, data_resp_ready, trace_valid, trace_pc);
`else
         $display("CYC %0d st=%0d pc=%08x ir=%08x ifq=%0d%0d ifa=%08x ifr=%0d%0d ifd=%08x dq=%0d%0d da=%08x dw=%01x dr=%0d%0d tr=%0d %08x",
                  cycle, w_m1_state, w_m1_pc, w_m1_ir, if_req_valid, if_req_ready, if_req_addr,
                  if_resp_valid, if_resp_ready, if_resp_data, data_req_valid, data_req_ready,
                  data_req_addr, data_req_wstrb, data_resp_valid, data_resp_ready, trace_valid,
                  trace_pc);
`endif
      end
   end

   //---------------------------------------------------------
   // DATA 출력 (받은 데이터 요청마다, 상승 에지)
   //---------------------------------------------------------
   always @(posedge clk) begin : data_event_proc
      if (report_events && !reset && data_req_valid && data_req_ready) begin
         $display("DATA %08x %08x %01x", data_req_addr, data_req_wdata, data_req_wstrb);
      end
   end

   //---------------------------------------------------------
   // retire trace 출력 (하강 에지)
   //---------------------------------------------------------
   always @(negedge clk) begin : print_trace_proc
      if (report_events && !reset && trace_valid) begin
         $display("TRACE %08x %08x %01x %01x %02x %08x %08x %08x %01x",
                  trace_pc, trace_instruction, trace_trap, trace_cause, trace_rd,
                  trace_rd_value, trace_store_addr, trace_store_data, trace_store_mask);
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : test_proc
      int    descriptor;   // perf_suite.txt 파일 번호
      int    run_count;    // 실행 수
      int    run_id;       // 이번 실행 번호
      int    flags;        // 이번 실행 flags
      int    scanned;      // $fscanf가 읽은 값 수
      string image;        // 이번 실행 프로그램 파일
      string vcd_name;     // +vcd 파일 이름

      // +vcd=<파일>이면 몇 신호를 VCD로 남긴다.
      if ($value$plusargs("vcd=%s", vcd_name)) begin
         $dumpfile(vcd_name);
`ifdef PPA_CORE_M2
         $dumpvars(0, clk, reset, cycle, if_req_valid, if_req_ready, if_req_addr,
                   if_resp_valid, if_resp_ready, if_resp_data,
                   data_req_valid, data_req_ready, data_req_addr, data_req_wdata, data_req_wstrb,
                   data_resp_valid, data_resp_ready, data_resp_data,
                   trace_valid, trace_trap, trace_pc, halted,
                   w_ifid_valid, w_ifid_pc, w_idex_valid, w_idex_pc, w_exmem_valid, w_exmem_pc,
                   w_memwb_valid, w_memwb_pc, w_ex_issue, w_load_use_stall, w_mem_ready,
                   w_redirect, w_flush, w_fetch_discard);
`else
         $dumpvars(0, clk, reset, cycle, if_req_valid, if_req_ready, if_req_addr,
                   if_resp_valid, if_resp_ready, if_resp_data,
                   data_req_valid, data_req_ready, data_req_addr, data_req_wdata, data_req_wstrb,
                   data_resp_valid, data_resp_ready, data_resp_data,
                   trace_valid, trace_trap, trace_pc, halted,
                   w_m1_state, w_m1_pc, w_m1_ir);
`endif
      end

      descriptor = $fopen("perf_suite.txt", "r");
      if (descriptor == 0) begin
         $fatal(1, "Cannot open perf_suite.txt");
      end
      scanned = $fscanf(descriptor, "%d", run_count);
      if (scanned != 1 || run_count < 1) begin
         $fatal(1, "Invalid manifest");
      end

      for (int index = 0; index < run_count; index++) begin
         // 설정과 프로그램을 싣고 DMEM을 지운 뒤 리셋 상태에서 2클럭 뒤 1 ns에 푼다.
         scanned = $fscanf(descriptor, "%d %d %d %d %d %d %s", run_id, if_req_period, if_resp_period,
                           data_req_period, data_resp_period, flags, image);
         if (scanned != 7 || run_id != index) begin
            $fatal(1, "Invalid manifest line %0d", index);
         end
         @(negedge clk);
         $readmemh(image, imem.memory);
         for (int word = 0; word < WORDS; word++) begin
            dmem.memory[word] = 32'b0;
         end
         cycle_trace = flags[0];
         repeat (2) @(posedge clk);
         #1 reset = 0;

         // halted까지 실행
         report_events = 1;
         $display("CASE %0d", run_id);
         for (int wait_cycles = 0; !halted && wait_cycles < MAX_CYCLES; wait_cycles++) begin
            @(posedge clk);
            #1;
         end
         if (!halted) begin
            $fatal(1, "Timeout in case %0d", run_id);
         end

         // 25클럭 뒤 요청·응답이 모두 빠졌는지 보고 STATS 줄을 낸다.
         repeat (25) @(posedge clk);
         #1;
         if (if_req_valid || if_ram_resp_valid || data_req_valid || data_ram_resp_valid) begin
            $fatal(1, "Stopped core did not drain in case %0d", run_id);
         end
`ifdef PPA_CORE_M2
         $display("STATS %0d core=m2 cycles=%0d retired=%0d if_req=%0d if_req_wait=%0d if_resp_wait=%0d if_resp_hold=%0d data_req=%0d data_store=%0d data_req_wait=%0d data_resp_wait=%0d data_resp_hold=%0d ex_issue=%0d ex_mem_hold=%0d ex_load_use=%0d ex_other_hold=%0d ex_empty_startup=%0d ex_empty_refill=%0d ex_empty_fetch=%0d load_use_mem_wait=%0d mem_busy=%0d mem_ops=%0d redirects=%0d redirect_branch=%0d flushed_ifid=%0d fetch_discard=%0d ex_forward=%0d wb_forward=%0d",
                  run_id, c_cycles, c_retired, c_if_req, c_if_req_wait, c_if_resp_wait, c_if_resp_hold,
                  c_data_req, c_data_store, c_data_req_wait, c_data_resp_wait, c_data_resp_hold,
                  m2_ex_issue, m2_ex_mem_hold, m2_ex_load_use, m2_ex_other_hold,
                  m2_ex_empty_startup, m2_ex_empty_refill, m2_ex_empty_fetch, m2_load_use_mem_wait,
                  m2_mem_busy, m2_mem_ops, m2_redirects, m2_redirect_branch, m2_flushed_ifid,
                  m2_fetch_discard, m2_ex_forward, m2_wb_forward);
`else
         $display("STATS %0d core=m1 cycles=%0d retired=%0d if_req=%0d if_req_wait=%0d if_resp_wait=%0d if_resp_hold=%0d data_req=%0d data_store=%0d data_req_wait=%0d data_resp_wait=%0d data_resp_hold=%0d st_fetch_req=%0d st_fetch_resp=%0d st_execute=%0d st_data_req=%0d st_data_resp=%0d",
                  run_id, c_cycles, c_retired, c_if_req, c_if_req_wait, c_if_resp_wait, c_if_resp_hold,
                  c_data_req, c_data_store, c_data_req_wait, c_data_resp_wait, c_data_resp_hold,
                  m1_fetch_req, m1_fetch_resp, m1_execute, m1_data_req, m1_data_resp);
`endif
         report_events = 0;
         cycle_trace = 0;
         reset = 1;
      end
      $fclose(descriptor);
      $display("PASS tb_ppa_perf");
      $finish;
   end
endmodule
