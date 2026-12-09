//------------------------------------------------------------
// mac_pe 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/accel/mac_pe.sv
// 확인 : TC1 리셋 → rst 동안 acc = 0
//        TC2 clear 우선 → clear와 enable이 함께 '1'이면 bias를 싣는다
//        TC3 signed 곱 → 123,456 + (-128 × 127) = 107,200
//        TC4 hold → enable '0'이면 유지
//        TC5 INT32 wrap → 0x7FFFFFFF + (1 × 1) = 0x80000000
//        TC6 전수 → signed INT8 65,536쌍 × bias 123,456, 이어서 hold (TC7 뒤에 실행)
//        TC7 rst 우선 → rst, clear, enable이 함께 '1'이면 acc = 0
//        A1 ~ A4 (SVA, 매 클럭) rst → 다음 클럭 acc = 0, clear → bias, enable → acc + (x × weight) (INT32 wrap),
//                그 밖에는 유지
// 근거 : 기대값은 DUT와 다른 방식(32비트 int 연산)으로 계산한다.
//        원래 위치 : fourier/tb_vhdl/tb_mac_pe_vhdl.vhd (TC1 ~ TC5), fourier/tb_vhdl/tb_mac.sv (TC6)
//        대응은 docs/tb_migration_map.md
// 판정 : 처음 FAIL에서 "TEST FAIL tb_mac …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_mac …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_mac;
   import vibration_types_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns), TIMEOUT : 이 시간 안에 끝나지 않으면 FAIL
   localparam realtime     CLK_HALF    = 5ns;
   localparam realtime     TIMEOUT     = 5ms;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int          INT8_MIN    = -(2 ** (INT8_W - 1));
   localparam int          INT8_MAX    = 2 ** (INT8_W - 1) - 1;
   localparam int32_t      INT32_MAX   = 32'sh7FFF_FFFF;
   localparam int32_t      INT32_MIN   = 32'sh8000_0000;
   localparam int32_t      TEST_BIAS   = 123_456;
   localparam int32_t      TC3_EXPECT  = 107_200;           // 123456 + (-128 × 127)
   localparam int8_t       ONE         = 8'sd1;
   localparam int unsigned HOLD_CYCLES = 3;                 // TC6 끝 hold 확인 클럭 수
   localparam int unsigned MIN_CHECKS  = 2;                 // SVA 앞 조건이 참이어야 하는 최소 클럭 수

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic   clk    = 1'b0;   // 클럭
   logic   rst    = 1'b1;   // 동기 리셋 (active high : '1' = 리셋)
   logic   clear  = 1'b0;   // bias 싣기
   logic   enable = 1'b0;   // 누산
   int8_t  x      = '0;     // 입력
   int8_t  weight = '0;     // 가중치
   int32_t bias   = '0;     // clear 때 싣는 값

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   int32_t acc;             // 누산값

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   int32_t expected_acc;                    // TC6 기대 누산값
   int unsigned reset_checks      = 0;      // A1 앞 조건(rst)이 참이었던 클럭 수
   int unsigned clear_checks      = 0;      // A2 앞 조건(clear)
   int unsigned accumulate_checks = 0;      // A3 앞 조건(enable)
   int unsigned hold_checks       = 0;      // A4 앞 조건(유지)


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
   // 클럭 생성 : VHDL TB와 같은 클럭. 0에서 시작해 5 ns에 첫 상승 에지
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task와 기대값 함수
   //---------------------------------------------------------
   // FAIL : 메시지와 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_mac %s at %0t ps", message, $realtime);
      $finish;
   endtask

   // 기대 누산값 : 32비트 int로 더해 INT32 wrap을 그대로 얻는다
   function automatic int32_t mac_model(input int32_t acc_in, input int8_t a, input int8_t b);
      return int32_t'(int'(acc_in) + int'(a) * int'(b));
   endfunction


   //---------------------------------------------------------
   // 연속 감시 : SVA와 앞 조건 횟수
   // 상승 에지마다 앞 조건을 보고 다음 상승 에지의 acc를 확인한다 (|=>).
   //---------------------------------------------------------
   a_reset : assert property (@(posedge clk) rst |=> acc == '0)
      else fail("A1 rst did not clear acc");
   a_clear : assert property (@(posedge clk) !rst && clear |=> acc == $past(bias))
      else fail("A2 clear did not load bias");
   a_accumulate : assert property (@(posedge clk) !rst && !clear && enable
                                   |=> acc == mac_model($past(acc), $past(x), $past(weight)))
      else fail("A3 accumulate");
   a_hold : assert property (@(posedge clk) !rst && !clear && !enable |=> acc == $past(acc))
      else fail("A4 hold");

   // 각 assertion의 앞 조건이 실제로 참이었던 횟수 (우선순위 rst → clear → enable → 유지)
   always @(posedge clk) begin : assertion_count_proc
      if (rst) begin
         reset_checks++;
      end
      else if (clear) begin
         clear_checks++;
      end
      else if (enable) begin
         accumulate_checks++;
      end
      else begin
         hold_checks++;
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   // 입력은 하강 에지에서 바꾸고, 다음 하강 에지에서 acc를 확인한다 (그 사이 상승 에지 한 번).
   //---------------------------------------------------------
   initial begin : stim_proc
      // TC1 : 처음 리셋 동안 acc = 0
      @(negedge clk);
      if (acc !== '0) begin
         fail("TC1 reset");
      end

      // TC2 : clear와 enable이 함께 '1' → clear 우선, bias를 싣는다
      rst    = 1'b0;
      clear  = 1'b1;
      enable = 1'b1;
      bias   = TEST_BIAS;
      x      = int8_t'(INT8_MIN);
      weight = int8_t'(INT8_MAX);
      @(negedge clk);
      if (acc !== TEST_BIAS) begin
         fail("TC2 clear priority");
      end

      // TC3 : signed 곱 누산 123,456 + (-128 × 127)
      clear = 1'b0;
      @(negedge clk);
      if (acc !== TC3_EXPECT) begin
         fail("TC3 signed product");
      end

      // TC4 : enable '0' → 유지
      enable = 1'b0;
      @(negedge clk);
      if (acc !== TC3_EXPECT) begin
         fail("TC4 hold");
      end

      // TC5 : INT32 최댓값을 싣고 1 × 1을 더하면 최솟값으로 wrap
      clear = 1'b1;
      bias  = INT32_MAX;
      @(negedge clk);
      clear  = 1'b0;
      enable = 1'b1;
      x      = ONE;
      weight = ONE;
      @(negedge clk);
      if (acc !== INT32_MIN) begin
         fail("TC5 INT32 wrap");
      end

      // TC7 : rst, clear, enable이 함께 '1' → rst 우선, acc = 0
      rst    = 1'b1;
      clear  = 1'b1;
      bias   = TEST_BIAS;
      @(negedge clk);
      if (acc !== '0) begin
         fail("TC7 rst priority over clear and enable");
      end
      rst = 1'b0;

      // TC6 : signed INT8 모든 쌍. 쌍마다 bias를 싣고(clear) 한 번 누산한다.
      for (int signed_input = INT8_MIN; signed_input <= INT8_MAX; signed_input++) begin
         for (int signed_weight = INT8_MIN; signed_weight <= INT8_MAX; signed_weight++) begin
            clear  = 1'b1;
            enable = 1'b0;
            x      = int8_t'(signed_input);
            weight = int8_t'(signed_weight);
            @(negedge clk);
            clear  = 1'b0;
            enable = 1'b1;
            @(negedge clk);
            expected_acc = TEST_BIAS + int32_t'(signed_input * signed_weight);
            if (acc !== expected_acc) begin
               fail($sformatf("TC6 signed MAC %0d x %0d", signed_input, signed_weight));
            end
         end
      end
      enable = 1'b0;
      repeat (HOLD_CYCLES) @(negedge clk);
      if (acc !== expected_acc) begin
         fail("TC6 hold");
      end

      // SVA 네 개가 모두 실제로 확인됐는지
      if (reset_checks < MIN_CHECKS || clear_checks < MIN_CHECKS ||
          accumulate_checks < MIN_CHECKS || hold_checks < MIN_CHECKS) begin
         fail("SVA was not exercised");
      end
      $display("TEST PASS tb_mac reset, clear priority, signed MAC, hold, INT32 wrap, rst priority, 65536 signed INT8 products plus bias and hold; SVA checks rst %0d, clear %0d, accumulate %0d, hold %0d",
               reset_checks, clear_checks, accumulate_checks, hold_checks);
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : TIMEOUT 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #TIMEOUT;
      fail("timeout");
   end

endmodule : tb_mac
