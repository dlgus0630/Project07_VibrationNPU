//------------------------------------------------------------
// rv32_reference_core ISA TB (명령어 프로그램 실행과 retire trace)
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/cpu/rv32_reference_core.sv
//        imem : rv32_sync_bram 1024워드, 주소 0, 초기값 program.mem (명령)
//        dmem : rv32_sync_bram 1024워드, 주소 0x1000_0000 (데이터)
// 구성 : 두 메모리 모두 요청은 4클럭에 한 번, 응답은 5클럭에 한 번만 오가게 막아 대기를 만든다.
// 확인 : SVA (매 상승 에지, 리셋 중 제외)
//          받지 않은 명령·데이터 요청은 그대로 유지, trap retire는 레지스터·store 부작용 없음,
//          halted 뒤에는 요청 없음
//        retire마다 하강 에지에 "TRACE pc 명령 trap 원인 rd rd값 store주소 store데이터 store마스크"를 낸다.
//        trace를 아키텍처 모델과 비교하는 일은 scripts/verify.py가 한다.
// 판정 : halted 뒤 3클럭에 "BUS 명령요청 데이터요청 store 요청대기 응답대기"와 "PASS tb_reference_core"
//        150 us 안에 끝나지 않으면 $fatal
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_reference_core;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 클럭과 리셋
   logic        clk = 0;                  // 클럭 (10 ns)
   logic        reset = 1;                // 동기 리셋 (active high : '1' = 리셋)

   // 명령 버스 (core ↔ imem, 요청·응답 창을 거침)
   logic        if_req_valid;             // 요청 유효
   logic        if_req_ready;             // 요청 받음 (imem 받음 && 요청 창)
   logic        if_resp_valid;            // 응답 유효 (imem 응답 && 응답 창)
   logic        if_resp_ready;            // 응답 받음
   logic        if_resp_error;            // 응답 오류
   logic [31:0] if_req_addr;              // 명령 주소
   logic [31:0] if_resp_data;             // 명령

   // 데이터 버스 (core ↔ dmem, 요청·응답 창을 거침)
   logic        data_req_valid;           // 요청 유효
   logic        data_req_ready;           // 요청 받음 (dmem 받음 && 요청 창)
   logic        data_resp_valid;          // 응답 유효 (dmem 응답 && 응답 창)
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

   // 메모리 쪽 핸드셰이크 (창을 거치기 전)
   logic        if_ram_req_ready;         // imem 요청 받음
   logic        if_ram_resp_valid;        // imem 응답 유효
   logic        data_ram_req_ready;       // dmem 요청 받음
   logic        data_ram_resp_valid;      // dmem 응답 유효
   logic        request_window;           // 요청이 오갈 수 있는 클럭 (4클럭에 한 번)
   logic        response_window;          // 응답이 오갈 수 있는 클럭 (5클럭에 한 번)

   //---------------------------------------------------------
   // 감시용 카운터 (리셋 뒤 상승 에지마다)
   //---------------------------------------------------------
   int          cycle_count = 0;          // 리셋 뒤 클럭 수 (창 계산)
   int          instruction_requests = 0; // 받은 명령 요청 수
   int          data_requests = 0;        // 받은 데이터 요청 수
   int          stores = 0;               // 그중 store 수
   int          request_waits = 0;        // 요청이 기다린 클럭 수
   int          response_waits = 0;       // 응답을 기다린 클럭 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = 모듈 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_reference_core dut (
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

   //---------------------------------------------------------
   // 메모리 대기 창
   // 두 메모리 모두 transaction마다 정해진 몇 클럭을 기다리게 한다.
   // core 쪽에서 보면 요청은 붙잡히고, 응답은 core가 이미 응답 상태에 있을 때에만 보인다.
   //---------------------------------------------------------
   assign request_window = cycle_count % 4 == 0;
   assign response_window = cycle_count % 5 == 0;
   assign if_req_ready = if_ram_req_ready && request_window;
   assign if_resp_valid = if_ram_resp_valid && response_window;
   assign data_req_ready = data_ram_req_ready && request_window;
   assign data_resp_valid = data_ram_resp_valid && response_window;

   // imem : 명령 메모리 (읽기만)
   rv32_sync_bram #(
      .WORDS     (1024),
      .INIT_FILE ("program.mem")
   ) imem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (if_req_valid && request_window),
      .req_ready  (if_ram_req_ready),
      .req_addr   (if_req_addr),
      .req_wdata  (32'b0),
      .req_wstrb  (4'b0),
      .resp_valid (if_ram_resp_valid),
      .resp_ready (if_resp_ready && response_window),
      .resp_rdata (if_resp_data),
      .resp_error (if_resp_error)
   );

   // dmem : 데이터 메모리
   rv32_sync_bram #(
      .WORDS        (1024),
      .BASE_ADDRESS (32'h1000_0000)
   ) dmem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (data_req_valid && request_window),
      .req_ready  (data_ram_req_ready),
      .req_addr   (data_req_addr),
      .req_wdata  (data_req_wdata),
      .req_wstrb  (data_req_wstrb),
      .resp_valid (data_ram_resp_valid),
      .resp_ready (data_resp_ready && response_window),
      .resp_rdata (data_resp_data),
      .resp_error (data_resp_error)
   );


   //---------------------------------------------------------
   // SVA (리셋 중 제외)
   //---------------------------------------------------------
   // 받지 않은 명령 요청은 주소를 유지한다.
   assert property (@(posedge clk) disable iff (reset)
      if_req_valid && !if_req_ready |=> if_req_valid && $stable(if_req_addr))
   else $fatal(1, "IF request changed while stalled");

   // 받지 않은 데이터 요청은 주소·데이터·strobe를 유지한다.
   assert property (@(posedge clk) disable iff (reset)
      data_req_valid && !data_req_ready |=> data_req_valid &&
      $stable({data_req_addr, data_req_wdata, data_req_wstrb}))
   else $fatal(1, "LSU request changed while stalled");

   // trap으로 끝난 명령은 레지스터도 메모리도 쓰지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      trace_valid && trace_trap |-> trace_rd == 0 && trace_store_mask == 0)
   else $fatal(1, "Trap produced a retire side effect");

   // 멈춘 core는 요청을 내지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      halted |-> !if_req_valid && !data_req_valid)
   else $fatal(1, "Halted core issued a request");


   //---------------------------------------------------------
   // 버스 사건 세기 (리셋 뒤 상승 에지마다)
   //---------------------------------------------------------
   always @(posedge clk) begin : count_bus_events
      if (!reset) begin
         if (if_req_valid && if_req_ready) begin
            instruction_requests <= instruction_requests + 1;
         end
         if (data_req_valid && data_req_ready) begin
            data_requests <= data_requests + 1;
            if (data_req_wstrb != 0) begin
               stores <= stores + 1;
            end
         end
         if ((if_req_valid && !if_req_ready) || (data_req_valid && !data_req_ready)) begin
            request_waits <= request_waits + 1;
         end
         if ((if_resp_ready && !if_resp_valid) || (data_resp_ready && !data_resp_valid)) begin
            response_waits <= response_waits + 1;
         end
         cycle_count <= cycle_count + 1;
      end
   end

   //---------------------------------------------------------
   // retire trace 출력 (하강 에지)
   //---------------------------------------------------------
   always @(negedge clk) begin : print_trace
      if (!reset && trace_valid) begin
         $display("TRACE %08x %08x %01x %01x %02x %08x %08x %08x %01x",
                  trace_pc, trace_instruction, trace_trap, trace_cause, trace_rd,
                  trace_rd_value, trace_store_addr, trace_store_data, trace_store_mask);
      end
   end


   //---------------------------------------------------------
   // 시험 순서 : 리셋 3클럭 → halted까지 실행 → 3클럭 뒤 버스 수와 PASS
   //---------------------------------------------------------
   initial begin : test_proc
      repeat (3) @(posedge clk);
      #1 reset = 0;
      wait (halted);
      repeat (3) @(posedge clk);
      #1;
      $display("BUS %0d %0d %0d %0d %0d",
               instruction_requests, data_requests, stores, request_waits, response_waits);
      $display("PASS tb_reference_core");
      $finish;
   end

   //---------------------------------------------------------
   // 시간 제한 : 150 us (150,000 ns)
   //---------------------------------------------------------
   initial begin : timeout_proc
      #150000;
      $fatal(1, "Reference core timeout");
   end
endmodule
