//------------------------------------------------------------
// safety_supervisor VHDL판 단독 TB
//------------------------------------------------------------
// DUT  : safety_supervisor (VHDL, fourier/vhdl/safety_supervisor_rtl.vhd)
//        TRIP_CONSEC 3, DERATE_CONSEC 2, WATCHDOG_CYCLES 12로 줄여 시험한다.
//        tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 확인 : TC1 → warning·derate·분류 latch
//        TC2 → heartbeat watchdog과 clear
// 판정 : 처음 FAIL에서 "TEST FAIL …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_safety_supervisor"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_safety_supervisor;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   reg clk = 0;
   reg rst = 1;
   reg clear = 0;
   reg armed = 0;
   reg class_valid = 0;
   reg class_id = 0;
   reg heartbeat = 0;

   // 읽는 선 (DUT 출력 → TB)
   wire warning;
   wire derated;
   wire latched;
   wire watchdog_fault;
   wire [1:0] cause;
   wire [7:0] consec;
   wire [15:0] abnormal_count;

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   integer element_index;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = safety_supervisor 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   safety_supervisor #(
      .TRIP_CONSEC     (3),
      .DERATE_CONSEC   (2),
      .WATCHDOG_CYCLES (12)
   ) dut (
      .clk                (clk),
      .rst                (rst),
      .clear              (clear),
      .armed              (armed),
      .class_valid        (class_valid),
      .class_id           (class_id),
      .heartbeat          (heartbeat),
      .warning            (warning),
      .derated            (derated),
      .latched            (latched),
      .watchdog_fault     (watchdog_fault),
      .fault_cause        (cause),
      .consec_count       (consec),
      .abnormal_count     (abnormal_count),
      .watchdog_count_out ()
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
   task classify;
      input value;
      begin
         @(negedge clk);
         class_id = value;
         class_valid = 1;
         @(negedge clk);
         class_valid = 0;
         class_id = 0;
         @(negedge clk);
      end
   endtask

   // heartbeat 한 번 (한 클럭)
   task beat;
      begin
         @(negedge clk);
         heartbeat = 1;
         @(negedge clk);
         heartbeat = 0;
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

      // TC1 : 이상 1번 warning, 2번 derate, 정상으로 회복, 이상 3번 연속 latch, clear
      classify(1);
      if (!warning || derated || latched || consec != 1) begin
         $display("TEST FAIL safety warning");
         $finish;
      end
      classify(1);
      if (!warning || !derated || latched || consec != 2) begin
         $display("TEST FAIL safety derate");
         $finish;
      end
      classify(0);
      if (warning || derated || latched || consec != 0) begin
         $display("TEST FAIL safety recovery");
         $finish;
      end
      classify(1);
      classify(1);
      classify(1);
      if (!latched || cause != 1 || abnormal_count != 5) begin
         $display("TEST FAIL safety classifier trip");
         $finish;
      end
      classify(0);
      if (!latched) begin
         $display("TEST FAIL safety latch persistence");
         $finish;
      end
      clear = 1;
      repeat (2) begin
         @(negedge clk);
      end
      clear = 0;
      repeat (2) begin
         @(negedge clk);
      end
      if (latched || cause != 0 || consec != 0 || abnormal_count != 5) begin
         $display("TEST FAIL safety clear");
         $finish;
      end

      // TC2 : 구동 중 heartbeat가 이어지면 유지, 끊기면 watchdog latch, clear
      armed = 1;
      for (element_index = 0; element_index < 30; element_index = element_index + 1) begin
         beat;
         repeat (5) begin
            @(negedge clk);
         end
         if (latched) begin
            $display("TEST FAIL safety heartbeat hold");
            $finish;
         end
      end
      repeat (14) begin
         @(negedge clk);
      end
      if (!latched || !watchdog_fault || cause != 2) begin
         $display("TEST FAIL safety watchdog trip");
         $finish;
      end
      clear = 1;
      repeat (2) begin
         @(negedge clk);
      end
      clear = 0;
      armed = 0;
      repeat (2) begin
         @(negedge clk);
      end
      if (latched || cause != 0) begin
         $display("TEST FAIL safety watchdog clear");
         $finish;
      end
      $display("TEST PASS tb_safety_supervisor");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 300 us 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #300000;
      $display("TEST FAIL timeout tb_safety_supervisor");
      $finish;
   end
endmodule
