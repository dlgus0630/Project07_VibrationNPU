//------------------------------------------------------------
// TB: tb_encoder_speed_hybrid_equivalence
// SystemVerilog(encoder_speed_hybrid), Verilog 참조(encoder_speed_hybrid_ref), VHDL(encoder_speed_hybrid_vhd)에 같은 입력을 넣고
// 출력 3개(speed, pulse, speed_valid)를 신호마다 따로 비교한다(check_signal 한 줄에 신호 하나).
// 설정 네 가지를 함께 돌린다. 앞의 셋은 보조 모듈 encoder_speed_hybrid_three_way 하나씩이다.
//   fast : CLK_HZ 100 kHz, SAMPLE_HZ 100, full scale 18, 문턱 14·10, 시간 초과 10,000클럭, 분자 227,555
//   timeout 34 : CLK_HZ 34 kHz, SAMPLE_HZ 1000, full scale 5, 문턱 4·2, 시간 초과 34클럭(나눗셈 시간과 같아
//                나눗셈 끝과 시간 초과가 같은 클럭에 온다), 분자 27,852
//   numerator wrap : CLK_HZ 1,073,766,824, SAMPLE_HZ 64, full scale 16, 문턱 12·8, 분자 64비트 값이 2^32 + 100,000이라
//                    아래 32비트 100,000을 쓴다, 시간 초과 1,073,766클럭
//   parameter 기본값 : 세 판의 기본값이 같은지 보려고 parameter를 넘기지 않은 세 인스턴스를 이 TB에 직접 둔다.
// 설정마다 SystemVerilog판과 Verilog 참조의 분자, 역수, 시간 초과 클럭 수를 TB 계산값과 비교한다.
// 1단계 리셋 전 : 시각 1 ns에 한 번 비교한다. SystemVerilog와 VHDL은 모든 출력을 비교한다.
//                 Verilog 참조의 pulse(연속 할당)는 XSim 기본 elaboration에서 리셋 전에 0으로 보이고
//                 (-debug all로 elaboration하면 다른 두 판처럼 X), 그래서 Verilog 참조와는 pulse만 빼고 비교하고 그 값을 기록한다.
// 2단계 무작위 : 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 설정의 모든 출력을 비교한다(매 클럭).
//   엔코더 A는 구간마다 고른 방식(고정 주기, 흔들리는 주기, 천천히 바뀌는 주기, 무작위 값, 멈춤)으로 바꾼다.
//   주기는 2 .. 3,000클럭, 멈춤은 16,000클럭까지(fast 설정의 시간 초과).
//   tick도 구간마다 고른 방식(일정 간격 1 .. 2,000클럭, 무작위, 매 클럭 몇 번, 없음)으로 넣고, 리셋은 드물게 넣는다.
//   설정마다 실행 횟수(나눗셈, 건너뛴 나눗셈, 필터 오르내림, 4096 제한, 선택 다섯 갈래, 시간 초과)와
//   같은 클럭 사건(연속 tick, tick 클럭의 펄스, 나눗셈 중 리셋, 나눗셈 끝과 시간 초과)이 0이 아닌지 확인한다.
//------------------------------------------------------------
`timescale 1ns/1ps

// 설정 하나 : 같은 입력을 받는 세 판과 출력 비교, 실행 횟수
module encoder_speed_hybrid_three_way
    import encoder_pkg::*;
#(
    parameter int unsigned CLK_HZ               = SPEED_DEFAULT_CLK_HZ,
    parameter int unsigned SAMPLE_HZ            = SPEED_DEFAULT_SAMPLE_HZ,
    parameter int unsigned COUNTS_FULL_SCALE    = SPEED_DEFAULT_COUNTS_FULL_SCALE,
    parameter int unsigned HIGH_COUNT_THRESHOLD = SPEED_DEFAULT_HIGH_COUNT,
    parameter int unsigned LOW_COUNT_THRESHOLD  = SPEED_DEFAULT_LOW_COUNT,
    parameter int unsigned TIMEOUT_MS           = SPEED_DEFAULT_TIMEOUT_MS,
    parameter bit          NEED_TIMEOUT         = 1'b1,   // 이 설정에서 시간 초과가 나와야 함
    parameter bit          NEED_DONE_IN_TIMEOUT = 1'b0,   // 이 설정에서 나눗셈 끝과 시간 초과가 같은 클럭이어야 함
    parameter string       LABEL                = "default"
) (
    input  logic clk,
    input  logic rst,
    input  logic sample_tick,
    input  logic encoder_a
);
    localparam int unsigned VALUE_W = SPEED_W;  // 비교 task의 값 폭 (가장 넓은 출력 speed)

    // SystemVerilog판 출력
    logic [SPEED_W-1:0] speed_sv;
    logic               pulse_sv;
    logic               speed_valid_sv;

    // Verilog 참조 출력
    logic [SPEED_W-1:0] speed_ref;
    logic               pulse_ref;
    logic               speed_valid_ref;

    // VHDL 출력
    logic [SPEED_W-1:0] speed_vhd;
    logic               pulse_vhd;
    logic               speed_valid_vhd;

    // 실행 횟수 (SystemVerilog판 내부 신호로 센다)
    int unsigned pulses              = 0;
    int unsigned divisions           = 0;
    int unsigned skipped_divisions   = 0;
    int unsigned divisions_done      = 0;
    int unsigned filter_up           = 0;
    int unsigned filter_down         = 0;
    int unsigned clamps              = 0;
    int unsigned timeouts            = 0;
    int unsigned done_in_timeout     = 0;
    int unsigned zero_picks          = 0;
    int unsigned high_picks          = 0;
    int unsigned low_picks           = 0;
    int unsigned hold_high           = 0;
    int unsigned hold_low            = 0;
    int unsigned full_scale_windows  = 0;
    int unsigned skipped_ticks       = 0;
    int unsigned ticks_with_pulse    = 0;
    int unsigned resets_in_division  = 0;

    encoder_speed_hybrid #(
        .CLK_HZ               (CLK_HZ),
        .SAMPLE_HZ            (SAMPLE_HZ),
        .COUNTS_FULL_SCALE    (COUNTS_FULL_SCALE),
        .HIGH_COUNT_THRESHOLD (HIGH_COUNT_THRESHOLD),
        .LOW_COUNT_THRESHOLD  (LOW_COUNT_THRESHOLD),
        .TIMEOUT_MS           (TIMEOUT_MS)
    ) u_sv (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (speed_sv),
        .pulse       (pulse_sv),
        .speed_valid (speed_valid_sv)
    );

    encoder_speed_hybrid_ref #(
        .CLK_HZ               (CLK_HZ),
        .SAMPLE_HZ            (SAMPLE_HZ),
        .COUNTS_FULL_SCALE    (COUNTS_FULL_SCALE),
        .HIGH_COUNT_THRESHOLD (HIGH_COUNT_THRESHOLD),
        .LOW_COUNT_THRESHOLD  (LOW_COUNT_THRESHOLD),
        .TIMEOUT_MS           (TIMEOUT_MS)
    ) u_ref (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (speed_ref),
        .pulse       (pulse_ref),
        .speed_valid (speed_valid_ref)
    );

    encoder_speed_hybrid_vhd #(
        .CLK_HZ               (CLK_HZ),
        .SAMPLE_HZ            (SAMPLE_HZ),
        .COUNTS_FULL_SCALE    (COUNTS_FULL_SCALE),
        .HIGH_COUNT_THRESHOLD (HIGH_COUNT_THRESHOLD),
        .LOW_COUNT_THRESHOLD  (LOW_COUNT_THRESHOLD),
        .TIMEOUT_MS           (TIMEOUT_MS)
    ) u_vhd (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (speed_vhd),
        .pulse       (pulse_vhd),
        .speed_valid (speed_valid_vhd)
    );

    // 신호 하나를 세 판에서 비교한다. 다르면 설정, 신호 이름과 세 값을 보이고 멈춘다.
    task automatic check_signal(input string              name,
                                input int unsigned        cycle,
                                input logic [VALUE_W-1:0] value_sv,
                                input logic [VALUE_W-1:0] value_ref,
                                input logic [VALUE_W-1:0] value_vhd);
        if (value_sv !== value_ref || value_sv !== value_vhd) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence %s %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                     LABEL, name, cycle, $realtime, value_sv, value_ref, value_vhd);
            $finish;
        end
    endtask

    task automatic check_outputs(input int unsigned cycle);
        check_signal("speed",       cycle, speed_sv,       speed_ref,       speed_vhd);
        check_signal("pulse",       cycle, pulse_sv,       pulse_ref,       pulse_vhd);
        check_signal("speed_valid", cycle, speed_valid_sv, speed_valid_ref, speed_valid_vhd);
    endtask

    // 리셋 전 비교용 : 두 판만 비교한다.
    task automatic check_pair(input string              name,
                              input string              other,
                              input logic [VALUE_W-1:0] value_sv,
                              input logic [VALUE_W-1:0] value_other);
        if (value_sv !== value_other) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence %s %s before reset (SystemVerilog vs %s) at %0t ps: sv=%h %s=%h",
                     LABEL, name, other, $realtime, value_sv, other, value_other);
            $finish;
        end
    endtask

    // 리셋 전 비교 : Verilog 참조와는 pulse를 뺀다(머리말 1단계).
    task automatic check_before_reset();
        check_pair("speed",       "ref", speed_sv,       speed_ref);
        check_pair("speed_valid", "ref", speed_valid_sv, speed_valid_ref);
        check_pair("speed",       "vhd", speed_sv,       speed_vhd);
        check_pair("pulse",       "vhd", pulse_sv,       pulse_vhd);
        check_pair("speed_valid", "vhd", speed_valid_sv, speed_valid_vhd);
    endtask

    // SystemVerilog판과 Verilog 참조가 계산한 상수를 TB 계산값과 비교한다.
    task automatic check_constants(input int unsigned numerator,
                                   input int unsigned reciprocal,
                                   input int unsigned timeout_clocks);
        if (u_sv.SPEED_NUMERATOR != numerator || u_ref.SPEED_NUMERATOR != numerator) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence %s numerator sv %0d ref %0d expected %0d",
                     LABEL, u_sv.SPEED_NUMERATOR, u_ref.SPEED_NUMERATOR, numerator);
            $finish;
        end
        if (u_sv.RECIP_Q12 != reciprocal || u_ref.RECIP_Q12 != reciprocal) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence %s reciprocal sv %0d ref %0d expected %0d",
                     LABEL, u_sv.RECIP_Q12, u_ref.RECIP_Q12, reciprocal);
            $finish;
        end
        if (u_sv.TIMEOUT_CLOCKS != timeout_clocks || u_ref.TIMEOUT_CLOCKS != timeout_clocks) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence %s timeout clocks sv %0d ref %0d expected %0d",
                     LABEL, u_sv.TIMEOUT_CLOCKS, u_ref.TIMEOUT_CLOCKS, timeout_clocks);
            $finish;
        end
    endtask

    // 상승 에지에서 SystemVerilog판이 보는 값으로 센다.
    always @(posedge clk) begin : coverage_proc
        if (rst) begin
            resets_in_division += (u_sv.divider_busy === 1'b1);   // 첫 리셋 동안은 X
        end else begin
            pulses            += u_sv.pulse;
            divisions         += u_sv.divider_start;
            skipped_divisions += (u_sv.pulse && u_sv.have_edge && u_sv.divider_busy);
            divisions_done    += u_sv.divider_done;
            filter_up         += (u_sv.divider_done && u_sv.period_valid && u_sv.reciprocal_speed > u_sv.period_speed);
            filter_down       += (u_sv.divider_done && u_sv.period_valid && u_sv.reciprocal_speed < u_sv.period_speed);
            clamps            += (u_sv.divider_done && u_sv.divider_quotient >= SPEED_FULL_SCALE);
            timeouts          += (u_sv.have_edge && u_sv.period_timeout && u_sv.period_valid);
            done_in_timeout   += (u_sv.divider_done && u_sv.have_edge && u_sv.period_timeout);
            skipped_ticks     += (sample_tick && u_sv.speed_calc_pending);
            ticks_with_pulse  += (sample_tick && u_sv.pulse);
            if (u_sv.speed_calc_pending) begin
                if (!u_sv.period_valid_snap || u_sv.period_timeout_snap) begin
                    zero_picks++;
                end else if (u_sv.window_total_snap >= HIGH_COUNT_THRESHOLD) begin
                    high_picks++;
                    full_scale_windows += (u_sv.window_total_snap >= COUNTS_FULL_SCALE);
                end else if (u_sv.window_total_snap <= LOW_COUNT_THRESHOLD) begin
                    low_picks++;
                end else if (u_sv.high_speed_mode_snap) begin
                    hold_high++;
                end else begin
                    hold_low++;
                end
            end
        end
    end

    function automatic bit coverage_ok();
        if (pulses == 0 || divisions == 0 || skipped_divisions == 0 || divisions_done == 0) return 1'b0;
        if (filter_up == 0 || filter_down == 0 || clamps == 0) return 1'b0;
        if (zero_picks == 0 || high_picks == 0 || low_picks == 0 || hold_high == 0 || hold_low == 0) return 1'b0;
        if (full_scale_windows == 0 || skipped_ticks == 0 || ticks_with_pulse == 0 || resets_in_division == 0) return 1'b0;
        if (NEED_TIMEOUT && timeouts == 0) return 1'b0;
        if (NEED_DONE_IN_TIMEOUT && done_in_timeout == 0) return 1'b0;
        return 1'b1;
    endfunction

    function automatic string report();
        return $sformatf("%s: pulses %0d, divisions %0d (skipped %0d, done %0d), filter up %0d down %0d, clamps %0d, timeouts %0d, picks zero %0d high %0d low %0d hold high %0d hold low %0d, full scale %0d; same-clock events: back-to-back ticks %0d, tick with pulse %0d, reset in division %0d, done in timeout %0d",
                         LABEL, pulses, divisions, skipped_divisions, divisions_done, filter_up, filter_down, clamps,
                         timeouts, zero_picks, high_picks, low_picks, hold_high, hold_low, full_scale_windows,
                         skipped_ticks, ticks_with_pulse, resets_in_division, done_in_timeout);
    endfunction
endmodule : encoder_speed_hybrid_three_way


module tb_encoder_speed_hybrid_equivalence;
    import constants_pkg::*;
    import encoder_pkg::*;

    localparam int unsigned CYCLES       = 400_000;
    localparam int unsigned SEED         = 20261208;
    localparam int unsigned RESET_CYCLES = 2;
    localparam int unsigned RST_RANGE    = 16384;   // rst = 1 확률 1/16384
    localparam int unsigned SEGMENT_MAX  = 6000;    // 한 방식을 유지하는 클럭 수 1 .. 6,000
    localparam int unsigned IDLE_MAX     = 16000;   // 멈춤 구간 1 .. 16,000클럭
    localparam int unsigned BURST_MAX    = 8;       // 매 클럭 tick 구간 1 .. 8클럭
    localparam realtime     CLK_HALF     = 5ns;
    localparam realtime     PRE_RESET    = 1ns;
    localparam int unsigned VALUE_W      = SPEED_W;  // 비교 task의 값 폭 (가장 넓은 출력 speed)

    // 설정별 상수 (TB에서 따로 계산)
    localparam int unsigned FAST_NUMERATOR     = 227_555;       // 4096 × 100,000 / (18 × 100), 버림
    localparam int unsigned FAST_RECIPROCAL    = 932_068;       // (2^24 + 9) / 18, 버림
    localparam int unsigned FAST_TIMEOUT       = 10_000;        // (100,000 / 1000) × 100
    localparam int unsigned TIGHT_NUMERATOR    = 27_852;        // 4096 × 34,000 / (5 × 1000) = 27,852.8
    localparam int unsigned TIGHT_RECIPROCAL   = 3_355_443;     // (2^24 + 2) / 5, 버림
    localparam int unsigned TIGHT_TIMEOUT      = 34;            // (34,000 / 1000) × 1
    localparam int unsigned WRAP_NUMERATOR     = 100_000;       // 4096 × 1,073,766,824 / (16 × 64) = 2^32 + 100,000의 아래 32비트
    localparam int unsigned WRAP_RECIPROCAL    = 1_048_576;     // (2^24 + 8) / 16, 버림
    localparam int unsigned WRAP_TIMEOUT       = 1_073_766;     // (1,073,766,824 / 1000) × 1
    localparam int unsigned DEFAULT_NUMERATOR  = 227_555_555;   // 4096 × 100,000,000 / (18 × 100), 버림
    localparam int unsigned DEFAULT_RECIPROCAL = 932_068;
    localparam int unsigned DEFAULT_TIMEOUT    = 10_000_000;    // (100,000,000 / 1000) × 100

    // 엔코더 A를 바꾸는 방식
    localparam int unsigned PULSE_STEADY = 0;   // 고정 주기
    localparam int unsigned PULSE_JITTER = 1;   // 주기마다 기준의 0.5 .. 1.5배
    localparam int unsigned PULSE_CHIRP  = 2;   // 주기마다 ±1클럭
    localparam int unsigned PULSE_NOISE  = 3;   // 매 클럭 무작위 값
    localparam int unsigned PULSE_IDLE   = 4;   // 그대로
    localparam int unsigned PULSE_MODES  = 5;

    // tick을 넣는 방식
    localparam int unsigned TICK_PERIODIC = 0;
    localparam int unsigned TICK_RANDOM   = 1;
    localparam int unsigned TICK_BURST    = 2;   // 매 클럭
    localparam int unsigned TICK_NONE     = 3;
    localparam int unsigned TICK_MODES    = 4;

    logic clk         = 1'b0;
    logic rst         = 1'b1;
    logic sample_tick = 1'b0;
    logic encoder_a   = 1'b0;

    // 기본값 설정 : SystemVerilog판 출력
    logic [SPEED_W-1:0] speed_sv;
    logic               pulse_sv;
    logic               speed_valid_sv;

    // 기본값 설정 : Verilog 참조 출력
    logic [SPEED_W-1:0] speed_ref;
    logic               pulse_ref;
    logic               speed_valid_ref;

    // 기본값 설정 : VHDL 출력
    logic [SPEED_W-1:0] speed_vhd;
    logic               pulse_vhd;
    logic               speed_valid_vhd;

    // 자극 상태
    int          seed          = SEED;
    int unsigned pulse_mode    = PULSE_IDLE;
    int unsigned pulse_left    = 0;     // 이 방식을 유지할 남은 클럭
    int unsigned period_base   = 2;     // 이 구간의 기준 주기
    int unsigned period        = 2;     // 이번 주기
    int unsigned phase_count   = 0;     // 이번 주기에서 지난 클럭
    int unsigned tick_mode     = TICK_NONE;
    int unsigned tick_left     = 0;
    int unsigned tick_interval = 1;
    int unsigned tick_wait     = 0;

    int unsigned checks        = 0;
    int unsigned resets        = 0;
    int unsigned pulse_runs [PULSE_MODES];
    int unsigned tick_runs  [TICK_MODES];

    function automatic int unsigned random_below(input int unsigned limit);
        return $unsigned($random(seed)) % limit;
    endfunction

    // fast : 시간 초과 10,000클럭
    encoder_speed_hybrid_three_way #(
        .CLK_HZ               (100_000),
        .SAMPLE_HZ            (100),
        .COUNTS_FULL_SCALE    (18),
        .HIGH_COUNT_THRESHOLD (14),
        .LOW_COUNT_THRESHOLD  (10),
        .TIMEOUT_MS           (100),
        .NEED_TIMEOUT         (1'b1),
        .NEED_DONE_IN_TIMEOUT (1'b0),
        .LABEL                ("fast")
    ) u_fast (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a)
    );

    // timeout 34 : 시간 초과가 나눗셈 시간(34클럭)과 같다
    encoder_speed_hybrid_three_way #(
        .CLK_HZ               (34_000),
        .SAMPLE_HZ            (1000),
        .COUNTS_FULL_SCALE    (5),
        .HIGH_COUNT_THRESHOLD (4),
        .LOW_COUNT_THRESHOLD  (2),
        .TIMEOUT_MS           (1),
        .NEED_TIMEOUT         (1'b1),
        .NEED_DONE_IN_TIMEOUT (1'b1),
        .LABEL                ("timeout 34")
    ) u_tight (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a)
    );

    // numerator wrap : 분자 64비트 값의 아래 32비트가 100,000
    encoder_speed_hybrid_three_way #(
        .CLK_HZ               (1_073_766_824),
        .SAMPLE_HZ            (64),
        .COUNTS_FULL_SCALE    (16),
        .HIGH_COUNT_THRESHOLD (12),
        .LOW_COUNT_THRESHOLD  (8),
        .TIMEOUT_MS           (1),
        .NEED_TIMEOUT         (1'b0),
        .NEED_DONE_IN_TIMEOUT (1'b0),
        .LABEL                ("numerator wrap")
    ) u_wrap (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a)
    );

    // 기본값 설정 : parameter를 넘기지 않는다.
    encoder_speed_hybrid u_default_sv (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (speed_sv),
        .pulse       (pulse_sv),
        .speed_valid (speed_valid_sv)
    );

    encoder_speed_hybrid_ref u_default_ref (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (speed_ref),
        .pulse       (pulse_ref),
        .speed_valid (speed_valid_ref)
    );

    encoder_speed_hybrid_vhd u_default_vhd (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (speed_vhd),
        .pulse       (pulse_vhd),
        .speed_valid (speed_valid_vhd)
    );

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    // 기본값 설정의 신호 하나를 세 판에서 비교한다.
    task automatic check_signal(input string              name,
                                input int unsigned        cycle,
                                input logic [VALUE_W-1:0] value_sv,
                                input logic [VALUE_W-1:0] value_ref,
                                input logic [VALUE_W-1:0] value_vhd);
        if (value_sv !== value_ref || value_sv !== value_vhd) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence default %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                     name, cycle, $realtime, value_sv, value_ref, value_vhd);
            $finish;
        end
    endtask

    task automatic check_default_outputs(input int unsigned cycle);
        check_signal("speed",       cycle, speed_sv,       speed_ref,       speed_vhd);
        check_signal("pulse",       cycle, pulse_sv,       pulse_ref,       pulse_vhd);
        check_signal("speed_valid", cycle, speed_valid_sv, speed_valid_ref, speed_valid_vhd);
    endtask

    task automatic compare(input int unsigned cycle);
        checks++;
        u_fast.check_outputs(cycle);
        u_tight.check_outputs(cycle);
        u_wrap.check_outputs(cycle);
        check_default_outputs(cycle);
    endtask

    // 기본값 설정의 리셋 전 비교용 : 두 판만 비교한다.
    task automatic check_pair(input string              name,
                              input string              other,
                              input logic [VALUE_W-1:0] value_sv,
                              input logic [VALUE_W-1:0] value_other);
        if (value_sv !== value_other) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence default %s before reset (SystemVerilog vs %s) at %0t ps: sv=%h %s=%h",
                     name, other, $realtime, value_sv, other, value_other);
            $finish;
        end
    endtask

    // 리셋 전 비교 : Verilog 참조와는 pulse를 뺀다(머리말 1단계).
    task automatic compare_before_reset();
        checks++;
        u_fast.check_before_reset();
        u_tight.check_before_reset();
        u_wrap.check_before_reset();
        check_pair("speed",       "ref", speed_sv,       speed_ref);
        check_pair("speed_valid", "ref", speed_valid_sv, speed_valid_ref);
        check_pair("speed",       "vhd", speed_sv,       speed_vhd);
        check_pair("pulse",       "vhd", pulse_sv,       pulse_vhd);
        check_pair("speed_valid", "vhd", speed_valid_sv, speed_valid_vhd);
    endtask

    task automatic check_all_constants();
        u_fast.check_constants(FAST_NUMERATOR, FAST_RECIPROCAL, FAST_TIMEOUT);
        u_tight.check_constants(TIGHT_NUMERATOR, TIGHT_RECIPROCAL, TIGHT_TIMEOUT);
        u_wrap.check_constants(WRAP_NUMERATOR, WRAP_RECIPROCAL, WRAP_TIMEOUT);
        if (u_default_sv.SPEED_NUMERATOR != DEFAULT_NUMERATOR || u_default_ref.SPEED_NUMERATOR != DEFAULT_NUMERATOR ||
            u_default_sv.RECIP_Q12 != DEFAULT_RECIPROCAL || u_default_ref.RECIP_Q12 != DEFAULT_RECIPROCAL ||
            u_default_sv.TIMEOUT_CLOCKS != DEFAULT_TIMEOUT || u_default_ref.TIMEOUT_CLOCKS != DEFAULT_TIMEOUT) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence default constants sv %0d %0d %0d ref %0d %0d %0d",
                     u_default_sv.SPEED_NUMERATOR, u_default_sv.RECIP_Q12, u_default_sv.TIMEOUT_CLOCKS,
                     u_default_ref.SPEED_NUMERATOR, u_default_ref.RECIP_Q12, u_default_ref.TIMEOUT_CLOCKS);
            $finish;
        end
    endtask

    // 구간의 기준 주기 : 짧은 주기(timeout 34 설정에서도 값이 남음)부터 긴 주기까지 고르게
    function automatic int unsigned pick_period();
        case (random_below(4))
            0:       return 2 + random_below(9);        // 2 .. 10
            1:       return 10 + random_below(51);      // 10 .. 60
            2:       return 60 + random_below(341);     // 60 .. 400
            default: return 400 + random_below(2601);   // 400 .. 3,000
        endcase
    endfunction

    // 다음 주기
    function automatic int unsigned next_period();
        int unsigned value;
        case (pulse_mode)
            PULSE_JITTER: begin
                value = period_base / 2 + random_below(period_base + 1);
            end
            PULSE_CHIRP: begin
                if (random_below(2) == 0) value = period + 1;
                else                      value = period - 1;
            end
            default: begin
                value = period_base;
            end
        endcase
        if (value < 2) value = 2;
        return value;
    endfunction

    // 엔코더 방식 : 멈춤은 여덟 번에 한 번
    function automatic int unsigned pick_pulse_mode();
        case (random_below(8))
            0, 1:    return PULSE_STEADY;
            2, 3:    return PULSE_JITTER;
            4, 5:    return PULSE_CHIRP;
            6:       return PULSE_NOISE;
            default: return PULSE_IDLE;
        endcase
    endfunction

    function automatic int unsigned pick_tick_interval();
        case (random_below(4))
            0:       return 1 + random_below(3);        // 1 .. 3 : 연속 tick, 한 클럭 건너 tick
            1:       return 4 + random_below(57);       // 4 .. 60
            2:       return 60 + random_below(441);     // 60 .. 500
            default: return 500 + random_below(1501);   // 500 .. 2,000
        endcase
    endfunction

    // 이번 클럭의 엔코더 A
    task automatic drive_encoder();
        if (pulse_left == 0) begin
            pulse_mode  = pick_pulse_mode();
            pulse_left  = 1 + random_below((pulse_mode == PULSE_IDLE) ? IDLE_MAX : SEGMENT_MAX);
            period_base = pick_period();
            period      = period_base;
            phase_count = 0;
            pulse_runs[pulse_mode]++;
        end
        pulse_left--;
        case (pulse_mode)
            PULSE_STEADY, PULSE_JITTER, PULSE_CHIRP: begin
                encoder_a   = (phase_count < period / 2);   // 주기의 앞 절반은 1
                phase_count = phase_count + 1;
                if (phase_count >= period) begin
                    phase_count = 0;
                    period      = next_period();
                end
            end
            PULSE_NOISE: begin
                encoder_a = random_below(2);
            end
            default: begin
                // PULSE_IDLE : 그대로
            end
        endcase
    endtask

    // 이번 클럭의 tick
    task automatic drive_tick();
        if (tick_left == 0) begin
            tick_mode     = random_below(TICK_MODES);
            tick_left     = 1 + random_below((tick_mode == TICK_BURST) ? BURST_MAX : SEGMENT_MAX);
            tick_interval = pick_tick_interval();
            tick_wait     = random_below(tick_interval);
            tick_runs[tick_mode]++;
        end
        tick_left--;
        case (tick_mode)
            TICK_PERIODIC: begin
                sample_tick = (tick_wait == 0);
                if (tick_wait == 0) tick_wait = tick_interval - 1;
                else                tick_wait = tick_wait - 1;
            end
            TICK_RANDOM: begin
                sample_tick = (random_below(tick_interval) == 0);
            end
            TICK_BURST: begin
                sample_tick = 1'b1;
            end
            default: begin
                sample_tick = 1'b0;
            end
        endcase
    endtask

    function automatic bit stimulus_ok();
        foreach (pulse_runs[k]) if (pulse_runs[k] == 0) return 1'b0;
        foreach (tick_runs[k])  if (tick_runs[k] == 0)  return 1'b0;
        return 1'b1;
    endfunction

    initial begin : stim_proc
        foreach (pulse_runs[k]) pulse_runs[k] = 0;
        foreach (tick_runs[k])  tick_runs[k]  = 0;

        // 1단계 : 리셋 전
        #PRE_RESET;
        compare_before_reset();
        check_all_constants();
        $display("tb_encoder_speed_hybrid_equivalence before first reset: speed %h, speed_valid %b in all three; pulse sv=%b ref=%b vhd=%b (reference continuous assignment under default XSim elaboration)",
                 speed_sv, speed_valid_sv, pulse_sv, pulse_ref, pulse_vhd);

        repeat (RESET_CYCLES) @(negedge clk);
        rst = 1'b0;
        compare(0);

        // 2단계 : 무작위
        for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
            rst = (random_below(RST_RANGE) == 0);
            drive_encoder();
            drive_tick();
            resets += rst;
            @(negedge clk);
            compare(cycle);
        end

        if (!u_fast.coverage_ok() || !u_tight.coverage_ok() || !u_wrap.coverage_ok() || !stimulus_ok()) begin
            $display("TEST FAIL tb_encoder_speed_hybrid_equivalence coverage: %s | %s | %s | pulse modes %0d %0d %0d %0d %0d, tick modes %0d %0d %0d %0d",
                     u_fast.report(), u_tight.report(), u_wrap.report(),
                     pulse_runs[PULSE_STEADY], pulse_runs[PULSE_JITTER], pulse_runs[PULSE_CHIRP],
                     pulse_runs[PULSE_NOISE], pulse_runs[PULSE_IDLE],
                     tick_runs[TICK_PERIODIC], tick_runs[TICK_RANDOM], tick_runs[TICK_BURST], tick_runs[TICK_NONE]);
            $finish;
        end
        $display("TEST PASS tb_encoder_speed_hybrid_equivalence: SV, Verilog reference and VHDL equal signal by signal in 4 settings (fast, timeout 34, numerator wrap, default) at %0d checks (before reset, every clock of %0d cycles); %0d resets; %s | %s | %s",
                 checks, CYCLES, resets, u_fast.report(), u_tight.report(), u_wrap.report());
        $finish;
    end

endmodule : tb_encoder_speed_hybrid_equivalence
