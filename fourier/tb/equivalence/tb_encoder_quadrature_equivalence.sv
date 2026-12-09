//------------------------------------------------------------
// encoder_quadrature 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : encoder_quadrature     (SV, fourier/rtl/motor/encoder_quadrature.sv)
//        encoder_quadrature_ref (Verilog 참조, reference/verilog_2026-09/rtl/encoder_quadrature.v)
//        encoder_quadrature_vhd (VHDL, fourier/vhdl/encoder_quadrature_rtl.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 구성 : 설정 세 가지를 함께 돌린다. 시간 초과 100클럭(CLK_HZ 100 kHz, 1 ms),
//        246클럭(CLK_HZ 123,456 Hz, 2 ms : 나눗셈 버림), parameter 기본값(20,000,000클럭).
//        앞의 둘은 보조 모듈 encoder_quadrature_three_way 하나씩이다.
//        기본값 설정은 세 판의 parameter 기본값이 같은지 보려고 parameter를 넘기지 않은 세 인스턴스를
//        이 TB에 직접 둔다.
// 확인 : 세 판에 같은 입력을 넣고 출력 6개(direction, position, illegal_transition_fault, illegal_transition_count,
//        timeout_fault, overflow_fault)를 신호마다 따로 비교한다(check_signal 한 줄에 신호 하나).
//        1단계 리셋 전 → 시각 1 ns에 모든 출력을 세 판 모두 비교한다.
//        2단계 무작위 → 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 설정의 모든 출력을 비교한다(매 클럭).
//                       엔코더 위상은 구간마다 고른 방식(정방향, 역방향, 앞뒤 흔들림, 잘못된 전이 섞기, 정지,
//                       아무 위상)과 단계 간격으로 바꾼다.
//                       enabled·duty는 가끔 바꾸고, clear·위치 쓰기(넘침 경계 쪽 값)·리셋은 무작위로 넣는다.
//                       중간에 리셋·clear 없이 매 클럭 잘못된 전이를 70,000번 넣어
//                       전이 수 포화(65,535)를 세 판에서 비교한다.
//                       같은 클럭 사건(이동 클럭의 위치 쓰기, 잘못된 전이·넘침 클럭의 clear,
//                       멈춘 채 구동 중 clear, 이동 클럭의 리셋) 횟수가 0이 아닌지 확인한다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_encoder_quadrature_equivalence …"를 출력하고 끝낸다.
//        모두 같고 조합이 모두 나오면 "TEST PASS tb_encoder_quadrature_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 설정 하나 : 같은 입력을 받는 세 판과 출력 비교
//------------------------------------------------------------
module encoder_quadrature_three_way
   import encoder_pkg::*;
