//------------------------------------------------------------
// rv32_fetch 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/pipeline/rv32_fetch.sv
// 확인 : 리셋 뒤 첫 요청 주소 0, 받지 않은 요청은 redirect에도 그대로,
//        redirect 전에 받은 요청의 응답(오류 포함)은 버림, redirect 목적지 요청,
//        item을 받을 때까지 응답 붙잡기, 다음 주소 + 4, stop 뒤 응답 버림과 요청 멈춤, 리셋으로 다시 시작
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_fetch"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_fetch;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ DUT = 넣는 선, ← DUT = 읽는 선)
   //---------------------------------------------------------
   logic        clk = 0;            // → DUT : 클럭 (10 ns)
   logic        reset = 1;          // → DUT : 동기 리셋 (active high : '1' = 리셋)
   logic        redirect;           // → DUT : 주소 바꿈
   logic        stop;               // → DUT : 더 읽지 않음
   logic        req_valid;          // ← DUT : 요청 유효
   logic        req_ready;          // → DUT : 요청 받음
   logic        resp_valid;         // → DUT : 응답 유효
   logic        resp_ready;         // ← DUT : 응답 받음
   logic        resp_error;         // → DUT : 접근 오류
   logic        item_valid;         // ← DUT : item 유효
   logic        item_ready;         // → DUT : 다음 단계가 받음
   logic        item_fault;         // ← DUT : 정렬·접근 오류
   logic        discarding;         // ← DUT : 버리는 응답을 받는 클럭
   logic [31:0] redirect_pc;        // → DUT : 바꿀 주소 (0x40)
   logic [31:0] req_addr;           // ← DUT : 요청 주소
   logic [31:0] resp_data;          // → DUT : 읽은 명령 (0x1234)
   logic [31:0] item_pc;            // ← DUT : 명령 주소
   logic [31:0] item_instruction;   // ← DUT : 명령
   trap_cause_t item_cause;         // ← DUT : 오류 원인


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_fetch 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_fetch dut (
      .clk              (clk),
      .reset            (reset),
      .redirect         (redirect),
      .stop             (stop),
      .redirect_pc      (redirect_pc),
      .req_valid        (req_valid),
      .req_ready        (req_ready),
      .req_addr         (req_addr),
      .resp_valid       (resp_valid),
      .resp_ready       (resp_ready),
      .resp_data        (resp_data),
      .resp_error       (resp_error),
      .item_valid       (item_valid),
      .item_ready       (item_ready),
      .item_pc          (item_pc),
      .item_instruction (item_instruction),
      .item_fault       (item_fault),
      .item_cause       (item_cause),
      .discarding       (discarding)
   );

   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 한 클럭 : 상승 에지를 지나 다음 하강 에지에 돌아온다. 입력은 하강 에지에서 바꾼다.
   task automatic tick;
      @(posedge clk);
      @(negedge clk);
   endtask


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      // 리셋을 풀면 주소 0을 요청한다.
      redirect = 0;
      stop = 0;
      redirect_pc = 32'h40;
      req_ready = 0;
      resp_valid = 0;
      resp_data = 32'h1234;
      resp_error = 0;
      item_ready = 0;
      tick();
      reset = 0;
      tick();
      if (!req_valid || req_addr != 0) begin
         $fatal(1, "First request must target reset PC");
      end

      // 받지 않은 요청은 redirect에도 주소가 바뀌지 않는다.
      redirect = 1;
      tick();
      redirect = 0;
      if (!req_valid || req_addr != 0) begin
         $fatal(1, "Stalled request changed on redirect");
      end

      // 그 요청을 받은 뒤 온 오류 응답은 버린다 (item 없음).
      req_ready = 1;
      tick();
      req_ready = 0;
      resp_valid = 1;
      resp_error = 1;
      #1;
      if (!resp_ready || !discarding || item_valid) begin
         $fatal(1, "Wrong-path fetch fault was not drained");
      end

      // 다음 요청은 redirect 목적지 0x40이다.
      tick();
      resp_valid = 0;
      resp_error = 0;
      if (!req_valid || req_addr != 32'h40) begin
         $fatal(1, "Redirect target missing");
      end

      // 응답을 item으로 넘기고, item_ready가 없으면 응답을 붙잡는다.
      req_ready = 1;
      tick();
      req_ready = 0;
      resp_valid = 1;
      #1;
      if (!item_valid || resp_ready || item_pc != 32'h40 || item_instruction != 32'h1234) begin
         $fatal(1, "Valid fetch response was not held");
      end

      // item을 받으면 다음 주소 0x44를 요청한다.
      item_ready = 1;
      tick();
      resp_valid = 0;
      if (!req_valid || req_addr != 32'h44) begin
         $fatal(1, "Sequential PC incorrect");
      end

      // stop과 같은 클럭에 받은 요청의 응답은 버리고, 그 뒤 요청을 내지 않는다.
      stop = 1;
      req_ready = 1;
      tick();
      stop = 0;
      req_ready = 0;
      resp_valid = 1;
      #1;
      if (!discarding || item_valid) begin
         $fatal(1, "Stop must drain outstanding response");
      end
      tick();
      resp_valid = 0;
      repeat (3) tick();
      if (req_valid || item_valid) begin
         $fatal(1, "Stopped front end issued a request");
      end

      // 리셋하면 주소 0부터 다시 읽는다.
      reset = 1;
      tick();
      reset = 0;
      tick();
      if (!req_valid || req_addr != 0) begin
         $fatal(1, "Reset did not restart fetch");
      end
      $display("PASS tb_fetch");
      $finish;
   end
endmodule
