//------------------------------------------------------------
// rv32_sync_bram 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/memory/rv32_sync_bram.sv (WORDS 5, BASE_ADDRESS 0x1000_0000)
// 확인 : 워드 쓰기, 바이트 strobe 쓰기, 읽기, 응답을 붙잡은 동안 값 유지(backpressure),
//        범위 아래·위 주소와 4의 배수가 아닌 주소 → resp_error (메모리는 그대로),
//        응답 대기 중 리셋 → 응답 취소, 리셋 뒤에도 메모리 값 유지
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_sync_bram"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_sync_bram;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ DUT = 넣는 선, ← DUT = 읽는 선)
   //---------------------------------------------------------
   logic        clk = 0;      // → DUT : 클럭 (10 ns)
   logic        reset;        // → DUT : 동기 리셋 (active high : '1' = 리셋, 응답 제어만)
   logic        req_valid;    // → DUT : 요청 유효
   logic        req_ready;    // ← DUT : 요청 받음
   logic        resp_valid;   // ← DUT : 응답 유효
   logic        resp_ready;   // → DUT : 응답 받음
   logic        resp_error;   // ← DUT : 정렬 오류 또는 범위 밖
   logic [31:0] req_addr;     // → DUT : 바이트 주소
   logic [31:0] req_wdata;    // → DUT : 쓰기 데이터
   logic [31:0] resp_rdata;   // ← DUT : 읽은 데이터
   logic [3:0]  req_wstrb;    // → DUT : 바이트 쓰기 허가 (0이면 읽기)


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_sync_bram 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // 워드 5개 : 0x1000_0000 ~ 0x1000_0013
   rv32_sync_bram #(
      .WORDS        (5),
      .BASE_ADDRESS (32'h1000_0000)
   ) dut (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (req_valid),
      .req_ready  (req_ready),
      .req_addr   (req_addr),
      .req_wdata  (req_wdata),
      .req_wstrb  (req_wstrb),
      .resp_valid (resp_valid),
      .resp_ready (resp_ready),
      .resp_rdata (resp_rdata),
      .resp_error (resp_error)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 요청 하나 : 하강 에지에 요청을 내고 req_ready '1'·응답 없음을 본다.
   //             상승 에지에 받은 뒤 1 ns에 응답 값·오류와 req_ready '0'을 본다.
   //             hold_cycles 클럭 동안 resp_ready '0'으로 붙잡아 응답이 바뀌지 않는지 본 뒤,
   //             resp_ready를 한 클럭 주고 응답이 내려가고 req_ready가 '1'인지 본다.
   task automatic request_word(logic [31:0] address, data,
                               logic [3:0] lanes, logic failed,
                               logic [31:0] expected, int hold_cycles);
      @(negedge clk);
      req_valid = 1;
      req_addr = address;
      req_wdata = data;
      req_wstrb = lanes;
      #1;
      if (req_ready !== 1 || resp_valid !== 0) begin
         $fatal(1, "Expected idle target");
      end
      @(posedge clk);
      #1;
      if (resp_valid !== 1 || resp_error !== failed || resp_rdata !== expected || req_ready !== 0) begin
         $fatal(1, "Synchronous BRAM response at %h", address);
      end
      @(negedge clk);
      req_valid = 0;
      repeat (hold_cycles) begin
         @(posedge clk);
         #1;
         if (resp_valid !== 1 || resp_rdata !== expected || resp_error !== failed) begin
            $fatal(1, "BRAM response changed under backpressure");
         end
      end
      @(negedge clk);
      resp_ready = 1;
      @(posedge clk);
      #1;
      if (resp_valid !== 0 || req_ready !== 1) begin
         $fatal(1, "Response was not consumed");
      end
      @(negedge clk);
      resp_ready = 0;
   endtask


   //---------------------------------------------------------
   // 시험
   // request_word(주소, 쓰기 데이터, strobe, 오류 기대, 읽기 기대값, 붙잡는 클럭 수)
   //---------------------------------------------------------
   initial begin : test_proc
      reset = 1;
      req_valid = 0;
      resp_ready = 0;
      req_addr = 0;
      req_wdata = 0;
      req_wstrb = 0;
      @(negedge clk);
      reset = 0;
      request_word(32'h1000_0010, 32'h1020_3040, 4'b1111, 0, 0, 0);   // 워드 4 쓰기
      request_word(32'h1000_0010, 32'haabb_ccdd, 4'b0101, 0, 0, 0);   // 바이트 0·2만 쓰기
      request_word(32'h1000_0010, 0, 0, 0, 32'h10bb_30dd, 4);         // 읽기, 4클럭 붙잡음
      request_word(32'h0fff_fffc, '1, 4'b1111, 1, 0, 0);              // 범위 아래
      request_word(32'h1000_0014, '1, 4'b1111, 1, 0, 2);              // 범위 위 (워드 5)
      request_word(32'h1000_0011, 0, 0, 1, 0, 0);                     // 4의 배수 아님

      // 요청을 받게 한 다음 하강 에지에 리셋 → 응답이 나오지 않는다.
      @(negedge clk);
      req_addr = 32'h1000_0010;
      req_valid = 1;
      @(negedge clk);
      reset = 1;
      req_valid = 0;
      @(negedge clk);
      if (resp_valid !== 0 || req_ready !== 0) begin
         $fatal(1, "Reset did not abort the pending response");
      end
      reset = 0;
      request_word(32'h1000_0010, 0, 0, 0, 32'h10bb_30dd, 0);         // 리셋 뒤에도 값 유지
      $display("PASS tb_sync_bram");
      $finish;
   end
endmodule