#(
   parameter int unsigned CLK_HZ     = QUAD_DEFAULT_CLK_HZ,       // 클럭 주파수 (Hz)
   parameter int unsigned TIMEOUT_MS = QUAD_DEFAULT_TIMEOUT_MS,   // 시간 초과 (ms)
   parameter string       LABEL      = "default"                  // FAIL 메시지에 붙이는 이름
) (
   // TB 공통 입력
   input  logic                              clk,
   input  logic                              rst,
   input  logic                              clear,
   input  logic                              enabled,
   input  logic        [ENCODER_DUTY_W-1:0]  duty,
   input  logic                              encoder_a,
   input  logic                              encoder_b,
   input  logic                              position_wr_en,
   input  logic signed [QUAD_POSITION_W-1:0] position_wr_value
);

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned VALUE_W = QUAD_POSITION_W;  // 비교 task의 값 폭 (가장 넓은 출력 position)

   //---------------------------------------------------------
   // DUT 연결용 신호 : 읽는 선
   //---------------------------------------------------------
   // SystemVerilog판 출력
   logic                              direction_sv;
   logic signed [QUAD_POSITION_W-1:0] position_sv;
   logic                              illegal_fault_sv;
   logic        [QUAD_COUNT_W-1:0]    illegal_count_sv;
   logic                              timeout_fault_sv;
   logic                              overflow_fault_sv;

   // Verilog 참조 출력
   logic                              direction_ref;
   logic signed [QUAD_POSITION_W-1:0] position_ref;
   logic                              illegal_fault_ref;
   logic        [QUAD_COUNT_W-1:0]    illegal_count_ref;
   logic                              timeout_fault_ref;
   logic                              overflow_fault_ref;

   // VHDL 출력
   logic                              direction_vhd;
   logic signed [QUAD_POSITION_W-1:0] position_vhd;
   logic                              illegal_fault_vhd;
   logic        [QUAD_COUNT_W-1:0]    illegal_count_vhd;
   logic                              timeout_fault_vhd;
   logic                              overflow_fault_vhd;


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = encoder_quadrature 포트, 오른쪽 = 보조 모듈 신호
   //---------------------------------------------------------
   encoder_quadrature #(
      .CLK_HZ     (CLK_HZ),
      .TIMEOUT_MS (TIMEOUT_MS)
   ) u_sv (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction_sv),
      .position                 (position_sv),
      .illegal_transition_fault (illegal_fault_sv),
      .illegal_transition_count (illegal_count_sv),
      .timeout_fault            (timeout_fault_sv),
      .overflow_fault           (overflow_fault_sv)
   );

   encoder_quadrature_ref #(
      .CLK_HZ     (CLK_HZ),
      .TIMEOUT_MS (TIMEOUT_MS)
   ) u_ref (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction_ref),
      .position                 (position_ref),
      .illegal_transition_fault (illegal_fault_ref),
      .illegal_transition_count (illegal_count_ref),
      .timeout_fault            (timeout_fault_ref),
      .overflow_fault           (overflow_fault_ref)
   );

   encoder_quadrature_vhd #(
      .CLK_HZ     (CLK_HZ),
      .TIMEOUT_MS (TIMEOUT_MS)
   ) u_vhd (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction_vhd),
      .position                 (position_vhd),
      .illegal_transition_fault (illegal_fault_vhd),
      .illegal_transition_count (illegal_count_vhd),
      .timeout_fault            (timeout_fault_vhd),
      .overflow_fault           (overflow_fault_vhd)
   );


   //---------------------------------------------------------
   // 공통 task : 비교 (최상위 TB가 계층 이름으로 부른다)
   //---------------------------------------------------------
   // 신호 하나를 세 판에서 비교한다. 다르면 설정, 신호 이름과 세 값을 보이고 멈춘다.
   task automatic check_signal(input string              name,
                               input int unsigned        cycle,
                               input logic [VALUE_W-1:0] value_sv,
                               input logic [VALUE_W-1:0] value_ref,
                               input logic [VALUE_W-1:0] value_vhd);
      if (value_sv !== value_ref || value_sv !== value_vhd) begin
         $display("TEST FAIL tb_encoder_quadrature_equivalence %s %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                  LABEL, name, cycle, $realtime, value_sv, value_ref, value_vhd);
         $finish;
      end
   endtask

   task automatic check_outputs(input int unsigned cycle);
      check_signal("direction",                cycle, direction_sv,      direction_ref,      direction_vhd);
      check_signal("position",                 cycle, position_sv,       position_ref,       position_vhd);
      check_signal("illegal_transition_fault", cycle, illegal_fault_sv,  illegal_fault_ref,  illegal_fault_vhd);
      check_signal("illegal_transition_count", cycle, illegal_count_sv,  illegal_count_ref,  illegal_count_vhd);
      check_signal("timeout_fault",            cycle, timeout_fault_sv,  timeout_fault_ref,  timeout_fault_vhd);
      check_signal("overflow_fault",           cycle, overflow_fault_sv, overflow_fault_ref, overflow_fault_vhd);
   endtask

   // SystemVerilog판과 Verilog 참조가 계산한 시간 초과 클럭 수
   task automatic check_timeout_clocks(input int unsigned expected);
      if (u_sv.TIMEOUT_CLOCKS != expected || u_ref.TIMEOUT_CLOCKS != expected) begin
         $display("TEST FAIL tb_encoder_quadrature_equivalence %s timeout clocks sv %0d ref %0d expected %0d",
                  LABEL, u_sv.TIMEOUT_CLOCKS, u_ref.TIMEOUT_CLOCKS, expected);
         $finish;
      end
   endtask
endmodule : encoder_quadrature_three_way


//------------------------------------------------------------
// 최상위 TB : 시간 초과 100·246클럭 보조 모듈과 기본값 설정 세 판
//------------------------------------------------------------
// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_encoder_quadrature_equivalence;
   import constants_pkg::*;
   import encoder_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned CYCLES          = 400_000;
   localparam int unsigned SEED            = 20261208;
   localparam int unsigned RESET_CYCLES    = 2;
   localparam int unsigned RST_RANGE       = 8192;     // rst = 1 확률 1/8192
   localparam int unsigned CLEAR_RANGE     = 64;       // clear = 1 확률 1/64
   localparam int unsigned PRESET_RANGE    = 128;      // 위치 쓰기 확률 1/128
   localparam int unsigned DRIVE_RANGE     = 256;      // enabled 반전, duty 변경 확률 각각 1/256
   localparam int unsigned SEGMENT_MAX     = 400;      // 한 방식을 유지하는 클럭 수 1 .. 400
   localparam int unsigned FAST_INTERVAL   = 8;        // 빠른 단계 간격 1 .. 8클럭
   localparam int unsigned SLOW_INTERVAL   = 300;      // 느린 단계 간격 1 .. 300클럭 (시간 초과 경계 근처)
   localparam int unsigned STORM_START     = 100_000;  // 이 cycle부터 리셋·clear 없이 매 클럭 잘못된 전이
   localparam int unsigned STORM_CYCLES    = 70_000;
   // 시간 상수 : CLK_HALF는 반 주기 (주기 10 ns), PRE_RESET은 첫 상승 에지 전 비교 시각
   localparam realtime     CLK_HALF        = 5ns;
   localparam realtime     PRE_RESET       = 1ns;
   localparam int unsigned VALUE_W         = QUAD_POSITION_W;  // 비교 task의 값 폭 (가장 넓은 출력 position)

   // 설정별 시간 초과 클럭 수 (TB에서 따로 계산)
   localparam int unsigned TIMEOUT_SHORT   = (100_000 / 1000) * 1;        // 100
   localparam int unsigned TIMEOUT_ODD     = (123_456 / 1000) * 2;        // 246 (버림)
   localparam int unsigned TIMEOUT_DEFAULT = (100_000_000 / 1000) * 200;  // 20,000,000

   // 위상 {A, B}를 바꾸는 방식
   localparam int unsigned MODE_FORWARD  = 0;
   localparam int unsigned MODE_BACKWARD = 1;
   localparam int unsigned MODE_JITTER   = 2;   // 정방향·역방향 무작위
   localparam int unsigned MODE_ILLEGAL  = 3;   // 두 비트 변화와 정방향 섞기
   localparam int unsigned MODE_STALL    = 4;   // 위상 그대로
   localparam int unsigned MODE_ANY      = 5;   // 네 위상 중 아무것
   localparam int unsigned MODES         = 6;

   // 경계값
   localparam logic signed [QUAD_POSITION_W-1:0] POSITION_MAX = 32'sh7FFF_FFFF;
   localparam logic signed [QUAD_POSITION_W-1:0] POSITION_MIN = 32'sh8000_0000;
   localparam logic        [QUAD_COUNT_W-1:0]    COUNT_MAX    = '1;
   localparam logic        [ENCODER_DUTY_W-1:0]  DUTY_MAX     = '1;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 모든 설정 공통 입력)
   logic                              clk               = 1'b0;
   logic                              rst               = 1'b1;
   logic                              clear             = 1'b0;
   logic                              enabled           = 1'b0;
   logic        [ENCODER_DUTY_W-1:0]  duty              = '0;
   logic                              encoder_a         = 1'b0;
   logic                              encoder_b         = 1'b0;
   logic                              position_wr_en    = 1'b0;
   logic signed [QUAD_POSITION_W-1:0] position_wr_value = '0;

   // 읽는 선 : 기본값 설정의 SystemVerilog판 출력
   logic                              direction_sv;
   logic signed [QUAD_POSITION_W-1:0] position_sv;
   logic                              illegal_fault_sv;
   logic        [QUAD_COUNT_W-1:0]    illegal_count_sv;
   logic                              timeout_fault_sv;
   logic                              overflow_fault_sv;

   // 읽는 선 : 기본값 설정의 Verilog 참조 출력
   logic                              direction_ref;
   logic signed [QUAD_POSITION_W-1:0] position_ref;
   logic                              illegal_fault_ref;
   logic        [QUAD_COUNT_W-1:0]    illegal_count_ref;
   logic                              timeout_fault_ref;
   logic                              overflow_fault_ref;

   // 읽는 선 : 기본값 설정의 VHDL 출력
   logic                              direction_vhd;
   logic signed [QUAD_POSITION_W-1:0] position_vhd;
   logic                              illegal_fault_vhd;
   logic        [QUAD_COUNT_W-1:0]    illegal_count_vhd;
   logic                              timeout_fault_vhd;
   logic                              overflow_fault_vhd;

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   // 자극 상태
   int          seed          = SEED;
   logic [1:0]  driven_phase  = 2'b00;
   int unsigned mode          = MODE_STALL;
   int unsigned segment_left  = 0;
   int unsigned step_interval = 1;
   int unsigned step_wait     = 0;
   logic        storm         = 1'b0;

   // 실행 횟수 (시간 초과 100클럭 설정의 SystemVerilog판 내부 신호로 센다)
   int unsigned checks                = 0;
   int unsigned resets                = 0;
   int unsigned forward_steps         = 0;
   int unsigned backward_steps        = 0;
   int unsigned illegal_jumps         = 0;
   int unsigned presets               = 0;
   int unsigned preset_in_move        = 0;
   int unsigned clear_in_illegal      = 0;
   int unsigned clear_in_overflow     = 0;
   int unsigned clear_while_stalled   = 0;
   int unsigned reset_in_move         = 0;
   int unsigned saturated_jumps       = 0;
   int unsigned timeouts_short        = 0;
   int unsigned timeouts_odd          = 0;
   int unsigned overflows             = 0;
   logic        timeout_short_before  = 1'b0;
   logic        timeout_odd_before    = 1'b0;
   logic        overflow_before       = 1'b0;
   int unsigned mode_runs [MODES];


   //---------------------------------------------------------
   // 재현 가능한 난수
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction


   //---------------------------------------------------------
   // parameter를 넘기는 설정 : 보조 모듈 (세 판씩)
   //---------------------------------------------------------
   // 시간 초과 100클럭 : CLK_HZ 100 kHz, 1 ms
   encoder_quadrature_three_way #(
      .CLK_HZ     (100_000),
      .TIMEOUT_MS (1),
      .LABEL      ("timeout 100")
   ) u_short (
      .clk               (clk),
      .rst               (rst),
      .clear             (clear),
      .enabled           (enabled),
      .duty              (duty),
      .encoder_a         (encoder_a),
      .encoder_b         (encoder_b),
      .position_wr_en    (position_wr_en),
      .position_wr_value (position_wr_value)
   );

   // 시간 초과 246클럭 : CLK_HZ 123,456 Hz, 2 ms (CLK_HZ / 1000을 버림)
   encoder_quadrature_three_way #(
      .CLK_HZ     (123_456),
      .TIMEOUT_MS (2),
      .LABEL      ("timeout 246")
   ) u_odd (
      .clk               (clk),
      .rst               (rst),
      .clear             (clear),
      .enabled           (enabled),
      .duty              (duty),
      .encoder_a         (encoder_a),
      .encoder_b         (encoder_b),
      .position_wr_en    (position_wr_en),
      .position_wr_value (position_wr_value)
   );


   //---------------------------------------------------------
   // 기본값 설정 : parameter를 넘기지 않는다
   // 왼쪽 = encoder_quadrature 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   encoder_quadrature u_default_sv (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction_sv),
      .position                 (position_sv),
      .illegal_transition_fault (illegal_fault_sv),
      .illegal_transition_count (illegal_count_sv),
      .timeout_fault            (timeout_fault_sv),
      .overflow_fault           (overflow_fault_sv)
   );

   encoder_quadrature_ref u_default_ref (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction_ref),
      .position                 (position_ref),
      .illegal_transition_fault (illegal_fault_ref),
      .illegal_transition_count (illegal_count_ref),
      .timeout_fault            (timeout_fault_ref),
      .overflow_fault           (overflow_fault_ref)
   );

   encoder_quadrature_vhd u_default_vhd (
      .clk                      (clk),
      .rst                      (rst),
      .clear                    (clear),
      .enabled                  (enabled),
      .duty                     (duty),
      .encoder_a                (encoder_a),
      .encoder_b                (encoder_b),
      .position_wr_en           (position_wr_en),
      .position_wr_value        (position_wr_value),
      .direction                (direction_vhd),
      .position                 (position_vhd),
      .illegal_transition_fault (illegal_fault_vhd),
      .illegal_transition_count (illegal_count_vhd),
      .timeout_fault            (timeout_fault_vhd),
      .overflow_fault           (overflow_fault_vhd)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task : 비교
   //---------------------------------------------------------
   // 기본값 설정의 신호 하나를 세 판에서 비교한다.
   task automatic check_signal(input string              name,
                               input int unsigned        cycle,
                               input logic [VALUE_W-1:0] value_sv,
                               input logic [VALUE_W-1:0] value_ref,
                               input logic [VALUE_W-1:0] value_vhd);
      if (value_sv !== value_ref || value_sv !== value_vhd) begin
         $display("TEST FAIL tb_encoder_quadrature_equivalence default %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                  name, cycle, $realtime, value_sv, value_ref, value_vhd);
         $finish;
      end
   endtask

   task automatic check_default_outputs(input int unsigned cycle);
      check_signal("direction",                cycle, direction_sv,      direction_ref,      direction_vhd);
      check_signal("position",                 cycle, position_sv,       position_ref,       position_vhd);
      check_signal("illegal_transition_fault", cycle, illegal_fault_sv,  illegal_fault_ref,  illegal_fault_vhd);
      check_signal("illegal_transition_count", cycle, illegal_count_sv,  illegal_count_ref,  illegal_count_vhd);
      check_signal("timeout_fault",            cycle, timeout_fault_sv,  timeout_fault_ref,  timeout_fault_vhd);
      check_signal("overflow_fault",           cycle, overflow_fault_sv, overflow_fault_ref, overflow_fault_vhd);
   endtask

   task automatic compare(input int unsigned cycle);
      checks++;
      u_short.check_outputs(cycle);
      u_odd.check_outputs(cycle);
      check_default_outputs(cycle);
   endtask

   task automatic check_timeout_settings();
      u_short.check_timeout_clocks(TIMEOUT_SHORT);
      u_odd.check_timeout_clocks(TIMEOUT_ODD);
      if (u_default_sv.TIMEOUT_CLOCKS != TIMEOUT_DEFAULT || u_default_ref.TIMEOUT_CLOCKS != TIMEOUT_DEFAULT) begin
         $display("TEST FAIL tb_encoder_quadrature_equivalence default timeout clocks sv %0d ref %0d expected %0d",
                  u_default_sv.TIMEOUT_CLOCKS, u_default_ref.TIMEOUT_CLOCKS, TIMEOUT_DEFAULT);
         $finish;
      end
   endtask


   //---------------------------------------------------------
   // 위상 만들기
   //---------------------------------------------------------
   function automatic logic [1:0] forward_of(input logic [1:0] phase_ab);
      case (phase_ab)
         2'b00:   return 2'b10;
         2'b10:   return 2'b11;
         2'b11:   return 2'b01;
         default: return 2'b00;   // 01
      endcase
   endfunction

   function automatic logic [1:0] backward_of(input logic [1:0] phase_ab);
      case (phase_ab)
         2'b00:   return 2'b01;
         2'b01:   return 2'b11;
         2'b11:   return 2'b10;
         default: return 2'b00;   // 10
      endcase
   endfunction

   // 이번 단계의 위상
   function automatic logic [1:0] next_phase(input int unsigned step_mode);
      case (step_mode)
         MODE_FORWARD:  return forward_of(driven_phase);
         MODE_BACKWARD: return backward_of(driven_phase);
         MODE_JITTER:   return random_below(2) ? forward_of(driven_phase) : backward_of(driven_phase);
         MODE_ILLEGAL:  return random_below(2) ? ~driven_phase : forward_of(driven_phase);
         MODE_STALL:    return driven_phase;
         default:       return 2'(random_below(4));
      endcase
   endfunction


   //---------------------------------------------------------
   // 위치 쓰기 값과 duty 고르기
   //---------------------------------------------------------
   // 위치 쓰기 값 : 넘침 경계 쪽 값을 자주 고른다.
   function automatic logic signed [QUAD_POSITION_W-1:0] pick_position();
      case (random_below(8))
         0:       return POSITION_MAX;
         1:       return POSITION_MAX - 1;
         2:       return POSITION_MIN;
         3:       return POSITION_MIN + 1;
         4:       return -1;
         5:       return 0;
         6:       return QUAD_POSITION_W'(int'(random_below(64)) - 32);
         default: return $random(seed);
      endcase
   endfunction

   function automatic logic [ENCODER_DUTY_W-1:0] pick_duty();
      case (random_below(4))
         0:       return '0;
         1:       return 1;
         2:       return DUTY_MAX;
         default: return ENCODER_DUTY_W'($random(seed));
      endcase
   endfunction


   //---------------------------------------------------------
   // 공통 task : 이번 클럭 입력
   // 포화 구간(storm)에는 리셋·clear·위치 쓰기 없이 매 클럭 두 비트를 뒤집는다
   //---------------------------------------------------------
   task automatic drive_inputs();
      if (storm) begin
         rst            = 1'b0;
         clear          = 1'b0;
         position_wr_en = 1'b0;
         driven_phase   = ~driven_phase;
      end
      else begin
         rst               = (random_below(RST_RANGE) == 0);
         clear             = (random_below(CLEAR_RANGE) == 0);
         position_wr_en    = (random_below(PRESET_RANGE) == 0);
         position_wr_value = pick_position();
         if (random_below(DRIVE_RANGE) == 0) begin
            enabled = ~enabled;
         end
         if (random_below(DRIVE_RANGE) == 0) begin
            duty = pick_duty();
         end
         if (segment_left == 0) begin
            mode          = random_below(MODES);
            segment_left  = 1 + random_below(SEGMENT_MAX);
            step_interval = (random_below(4) == 0) ? 1 + random_below(SLOW_INTERVAL)
                                                   : 1 + random_below(FAST_INTERVAL);
            step_wait     = 0;
            mode_runs[mode]++;
         end
         segment_left--;
         if (step_wait == 0) begin
            driven_phase = next_phase(mode);
            step_wait    = step_interval - 1;
         end
         else begin
            step_wait--;
         end
      end
      encoder_a = driven_phase[1];
      encoder_b = driven_phase[0];
   endtask


   //---------------------------------------------------------
   // 연속 감시 : 같은 클럭 사건과 오류 횟수
   // 상승 에지에서 DUT가 보는 값으로 센다.
   //---------------------------------------------------------
   always @(posedge clk) begin : coverage_proc
      if (rst) begin
         reset_in_move += (u_short.u_sv.moved === 1'b1);   // 첫 리셋 동안은 X
      end
      else begin
         forward_steps       += (u_short.u_sv.moved && u_short.u_sv.valid_forward);
         backward_steps      += (u_short.u_sv.moved && u_short.u_sv.valid_backward);
         illegal_jumps       += (u_short.u_sv.moved && !u_short.u_sv.valid_forward
                                 && !u_short.u_sv.valid_backward);
         presets             += position_wr_en;
         preset_in_move      += (position_wr_en && u_short.u_sv.moved);
         clear_in_illegal    += (clear && u_short.u_sv.moved && !u_short.u_sv.valid_forward
                                 && !u_short.u_sv.valid_backward);
         clear_in_overflow   += (clear && u_short.u_sv.moved &&
                                 ((u_short.u_sv.valid_forward && u_short.u_sv.overflow_fwd) ||
                                  (u_short.u_sv.valid_backward && u_short.u_sv.overflow_bwd)));
         clear_while_stalled += (clear && !u_short.u_sv.moved && u_short.u_sv.driving
                                 && u_short.u_sv.timeout_reached);
         saturated_jumps     += (u_short.u_sv.moved && !u_short.u_sv.valid_forward && !u_short.u_sv.valid_backward &&
                                 u_short.illegal_count_sv == COUNT_MAX);
      end
      timeouts_short       += (u_short.timeout_fault_sv === 1'b1 && timeout_short_before === 1'b0);
      timeouts_odd         += (u_odd.timeout_fault_sv === 1'b1 && timeout_odd_before === 1'b0);
      overflows            += (u_short.overflow_fault_sv === 1'b1 && overflow_before === 1'b0);
      timeout_short_before <= u_short.timeout_fault_sv;
      timeout_odd_before   <= u_odd.timeout_fault_sv;
      overflow_before      <= u_short.overflow_fault_sv;
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      foreach (mode_runs[k]) begin
         mode_runs[k] = 0;
      end

      // 1단계 : 리셋 전
      #PRE_RESET;
      compare(0);
      check_timeout_settings();
      $display("tb_encoder_quadrature_equivalence before first reset: position %h, count %h, direction %b, faults %b%b%b (three versions equal in all settings)",
               position_sv, illegal_count_sv, direction_sv, illegal_fault_sv, timeout_fault_sv, overflow_fault_sv);

      repeat (RESET_CYCLES) @(negedge clk);
      rst = 1'b0;
      compare(0);

      // 2단계 : 무작위 (가운데에 포화 구간)
      for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
         storm = (cycle >= STORM_START) && (cycle < STORM_START + STORM_CYCLES);
         drive_inputs();
         resets += rst;
         @(negedge clk);
         compare(cycle);
      end

      if (forward_steps == 0 || backward_steps == 0 || illegal_jumps == 0 || preset_in_move == 0 ||
          clear_in_illegal == 0 || clear_in_overflow == 0 || clear_while_stalled == 0 || reset_in_move == 0 ||
          saturated_jumps == 0 || timeouts_short == 0 || timeouts_odd == 0 || overflows == 0 ||
          mode_runs[MODE_FORWARD] == 0 || mode_runs[MODE_BACKWARD] == 0 || mode_runs[MODE_JITTER] == 0 ||
          mode_runs[MODE_ILLEGAL] == 0 || mode_runs[MODE_STALL] == 0 || mode_runs[MODE_ANY] == 0) begin
         $display("TEST FAIL tb_encoder_quadrature_equivalence coverage: forward %0d backward %0d illegal %0d, preset in move %0d, clear in illegal %0d, clear in overflow %0d, clear while stalled %0d, reset in move %0d, saturated jumps %0d, timeouts %0d / %0d, overflows %0d, modes %0d %0d %0d %0d %0d %0d",
                  forward_steps, backward_steps, illegal_jumps, preset_in_move, clear_in_illegal, clear_in_overflow,
                  clear_while_stalled, reset_in_move, saturated_jumps, timeouts_short, timeouts_odd, overflows,
                  mode_runs[MODE_FORWARD], mode_runs[MODE_BACKWARD], mode_runs[MODE_JITTER],
                  mode_runs[MODE_ILLEGAL], mode_runs[MODE_STALL], mode_runs[MODE_ANY]);
         $finish;
      end
      $display("TEST PASS tb_encoder_quadrature_equivalence: SV, Verilog reference and VHDL equal signal by signal in 3 settings (timeout 100, 246 and default 20000000 clocks) at %0d checks (before reset, every clock of %0d cycles); forward %0d, backward %0d, illegal %0d (%0d at count 65535), presets %0d, resets %0d, timeouts %0d / %0d, overflows %0d; same-clock events: preset in move %0d, clear in illegal %0d, clear in overflow %0d, clear while stalled %0d, reset in move %0d",
               checks, CYCLES, forward_steps, backward_steps, illegal_jumps, saturated_jumps, presets, resets,
               timeouts_short, timeouts_odd, overflows, preset_in_move, clear_in_illegal, clear_in_overflow,
               clear_while_stalled, reset_in_move);
      $finish;
   end

endmodule : tb_encoder_quadrature_equivalence
