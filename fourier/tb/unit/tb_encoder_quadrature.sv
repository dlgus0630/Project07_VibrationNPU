//------------------------------------------------------------
// encoder_quadrature 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/motor/encoder_quadrature.sv
// 타이밍 : 입력은 하강 에지에서 바꾼다. 2단 동기화 때문에 출력은 입력을 바꾼 뒤 세 번째 상승 에지에 바뀌므로
//          하강 에지 3개(SYNC_DELAY) 뒤에 확인한다. 기대값은 TB가 따로 계산한다 (expect_move).
//          시간 초과는 TB용 parameter(CLK_HZ 100 kHz, TIMEOUT_MS 1 → 100클럭)로 본다.
// 확인 : TC1 리셋 → 리셋 뒤 출력 0, 시간 초과 클럭 수 (TB 설정 100, parameter 기본값 20,000,000)
//        TC2 동기화 지연 → 입력을 바꾼 뒤 세 번째 상승 에지에 위치가 바뀜
//        TC3 정방향 → 00 → 10 → 11 → 01 세 바퀴, 매 클럭 한 단계씩(최고 속도) 8단계
//        TC4 역방향 → 세 바퀴와 0 아래로
//        TC5 방향 바꾸기 → 네 위상에서 각각 앞으로 갔다 뒤로
//        TC6 잘못된 전이 → 대각선 네 가지(00 ↔ 11, 01 ↔ 10), 위치·방향 그대로, 다음 단계는 새 위상에서 판정
//        TC7 clear → 오류만 지우고 전이 수는 유지, 같은 클럭에 새 오류가 생기면 새 오류가 남음
//        TC8 시간 초과 → 정확히 100번째 클럭, duty 0·enabled 0이면 없음, 구동이 끊기거나 이동하면 처음부터,
//                        멈춘 채 구동 중이면 clear해도 다시 '1'
//        TC9 넘침 → 0x7FFF_FFFF에서 +1, 0x8000_0000에서 -1일 때만. -1 → 0, 0 → -1은 넘침 아님
//        TC10 위치 쓰기 → 같은 클럭의 이동보다 우선, 넘침은 쓰기 전 위치로 판정, 다음 이동은 쓴 값에서
//        TC11 전이 수 포화 → 65,534 → 65,535에서 멈춤 (매 클럭 잘못된 전이)
//        TC12 동작 중 리셋, 리셋을 푼 뒤 입력 위상 → 11이면 잘못된 전이 1번, 10이면 +1, 00이면 변화 없음
//        TC13 무작위 2,000단계 → 정방향·역방향·잘못된 전이·위치 쓰기·clear를 TB 계산과 비교
//        A1 ~ A7 (SVA) 쓰기가 없으면 위치 변화 ±1 이하, 쓴 값 적재, 방향은 한 비트 이동에서만 바뀜,
//                      전이 수는 +1 이하이고 최댓값에서 멈춤, 오류는 원인이 있는 클럭에만 '1'이 됨,
//                      오류는 clear·리셋으로만 '0'이 됨, 리셋 다음 클럭 값
// 근거 : 엔코더 단독 시험은 없었다. 최상위 시험(fourier/tb_vhdl/tb_motor_equivalence.sv)의
//        직교 위치 쓰기 검사는 최상위를 옮길 때 대응한다 (docs/tb_migration_map.md).
// 판정 : 처음 FAIL에서 "TEST FAIL tb_encoder_quadrature …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_encoder_quadrature;
   import constants_pkg::*;
   import encoder_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns)
   localparam realtime     CLK_HALF        = 5ns;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   // DUT parameter (TB 설정) : 100 kHz 클럭, 시간 초과 1 ms
   localparam int unsigned TB_CLK_HZ       = 100_000;
   localparam int unsigned TB_TIMEOUT_MS   = 1;
   // 시간 초과 클럭 수 : 설계 함수와 따로 TB에서 계산한다
   localparam int unsigned TIMEOUT_CLOCKS         = (TB_CLK_HZ / 1000) * TB_TIMEOUT_MS;   // 100
   localparam int unsigned DEFAULT_TIMEOUT_CLOCKS = (100_000_000 / 1000) * 200;           // 20,000,000
   localparam int unsigned SYNC_DELAY      = 3;       // 입력을 바꾼 하강 에지부터 출력이 바뀐 하강 에지까지
   localparam int unsigned RESET_CYCLES    = 3;
   localparam int unsigned FAST_STEPS      = 8;       // TC3 : 매 클럭 한 단계씩 가는 단계 수
   localparam int unsigned RANDOM_STEPS    = 2000;
   localparam int unsigned SEED            = 20261208;

   // 위상 {A, B}. 정방향 : 00 → 10 → 11 → 01 → 00
   localparam logic [1:0] P00 = 2'b00;
   localparam logic [1:0] P10 = 2'b10;
   localparam logic [1:0] P11 = 2'b11;
   localparam logic [1:0] P01 = 2'b01;

   localparam logic signed [QUAD_POSITION_W-1:0] POSITION_MAX = 32'sh7FFF_FFFF;
   localparam logic signed [QUAD_POSITION_W-1:0] POSITION_MIN = 32'sh8000_0000;
   localparam logic        [QUAD_COUNT_W-1:0]    COUNT_MAX    = '1;
   localparam logic        [ENCODER_DUTY_W-1:0]  DUTY_MAX     = '1;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic                              clk               = 1'b0;   // 클럭
   logic                              rst               = 1'b1;   // 동기 리셋 (active high : '1' = 리셋)
   logic                              clear             = 1'b0;   // 오류 지우기
   logic                              enabled           = 1'b0;   // 모터 구동 허가
   logic        [ENCODER_DUTY_W-1:0]  duty              = '0;     // 구동 duty
   logic                              encoder_a         = 1'b0;   // 엔코더 A
   logic                              encoder_b         = 1'b0;   // 엔코더 B
   logic                              position_wr_en    = 1'b0;   // 위치 쓰기
   logic signed [QUAD_POSITION_W-1:0] position_wr_value = '0;     // 쓸 위치

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic                              direction;                  // 방향 ('1' = 역방향)
   logic signed [QUAD_POSITION_W-1:0] position;                   // 위치
   logic                              illegal_transition_fault;   // 잘못된 전이 오류
   logic        [QUAD_COUNT_W-1:0]    illegal_transition_count;   // 잘못된 전이 수
   logic                              timeout_fault;              // 시간 초과 오류
   logic                              overflow_fault;             // 위치 넘침 오류

   //---------------------------------------------------------
   // 기대값 (TB 계산)
   //---------------------------------------------------------
   logic        [1:0]                 exp_phase     = P00;    // DUT가 마지막으로 받아들인 위상
   logic                              exp_direction = 1'b0;
   logic signed [QUAD_POSITION_W-1:0] exp_position  = '0;
   logic                              exp_illegal   = 1'b0;
   logic        [QUAD_COUNT_W-1:0]    exp_count     = '0;
   logic                              exp_timeout   = 1'b0;
   logic                              exp_overflow  = 1'b0;

   //---------------------------------------------------------
   // 판정·감시용 변수 : SVA 보조 신호와 실행 횟수
   //---------------------------------------------------------
   logic        out_of_reset      = 1'b0;     // 첫 리셋 뒤 '1' (SVA 시작)
   logic        timeout_previous  = 1'b0;     // 앞 클럭 timeout_fault (상승 세기)
   logic        overflow_previous = 1'b0;     // 앞 클럭 overflow_fault (상승 세기)
   int unsigned forward_steps     = 0;
   int unsigned backward_steps    = 0;
   int unsigned illegal_jumps     = 0;
   int unsigned presets           = 0;
   int unsigned clears            = 0;
   int unsigned timeouts          = 0;
   int unsigned overflows         = 0;
   int          seed              = SEED;     // TC13 무작위 단계


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = encoder_quadrature 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // dut : TB 설정. 모든 TC에서 출력을 본다.
   encoder_quadrature #(
      .CLK_HZ     (TB_CLK_HZ),
      .TIMEOUT_MS (TB_TIMEOUT_MS)
   ) dut (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction),
      .position                 (position),
      .illegal_transition_fault (illegal_transition_fault),
      .illegal_transition_count (illegal_transition_count),
      .timeout_fault            (timeout_fault),
      .overflow_fault           (overflow_fault)
   );

   // dut_default : parameter 기본값 확인용 (출력은 보지 않는다)
   encoder_quadrature dut_default (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (),
      .position                 (),
      .illegal_transition_fault (),
      .illegal_transition_count (),
      .timeout_fault            (),
      .overflow_fault           ()
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task와 함수 : 판정
   //---------------------------------------------------------
   // FAIL : 메시지와 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_encoder_quadrature %s at %0t ps", message, $realtime);
      $finish;
   endtask

   // 0 ~ limit - 1의 무작위 값
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction

   // 출력 하나를 기대값과 비교한다.
   task automatic check_value(input string                      label,
                              input string                      name,
                              input logic [QUAD_POSITION_W-1:0] got,
                              input logic [QUAD_POSITION_W-1:0] expected);
      if (got !== expected) begin
         fail($sformatf("%s %s %0h expected %0h", label, name, got, expected));
      end
   endtask

   // 출력 여섯 개를 기대값과 비교한다.
   task automatic check_outputs(input string label);
      check_value(label, "direction",                direction,                exp_direction);
      check_value(label, "position",                 position,                 exp_position);
      check_value(label, "illegal_transition_fault", illegal_transition_fault, exp_illegal);
      check_value(label, "illegal_transition_count", illegal_transition_count, exp_count);
      check_value(label, "timeout_fault",            timeout_fault,            exp_timeout);
      check_value(label, "overflow_fault",           overflow_fault,           exp_overflow);
   endtask


   //---------------------------------------------------------
   // 공통 task와 함수 : 위상과 기대값
   //---------------------------------------------------------
   // 정방향 다음 위상
   function automatic logic [1:0] forward_of(input logic [1:0] phase_ab);
      case (phase_ab)
         P00:     return P10;
         P10:     return P11;
         P11:     return P01;
         default: return P00;   // P01
      endcase
   endfunction

   // 역방향 다음 위상
   function automatic logic [1:0] backward_of(input logic [1:0] phase_ab);
      case (phase_ab)
         P00:     return P01;
         P01:     return P11;
         P11:     return P10;
         default: return P00;   // P10
      endcase
   endfunction

   // 두 비트가 함께 바뀐 위상
   function automatic logic [1:0] diagonal_of(input logic [1:0] phase_ab);
      return ~phase_ab;
   endfunction

   // 위상이 exp_phase에서 next로 바뀔 때의 기대값 (위치 쓰기가 없을 때)
   task automatic expect_move(input logic [1:0] next);
      if (next == forward_of(exp_phase)) begin
         if (exp_position == POSITION_MAX) begin
            exp_overflow = 1'b1;
         end
         exp_position  = exp_position + 1;
         exp_direction = 1'b0;
      end
      else if (next == backward_of(exp_phase)) begin
         if (exp_position == POSITION_MIN) begin
            exp_overflow = 1'b1;
         end
         exp_position  = exp_position - 1;
         exp_direction = 1'b1;
      end
      else if (next != exp_phase) begin
         exp_illegal = 1'b1;
         if (exp_count != COUNT_MAX) begin
            exp_count = exp_count + 1'b1;
         end
      end
      exp_phase = next;
   endtask

   // clear의 기대값 : 오류만 지운다 (전이 수 유지)
   task automatic expect_clear();
      exp_illegal  = 1'b0;
      exp_timeout  = 1'b0;
      exp_overflow = 1'b0;
   endtask


   //---------------------------------------------------------
   // 공통 task : 입력 넣기
   //---------------------------------------------------------
   task automatic drive_phase(input logic [1:0] phase_ab);
      encoder_a = phase_ab[1];
      encoder_b = phase_ab[0];
   endtask

   task automatic wait_clocks(input int unsigned clocks);
      repeat (clocks) @(negedge clk);
   endtask

   // 위상을 바꾸고 출력에 반영된 뒤 확인한다.
   task automatic move(input logic [1:0] next, input string label);
      drive_phase(next);
      expect_move(next);
      wait_clocks(SYNC_DELAY);
      check_outputs(label);
   endtask

   // 위치 쓰기 한 클럭
   task automatic preset(input logic signed [QUAD_POSITION_W-1:0] value, input string label);
      position_wr_en    = 1'b1;
      position_wr_value = value;
      @(negedge clk);
      position_wr_en = 1'b0;
      exp_position   = value;
      check_outputs(label);
   endtask

   // clear 한 클럭 (같은 클럭에 새 오류가 없을 때)
   task automatic pulse_clear(input string label);
      clear = 1'b1;
      @(negedge clk);
      clear = 1'b0;
      expect_clear();
      check_outputs(label);
   endtask

   // 위상 변화가 DUT에서 판정되는 클럭에 clear를 넣는다. clear를 먼저, 새 오류를 나중에 적용한다.
   task automatic move_with_clear(input logic [1:0] next, input string label);
      drive_phase(next);
      wait_clocks(SYNC_DELAY - 1);
      if (dut.moved !== 1'b1) begin
         fail($sformatf("%s guard: phase change not in this clock", label));
      end
      clear = 1'b1;
      expect_clear();
      expect_move(next);
      @(negedge clk);
      clear = 1'b0;
      check_outputs(label);
   endtask

   // 위상 변화가 DUT에서 판정되는 클럭에 위치를 쓴다. 넘침·방향·전이 수는 이동으로, 위치는 쓴 값으로 정해진다.
   task automatic move_with_preset(input logic [1:0] next, input logic signed [QUAD_POSITION_W-1:0] value,
                                   input string label);
      drive_phase(next);
      wait_clocks(SYNC_DELAY - 1);
      if (dut.moved !== 1'b1) begin
         fail($sformatf("%s guard: phase change not in this clock", label));
      end
      position_wr_en    = 1'b1;
      position_wr_value = value;
      expect_move(next);
      exp_position = value;
      @(negedge clk);
      position_wr_en = 1'b0;
      check_outputs(label);
   endtask

   // 리셋을 clocks클럭 넣고 푼 직후 출력을 확인한다. 입력 위상은 그대로 둔다.
   task automatic apply_reset(input int unsigned clocks, input string label);
      rst = 1'b1;
      wait_clocks(clocks);
      rst = 1'b0;
      exp_phase     = P00;
      exp_direction = 1'b0;
      exp_position  = '0;
      exp_illegal   = 1'b0;
      exp_count     = '0;
      exp_timeout   = 1'b0;
      exp_overflow  = 1'b0;
      check_outputs(label);
   endtask

   // TC13 쓰기 값 : 최댓값 부근, 최솟값 부근, 0 부근, 무작위
   function automatic logic signed [QUAD_POSITION_W-1:0] random_position();
      case (random_below(4))
         0:       return POSITION_MAX - QUAD_POSITION_W'(random_below(3));
         1:       return POSITION_MIN + QUAD_POSITION_W'(random_below(3));
         2:       return QUAD_POSITION_W'(int'(random_below(64)) - 32);
         default: return $random(seed);
      endcase
   endfunction


   //---------------------------------------------------------
   // 연속 감시 : 실행 횟수와 SVA (첫 리셋 뒤부터)
   //---------------------------------------------------------
   always @(posedge clk) begin : activity_count_proc
      if (out_of_reset && !rst) begin
         forward_steps  += (dut.moved && dut.valid_forward);
         backward_steps += (dut.moved && dut.valid_backward);
         illegal_jumps  += (dut.moved && !dut.valid_forward && !dut.valid_backward);
         presets        += position_wr_en;
         clears         += clear;
         timeouts       += (timeout_fault && !timeout_previous);
         overflows      += (overflow_fault && !overflow_previous);
      end
      timeout_previous  <= timeout_fault;
      overflow_previous <= overflow_fault;
   end

   // A1 위치 쓰기가 없으면 위치는 한 클럭에 ±1까지만 바뀐다.
   a1_position_step : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && !position_wr_en |=> (position == $past(position)) ||
                                  (position == $past(position) + 1) ||
                                  (position == $past(position) - 1))
      else fail("A1 position changed by more than one");

   // A2 쓴 값은 다음 클럭의 위치다.
   a2_preset_loaded : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && position_wr_en |=> position == $past(position_wr_value))
      else fail("A2 preset value not loaded");

   // A3 방향은 한 비트 이동에서만 바뀐다.
   a3_direction_hold : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && !(dut.moved && (dut.valid_forward || dut.valid_backward)) |=> $stable(direction))
      else fail("A3 direction changed without a single-step move");

   // A4 전이 수는 한 클럭에 1까지만 늘고, 최댓값에서 멈춘다.
   a4_count_step : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst |=> (illegal_transition_count == $past(illegal_transition_count)) ||
               (illegal_transition_count == $past(illegal_transition_count) + 1'b1))
      else fail("A4 illegal count changed by more than one");

   a4_count_saturates : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && illegal_transition_count == COUNT_MAX |=> illegal_transition_count == COUNT_MAX)
      else fail("A4 illegal count wrapped");

   // A5 오류는 원인이 있는 클럭에만 0에서 1이 된다.
   a5_illegal_cause : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && !(dut.moved && !dut.valid_forward && !dut.valid_backward) |=> !$rose(illegal_transition_fault))
      else fail("A5 illegal fault without a two-bit change");

   a5_timeout_cause : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && !(!dut.moved && dut.driving && dut.timeout_reached) |=> !$rose(timeout_fault))
      else fail("A5 timeout fault without a timeout");

   a5_overflow_cause : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && !(dut.moved && ((dut.valid_forward && dut.overflow_fwd)
                              || (dut.valid_backward && dut.overflow_bwd)))
      |=> !$rose(overflow_fault))
      else fail("A5 overflow fault without a sign change");

   // A6 오류는 clear나 리셋으로만 1에서 0이 된다.
   a6_fault_hold : assert property (@(posedge clk) disable iff (!out_of_reset)
      !rst && !clear |=> !$fell(illegal_transition_fault) && !$fell(timeout_fault)
                         && !$fell(overflow_fault))
      else fail("A6 fault fell without clear");

   // A7 리셋 다음 클럭 값
   a7_reset_values : assert property (@(posedge clk) disable iff (!out_of_reset)
      rst |=> position == 0 && direction == 1'b0 && illegal_transition_count == 0 &&
              illegal_transition_fault == 1'b0 && timeout_fault == 1'b0 && overflow_fault == 1'b0)
      else fail("A7 reset values");


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      //------------------------------------------------------
      // TC1 리셋
      //------------------------------------------------------
      apply_reset(RESET_CYCLES, "TC1 reset");
      out_of_reset = 1'b1;
      wait_clocks(5);
      check_outputs("TC1 idle after reset");
      if (dut.TIMEOUT_CLOCKS != TIMEOUT_CLOCKS) begin
         fail($sformatf("TC1 timeout clocks %0d expected %0d", dut.TIMEOUT_CLOCKS, TIMEOUT_CLOCKS));
      end
      if (dut_default.TIMEOUT_CLOCKS != DEFAULT_TIMEOUT_CLOCKS) begin
         fail($sformatf("TC1 default timeout clocks %0d expected %0d", dut_default.TIMEOUT_CLOCKS,
                        DEFAULT_TIMEOUT_CLOCKS));
      end

      //------------------------------------------------------
      // TC2 동기화 지연 : 세 번째 상승 에지
      //------------------------------------------------------
      drive_phase(P10);
      @(negedge clk);
      check_outputs("TC2 one clock after input change");
      @(negedge clk);
      check_outputs("TC2 two clocks after input change");
      @(negedge clk);
      expect_move(P10);
      check_outputs("TC2 three clocks after input change");

      //------------------------------------------------------
      // TC3 정방향 세 바퀴, 최고 속도(매 클럭 한 단계)
      //------------------------------------------------------
      for (int unsigned step = 0; step < 12; step++) begin
         move(forward_of(exp_phase), $sformatf("TC3 forward step %0d", step));
      end
      for (int unsigned step = 0; step < FAST_STEPS; step++) begin
         drive_phase(forward_of(exp_phase));
         expect_move(forward_of(exp_phase));
         @(negedge clk);
      end
      wait_clocks(SYNC_DELAY - 1);
      check_outputs("TC3 one step per clock");

      //------------------------------------------------------
      // TC4 역방향 세 바퀴와 0 아래로
      //------------------------------------------------------
      for (int unsigned step = 0; step < 12; step++) begin
         move(backward_of(exp_phase), $sformatf("TC4 backward step %0d", step));
      end
      while (exp_position >= -3) begin
         move(backward_of(exp_phase), "TC4 below zero");
      end

      //------------------------------------------------------
      // TC5 네 위상에서 방향 바꾸기
      //------------------------------------------------------
      for (int unsigned turn = 0; turn < 4; turn++) begin
         move(forward_of(exp_phase),  $sformatf("TC5 forward at phase %0d", turn));
         move(backward_of(exp_phase), $sformatf("TC5 reverse at phase %0d", turn));
         move(forward_of(exp_phase),  $sformatf("TC5 forward again at phase %0d", turn));
      end

      //------------------------------------------------------
      // TC6 잘못된 전이 네 가지와 그 뒤의 한 단계
      //------------------------------------------------------
      for (int unsigned jump = 0; jump < 4; jump++) begin
         move(diagonal_of(exp_phase), $sformatf("TC6 two-bit change %0d", jump));
         move(forward_of(exp_phase),  $sformatf("TC6 step after two-bit change %0d", jump));
      end

      //------------------------------------------------------
      // TC7 clear
      //------------------------------------------------------
      pulse_clear("TC7 clear keeps count");
      move_with_clear(diagonal_of(exp_phase), "TC7 clear in two-bit change clock");
      pulse_clear("TC7 clear after two-bit change");

      //------------------------------------------------------
      // TC8 시간 초과
      //------------------------------------------------------
      // duty 0이거나 enabled 0이면 시간 초과 없음
      enabled = 1'b1;
      duty    = '0;
      wait_clocks(2 * TIMEOUT_CLOCKS);
      check_outputs("TC8 enabled with duty 0");
      enabled = 1'b0;
      duty    = DUTY_MAX;
      wait_clocks(2 * TIMEOUT_CLOCKS);
      check_outputs("TC8 duty without enabled");

      // 구동 중 멈춤 : 정확히 TIMEOUT_CLOCKS번째 클럭에 시간 초과
      enabled = 1'b1;
      duty    = 1;
      wait_clocks(TIMEOUT_CLOCKS - 1);
      check_outputs("TC8 one clock before timeout");
      @(negedge clk);
      exp_timeout = 1'b1;
      check_outputs("TC8 timeout clock");

      // 멈춘 채 구동 중이면 clear해도 같은 클럭에 다시 '1'
      clear = 1'b1;
      @(negedge clk);
      clear = 1'b0;
      check_outputs("TC8 clear while still stalled");
      enabled = 1'b0;
      @(negedge clk);
      pulse_clear("TC8 clear after drive stops");

      // 구동이 한 클럭 끊기면 처음부터 다시 센다
      enabled = 1'b1;
      duty    = DUTY_MAX;
      wait_clocks(TIMEOUT_CLOCKS - 2);
      enabled = 1'b0;
      @(negedge clk);
      enabled = 1'b1;
      wait_clocks(TIMEOUT_CLOCKS - 1);
      check_outputs("TC8 count restarted after drive gap");
      @(negedge clk);
      exp_timeout = 1'b1;
      check_outputs("TC8 timeout after drive gap");
      enabled = 1'b0;
      @(negedge clk);
      pulse_clear("TC8 clear after gap timeout");

      // 이동하면 처음부터 다시 센다
      enabled = 1'b1;
      wait_clocks(TIMEOUT_CLOCKS - 1 - SYNC_DELAY);
      move(forward_of(exp_phase), "TC8 move before timeout");
      wait_clocks(TIMEOUT_CLOCKS - 1);
      check_outputs("TC8 count restarted after move");
      @(negedge clk);
      exp_timeout = 1'b1;
      check_outputs("TC8 timeout after move");
      enabled = 1'b0;
      duty    = '0;
      @(negedge clk);
      pulse_clear("TC8 clear after move timeout");

      //------------------------------------------------------
      // TC9 넘침
      //------------------------------------------------------
      preset(POSITION_MAX - 1, "TC9 preset below max");
      move(forward_of(exp_phase), "TC9 forward to max");
      move(forward_of(exp_phase), "TC9 forward past max");
      pulse_clear("TC9 clear after forward overflow");
      move(backward_of(exp_phase), "TC9 backward past min");
      pulse_clear("TC9 clear after backward overflow");
      preset(-1, "TC9 preset -1");
      move(forward_of(exp_phase), "TC9 forward -1 to 0");
      move(backward_of(exp_phase), "TC9 backward 0 to -1");
      preset(POSITION_MIN + 1, "TC9 preset above min");
      move(backward_of(exp_phase), "TC9 backward to min");
      move(backward_of(exp_phase), "TC9 backward past min again");
      // max → min : 넘침이 clear보다 우선
      move_with_clear(forward_of(exp_phase), "TC9 clear in step clock");
      pulse_clear("TC9 clear");

      //------------------------------------------------------
      // TC10 위치 쓰기와 같은 클럭의 이동
      //------------------------------------------------------
      preset(POSITION_MAX, "TC10 preset max");
      move_with_preset(forward_of(exp_phase), 5, "TC10 preset wins over forward step");
      move(forward_of(exp_phase), "TC10 step after preset");
      pulse_clear("TC10 clear");
      move_with_preset(backward_of(exp_phase), -100, "TC10 preset wins over backward step");
      move_with_preset(diagonal_of(exp_phase), 1234, "TC10 preset with two-bit change");
      move(backward_of(exp_phase), "TC10 step after preset with two-bit change");
      pulse_clear("TC10 clear after two-bit change");

      //------------------------------------------------------
      // TC11 전이 수 포화 (매 클럭 00 ↔ 11)
      //------------------------------------------------------
      drive_phase(P00);
      apply_reset(1, "TC11 reset");
      for (int unsigned jump = 0; jump < COUNT_MAX - 1; jump++) begin
         drive_phase(diagonal_of(exp_phase));
         expect_move(diagonal_of(exp_phase));
         @(negedge clk);
      end
      wait_clocks(SYNC_DELAY - 1);
      check_outputs("TC11 count 65534");
      move(diagonal_of(exp_phase), "TC11 count 65535");
      move(diagonal_of(exp_phase), "TC11 count stays at 65535");
      move(diagonal_of(exp_phase), "TC11 count stays at 65535 again");

      //------------------------------------------------------
      // TC12 동작 중 리셋과 리셋을 푼 뒤의 입력 위상
      //------------------------------------------------------
      preset(1000, "TC12 preset");
      for (int unsigned step = 0; step < 5; step++) begin
         drive_phase(forward_of(exp_phase));
         expect_move(forward_of(exp_phase));
         @(negedge clk);
      end
      // 입력 위상은 마지막 단계 그대로
      apply_reset(1, "TC12 reset while stepping");
      expect_move({encoder_a, encoder_b});
      wait_clocks(SYNC_DELAY);
      check_outputs("TC12 input phase seen after reset");

      drive_phase(P11);
      apply_reset(RESET_CYCLES, "TC12 reset with input 11");
      expect_move(P11);
      wait_clocks(SYNC_DELAY);
      check_outputs("TC12 input 11 after reset counts as two-bit change");

      drive_phase(P10);
      apply_reset(RESET_CYCLES, "TC12 reset with input 10");
      expect_move(P10);
      wait_clocks(SYNC_DELAY);
      check_outputs("TC12 input 10 after reset counts as forward step");

      drive_phase(P00);
      apply_reset(RESET_CYCLES, "TC12 reset with input 00");
      wait_clocks(SYNC_DELAY);
      check_outputs("TC12 input 00 after reset");

      //------------------------------------------------------
      // TC13 무작위
      //------------------------------------------------------
      for (int unsigned step = 0; step < RANDOM_STEPS; step++) begin
         case (random_below(8))
            0, 1, 2: move(forward_of(exp_phase),  $sformatf("TC13 step %0d forward", step));
            3, 4:    move(backward_of(exp_phase), $sformatf("TC13 step %0d backward", step));
            5:       move(diagonal_of(exp_phase), $sformatf("TC13 step %0d two-bit change", step));
            6:       preset(random_position(),    $sformatf("TC13 step %0d preset", step));
            default: pulse_clear($sformatf("TC13 step %0d clear", step));
         endcase
      end

      if (forward_steps == 0 || backward_steps == 0 || illegal_jumps == 0 || presets == 0 ||
          clears == 0 || timeouts == 0 || overflows == 0) begin
         fail($sformatf("coverage: forward %0d backward %0d illegal %0d presets %0d clears %0d timeouts %0d overflows %0d",
                        forward_steps, backward_steps, illegal_jumps, presets, clears, timeouts, overflows));
      end

      $display("TEST PASS tb_encoder_quadrature reset, sync latency 3 clocks, forward and backward turns at full rate, reversal at four phases, four two-bit changes, clear priority, timeout at clock %0d (duty 0, enabled 0, drive gap, move restart, clear while stalled), overflow both ways, preset priority, count saturation at 65535, reset while stepping and with input 11/10/00, %0d random steps; forward %0d backward %0d illegal %0d presets %0d clears %0d timeouts %0d overflows %0d",
               TIMEOUT_CLOCKS, RANDOM_STEPS, forward_steps, backward_steps, illegal_jumps, presets, clears,
               timeouts, overflows);
      $finish;
   end

endmodule : tb_encoder_quadrature
