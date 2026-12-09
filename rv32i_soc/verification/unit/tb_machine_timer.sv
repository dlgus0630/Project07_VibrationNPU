//------------------------------------------------------------
// rv32_machine_timer 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/machine/rv32_machine_timer.sv
// 확인 : 리셋 뒤 인터럽트 없음, mtimecmp·mtime 쓰기와 읽기, mtime 아래 워드 자리 올림,
//        mtime = mtimecmp에서 timer_irq, 새 mtimecmp(바이트 쓰기)로 timer_irq 내림, 어긋난 주소 → resp_error
//        모든 요청에서 응답을 3클럭 붙잡게 하여, 응답 유지와 그동안 req_ready '0'을 본다.
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_machine_timer"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_machine_timer;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ DUT = 넣는 선, ← DUT = 읽는 선)
   //---------------------------------------------------------
   logic        clk = 0;          // → DUT : 클럭 (10 ns)
   logic        reset = 1;        // → DUT : 동기 리셋 (active high : '1' = 리셋)
   logic        tick = 0;         // → DUT : mtime 증가
   logic        req_valid = 0;    // → DUT : 요청 유효
   logic        req_ready;        // ← DUT : 요청 받음
   logic        resp_valid;       // ← DUT : 응답 유효
   logic        resp_ready = 0;   // → DUT : 응답 받음
   logic        resp_error;       // ← DUT : 없는 주소
   logic        timer_irq;        // ← DUT : 타이머 인터럽트
   logic [31:0] req_addr = 0;     // → DUT : 바이트 주소
   logic [31:0] req_wdata = 0;    // → DUT : 쓰기 데이터
   logic [31:0] resp_rdata;       // ← DUT : 읽은 데이터
   logic [3:0]  req_wstrb = 0;    // → DUT : 바이트 쓰기 허가 (0이면 읽기)


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_machine_timer 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_machine_timer dut (
      .clk        (clk),
      .reset      (reset),
      .tick       (tick),
      .req_valid  (req_valid),
      .req_ready  (req_ready),
      .req_addr   (req_addr),
      .req_wdata  (req_wdata),
      .req_wstrb  (req_wstrb),
      .resp_valid (resp_valid),
      .resp_ready (resp_ready),
      .resp_rdata (resp_rdata),
      .resp_error (resp_error),
      .timer_irq  (timer_irq)
   );

   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 요청 하나 : 하강 에지에 요청을 한 클럭 내고, 다음 세 하강 에지에서 응답 값과 유지(req_ready '0')를 본다.
   //             그 뒤 resp_ready를 한 클럭 주어 응답을 받고, 응답이 내려가고 req_ready가 다시 '1'인지 본다.
   //             lanes 0 = 읽기 (expected와 비교), 쓰기 응답의 데이터는 0이다.
   task automatic transfer(input logic [31:0] address, data, expected,
                           input logic [3:0] lanes, input logic error_expected = 0);
      req_addr = address;
      req_wdata = data;
      req_wstrb = lanes;
      req_valid = 1;
      @(negedge clk);
      req_valid = 0;
      repeat (3) begin
         if (!resp_valid || resp_error !== error_expected || resp_rdata !== expected || req_ready) begin
            $fatal(1, "Timer response or hold failed at %h", address);
         end
         @(negedge clk);
      end
      resp_ready = 1;
      @(negedge clk);
      resp_ready = 0;
      if (resp_valid || !req_ready) begin
         $fatal(1, "Timer did not release response");
      end
   endtask


   //---------------------------------------------------------
   // 시험
   // transfer(주소, 쓰기 데이터, 읽기 기대값, strobe, 오류 기대)
   //---------------------------------------------------------
   initial begin : test_proc
      repeat (2) @(negedge clk);
      reset = 0;
      if (timer_irq) begin
         $fatal(1, "Spurious timer IRQ on reset");
      end

      // mtimecmp = 0x1_0000_0001, mtime 아래 워드 = 0xffff_fffe
      transfer(32'h02004004, 1, 0, 4'hf);
      transfer(32'h02004000, 1, 0, 4'hf);
      transfer(32'h0200bff8, 32'hffff_fffe, 0, 4'hf);

      // tick 두 번 → mtime = 0x1_0000_0000 (자리 올림), 아직 mtimecmp보다 작다.
      tick = 1;
      repeat (2) @(negedge clk);
      tick = 0;
      if (timer_irq) begin
         $fatal(1, "IRQ early at low half carry");
      end
      transfer(32'h0200bffc, 0, 1, 0);          // mtime 위 워드 읽기 = 1
      transfer(32'h0200bff8, 0, 0, 0);          // mtime 아래 워드 읽기 = 0

      // tick 한 번 → mtime = mtimecmp → timer_irq
      tick = 1;
      @(negedge clk);
      tick = 0;
      if (!timer_irq) begin
         $fatal(1, "IRQ missing at equality");
      end

      // mtimecmp 바이트 0만 3으로 → mtimecmp = 0x1_0000_0003 > mtime → timer_irq 내림
      transfer(32'h02004000, 3, 0, 4'b0001);
      if (timer_irq) begin
         $fatal(1, "IRQ not cleared by a new compare value");
      end

      // 4의 배수가 아닌 주소 → resp_error
      transfer(32'h02004002, 0, 0, 0, 1);
      $display("PASS tb_machine_timer");
      $finish;
   end
endmodule
