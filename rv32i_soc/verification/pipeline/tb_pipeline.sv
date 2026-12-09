//------------------------------------------------------------
// rv32_pipeline_core 파이프라인 TB (프로그램 묶음 실행, retire trace, 위험 상황 수)
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/pipeline/rv32_pipeline_core.sv
//        imem : rv32_sync_bram 1024워드, 주소 0 (시험마다 $readmemh로 프로그램을 싣는다)
//        dmem : rv32_sync_bram 1024워드, 주소 0x1000_0000
// 입력 : pipeline_suite.txt = 첫 줄 시험 수, 그 뒤 줄마다 "번호 profile 프로그램파일"
//        profile 0 대기 없음, 1 데이터 대기, 2 명령·데이터 대기, 3 데이터 대기 + load 응답 대기 중 리셋
//        대기 : 명령 요청 4클럭에 한 번, 명령 응답 5클럭에 한 번 (profile 2)
//               데이터 요청 5클럭에 한 번, 데이터 응답 13클럭에 한 번 (profile 1 ~ 3)
// 확인 : SVA (매 상승 에지, 리셋 중 제외)
//          받지 않은 명령·데이터 요청 유지, MEM 단계가 끝나기 전 EX/MEM 내용 유지,
//          load_use_stall이면 실행 단계가 명령을 내지 않음, flush 다음 클럭에 IF/ID·ID/EX 비움,
//          MEM 단계 trap이면 redirect·실행 없음, trap retire는 레지스터·store 부작용 없음
//        시험마다 halted 뒤 25클럭 안에 요청·응답이 모두 빠짐
//        출력 : CASE, TRACE(retire마다), DATA(받은 데이터 요청마다), RESET_ABORT(profile 3), HAZARDS
//        trace와 데이터 요청을 아키텍처 모델과 비교하는 일은 scripts/verify_m2.py가 한다.
// 판정 : 모든 시험이 끝나면 "PASS tb_pipeline". 시험 하나가 10,000클럭 안에 멈추지 않으면 $fatal
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_pipeline;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 클럭과 리셋
   logic        clk = 0;                  // 클럭 (10 ns)
   logic        reset = 1;                // 동기 리셋 (active high : '1' = 리셋)

   // 명령 버스 (core ↔ imem, 대기 창을 거침)
   logic        if_req_valid;             // 요청 유효
   logic        if_req_ready;             // 요청 받음
   logic        if_resp_valid;            // 응답 유효
   logic        if_resp_ready;            // 응답 받음
   logic        if_resp_error;            // 응답 오류
   logic [31:0] if_req_addr;              // 명령 주소
   logic [31:0] if_resp_data;             // 명령

   // 데이터 버스 (core ↔ dmem, 대기 창을 거침)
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

   // 메모리 쪽 핸드셰이크와 대기 창
   logic        if_ram_req_ready;         // imem 요청 받음
   logic        if_ram_resp_valid;        // imem 응답 유효
   logic        data_ram_req_ready;       // dmem 요청 받음
   logic        data_ram_resp_valid;      // dmem 응답 유효
   logic        if_resp_seen;             // 보인 명령 응답을 아직 받지 않음 (창 밖에서도 유지)
   logic        report_events = 0;        // TRACE·DATA 출력 켬 (시험 실행 중)
   logic        if_request_window;        // 명령 요청이 오갈 수 있는 클럭
   logic        if_response_window;       // 명령 응답이 오갈 수 있는 클럭
   logic        data_request_window;      // 데이터 요청이 오갈 수 있는 클럭
   logic        data_response_window;     // 데이터 응답이 오갈 수 있는 클럭

   //---------------------------------------------------------
   // 시험 설정과 위험 상황 카운터 (리셋에서 0)
   //---------------------------------------------------------
   int          cycle_count;              // 리셋 뒤 클럭 수 (창 계산)
   int          profile;                  // 이번 시험의 대기 방식 (0 ~ 3)
   int          ex_forward;               // MEM 단계 값 우회로 실행한 수
   int          wb_forward;               // WB 단계 값 우회로 실행한 수
   int          load_bubble;              // load 응답을 받는 클럭에도 실행 단계가 기다린 수
   int          redirects;                // 파이프라인 redirect 수
   int          discarded;                // 버린 명령 응답 수
   int          branch_during_mem_wait;   // MEM 단계 대기 중 실행 단계 분기 수
   int          fault_beats_redirect;     // MEM 단계 trap이 실행 단계 redirect보다 먼저인 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = 모듈 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_pipeline_core dut (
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
   // 메모리 대기 창 (profile별)
   //---------------------------------------------------------
   assign if_request_window = profile != 2 || cycle_count % 4 == 0;
   assign if_response_window = profile != 2 || cycle_count % 5 == 0 || if_resp_seen;
   assign data_request_window = profile == 0 || cycle_count % 5 == 0;
   assign data_response_window = profile == 0 || cycle_count % 13 == 0;
   assign if_req_ready = if_ram_req_ready && if_request_window;
   assign if_resp_valid = if_ram_resp_valid && if_response_window;
   assign data_req_ready = data_ram_req_ready && data_request_window;
   assign data_resp_valid = data_ram_resp_valid && data_response_window;

   // 한 번 보인 명령 응답은 IF/ID가 차 있어도 받을 때까지 계속 보여야 한다.
   always @(posedge clk) begin : hold_if_response_proc
      if (reset) begin
         if_resp_seen <= 1'b0;
      end
      else if (if_resp_valid) begin
         if_resp_seen <= !if_resp_ready;
      end
   end

   // imem : 명령 메모리 (읽기만, 내용은 시험마다 $readmemh)
   rv32_sync_bram #(
      .WORDS (1024)
   ) imem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (if_req_valid && if_request_window),
      .req_ready  (if_ram_req_ready),
      .req_addr   (if_req_addr),
      .req_wdata  (32'b0),
      .req_wstrb  (4'b0),
      .resp_valid (if_ram_resp_valid),
      .resp_ready (if_resp_ready && if_response_window),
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
      .req_valid  (data_req_valid && data_request_window),
      .req_ready  (data_ram_req_ready),
      .req_addr   (data_req_addr),
      .req_wdata  (data_req_wdata),
      .req_wstrb  (data_req_wstrb),
      .resp_valid (data_ram_resp_valid),
      .resp_ready (data_resp_ready && data_response_window),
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

   // MEM 단계가 끝나기 전에는 EX/MEM 내용이 바뀌지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      dut.ex_mem.valid && !dut.mem_complete |=> $stable(dut.ex_mem))
   else $fatal(1, "MEM payload changed before completion");

   // load 값을 기다리는 동안 실행 단계는 명령을 내지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      dut.id_ex.valid && dut.load_use_stall |-> !dut.ex_issue)
   else $fatal(1, "EX consumed an unfinished load");

   // flush 다음 클럭에는 더 어린 명령(IF/ID, ID/EX)이 남지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      dut.flush_younger |=> !dut.if_id.valid && !dut.id_ex.valid)
   else $fatal(1, "Flush left a younger instruction valid");

   // MEM 단계 trap이 있으면 더 어린 실행 단계가 앞지르지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      dut.mem_trap |-> !dut.pipeline_redirect && !dut.ex_issue)
   else $fatal(1, "Younger EX overtook a MEM fault");

   // trap으로 끝난 명령은 레지스터도 메모리도 쓰지 않는다.
   assert property (@(posedge clk) disable iff (reset)
      trace_valid && trace_trap |-> trace_rd == 0 && trace_store_mask == 0)
   else $fatal(1, "Trap produced a retire side effect");


   //---------------------------------------------------------
   // 위험 상황 세기와 DATA 출력 (상승 에지)
   //---------------------------------------------------------
   always @(posedge clk) begin : observe_pipeline_proc
      if (reset) begin
         cycle_count <= 0;
         ex_forward <= 0;
         wb_forward <= 0;
         load_bubble <= 0;
         redirects <= 0;
         discarded <= 0;
         branch_during_mem_wait <= 0;
         fault_beats_redirect <= 0;
      end
      else begin
         cycle_count <= cycle_count + 1;
         if (dut.ex_issue && dut.forward_mem) begin
            ex_forward <= ex_forward + 1;
         end
         if (dut.ex_issue && dut.forward_wb) begin
            wb_forward <= wb_forward + 1;
         end
         if (dut.id_ex.valid && dut.load_use_stall && dut.mem_complete && !dut.mem_trap) begin
            load_bubble <= load_bubble + 1;
         end
         if (dut.pipeline_redirect) begin
            redirects <= redirects + 1;
         end
         if (dut.fetch_discarding) begin
            discarded <= discarded + 1;
         end
         if (dut.id_ex.valid && dut.ex_redirect && !dut.mem_ready) begin
            branch_during_mem_wait <= branch_during_mem_wait + 1;
         end
         if (dut.mem_trap && dut.id_ex.valid && dut.ex_redirect) begin
            fault_beats_redirect <= fault_beats_redirect + 1;
         end
         if (report_events && data_req_valid && data_req_ready) begin
            $display("DATA %08x %08x %01x", data_req_addr, data_req_wdata, data_req_wstrb);
         end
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
      int    descriptor;   // pipeline_suite.txt 파일 번호
      int    test_count;   // 시험 수
      int    run_number;   // 이번 시험 번호
      int    unused;       // $fscanf가 읽은 값 수
      string image;        // 이번 시험 프로그램 파일

      descriptor = $fopen("pipeline_suite.txt", "r");
      if (descriptor == 0) begin
         $fatal(1, "Cannot open pipeline suite manifest");
      end
      unused = $fscanf(descriptor, "%d", test_count);
      if (unused != 1 || test_count < 1) begin
         $fatal(1, "Invalid pipeline suite manifest");
      end

      for (int index = 0; index < test_count; index++) begin
         // 프로그램을 싣고 리셋 상태에서 2클럭 뒤 1 ns에 푼다.
         unused = $fscanf(descriptor, "%d %d %s", run_number, profile, image);
         if (unused != 3 || run_number != index) begin
            $fatal(1, "Invalid case manifest");
         end
         @(negedge clk);
         $readmemh(image, imem.memory);
         repeat (2) @(posedge clk);
         #1 reset = 0;
         if (profile == 3) begin
            // 메모리가 아직 load 응답을 쥐고 있을 때 리셋해 load를 끊고, 같은 프로그램으로 다시 시작한다.
            for (int wait_cycles = 0; wait_cycles < 200; wait_cycles++) begin
               @(negedge clk);
               if (data_resp_ready && dut.ex_mem.load && !data_resp_valid) begin
                  break;
               end
            end
            if (!data_resp_ready || !dut.ex_mem.load || data_resp_valid) begin
               $fatal(1, "Reset case did not reach a pending load");
            end
            reset = 1;
            repeat (2) @(posedge clk);
            #1;
            if (trace_valid || if_ram_resp_valid || data_ram_resp_valid) begin
               $fatal(1, "Reset left a pending response or retire event");
            end
            reset = 0;
            $display("RESET_ABORT %0d", run_number);
         end

         // halted까지 실행 (TRACE·DATA 출력)
         report_events = 1;
         $display("CASE %0d", run_number);
         for (int wait_cycles = 0; !halted && wait_cycles < 10000; wait_cycles++) begin
            @(posedge clk);
            #1;
         end
         if (!halted) begin
            $fatal(1, "Pipeline timeout in case %0d", run_number);
         end

         // 25클럭 뒤 요청·응답이 모두 빠졌는지 보고 위험 상황 수를 낸다.
         repeat (25) @(posedge clk);
         #1;
         if (if_req_valid || if_ram_resp_valid || data_req_valid || data_ram_resp_valid) begin
            $fatal(1, "Stopped pipeline did not drain");
         end
         $display("HAZARDS %0d %0d %0d %0d %0d %0d %0d",
                  ex_forward, wb_forward, load_bubble, redirects, discarded,
                  branch_during_mem_wait, fault_beats_redirect);
         report_events = 0;
         reset = 1;
      end
      $fclose(descriptor);
      $display("PASS tb_pipeline");
      $finish;
   end
endmodule
