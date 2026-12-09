//------------------------------------------------------------
// mac_pe VHDL판 단독 TB
//------------------------------------------------------------
// DUT  : mac_pe (VHDL, fourier/vhdl/mac_pe_rtl.vhd). tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 확인 : TC1 → signed INT8 전체 65,536쌍과 bias
//        TC2 → enable = 0에서 누산값 유지
// 판정 : 처음 FAIL에서 "TEST FAIL …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_mac …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_mac;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   reg clk = 0;
   reg rst = 1;
   reg clear = 0;
   reg enable = 0;
   reg signed [7:0] x = 0;
   reg signed [7:0] weight = 0;
   reg signed [31:0] bias = 123456;

   // 읽는 선 (DUT 출력 → TB)
   wire signed [31:0] acc;

   //---------------------------------------------------------
   // 판정·감시용 변수 : 입력 쌍과 기대 누산값
   //---------------------------------------------------------
   integer signed_input, signed_weight, expected_accumulator;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = mac_pe 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   mac_pe dut (
      .clk    (clk),
      .rst    (rst),
      .clear  (clear),
      .enable (enable),
      .x      (x),
      .weight (weight),
      .bias   (bias),
      .acc    (acc)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;

      // TC1 : 매 쌍마다 clear로 bias를 싣고, 다음 클럭에 곱을 더한 값을 확인한다
      for (signed_input = -128; signed_input <= 127; signed_input = signed_input + 1) begin
         for (signed_weight = -128; signed_weight <= 127; signed_weight = signed_weight + 1) begin
            clear = 1;
            enable = 0;
            x = signed_input;
            weight = signed_weight;
            @(negedge clk);
            clear = 0;
            enable = 1;
            @(negedge clk);
            expected_accumulator = 123456 + signed_input * signed_weight;
            if (acc !== expected_accumulator) begin
               $display("TEST FAIL signed MAC %d %d", signed_input, signed_weight);
               $finish;
            end
         end
      end

      // TC2 : enable = 0이면 누산값 유지
      enable = 0;
      repeat (3) begin
         @(negedge clk);
      end
      if (acc !== expected_accumulator) begin
         $display("TEST FAIL MAC hold");
         $finish;
      end
      $display("TEST PASS tb_mac 65536 signed INT8 products plus bias and hold");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 5 ms 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #5000000;
      $display("TEST FAIL timeout tb_mac");
      $finish;
   end
endmodule
