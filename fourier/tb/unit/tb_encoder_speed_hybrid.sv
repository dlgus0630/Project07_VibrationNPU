//------------------------------------------------------------
// encoder_speed_hybrid 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/motor/encoder_speed_hybrid.sv
// 확인 : TC1 리셋 → 출력 0, 상수(TB 설정, parameter 기본값, 시간 초과 34클럭 설정)
//        TC2 A 상승 → 두 클럭 뒤 pulse 한 클럭, A를 높게 유지하거나 내릴 때는 없음
//        TC3 펄스 없음·하나 → speed 0 (첫 펄스는 나눗셈 안 함)
//        TC4 둘째 펄스 + 34 에지 tick → 0, + 35 에지 tick → 227,555 / 200 = 1,137
//        TC5 주기 200, tick 간격 1,000 → 1,137 유지
//        TC6 주기 200 → 150 → 400 → 1/4 필터로 오르고 내림
//        TC7 주기 56 → 4,063, 주기 55·20 → 4,096 (역수 4096 제한, 나눗셈 중 펄스는 건너뜀)
//        TC8 창 펄스 14개 이상 → 창 값, 18개 이상 → 4,096
//        TC9 창 펄스 11 ~ 13개 → 직전 선택(고속·저속) 유지
//        TC10 마지막 펄스 + 9,999 에지 tick → 값, + 10,000 → 0, 다시 시작한 첫 값은 필터 없음
//        TC11 tick 연속 두 클럭 → 둘째 tick은 speed_valid 없음, 매 클럭 tick → 한 클럭 건너 speed_valid
//        TC12 tick 에지의 펄스 → 그 창에 들어가고 다음 창에는 없음
//        TC13 나눗셈 중 리셋 → 결과 버림, 리셋 뒤 첫 펄스는 나눗셈 안 함
//        TC14 나눗셈 끝과 시간 초과가 같은 클럭 → 시간 초과가 이겨 0 (dut_tight)
//        A1 ~ A7 (SVA, 매 클럭) speed_valid·pulse 한 클럭, speed는 speed_valid 때만 바뀜, 4096 이하,
//                tick 2클럭 뒤 speed_valid, speed_valid는 tick 2클럭 뒤에만, 리셋 다음 클럭 출력 0
// 근거 : RTL 머리말의 속도 추정 동작(저속 = 분자 / 펄스 주기, 고속 = (창 펄스 수 × 4096) / 18,
//        문턱 14·10, 1/4 필터, 시간 초과)과 reference/verilog_2026-09/rtl/encoder_speed_hybrid.v의
//        클럭 단위 동작
//        시험하지 않은 것 : 2^32클럭이 걸리는 카운터 포화와 측정 주기 넘침
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_encoder_speed_hybrid;

   timeunit 1ns;
   timeprecision 1ps;

   import encoder_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns. DUT 계산은 parameter CLK_HZ를 따르고 이 주기는 시뮬레이션 시간에만 쓴다.
   localparam realtime CLK_P = 10ns;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   // DUT parameter (TB 설정) : 100 kHz 클럭, 100 Hz tick, 창 펄스 18개 = 4096, 문턱 14·10, 시간 초과 100 ms
   localparam int unsigned TB_CLK_HZ     = 100_000;
   localparam int unsigned TB_SAMPLE_HZ  = 100;
   localparam int unsigned TB_FULL_SCALE = 18;
   localparam int unsigned TB_HIGH_COUNT = 14;
   localparam int unsigned TB_LOW_COUNT  = 10;
   localparam int unsigned TB_TIMEOUT_MS = 100;

   // dut_tight parameter (TC14) : 34 kHz 클럭, 시간 초과 1 ms = 34클럭 = 나눗셈 시간
   localparam int unsigned TIGHT_CLK_HZ     = 34_000;
   localparam int unsigned TIGHT_TIMEOUT_MS = 1;

   // 설계 함수와 따로 손으로 계산한 상수 (TC1에서 DUT 값과 비교)
   //   저속 값 = 분자 / 펄스 주기 P (4096에서 자름)
   //   창 값   = (창 펄스 수 × 역수) >> 12 (18개 이상이면 4096)
   localparam int unsigned NUMERATOR              = 227_555;       // (4096 × 100,000) / (18 × 100), 버림
   localparam int unsigned RECIPROCAL             = 932_068;       // (2^24 + (18 / 2)) / 18, 버림
   localparam int unsigned TIMEOUT_CLOCKS         = 10_000;        // (100,000 / 1000) × 100
   localparam int unsigned DEFAULT_NUMERATOR      = 227_555_555;   // (4096 × 100,000,000) / (18 × 100), 버림
   localparam int unsigned DEFAULT_RECIPROCAL     = 932_068;
   localparam int unsigned DEFAULT_TIMEOUT_CLOCKS = 10_000_000;    // (100,000,000 / 1000) × 100
   localparam int unsigned TIGHT_NUMERATOR        = 77_368;        // (4096 × 34,000) / (18 × 100) = 77,368.9
   localparam int unsigned TIGHT_TIMEOUT_CLOCKS   = 34;            // (34,000 / 1000) × 1

   // 타이밍 기준 : TC 주석의 에지 번호는 리셋을 푼 하강 에지를 0으로 센 상승 에지 번호다.
   //   하강 에지 k = 상승 에지 k 바로 뒤의 하강 에지. 입력은 하강 에지에서 바꾸고 출력도 하강 에지에서 읽는다.
   //   펄스 : 하강 에지 k에 A를 올려 한 클럭 유지 → 하강 에지 k + 2에 pulse '1', 창에 세는 펄스 에지는 k + 3
   //   tick : 하강 에지 n에 올려 한 클럭 유지 → 에지 n + 1에 받음 → 하강 에지 n + 2에 speed_valid '1'과 새 speed
   //   기다림 계산 (repeat 괄호 안의 식)
   //     리셋 해제 → 펄스 에지 P     : P - 3        (A는 펄스 에지 3클럭 앞에 올린다)
   //     리셋 해제 → tick 에지 T     : T - 1        (tick은 받을 에지 1클럭 앞에 올린다)
   //     펄스 에지 P → tick 에지 T   : T - P        (send_pulse는 펄스 에지 바로 앞 하강 에지에 돌아온다)
   //     tick 에지 T1 → tick 에지 T2 : T2 - T1 - 2  (tick 인가와 확인에 2클럭을 쓴다)
   //     tick 에지 T → 펄스 에지 P   : P - T - 4    (tick 확인에 1클럭, A는 펄스 에지 3클럭 앞)
   //   저속 값 : 나눗셈을 시작한 펄스 에지 + 34에 바뀌고, 펄스 에지 + 35 이후 tick부터 보인다
   //   창 : 앞 tick 에지 뒤 ~ 이번 tick 에지까지의 펄스 에지 수 (tick 에지의 펄스 포함)
   //   시간 초과 : 마지막 펄스 에지 + 10,000 이후 tick의 저속 값은 0

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic               clk         = 1'b0;   // 클럭
   logic               rst         = 1'b1;   // 동기 리셋 (active high : '1' = 리셋)
   logic               sample_tick = 1'b0;   // 속도 갱신 tick (한 클럭 '1')
   logic               encoder_a   = 1'b0;   // 엔코더 A 채널

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [SPEED_W-1:0] speed;                // 속도 (0 ~ 4096)
   logic               pulse;                // A 상승 펄스 (한 클럭)
   logic               speed_valid;          // speed를 바꾼 클럭 (한 클럭)
   logic [SPEED_W-1:0] speed_tight;          // dut_tight의 속도 (TC14)

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   int unsigned error_count  = 0;            // FAIL 수 (TC와 SVA 모두)
   int unsigned pulse_count  = 0;            // 이번 TC의 pulse 수 (reset_dut에서 0)
   int unsigned valid_count  = 0;            // 이번 TC의 speed_valid 수 (reset_dut에서 0)
   int unsigned pulse_total  = 0;            // 전체 pulse 수 (결과 출력)
   int unsigned valid_total  = 0;            // 전체 speed_valid 수 = 확인한 speed 수 (결과 출력)
   logic        out_of_reset = 1'b0;         // SVA 시작 (TC1 첫 리셋 뒤 '1')


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = encoder_speed_hybrid 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // dut : TB 설정. TC1 ~ TC14에서 출력을 모두 본다.
   encoder_speed_hybrid #(
      .CLK_HZ               (TB_CLK_HZ),
      .SAMPLE_HZ            (TB_SAMPLE_HZ),
      .COUNTS_FULL_SCALE    (TB_FULL_SCALE),
      .HIGH_COUNT_THRESHOLD (TB_HIGH_COUNT),
      .LOW_COUNT_THRESHOLD  (TB_LOW_COUNT),
      .TIMEOUT_MS           (TB_TIMEOUT_MS)
   ) dut (
      .clk         (clk),
      .rst         (rst),
      .sample_tick (sample_tick),
      .encoder_a   (encoder_a),
      .speed       (speed),
      .pulse       (pulse),
      .speed_valid (speed_valid)
   );

   // dut_default : parameter 기본값. TC1에서 상수만 본다.
   encoder_speed_hybrid dut_default (
      .clk         (clk),
      .rst         (rst),
      .sample_tick (sample_tick),
      .encoder_a   (encoder_a),
      .speed       (),
      .pulse       (),
      .speed_valid ()
   );

   // dut_tight : 시간 초과 34클럭 설정. TC14에서 speed만 본다.
   encoder_speed_hybrid #(
      .CLK_HZ               (TIGHT_CLK_HZ),
      .SAMPLE_HZ            (TB_SAMPLE_HZ),
      .COUNTS_FULL_SCALE    (TB_FULL_SCALE),
      .HIGH_COUNT_THRESHOLD (TB_HIGH_COUNT),
      .LOW_COUNT_THRESHOLD  (TB_LOW_COUNT),
      .TIMEOUT_MS           (TIGHT_TIMEOUT_MS)
   ) dut_tight (
      .clk         (clk),
      .rst         (rst),
      .sample_tick (sample_tick),
      .encoder_a   (encoder_a),
      .speed       (speed_tight),
      .pulse       (),
      .speed_valid ()
   );


   //---------------------------------------------------------
   // 클럭 생성 : 지금 '0', 반 주기 뒤 '1', 반 주기 대기 후 반복
   //---------------------------------------------------------
   always begin : clock_gen_proc
      clk = 1'b0;
      #(CLK_P/2);
      clk = 1'b1;
      #(CLK_P/2);
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 리셋 : 입력을 '0'으로 두고 rst를 3클럭 '1'로 한 뒤 하강 에지에서 푼다 (이 하강 에지가 에지 번호 0).
   //        이번 TC의 감시 카운터도 0으로 한다.
   task automatic reset_dut();
      encoder_a   = 1'b0;
      sample_tick = 1'b0;
      rst         = 1'b1;
      repeat (3) @(negedge clk);
      rst         = 1'b0;
      pulse_count = 0;
      valid_count = 0;
   endtask

   // 펄스 하나 : 지금 하강 에지에 A를 올려 한 클럭 유지하고, 두 클럭 뒤 하강 에지에 pulse '1'인지 확인한다.
   //             두 클럭을 쓰고 펄스 에지 바로 앞 하강 에지에 돌아온다.
   task automatic send_pulse(input string tc);
      encoder_a = 1'b1;
      @(negedge clk);
      encoder_a = 1'b0;
      @(negedge clk);
      assert (pulse === 1'b1)
      else begin
         $error("%s FAIL : no pulse two clocks after A rose", tc);
         error_count++;
      end
   endtask

   // 펄스 열 : 앞 펄스의 A 상승에서 period 클럭마다 펄스 하나씩 count번 (send_pulse 바로 뒤에 부른다)
   task automatic send_pulses(input string tc, input int unsigned period, input int unsigned count);
      repeat (count) begin
         repeat (period - 2) @(negedge clk);
         send_pulse(tc);
      end
   endtask

   // tick 하나 : 지금 하강 에지에 tick을 올려 한 클럭 유지한다. tick 에지 바로 뒤 하강 에지에 돌아온다.
   task automatic send_tick();
      sample_tick = 1'b1;
      @(negedge clk);
      sample_tick = 1'b0;
   endtask


   //---------------------------------------------------------
   // 연속 감시 : 개수 세기와 SVA
   // 입력은 하강 에지에서 바꾸고 감시는 상승 에지에서 한다. 상승 에지에서 읽는 출력은 그 에지 전 값이고
   // (DUT 레지스터는 NBA 영역에서 바뀜) 카운터는 TC 끝 하강 에지에서 읽으므로 경합이 없다.
   // 그래서 마지막 speed_valid는 다음 상승 에지에 세어지고, TC 끝에서 한 클럭 기다린 뒤 개수를 확인한다.
   //---------------------------------------------------------
   always @(posedge clk) begin : count_proc
      if (!rst && pulse === 1'b1) begin
         pulse_count++;
         pulse_total++;
      end
      if (!rst && speed_valid === 1'b1) begin
         valid_count++;
         valid_total++;
      end
   end

   // A1 : speed_valid는 한 클럭 동안만 '1'이어야 한다.
   a1_valid_one_clock : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      speed_valid |=> !speed_valid
   )
   else begin
      $error("A1 FAIL : speed_valid longer than one clock");
      error_count++;
   end

   // A2 : speed는 speed_valid 클럭이나 리셋 뒤에만 바뀐다.
   a2_speed_hold : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      $changed(speed) |-> speed_valid || $past(rst)
   )
   else begin
      $error("A2 FAIL : speed changed without speed_valid");
      error_count++;
   end

   // A3 : speed는 4096 이하다.
   a3_speed_range : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      speed <= 4096
   )
   else begin
      $error("A3 FAIL : speed above 4096");
      error_count++;
   end

   // A4 : pulse는 한 클럭 동안만 '1'이어야 한다.
   a4_pulse_one_clock : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      pulse |=> !pulse
   )
   else begin
      $error("A4 FAIL : pulse longer than one clock");
      error_count++;
   end

   // A5 : 앞 클럭에 tick이 없던 tick은 2클럭 뒤 speed_valid다 (사이에 리셋이 없으면).
   a5_valid_after_tick : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      !rst && sample_tick && !$past(sample_tick) ##1 !rst |-> ##1 speed_valid
   )
   else begin
      $error("A5 FAIL : no speed_valid two clocks after tick");
      error_count++;
   end

   // A6 : speed_valid는 tick 2클럭 뒤에만 '1'이다.
   a6_valid_cause : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      speed_valid |-> $past(sample_tick, 2)
   )
   else begin
      $error("A6 FAIL : speed_valid without tick");
      error_count++;
   end

   // A7 : 리셋 다음 클럭 출력은 0이다.
   a7_reset_values : assert property (
      @(posedge clk) disable iff (!out_of_reset)
      rst |=> speed == 0 && speed_valid == 1'b0 && pulse == 1'b0
   )
   else begin
      $error("A7 FAIL : outputs not 0 after reset");
      error_count++;
   end


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 : 리셋 값과 상수 확인
      //------------------------------------------------------
      // TC1-1 : 리셋 → speed 0, speed_valid '0', pulse '0' (리셋을 푼 직후와 5클럭 뒤)
      reset_dut();
      out_of_reset = 1'b1;
      assert (speed === 0)
      else begin
         $error("TC1 FAIL : speed %0d after reset, expected 0", speed);
         error_count++;
      end
      assert (speed_valid === 1'b0)
      else begin
         $error("TC1 FAIL : speed_valid after reset");
         error_count++;
      end
      assert (pulse === 1'b0)
      else begin
         $error("TC1 FAIL : pulse after reset");
         error_count++;
      end

      repeat (5) @(negedge clk);
      assert (speed === 0)
      else begin
         $error("TC1 FAIL : speed %0d 5 clocks after reset, expected 0", speed);
         error_count++;
      end
      assert (speed_valid === 1'b0)
      else begin
         $error("TC1 FAIL : speed_valid 5 clocks after reset");
         error_count++;
      end
      assert (pulse === 1'b0)
      else begin
         $error("TC1 FAIL : pulse 5 clocks after reset");
         error_count++;
      end

      // TC1-2 : 상수 → DUT가 계산한 값 = 위 시험 상수 (TB 설정, parameter 기본값, 시간 초과 34클럭 설정)
      assert (dut.SPEED_NUMERATOR == NUMERATOR)
      else begin
         $error("TC1 FAIL : numerator %0d, expected %0d", dut.SPEED_NUMERATOR, NUMERATOR);
         error_count++;
      end
      assert (dut.RECIP_Q12 == RECIPROCAL)
      else begin
         $error("TC1 FAIL : reciprocal %0d, expected %0d", dut.RECIP_Q12, RECIPROCAL);
         error_count++;
      end
      assert (dut.TIMEOUT_CLOCKS == TIMEOUT_CLOCKS)
      else begin
         $error("TC1 FAIL : timeout clocks %0d, expected %0d", dut.TIMEOUT_CLOCKS, TIMEOUT_CLOCKS);
         error_count++;
      end
      assert (dut_default.SPEED_NUMERATOR == DEFAULT_NUMERATOR)
      else begin
         $error("TC1 FAIL : default numerator %0d, expected %0d",
                dut_default.SPEED_NUMERATOR, DEFAULT_NUMERATOR);
         error_count++;
      end
      assert (dut_default.RECIP_Q12 == DEFAULT_RECIPROCAL)
      else begin
         $error("TC1 FAIL : default reciprocal %0d, expected %0d",
                dut_default.RECIP_Q12, DEFAULT_RECIPROCAL);
         error_count++;
      end
      assert (dut_default.TIMEOUT_CLOCKS == DEFAULT_TIMEOUT_CLOCKS)
      else begin
         $error("TC1 FAIL : default timeout clocks %0d, expected %0d",
                dut_default.TIMEOUT_CLOCKS, DEFAULT_TIMEOUT_CLOCKS);
         error_count++;
      end
      assert (dut_tight.SPEED_NUMERATOR == TIGHT_NUMERATOR)
      else begin
         $error("TC1 FAIL : timeout 34 numerator %0d, expected %0d",
                dut_tight.SPEED_NUMERATOR, TIGHT_NUMERATOR);
         error_count++;
      end
      assert (dut_tight.TIMEOUT_CLOCKS == TIGHT_TIMEOUT_CLOCKS)
      else begin
         $error("TC1 FAIL : timeout 34 timeout clocks %0d, expected %0d",
                dut_tight.TIMEOUT_CLOCKS, TIGHT_TIMEOUT_CLOCKS);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : pulse 발생 시점과 폭 확인
      //------------------------------------------------------
      // TC2-1 : 리셋을 푼 하강 에지에 A 상승 → 하강 에지 1에 pulse '0', 2에 '1', 3에 다시 '0' (한 클럭)
      reset_dut();
      encoder_a = 1'b1;
      @(negedge clk);
      assert (pulse === 1'b0)
      else begin
         $error("TC2 FAIL : pulse one clock after A rose");
         error_count++;
      end
      @(negedge clk);
      assert (pulse === 1'b1)
      else begin
         $error("TC2 FAIL : no pulse two clocks after A rose");
         error_count++;
      end
      @(negedge clk);
      assert (pulse === 1'b0)
      else begin
         $error("TC2 FAIL : pulse longer than one clock");
         error_count++;
      end

      // TC2-2 : A를 20클럭 더 '1'로 유지 → pulse 없음
      repeat (20) begin
         @(negedge clk);
         assert (pulse === 1'b0)
         else begin
            $error("TC2 FAIL : pulse while A held high");
            error_count++;
         end
      end

      // TC2-3 : A 하강 → 5클럭 동안 pulse 없음. 이 TC의 pulse는 모두 1개
      encoder_a = 1'b0;
      repeat (5) begin
         @(negedge clk);
         assert (pulse === 1'b0)
         else begin
            $error("TC2 FAIL : pulse on falling A");
            error_count++;
         end
      end
      assert (pulse_count == 1)
      else begin
         $error("TC2 FAIL : pulse count %0d, expected 1", pulse_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 저속 값이 없을 때 speed 0 확인
      //------------------------------------------------------
      // 펄스가 없거나 하나뿐 → 저속 값이 없어 speed 0
      // tick 에지 10(펄스 없음) → 펄스 에지 60 → tick 에지 160(펄스 1개) → tick 에지 410
      reset_dut();

      // 리셋 해제 → 첫 tick 10 (tick은 받을 에지 1클럭 앞에 올린다)
      repeat (10 - 1) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC3 FAIL : no speed_valid after tick 10");
         error_count++;
      end
      assert (speed === 0)
      else begin
         $error("TC3 FAIL : speed %0d after tick 10, expected 0", speed);
         error_count++;
      end

      // 앞 tick 10 → 펄스 60 (tick 확인 1클럭과 A를 올리는 3클럭 앞 제외)
      repeat (60 - 10 - 4) @(negedge clk);
      send_pulse("TC3");

      // 펄스 60 → tick 160 (send_pulse는 펄스 에지 바로 앞 하강 에지에 돌아온다)
      repeat (160 - 60) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC3 FAIL : no speed_valid after tick 160");
         error_count++;
      end
      assert (speed === 0)
      else begin
         $error("TC3 FAIL : speed %0d after tick 160, expected 0", speed);
         error_count++;
      end

      // 앞 tick 160 → 다음 tick 410 (tick 인가 및 확인에 사용한 2클럭 제외)
      repeat (410 - 160 - 2) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC3 FAIL : no speed_valid after tick 410");
         error_count++;
      end
      assert (speed === 0)
      else begin
         $error("TC3 FAIL : speed %0d after tick 410, expected 0", speed);
         error_count++;
      end

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 1)
      else begin
         $error("TC3 FAIL : pulse count %0d, expected 1", pulse_count);
         error_count++;
      end
      assert (valid_count == 3)
      else begin
         $error("TC3 FAIL : speed_valid count %0d, expected 3", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 첫 나눗셈 결과 반영 경계 확인
      //------------------------------------------------------
      // TC4-1 : 둘째 펄스 + 34 에지의 tick → 나눗셈이 아직 반영 전이라 speed 0
      //         펄스 에지 10, 210 (주기 200). 둘째 펄스 에지 210 + 34에 나눗셈 결과 반영, tick 에지 244
      reset_dut();

      // 리셋 해제 → 첫 펄스 10 (A는 펄스 에지 3클럭 앞에 올린다), 둘째 펄스 210
      repeat (10 - 3) @(negedge clk);
      send_pulse("TC4");
      send_pulses("TC4", 200, 1);

      // 펄스 210 → tick 244 (send_pulse는 펄스 에지 바로 앞 하강 에지에 돌아온다)
      repeat (244 - 210) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC4 FAIL : no speed_valid after tick at second pulse + 34");
         error_count++;
      end
      assert (speed === 0)
      else begin
         $error("TC4 FAIL : speed %0d at second pulse + 34, expected 0", speed);
         error_count++;
      end

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 2)
      else begin
         $error("TC4 FAIL : pulse count %0d, expected 2", pulse_count);
         error_count++;
      end
      assert (valid_count == 1)
      else begin
         $error("TC4 FAIL : speed_valid count %0d, expected 1", valid_count);
         error_count++;
      end

      // TC4-2 : 둘째 펄스 + 35 에지(245)의 tick
      //         저속 값 : 227,555 / 200 = 1,137 (첫 값은 필터 없음)
      reset_dut();

      // 리셋 해제 → 첫 펄스 10, 둘째 펄스 210
      repeat (10 - 3) @(negedge clk);
      send_pulse("TC4");
      send_pulses("TC4", 200, 1);

      // 펄스 210 → tick 245
      repeat (245 - 210) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC4 FAIL : no speed_valid after tick at second pulse + 35");
         error_count++;
      end
      assert (speed === 1137)
      else begin
         $error("TC4 FAIL : speed %0d at second pulse + 35, expected 1137", speed);
         error_count++;
      end

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 2)
      else begin
         $error("TC4 FAIL : pulse count %0d, expected 2", pulse_count);
         error_count++;
      end
      assert (valid_count == 1)
      else begin
         $error("TC4 FAIL : speed_valid count %0d, expected 1", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 저속 값 유지 확인
      //------------------------------------------------------
      // 주기 200 펄스 27개(펄스 에지 10 ~ 5,210)와 tick 에지 310, 이후 1,000 간격 5번(1,310 ~ 5,310)
      // 창 펄스 2개·5개(10개 이하) → 저속 값 : 227,555 / 200 = 1,137 유지
      reset_dut();
      fork
         // 펄스 생성 : 주기 200클럭, 총 27개
         begin : tc5_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC5");
            send_pulses("TC5", 200, 26);
         end

         // tick 인가 및 속도 확인
         begin : tc5_tick_proc
            // 리셋 해제 → 첫 tick 310
            repeat (310 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC5 FAIL : no speed_valid after tick 310");
               error_count++;
            end
            assert (speed === 1137)
            else begin
               $error("TC5 FAIL : speed %0d after tick 310, expected 1137", speed);
               error_count++;
            end

            repeat (5) begin
               // tick 간격 1000클럭 (인가 및 확인에 사용한 2클럭 제외)
               repeat (1000 - 2) @(negedge clk);
               send_tick();
               @(negedge clk);
               assert (speed_valid === 1'b1)
               else begin
                  $error("TC5 FAIL : no speed_valid after a 1000-clock window");
                  error_count++;
               end
               assert (speed === 1137)
               else begin
                  $error("TC5 FAIL : speed %0d after a 1000-clock window, expected 1137", speed);
                  error_count++;
               end
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 27)
      else begin
         $error("TC5 FAIL : pulse count %0d, expected 27", pulse_count);
         error_count++;
      end
      assert (valid_count == 6)
      else begin
         $error("TC5 FAIL : speed_valid count %0d, expected 6", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 1/4 필터 오름·내림 확인
      //------------------------------------------------------
      // TC6-1 : 펄스 에지 10, 210, 410 (주기 200), tick 에지 450 → 1,137 (첫 값 그대로, 둘째도 1,137)
      // TC6-2 : 주기 150 펄스 6개(560 ~ 1,310), 펄스마다 40클럭 뒤 tick(600 ~ 1,350)
      //         목표 227,555 / 150 = 1,517 쪽으로, 1/4 필터 : 앞 값 + ((목표 − 앞 값 + 2) >> 2)
      //         → 1,232, 1,303, 1,357, 1,397, 1,427, 1,450
      // TC6-3 : 주기 400 펄스 6개(1,710 ~ 3,710), tick(1,750 ~ 3,750)
      //         목표 227,555 / 400 = 568 쪽으로, 1/4 필터 : 앞 값 − ((앞 값 − 목표 + 2) >> 2)
      //         → 1,229, 1,064, 940, 847, 777, 725
      //         창마다 펄스 1개(10개 이하)라 저속 값을 고른다
      reset_dut();
      fork
         // 펄스 생성 : 주기 200클럭 3개 → 150클럭 6개 → 400클럭 6개, 총 15개
         begin : tc6_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC6");
            send_pulses("TC6", 200, 2);
            send_pulses("TC6", 150, 6);
            send_pulses("TC6", 400, 6);
         end

         // tick 인가 및 속도 확인
         begin : tc6_tick_proc
            // TC6-1 : 리셋 해제 → 첫 tick 450
            repeat (450 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 450");
               error_count++;
            end
            assert (speed === 1137)
            else begin
               $error("TC6 FAIL : speed %0d after tick 450, expected 1137", speed);
               error_count++;
            end

            // TC6-2 : tick 간격 150클럭 (인가 및 확인에 사용한 2클럭 제외)
            repeat (150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 600");
               error_count++;
            end
            assert (speed === 1232)
            else begin
               $error("TC6 FAIL : speed %0d after tick 600, expected 1232", speed);
               error_count++;
            end

            repeat (150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 750");
               error_count++;
            end
            assert (speed === 1303)
            else begin
               $error("TC6 FAIL : speed %0d after tick 750, expected 1303", speed);
               error_count++;
            end

            repeat (150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 900");
               error_count++;
            end
            assert (speed === 1357)
            else begin
               $error("TC6 FAIL : speed %0d after tick 900, expected 1357", speed);
               error_count++;
            end

            repeat (150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 1050");
               error_count++;
            end
            assert (speed === 1397)
            else begin
               $error("TC6 FAIL : speed %0d after tick 1050, expected 1397", speed);
               error_count++;
            end

            repeat (150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 1200");
               error_count++;
            end
            assert (speed === 1427)
            else begin
               $error("TC6 FAIL : speed %0d after tick 1200, expected 1427", speed);
               error_count++;
            end

            repeat (150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 1350");
               error_count++;
            end
            assert (speed === 1450)
            else begin
               $error("TC6 FAIL : speed %0d after tick 1350, expected 1450", speed);
               error_count++;
            end

            // TC6-3 : tick 간격 400클럭 (인가 및 확인에 사용한 2클럭 제외)
            repeat (400 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 1750");
               error_count++;
            end
            assert (speed === 1229)
            else begin
               $error("TC6 FAIL : speed %0d after tick 1750, expected 1229", speed);
               error_count++;
            end

            repeat (400 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 2150");
               error_count++;
            end
            assert (speed === 1064)
            else begin
               $error("TC6 FAIL : speed %0d after tick 2150, expected 1064", speed);
               error_count++;
            end

            repeat (400 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 2550");
               error_count++;
            end
            assert (speed === 940)
            else begin
               $error("TC6 FAIL : speed %0d after tick 2550, expected 940", speed);
               error_count++;
            end

            repeat (400 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 2950");
               error_count++;
            end
            assert (speed === 847)
            else begin
               $error("TC6 FAIL : speed %0d after tick 2950, expected 847", speed);
               error_count++;
            end

            repeat (400 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 3350");
               error_count++;
            end
            assert (speed === 777)
            else begin
               $error("TC6 FAIL : speed %0d after tick 3350, expected 777", speed);
               error_count++;
            end

            repeat (400 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC6 FAIL : no speed_valid after tick 3750");
               error_count++;
            end
            assert (speed === 725)
            else begin
               $error("TC6 FAIL : speed %0d after tick 3750, expected 725", speed);
               error_count++;
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 15)
      else begin
         $error("TC6 FAIL : pulse count %0d, expected 15", pulse_count);
         error_count++;
      end
      assert (valid_count == 13)
      else begin
         $error("TC6 FAIL : speed_valid count %0d, expected 13", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC7 : 역수 4096 제한 확인
      //------------------------------------------------------
      // TC7-1 : 주기 56 펄스 30개(펄스 에지 10 ~ 1,634), tick 에지 166, 이후 300 간격 5번(466 ~ 1,666)
      //         창 펄스 3 ~ 6개(10개 이하) → 저속 값 : 227,555 / 56 = 4,063 (4096 아래)
      reset_dut();
      fork
         // 펄스 생성 : 주기 56클럭, 총 30개
         begin : tc7_1_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC7");
            send_pulses("TC7", 56, 29);
         end

         // tick 인가 및 속도 확인
         begin : tc7_1_tick_proc
            // 리셋 해제 → 첫 tick 166
            repeat (166 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC7 FAIL : no speed_valid after tick 166 (period 56)");
               error_count++;
            end
            assert (speed === 4063)
            else begin
               $error("TC7 FAIL : speed %0d after tick 166 (period 56), expected 4063", speed);
               error_count++;
            end

            repeat (5) begin
               // tick 간격 300클럭 (인가 및 확인에 사용한 2클럭 제외)
               repeat (300 - 2) @(negedge clk);
               send_tick();
               @(negedge clk);
               assert (speed_valid === 1'b1)
               else begin
                  $error("TC7 FAIL : no speed_valid (period 56)");
                  error_count++;
               end
               assert (speed === 4063)
               else begin
                  $error("TC7 FAIL : speed %0d (period 56), expected 4063", speed);
                  error_count++;
               end
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 30)
      else begin
         $error("TC7 FAIL : pulse count %0d (period 56), expected 30", pulse_count);
         error_count++;
      end
      assert (valid_count == 6)
      else begin
         $error("TC7 FAIL : speed_valid count %0d (period 56), expected 6", valid_count);
         error_count++;
      end

      // TC7-2 : 주기 55 펄스 31개(펄스 에지 10 ~ 1,660), tick 에지 165, 이후 300 간격 5번(465 ~ 1,665)
      //         227,555 / 55 = 4,137 → 4,096에서 자름
      reset_dut();
      fork
         // 펄스 생성 : 주기 55클럭, 총 31개
         begin : tc7_2_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC7");
            send_pulses("TC7", 55, 30);
         end

         // tick 인가 및 속도 확인
         begin : tc7_2_tick_proc
            // 리셋 해제 → 첫 tick 165
            repeat (165 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC7 FAIL : no speed_valid after tick 165 (period 55)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC7 FAIL : speed %0d after tick 165 (period 55), expected 4096", speed);
               error_count++;
            end

            repeat (5) begin
               // tick 간격 300클럭 (인가 및 확인에 사용한 2클럭 제외)
               repeat (300 - 2) @(negedge clk);
               send_tick();
               @(negedge clk);
               assert (speed_valid === 1'b1)
               else begin
                  $error("TC7 FAIL : no speed_valid (period 55)");
                  error_count++;
               end
               assert (speed === 4096)
               else begin
                  $error("TC7 FAIL : speed %0d (period 55), expected 4096", speed);
                  error_count++;
               end
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 31)
      else begin
         $error("TC7 FAIL : pulse count %0d (period 55), expected 31", pulse_count);
         error_count++;
      end
      assert (valid_count == 6)
      else begin
         $error("TC7 FAIL : speed_valid count %0d (period 55), expected 6", valid_count);
         error_count++;
      end

      // TC7-3 : 주기 20 펄스 97개(펄스 에지 10 ~ 1,930), tick 에지 130, 이후 200 간격 9번(330 ~ 1,930)
      //         나눗셈(34클럭) 중에 온 펄스는 건너뛰지만 주기는 20 그대로 → 227,555 / 20 → 4,096에서 자름
      reset_dut();
      fork
         // 펄스 생성 : 주기 20클럭, 총 97개
         begin : tc7_3_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC7");
            send_pulses("TC7", 20, 96);
         end

         // tick 인가 및 속도 확인
         begin : tc7_3_tick_proc
            // 리셋 해제 → 첫 tick 130
            repeat (130 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC7 FAIL : no speed_valid after tick 130 (period 20)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC7 FAIL : speed %0d after tick 130 (period 20), expected 4096", speed);
               error_count++;
            end

            repeat (9) begin
               // tick 간격 200클럭 (인가 및 확인에 사용한 2클럭 제외)
               repeat (200 - 2) @(negedge clk);
               send_tick();
               @(negedge clk);
               assert (speed_valid === 1'b1)
               else begin
                  $error("TC7 FAIL : no speed_valid (period 20)");
                  error_count++;
               end
               assert (speed === 4096)
               else begin
                  $error("TC7 FAIL : speed %0d (period 20), expected 4096", speed);
                  error_count++;
               end
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 97)
      else begin
         $error("TC7 FAIL : pulse count %0d (period 20), expected 97", pulse_count);
         error_count++;
      end
      assert (valid_count == 10)
      else begin
         $error("TC7 FAIL : speed_valid count %0d (period 20), expected 10", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC8 : 고속 경로(창 값) 확인
      //------------------------------------------------------
      // TC8-1 : 주기 60 펄스 67개(펄스 에지 10 ~ 3,970), tick 에지 170, 1,190, 2,210, 3,110, 4,010
      //         창 펄스 3개  → 저속 227,555 / 60 = 3,792
      //         창 펄스 17개 → 고속 (17 × 932,068) >> 12 = 3,868 (두 번)
      //         창 펄스 15개 → 고속 (15 × 932,068) >> 12 = 3,413 (두 번)
      reset_dut();
      fork
         // 펄스 생성 : 주기 60클럭, 총 67개
         begin : tc8_1_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC8");
            send_pulses("TC8", 60, 66);
         end

         // tick 인가 및 속도 확인
         begin : tc8_1_tick_proc
            // 리셋 해제 → 첫 tick 170
            repeat (170 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 170 (period 60)");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC8 FAIL : speed %0d after tick 170 (period 60), expected 3792", speed);
               error_count++;
            end

            // 앞 tick 170 → 다음 tick 1190 (tick 인가 및 확인에 사용한 2클럭 제외)
            repeat (1190 - 170 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 1190 (period 60)");
               error_count++;
            end
            assert (speed === 3868)
            else begin
               $error("TC8 FAIL : speed %0d after tick 1190 (period 60), expected 3868", speed);
               error_count++;
            end

            // 앞 tick 1190 → 다음 tick 2210
            repeat (2210 - 1190 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 2210 (period 60)");
               error_count++;
            end
            assert (speed === 3868)
            else begin
               $error("TC8 FAIL : speed %0d after tick 2210 (period 60), expected 3868", speed);
               error_count++;
            end

            // 앞 tick 2210 → 다음 tick 3110
            repeat (3110 - 2210 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 3110 (period 60)");
               error_count++;
            end
            assert (speed === 3413)
            else begin
               $error("TC8 FAIL : speed %0d after tick 3110 (period 60), expected 3413", speed);
               error_count++;
            end

            // 앞 tick 3110 → 다음 tick 4010
            repeat (4010 - 3110 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 4010 (period 60)");
               error_count++;
            end
            assert (speed === 3413)
            else begin
               $error("TC8 FAIL : speed %0d after tick 4010 (period 60), expected 3413", speed);
               error_count++;
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 67)
      else begin
         $error("TC8 FAIL : pulse count %0d (period 60), expected 67", pulse_count);
         error_count++;
      end
      assert (valid_count == 5)
      else begin
         $error("TC8 FAIL : speed_valid count %0d (period 60), expected 5", valid_count);
         error_count++;
      end

      // TC8-2 : 주기 50 펄스 76개(펄스 에지 10 ~ 3,760), tick 에지 160, 1,010, 1,910, 2,910, 3,760
      //         창 펄스 4개 → 저속 227,555 / 50 = 4,551 → 4,096
      //         창 펄스 17개 → 3,868, 18개·20개 → 4,096 (18개 이상)
      //         마지막 17개 → 3,868 (펄스 에지 3,760은 tick 에지의 펄스로 포함)
      reset_dut();
      fork
         // 펄스 생성 : 주기 50클럭, 총 76개
         begin : tc8_2_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC8");
            send_pulses("TC8", 50, 75);
         end

         // tick 인가 및 속도 확인
         begin : tc8_2_tick_proc
            // 리셋 해제 → 첫 tick 160
            repeat (160 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 160 (period 50)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC8 FAIL : speed %0d after tick 160 (period 50), expected 4096", speed);
               error_count++;
            end

            // 앞 tick 160 → 다음 tick 1010 (tick 인가 및 확인에 사용한 2클럭 제외)
            repeat (1010 - 160 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 1010 (period 50)");
               error_count++;
            end
            assert (speed === 3868)
            else begin
               $error("TC8 FAIL : speed %0d after tick 1010 (period 50), expected 3868", speed);
               error_count++;
            end

            // 앞 tick 1010 → 다음 tick 1910
            repeat (1910 - 1010 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 1910 (period 50)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC8 FAIL : speed %0d after tick 1910 (period 50), expected 4096", speed);
               error_count++;
            end

            // 앞 tick 1910 → 다음 tick 2910
            repeat (2910 - 1910 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 2910 (period 50)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC8 FAIL : speed %0d after tick 2910 (period 50), expected 4096", speed);
               error_count++;
            end

            // 앞 tick 2910 → 다음 tick 3760
            repeat (3760 - 2910 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC8 FAIL : no speed_valid after tick 3760 (period 50)");
               error_count++;
            end
            assert (speed === 3868)
            else begin
               $error("TC8 FAIL : speed %0d after tick 3760 (period 50), expected 3868", speed);
               error_count++;
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 76)
      else begin
         $error("TC8 FAIL : pulse count %0d (period 50), expected 76", pulse_count);
         error_count++;
      end
      assert (valid_count == 5)
      else begin
         $error("TC8 FAIL : speed_valid count %0d (period 50), expected 5", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC9 : 문턱 사이 선택 유지 확인
      //------------------------------------------------------
      // 주기 60 펄스 99개(펄스 에지 10 ~ 5,890), tick 에지 170 → 창 길이 960, 720, 480, 720, 840, 660, 600, 780
      // 창 펄스(= 길이 / 60) → 선택과 기대값 (저속 값은 3,792, 고속 값은 (펄스 수 × 932,068) >> 12)
      //   3 → 저속 3,792 / 16 → 고속 3,640 / 12 → 고속 유지 2,730 / 8 → 저속 3,792 / 12 → 저속 유지 3,792
      //   14 → 고속 3,185 / 11 → 고속 유지 2,503 / 10 → 저속 3,792 / 13 → 저속 유지 3,792
      reset_dut();
      fork
         // 펄스 생성 : 주기 60클럭, 총 99개
         begin : tc9_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC9");
            send_pulses("TC9", 60, 98);
         end

         // tick 인가 및 속도 확인
         begin : tc9_tick_proc
            // 리셋 해제 → 첫 tick 170
            repeat (170 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 170");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC9 FAIL : speed %0d after tick 170, expected 3792", speed);
               error_count++;
            end

            // 앞 tick 170 → 다음 tick 1130 (tick 인가 및 확인에 사용한 2클럭 제외)
            repeat (1130 - 170 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 1130");
               error_count++;
            end
            assert (speed === 3640)
            else begin
               $error("TC9 FAIL : speed %0d after tick 1130 (16 pulses, high), expected 3640", speed);
               error_count++;
            end

            // 앞 tick 1130 → 다음 tick 1850
            repeat (1850 - 1130 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 1850");
               error_count++;
            end
            assert (speed === 2730)
            else begin
               $error("TC9 FAIL : speed %0d after tick 1850 (12 pulses, hold high), expected 2730", speed);
               error_count++;
            end

            // 앞 tick 1850 → 다음 tick 2330
            repeat (2330 - 1850 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 2330");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC9 FAIL : speed %0d after tick 2330 (8 pulses, low), expected 3792", speed);
               error_count++;
            end

            // 앞 tick 2330 → 다음 tick 3050
            repeat (3050 - 2330 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 3050");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC9 FAIL : speed %0d after tick 3050 (12 pulses, hold low), expected 3792", speed);
               error_count++;
            end

            // 앞 tick 3050 → 다음 tick 3890
            repeat (3890 - 3050 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 3890");
               error_count++;
            end
            assert (speed === 3185)
            else begin
               $error("TC9 FAIL : speed %0d after tick 3890 (14 pulses, high), expected 3185", speed);
               error_count++;
            end

            // 앞 tick 3890 → 다음 tick 4550
            repeat (4550 - 3890 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 4550");
               error_count++;
            end
            assert (speed === 2503)
            else begin
               $error("TC9 FAIL : speed %0d after tick 4550 (11 pulses, hold high), expected 2503", speed);
               error_count++;
            end

            // 앞 tick 4550 → 다음 tick 5150
            repeat (5150 - 4550 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 5150");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC9 FAIL : speed %0d after tick 5150 (10 pulses, low), expected 3792", speed);
               error_count++;
            end

            // 앞 tick 5150 → 다음 tick 5930
            repeat (5930 - 5150 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC9 FAIL : no speed_valid after tick 5930");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC9 FAIL : speed %0d after tick 5930 (13 pulses, hold low), expected 3792", speed);
               error_count++;
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 99)
      else begin
         $error("TC9 FAIL : pulse count %0d, expected 99", pulse_count);
         error_count++;
      end
      assert (valid_count == 9)
      else begin
         $error("TC9 FAIL : speed_valid count %0d, expected 9", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC10 : 시간 초과 경계와 다시 시작 확인
      //------------------------------------------------------
      // TC10-1 : 펄스 에지 10, 210, 410 (주기 200), tick 에지 450 → 1,137
      //          마지막 펄스 410 + 9,999 = tick 에지 10,409 → 아직 시간 초과 아님, 1,137 (창 펄스 0개라 저속)
      reset_dut();

      // 리셋 해제 → 첫 펄스 10, 이후 주기 200으로 210, 410
      repeat (10 - 3) @(negedge clk);
      send_pulse("TC10");
      send_pulses("TC10", 200, 2);

      // 펄스 410 → tick 450 (send_pulse는 펄스 에지 바로 앞 하강 에지에 돌아온다)
      repeat (450 - 410) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC10 FAIL : no speed_valid after tick 450");
         error_count++;
      end
      assert (speed === 1137)
      else begin
         $error("TC10 FAIL : speed %0d after tick 450, expected 1137", speed);
         error_count++;
      end

      // 앞 tick 450 → 다음 tick 10409
      // tick 인가 및 확인에 사용한 2클럭 제외
      repeat (10409 - 450 - 2) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC10 FAIL : no speed_valid after tick at last pulse + 9999");
         error_count++;
      end
      assert (speed === 1137)
      else begin
         $error("TC10 FAIL : speed %0d at last pulse + 9999, expected 1137", speed);
         error_count++;
      end

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 3)
      else begin
         $error("TC10 FAIL : pulse count %0d, expected 3", pulse_count);
         error_count++;
      end
      assert (valid_count == 2)
      else begin
         $error("TC10 FAIL : speed_valid count %0d, expected 2", valid_count);
         error_count++;
      end

      // TC10-2 : 같은 펄스, 한 클럭 늦은 tick 에지 10,410(마지막 펄스 + 10,000) → 시간 초과로 0
      //          펄스 에지 12,410(주기 12,000)과 tick 12,450
      //            → 227,555 / 12,000 = 18 (시간 초과 뒤 첫 값은 필터 없음)
      //          펄스 에지 12,610(주기 200)과 tick 12,650
      //            → 18 + ((1,137 − 18 + 2) >> 2) = 298 (필터)
      reset_dut();

      // 리셋 해제 → 첫 펄스 10, 이후 주기 200으로 210, 410
      repeat (10 - 3) @(negedge clk);
      send_pulse("TC10");
      send_pulses("TC10", 200, 2);

      // 펄스 410 → tick 450
      repeat (450 - 410) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC10 FAIL : no speed_valid after tick 450");
         error_count++;
      end
      assert (speed === 1137)
      else begin
         $error("TC10 FAIL : speed %0d after tick 450, expected 1137", speed);
         error_count++;
      end

      // 앞 tick 450 → 다음 tick 10410
      // tick 인가 및 확인에 사용한 2클럭 제외
      repeat (10410 - 450 - 2) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC10 FAIL : no speed_valid after tick at last pulse + 10000");
         error_count++;
      end
      assert (speed === 0)
      else begin
         $error("TC10 FAIL : speed %0d at last pulse + 10000, expected 0", speed);
         error_count++;
      end

      // 앞 tick 10410 → 펄스 12410 (tick 확인 1클럭과 A를 올리는 3클럭 앞 제외)
      repeat (12410 - 10410 - 4) @(negedge clk);
      send_pulse("TC10");

      // 펄스 12410 → tick 12450
      repeat (12450 - 12410) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC10 FAIL : no speed_valid after tick 12450");
         error_count++;
      end
      assert (speed === 18)
      else begin
         $error("TC10 FAIL : speed %0d after timeout restart (period 12000), expected 18", speed);
         error_count++;
      end

      // 앞 tick 12450 → 펄스 12610 (tick 확인 1클럭과 A를 올리는 3클럭 앞 제외)
      repeat (12610 - 12450 - 4) @(negedge clk);
      send_pulse("TC10");

      // 펄스 12610 → tick 12650
      repeat (12650 - 12610) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC10 FAIL : no speed_valid after tick 12650");
         error_count++;
      end
      assert (speed === 298)
      else begin
         $error("TC10 FAIL : speed %0d after restart filter (period 200), expected 298", speed);
         error_count++;
      end

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 5)
      else begin
         $error("TC10 FAIL : pulse count %0d, expected 5", pulse_count);
         error_count++;
      end
      assert (valid_count == 4)
      else begin
         $error("TC10 FAIL : speed_valid count %0d, expected 4", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC11 : 연속 tick 확인
      //------------------------------------------------------
      // TC11-1 : 주기 60 펄스 40개(펄스 에지 10 ~ 2,350), tick 에지 170 → 창 펄스 3개, 저속 3,792
      // TC11-2 : tick 에지 609, 610 (연속 두 클럭)
      //          → 609는 3,792(펄스 7개), 610은 speed_valid 없음(창만 다시 시작)
      // TC11-3 : tick 에지 1,450 → 창(610 뒤 ~ 1,450) 펄스 14개, 고속 (14 × 932,068) >> 12 = 3,185
      // TC11-4 : tick 에지 1,550 ~ 1,555 매 클럭
      //          → 1,550·1,552·1,554만 speed_valid (창 펄스 1·0·0개, 저속 3,792)
      // TC11-5 : tick 에지 2,395 → 창(1,555 뒤 ~ 2,395) 펄스 14개, 고속 3,185
      reset_dut();
      fork
         // 펄스 생성 : 주기 60클럭, 총 40개
         begin : tc11_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC11");
            send_pulses("TC11", 60, 39);
         end

         // tick 인가 및 속도 확인
         begin : tc11_tick_proc
            // TC11-1 : 리셋 해제 → 첫 tick 170
            repeat (170 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 170");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC11 FAIL : speed %0d after tick 170, expected 3792", speed);
               error_count++;
            end

            // TC11-2 : 앞 tick 170 → tick 609, 610 (두 클럭 연속 '1')
            repeat (609 - 170 - 2) @(negedge clk);
            sample_tick = 1'b1;
            @(negedge clk);
            @(negedge clk);
            sample_tick = 1'b0;
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 609");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC11 FAIL : speed %0d after tick 609, expected 3792", speed);
               error_count++;
            end
            @(negedge clk);
            assert (speed_valid === 1'b0)
            else begin
               $error("TC11 FAIL : speed_valid after tick 610 (second of two ticks)");
               error_count++;
            end

            // TC11-3 : 앞 tick 610 → 다음 tick 1450 (tick 인가 및 확인에 사용한 2클럭 제외)
            repeat (1450 - 610 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 1450");
               error_count++;
            end
            assert (speed === 3185)
            else begin
               $error("TC11 FAIL : speed %0d after tick 1450, expected 3185", speed);
               error_count++;
            end

            // TC11-4 : 앞 tick 1450 → tick 1550 ~ 1555 (여섯 클럭 연속 '1')
            repeat (1550 - 1450 - 2) @(negedge clk);
            sample_tick = 1'b1;
            @(negedge clk);
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 1550");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC11 FAIL : speed %0d after tick 1550, expected 3792", speed);
               error_count++;
            end
            @(negedge clk);
            assert (speed_valid === 1'b0)
            else begin
               $error("TC11 FAIL : speed_valid after tick 1551");
               error_count++;
            end
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 1552");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC11 FAIL : speed %0d after tick 1552, expected 3792", speed);
               error_count++;
            end
            @(negedge clk);
            assert (speed_valid === 1'b0)
            else begin
               $error("TC11 FAIL : speed_valid after tick 1553");
               error_count++;
            end
            @(negedge clk);
            sample_tick = 1'b0;
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 1554");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC11 FAIL : speed %0d after tick 1554, expected 3792", speed);
               error_count++;
            end
            @(negedge clk);
            assert (speed_valid === 1'b0)
            else begin
               $error("TC11 FAIL : speed_valid after tick 1555");
               error_count++;
            end

            // TC11-5 : 앞 tick 1555 → 다음 tick 2395 (tick 인가 및 확인에 사용한 2클럭 제외)
            repeat (2395 - 1555 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC11 FAIL : no speed_valid after tick 2395");
               error_count++;
            end
            assert (speed === 3185)
            else begin
               $error("TC11 FAIL : speed %0d after tick 2395, expected 3185", speed);
               error_count++;
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 40)
      else begin
         $error("TC11 FAIL : pulse count %0d, expected 40", pulse_count);
         error_count++;
      end
      assert (valid_count == 7)
      else begin
         $error("TC11 FAIL : speed_valid count %0d, expected 7", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC12 : tick 에지의 펄스 확인
      //------------------------------------------------------
      // 주기 60 펄스 53개(펄스 에지 10 ~ 3,130), tick 에지 170, 610, 1,450, 2,290, 3,131
      //   610   : 창 펄스 8개(tick 에지 610의 펄스 포함) → 저속 3,792
      //   1,450 : 펄스 14개(tick 에지 1,450의 펄스 포함) → 고속 3,185
      //   2,290 : 펄스 14개(앞 tick 에지 1,450의 펄스 제외) → 3,185
      //   3,131 : 펄스 에지 3,130 + 1 → 펄스 14개, 3,185
      reset_dut();
      fork
         // 펄스 생성 : 주기 60클럭, 총 53개
         begin : tc12_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC12");
            send_pulses("TC12", 60, 52);
         end

         // tick 인가 및 속도 확인
         begin : tc12_tick_proc
            // 리셋 해제 → 첫 tick 170
            repeat (170 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC12 FAIL : no speed_valid after tick 170");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC12 FAIL : speed %0d after tick 170, expected 3792", speed);
               error_count++;
            end

            // 앞 tick 170 → 다음 tick 610 (tick 인가 및 확인에 사용한 2클럭 제외)
            repeat (610 - 170 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC12 FAIL : no speed_valid after tick 610");
               error_count++;
            end
            assert (speed === 3792)
            else begin
               $error("TC12 FAIL : speed %0d after tick 610, expected 3792", speed);
               error_count++;
            end

            // 앞 tick 610 → 다음 tick 1450
            repeat (1450 - 610 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC12 FAIL : no speed_valid after tick 1450");
               error_count++;
            end
            assert (speed === 3185)
            else begin
               $error("TC12 FAIL : speed %0d after tick 1450, expected 3185", speed);
               error_count++;
            end

            // 앞 tick 1450 → 다음 tick 2290
            repeat (2290 - 1450 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC12 FAIL : no speed_valid after tick 2290");
               error_count++;
            end
            assert (speed === 3185)
            else begin
               $error("TC12 FAIL : speed %0d after tick 2290, expected 3185", speed);
               error_count++;
            end

            // 앞 tick 2290 → 다음 tick 3131
            repeat (3131 - 2290 - 2) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC12 FAIL : no speed_valid after tick 3131");
               error_count++;
            end
            assert (speed === 3185)
            else begin
               $error("TC12 FAIL : speed %0d after tick 3131, expected 3185", speed);
               error_count++;
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 53)
      else begin
         $error("TC12 FAIL : pulse count %0d, expected 53", pulse_count);
         error_count++;
      end
      assert (valid_count == 5)
      else begin
         $error("TC12 FAIL : speed_valid count %0d, expected 5", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC13 : 나눗셈 중 리셋 확인
      //------------------------------------------------------
      // TC13-1 : 펄스 에지 10, 210 → 하강 에지 219(둘째 펄스 + 9)는 나눗셈 중
      //          DUT 내부 divider_busy로 시점을 확인하고, 여기서 rst를 2클럭 '1'로 → 나눗셈 결과 버림
      reset_dut();

      // 리셋 해제 → 첫 펄스 10, 둘째 펄스 210
      repeat (10 - 3) @(negedge clk);
      send_pulse("TC13");
      send_pulses("TC13", 200, 1);

      // send_pulse가 돌아온 하강 에지 209 → 하강 에지 219 (둘째 펄스 210 + 9)
      repeat (219 - 209) @(negedge clk);
      assert (dut.divider_busy === 1'b1)
      else begin
         $error("TC13 FAIL : divider not busy before the reset (test timing)");
         error_count++;
      end
      rst = 1'b1;
      repeat (2) @(negedge clk);
      rst = 1'b0;

      // TC13-2 : 리셋을 푼 뒤 펄스 에지 10과 tick 50 → 리셋 뒤 첫 펄스라 나눗셈 안 함, 버린 결과도 없음 → 0
      //          펄스 에지 310(주기 300)과 tick 350 → 227,555 / 300 = 758
      //          이 TC의 pulse는 리셋 앞뒤 모두 4개, speed_valid는 2번

      // 리셋 해제 → 첫 펄스 10
      repeat (10 - 3) @(negedge clk);
      send_pulse("TC13");

      // 펄스 10 → tick 50
      repeat (50 - 10) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC13 FAIL : no speed_valid after tick 50");
         error_count++;
      end
      assert (speed === 0)
      else begin
         $error("TC13 FAIL : speed %0d after the first pulse following reset, expected 0", speed);
         error_count++;
      end

      // 앞 tick 50 → 펄스 310 (tick 확인 1클럭과 A를 올리는 3클럭 앞 제외)
      repeat (310 - 50 - 4) @(negedge clk);
      send_pulse("TC13");

      // 펄스 310 → tick 350
      repeat (350 - 310) @(negedge clk);
      send_tick();
      @(negedge clk);
      assert (speed_valid === 1'b1)
      else begin
         $error("TC13 FAIL : no speed_valid after tick 350");
         error_count++;
      end
      assert (speed === 758)
      else begin
         $error("TC13 FAIL : speed %0d after tick 350, expected 758", speed);
         error_count++;
      end

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 4)
      else begin
         $error("TC13 FAIL : pulse count %0d, expected 4", pulse_count);
         error_count++;
      end
      assert (valid_count == 2)
      else begin
         $error("TC13 FAIL : speed_valid count %0d, expected 2", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // TC14 : 나눗셈 끝과 시간 초과가 같은 클럭 확인
      //------------------------------------------------------
      // TC14-1 : 주기 34 펄스 11개(펄스 에지 10 ~ 350), tick 에지 88, 이후 34 간격 8번(122 ~ 360)
      //          dut : 227,555 / 34 = 6,692 → 4,096
      //          dut_tight : 나눗셈이 끝나는 클럭(펄스 에지 + 34)이 시간 초과(34클럭) 클럭이라 시간 초과가 이겨 0
      reset_dut();
      fork
         // 펄스 생성 : 주기 34클럭, 총 11개
         begin : tc14_1_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC14");
            send_pulses("TC14", 34, 10);
         end

         // tick 인가 및 속도 확인 (dut와 dut_tight)
         begin : tc14_1_tick_proc
            // 리셋 해제 → 첫 tick 88
            repeat (88 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC14 FAIL : no speed_valid after tick 88 (period 34)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC14 FAIL : speed %0d after tick 88 (period 34), expected 4096", speed);
               error_count++;
            end
            assert (speed_tight === 0)
            else begin
               $error("TC14 FAIL : timeout 34 speed %0d after tick 88 (period 34), expected 0", speed_tight);
               error_count++;
            end

            repeat (8) begin
               // tick 간격 34클럭 (인가 및 확인에 사용한 2클럭 제외)
               repeat (34 - 2) @(negedge clk);
               send_tick();
               @(negedge clk);
               assert (speed_valid === 1'b1)
               else begin
                  $error("TC14 FAIL : no speed_valid (period 34)");
                  error_count++;
               end
               assert (speed === 4096)
               else begin
                  $error("TC14 FAIL : speed %0d (period 34), expected 4096", speed);
                  error_count++;
               end
               assert (speed_tight === 0)
               else begin
                  $error("TC14 FAIL : timeout 34 speed %0d (period 34), expected 0", speed_tight);
                  error_count++;
               end
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 11)
      else begin
         $error("TC14 FAIL : pulse count %0d (period 34), expected 11", pulse_count);
         error_count++;
      end
      assert (valid_count == 9)
      else begin
         $error("TC14 FAIL : speed_valid count %0d (period 34), expected 9", valid_count);
         error_count++;
      end

      // TC14-2 : 주기 33 펄스 11개(펄스 에지 10 ~ 340), tick 에지 119, 이후 33 간격 7번(152 ~ 350)
      //          dut : 227,555 / 33 = 6,895 → 4,096
      //          dut_tight : 시간 초과 없음, 77,368 / 33 = 2,344 (나눗셈 중 펄스는 건너뛰어 두 펄스마다 나눗셈)
      reset_dut();
      fork
         // 펄스 생성 : 주기 33클럭, 총 11개
         begin : tc14_2_pulse_proc
            repeat (10 - 3) @(negedge clk);
            send_pulse("TC14");
            send_pulses("TC14", 33, 10);
         end

         // tick 인가 및 속도 확인 (dut와 dut_tight)
         begin : tc14_2_tick_proc
            // 리셋 해제 → 첫 tick 119
            repeat (119 - 1) @(negedge clk);
            send_tick();
            @(negedge clk);
            assert (speed_valid === 1'b1)
            else begin
               $error("TC14 FAIL : no speed_valid after tick 119 (period 33)");
               error_count++;
            end
            assert (speed === 4096)
            else begin
               $error("TC14 FAIL : speed %0d after tick 119 (period 33), expected 4096", speed);
               error_count++;
            end
            assert (speed_tight === 2344)
            else begin
               $error("TC14 FAIL : timeout 34 speed %0d after tick 119 (period 33), expected 2344", speed_tight);
               error_count++;
            end

            repeat (7) begin
               // tick 간격 33클럭 (인가 및 확인에 사용한 2클럭 제외)
               repeat (33 - 2) @(negedge clk);
               send_tick();
               @(negedge clk);
               assert (speed_valid === 1'b1)
               else begin
                  $error("TC14 FAIL : no speed_valid (period 33)");
                  error_count++;
               end
               assert (speed === 4096)
               else begin
                  $error("TC14 FAIL : speed %0d (period 33), expected 4096", speed);
                  error_count++;
               end
               assert (speed_tight === 2344)
               else begin
                  $error("TC14 FAIL : timeout 34 speed %0d (period 33), expected 2344", speed_tight);
                  error_count++;
               end
            end
         end
      join

      // 개수 확인 : 마지막 speed_valid가 세어지도록 한 클럭 뒤
      @(negedge clk);
      assert (pulse_count == 11)
      else begin
         $error("TC14 FAIL : pulse count %0d (period 33), expected 11", pulse_count);
         error_count++;
      end
      assert (valid_count == 8)
      else begin
         $error("TC14 FAIL : speed_valid count %0d (period 33), expected 8", valid_count);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC나 SVA에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      // PASS 문장은 한 줄로 나가도록 $write로 이어 쓰고 $display로 끝낸다
      //------------------------------------------------------
      if (error_count == 0) begin
         $write("TEST PASS tb_encoder_speed_hybrid TC1-TC14 (reset and constants, pulse timing, ");
         $write("no period value, first division at pulse + 35, steady low speed, ");
         $write("quarter filter up and down, reciprocal clamp, high speed, hysteresis, ");
         $write("timeout at clock %0d and restart, back-to-back ticks, pulse on tick edge, ", TIMEOUT_CLOCKS);
         $write("reset during division, division end in the timeout clock) and SVA A1-A7; ");
         $display("speed checks %0d, pulses %0d", valid_total, pulse_total);
      end
      else begin
         $display("TEST FAIL tb_encoder_speed_hybrid errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_encoder_speed_hybrid
