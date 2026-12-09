//------------------------------------------------------------
// fault_latch VHDL판 단독 TB
//------------------------------------------------------------
// DUT  : fault_latch (VHDL, fourier/vhdl/fault_latch_rtl.vhd)
//        CONSEC 3으로 시험한다.
//        tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 확인 : TC1 → 연속 이상/정상 삽입/포화
//        TC2 → clear와 재발생, 유효하지 않은 입력 유지
// 판정 : 처음 FAIL에서 "TEST FAIL …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_fault_latch"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_fault_latch;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   reg clk = 0;
   reg rst = 1;
   reg class_valid = 0;
   reg class_id = 0;
   reg clear = 0;

   // 읽는 선 (DUT 출력 → TB)
   wire latched;
   wire [7:0] consec_count;

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   integer element_index;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = fault_latch 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   fault_latch #(
      .CONSEC (3)
   ) dut (
      .clk          (clk),
      .rst          (rst),
      .class_valid  (class_valid),
      .class_id     (class_id),
      .clear        (clear),
      .latched      (latched),
      .consec_count (consec_count)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 분류 결과 한 번 (class_valid 한 클럭)
   task pulse;
      input value;
      begin
         @(negedge clk);
         class_id = value;
         class_valid = 1;
         @(negedge clk);
         class_valid = 0;
         class_id = 0;
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;
      repeat (2) begin
         @(negedge clk);
      end
      if (latched !== 0 || consec_count !== 0) begin
         $display("TEST FAIL fault_latch reset state");
         $finish;
      end

      // TC1 : 이상 1번·2번은 latch 안 함, 정상이 끼면 0부터, 3번 연속에서 latch, 정상으로 풀리지 않음, 3에서 포화
      pulse(1);
      if (latched !== 0 || consec_count !== 1) begin
         $display("TEST FAIL fault_latch isolated abnormal");
         $finish;
      end
      pulse(1);
      pulse(0);
      if (latched !== 0 || consec_count !== 0) begin
         $display("TEST FAIL fault_latch broken run");
         $finish;
      end
      pulse(1);
      if (latched !== 0) begin
         $display("TEST FAIL fault_latch first of run");
         $finish;
      end
      pulse(1);
      if (latched !== 0) begin
         $display("TEST FAIL fault_latch second of run");
         $finish;
      end
      pulse(1);
      if (latched !== 1 || consec_count !== 3) begin
         $display("TEST FAIL fault_latch trip");
         $finish;
      end
      for (element_index = 0; element_index < 4; element_index = element_index + 1) begin
         pulse(0);
         if (latched !== 1) begin
            $display("TEST FAIL fault_latch normal must not release");
            $finish;
         end
      end
      pulse(1);
      pulse(1);
      pulse(1);
      pulse(1);
      if (latched !== 1 || consec_count !== 3) begin
         $display("TEST FAIL fault_latch count saturation");
         $finish;
      end

      // TC2 : clear 중에는 0 유지, 푼 뒤 다시 3번 연속에서 latch, class_valid 0인 입력은 무시
      @(negedge clk);
      clear = 1;
      repeat (2) begin
         @(negedge clk);
      end
      if (latched !== 0 || consec_count !== 0) begin
         $display("TEST FAIL fault_latch clear");
         $finish;
      end
      @(negedge clk);
      clear = 0;
      repeat (2) begin
         @(negedge clk);
      end
      if (latched !== 0) begin
         $display("TEST FAIL fault_latch clear release");
         $finish;
      end
      pulse(1);
      pulse(1);
      if (latched !== 0) begin
         $display("TEST FAIL fault_latch partial rearm");
         $finish;
      end
      pulse(1);
      if (latched !== 1) begin
         $display("TEST FAIL fault_latch relatch");
         $finish;
      end
      @(negedge clk);
      clear = 1;
      repeat (2) begin
         @(negedge clk);
      end
      @(negedge clk);
      clear = 0;
      repeat (2) begin
         @(negedge clk);
      end
      if (latched !== 0 || consec_count !== 0) begin
         $display("TEST FAIL fault_latch second clear");
         $finish;
      end
      for (element_index = 0; element_index < 8; element_index = element_index + 1) begin
         @(negedge clk);
         class_id = ~class_id;
         if (latched !== 0 || consec_count !== 0) begin
            $display("TEST FAIL fault_latch idle toggle");
            $finish;
         end
      end
      @(negedge clk);
      class_id = 0;
      pulse(1);
      pulse(1);
      @(negedge clk);
      class_id = 1;
      repeat (6) begin
         @(negedge clk);
      end
      if (latched !== 0 || consec_count !== 2) begin
         $display("TEST FAIL fault_latch idle level hold");
         $finish;
      end
      @(negedge clk);
      class_id = 0;
      repeat (2) begin
         @(negedge clk);
      end
      pulse(1);
      if (latched !== 1 || consec_count !== 3) begin
         $display("TEST FAIL fault_latch trip after idle");
         $finish;
      end
      $display("TEST PASS tb_fault_latch");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 300 us 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #300000;
      $display("TEST FAIL timeout tb_fault_latch");
      $finish;
   end
endmodule
