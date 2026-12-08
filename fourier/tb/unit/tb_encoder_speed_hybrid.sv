//------------------------------------------------------------
// TB: tb_encoder_speed_hybrid (단위 시험, DUT : fourier/rtl/motor/encoder_speed_hybrid.sv)
// TB용 parameter : CLK_HZ 100 kHz, SAMPLE_HZ 100, COUNTS_FULL_SCALE 18, 문턱 14·10, TIMEOUT_MS 100
//   → 분자 227,555(펄스 주기 P클럭이면 저속 값 227,555 / P), 역수 932,068, 시간 초과 10,000클럭.
// 시험마다 펄스를 받을 상승 에지와 tick을 받을 상승 에지를 먼저 정하고(add_pulse, expect_tick),
//   run_schedule이 매 하강 에지에 입력을 넣으며 pulse, speed_valid, speed를 확인한다.
//   A는 펄스 에지 3클럭 전 하강 에지에 한 클럭 올린다(2단 동기화 뒤 상승 에지 판정, pulse는 그 앞 한 클럭).
//   tick은 그 에지 1클럭 전 하강 에지에 한 클럭 1이고, 다음 에지 뒤에 speed_valid가 한 클럭 1이다.
// 기대값은 TB가 따로 계산한다 : 창 펄스 수는 정한 펄스 에지를 센다(tick 에지의 펄스 포함).
//   창 값 = 펄스 수 × 932,068 >> 12 (18 이상이면 4096), 저속 값 = min(227,555 / P, 4096)과 1/4 필터.
//   저속 값은 나눗셈을 시작한 펄스 에지 + 34(시작 1, 몫 32, 반영 1)에 바뀌고, 그 다음 tick 에지부터 보인다.
// TC1 리셋 : 출력 0, 상수(TB 설정, parameter 기본값)
// TC2 펄스 : A를 올린 뒤 둘째 에지 뒤 한 클럭, 높게 유지해도 한 번, 내릴 때는 없음
// TC3 저속 값 없음 : 펄스 없음·펄스 하나면 speed 0 (첫 펄스는 나눗셈 안 함)
// TC4 첫 나눗셈 반영 경계 : 둘째 펄스 + 34 에지의 tick은 0, + 35는 227,555 / 200
// TC5 저속 안정 : 주기 200, 창 1,000클럭(펄스 5개) → 1,137
// TC6 1/4 필터 : 주기 200 → 150(올라감) → 400(내려감), 펄스마다 tick
// TC7 역수 4096 제한 : 주기 56 → 4,063, 55 → 4,096, 20(나눗셈 중 펄스는 건너뜀) → 4,096
// TC8 고속 : 주기 60 창 펄스 17·15개, 주기 50 창 펄스 17·18·20개 (18 이상 4096)
// TC9 선택 유지 : 주기 60, 창 펄스 16 → 12(고속 유지) → 8 → 12(저속 유지) → 14 → 11 → 10 → 13
// TC10 시간 초과 : 마지막 펄스 + 9,999 에지의 tick은 값, + 10,000은 0. 그 뒤 첫 나눗셈은 필터 없이 반영
// TC11 연속 tick : 두 클럭 연속이면 둘째의 2단계 없음(창은 둘째에서 다시 시작), 매 클럭 tick이면 한 클럭 건너 speed_valid
// TC12 같은 클럭 : tick 에지의 펄스는 그 창에 들어가고 다음 창에는 없음
// TC13 나눗셈 중 리셋 : 나눗셈 결과가 나오지 않음, 리셋 뒤 첫 펄스는 나눗셈 안 함
// TC14 나눗셈 끝과 시간 초과가 같은 클럭 : 시간 초과 34클럭 설정(dut_tight, CLK_HZ 34 kHz, 분자 77,368)에
//      같은 입력을 넣는다. 주기 34면 나눗셈이 끝나는 클럭마다 시간 초과라 시간 초과가 이겨 0,
//      주기 33이면 시간 초과가 없어 77,368 / 33 = 2,344 (dut는 두 주기 모두 4096)
// SVA A1 speed_valid 한 클럭, A2 speed는 speed_valid·리셋에서만 바뀜, A3 speed ≤ 4096, A4 pulse 한 클럭,
//     A5 연속이 아닌 tick 2클럭 뒤 speed_valid, A6 speed_valid는 tick 2클럭 뒤에만, A7 리셋 값
// 원래 시험 : 속도 엔코더 단독 시험은 없었다. 최상위 시험(fourier/tb_vhdl/tb_motor_equivalence.sv)의
//             속도 경로 검사는 최상위를 옮길 때 대응한다(docs/tb_migration_map.md).
// 시험하지 않은 것 : 2^32클럭이 걸리는 카운터 포화와 측정 주기 넘침(Verilog 참조와 같은 동작, RTL 머리말 참고).
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_encoder_speed_hybrid;
    import constants_pkg::*;
    import encoder_pkg::*;

    localparam realtime     CLK_HALF      = 5ns;
    localparam int unsigned TB_CLK_HZ     = 100_000;
    localparam int unsigned TB_SAMPLE_HZ  = 100;
    localparam int unsigned TB_FULL_SCALE = 18;
    localparam int unsigned TB_HIGH_COUNT = 14;
    localparam int unsigned TB_LOW_COUNT  = 10;
    localparam int unsigned TB_TIMEOUT_MS = 100;

    // 설계 함수와 따로 TB에서 계산한 상수
    localparam int unsigned NUMERATOR              = 227_555;       // 4096 × 100,000 / (18 × 100), 버림
    localparam int unsigned RECIPROCAL             = 932_068;       // (2^24 + 18 / 2) / 18, 버림
    localparam int unsigned TIMEOUT_CLOCKS         = 10_000;        // (100,000 / 1000) × 100
    localparam int unsigned DEFAULT_NUMERATOR      = 227_555_555;   // 4096 × 100,000,000 / (18 × 100), 버림
    localparam int unsigned DEFAULT_RECIPROCAL     = 932_068;
    localparam int unsigned DEFAULT_TIMEOUT_CLOCKS = 10_000_000;    // (100,000,000 / 1000) × 100
    localparam int unsigned TIGHT_CLK_HZ           = 34_000;        // dut_tight : 시간 초과가 나눗셈 시간과 같다
    localparam int unsigned TIGHT_TIMEOUT_MS       = 1;
    localparam int unsigned TIGHT_NUMERATOR        = 77_368;        // 4096 × 34,000 / (18 × 100) = 77,368.9
    localparam int unsigned TIGHT_TIMEOUT_CLOCKS   = 34;            // (34,000 / 1000) × 1

    localparam int unsigned FULL_SPEED    = 4096;
    localparam int unsigned DIVIDE_CLOCKS = 34;   // 나눗셈을 시작한 펄스 에지부터 저속 값이 바뀌는 에지까지
    localparam int unsigned PULSE_DELAY   = 3;    // A를 올린 하강 에지부터 펄스를 받는 상승 에지까지
    localparam int unsigned RESET_CYCLES  = 3;

    // TC9 창 길이 (주기 60이라 펄스 수 = 길이 / 60)
    localparam int unsigned HOLD_WINDOWS[8] = '{960, 720, 480, 720, 840, 660, 600, 780};

    logic               clk         = 1'b0;
    logic               rst         = 1'b1;
    logic               sample_tick = 1'b0;
    logic               encoder_a   = 1'b0;
    logic [SPEED_W-1:0] speed;
    logic               pulse;
    logic               speed_valid;
    logic [SPEED_W-1:0] speed_tight;      // dut_tight 출력 (TC14에서 본다)

    // 일정과 기대값
    int unsigned clock         = 0;      // 지난 상승 에지 번호 (하강 에지에서 읽는다)
    bit          pulse_edges[int unsigned];      // 펄스를 받는 상승 에지
    bit          tick_edges[int unsigned];       // tick을 받는 상승 에지
    int unsigned tick_expect[int unsigned];      // 2단계가 있는 tick 에지 → 기대 속도
    int unsigned tight_expect[int unsigned];     // tick 에지 → dut_tight의 기대 속도 (TC14)
    int unsigned window_start  = 0;      // 이번 창이 시작된 에지 (이 에지 뒤의 펄스부터 센다)
    logic        exp_high_mode = 1'b0;   // 직전 선택이 고속

    // SVA 보조 신호와 실행 횟수
    logic        out_of_reset       = 1'b0;
    int unsigned speed_checks       = 0;
    int unsigned low_picks          = 0;
    int unsigned high_picks         = 0;
    int unsigned hold_high          = 0;
    int unsigned hold_low           = 0;
    int unsigned zero_picks         = 0;
    int unsigned full_scale_windows = 0;
    int unsigned filter_up          = 0;
    int unsigned filter_down        = 0;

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

    // parameter 기본값 확인용 (출력은 보지 않는다)
    encoder_speed_hybrid dut_default (
        .clk         (clk),
        .rst         (rst),
        .sample_tick (sample_tick),
        .encoder_a   (encoder_a),
        .speed       (),
        .pulse       (),
        .speed_valid ()
    );

    // 시간 초과 34클럭 설정 (TC14에서 speed만 본다)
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

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    always @(posedge clk) begin : clock_count_proc
        clock <= clock + 1;
    end

    task automatic fail(input string message);
        $display("TEST FAIL tb_encoder_speed_hybrid %s at %0t ps", message, $realtime);
        $finish;
    endtask

    task automatic wait_clocks(input int unsigned clocks);
        repeat (clocks) @(negedge clk);
    endtask

    // 창 값 : 펄스 수 × 4096 / 18 (역수 곱, 버림), 18 이상이면 4096
    function automatic int unsigned window_speed(input int unsigned count);
        if (count >= TB_FULL_SCALE) return FULL_SPEED;
        return (count * RECIPROCAL) >> 12;
    endfunction

    // 저속 경로 나눗셈 값 : 분자 / 주기, 4096에서 자름
    function automatic int unsigned reciprocal_speed(input int unsigned period);
        if (NUMERATOR / period >= FULL_SPEED) return FULL_SPEED;
        return NUMERATOR / period;
    endfunction

    // 1/4 필터 : 지난 값에서 차이의 1/4(반올림)만큼 새 값 쪽으로
    function automatic int unsigned filtered(input int unsigned previous, input int unsigned target);
        if (target >= previous) return previous + ((target - previous + 2) >> 2);
        return previous - ((previous - target + 2) >> 2);
    endfunction

    // 창 (from, to]에 받는 펄스 수
    function automatic int unsigned count_pulses(input int unsigned from_edge, input int unsigned to_edge);
        int unsigned count;
        count = 0;
        foreach (pulse_edges[edge_index]) begin
            if (edge_index > from_edge && edge_index <= to_edge) count++;
        end
        return count;
    endfunction

    // 선택 : 저속 값이 없거나 시간 초과면 0, 펄스 수로 고속·저속, 그 사이는 직전 선택 유지
    task automatic select_speed(input  int unsigned count,
                                input  logic        period_ok,
                                input  int unsigned period_value,
                                output int unsigned value);
        if (!period_ok) begin
            value         = 0;
            exp_high_mode = 1'b0;
            zero_picks++;
        end else if (count >= TB_HIGH_COUNT) begin
            value         = window_speed(count);
            exp_high_mode = 1'b1;
            high_picks++;
            if (count >= TB_FULL_SCALE) full_scale_windows++;
        end else if (count <= TB_LOW_COUNT) begin
            value         = period_value;
            exp_high_mode = 1'b0;
            low_picks++;
        end else if (exp_high_mode) begin
            value = window_speed(count);
            hold_high++;
        end else begin
            value = period_value;
            hold_low++;
        end
    endtask

    task automatic add_pulse(input int unsigned edge_index);
        pulse_edges[edge_index] = 1'b1;
    endtask

    task automatic add_pulse_train(input int unsigned first_edge, input int unsigned gap, input int unsigned count);
        for (int unsigned i = 0; i < count; i++) add_pulse(first_edge + i * gap);
    endtask

    // 2단계가 있는 tick. period_ok는 tick 에지 직전에 저속 값이 있고 시간 초과가 아닌지, period_value는 그 저속 값.
    task automatic expect_tick(input int unsigned edge_index, input logic period_ok, input int unsigned period_value);
        int unsigned count;
        int unsigned value;
        count = count_pulses(window_start, edge_index);
        select_speed(count, period_ok, period_value, value);
        tick_edges[edge_index]  = 1'b1;
        tick_expect[edge_index] = value;
        window_start            = edge_index;
    endtask

    // 2단계가 없는 tick (바로 앞 클럭에도 tick). 창만 다시 시작한다.
    task automatic add_skipped_tick(input int unsigned edge_index);
        tick_edges[edge_index] = 1'b1;
        window_start           = edge_index;
    endtask

    // 리셋 뒤 출력 0
    task automatic check_idle(input string label);
        if (speed !== '0)          fail($sformatf("%s speed %0d expected 0", label, speed));
        if (speed_valid !== 1'b0)  fail($sformatf("%s speed_valid %0b expected 0", label, speed_valid));
        if (pulse !== 1'b0)        fail($sformatf("%s pulse %0b expected 0", label, pulse));
    endtask

    // 일정을 비우고 리셋한다. 리셋을 푼 하강 에지 다음 에지부터 창에 센다.
    task automatic apply_reset(input int unsigned cycles, input string label);
        pulse_edges.delete();
        tick_edges.delete();
        tick_expect.delete();
        tight_expect.delete();
        encoder_a   = 1'b0;
        sample_tick = 1'b0;
        rst         = 1'b1;
        wait_clocks(cycles);
        rst           = 1'b0;
        window_start  = clock;
        exp_high_mode = 1'b0;
        check_idle(label);
    endtask

    // 정한 펄스·tick을 넣으며 매 하강 에지에 pulse, speed_valid, speed를 확인한다. last_edge 뒤 하강 에지까지 돈다.
    task automatic run_schedule(input string label, input int unsigned last_edge);
        logic [SPEED_W-1:0] held_speed;
        held_speed = speed;
        while (clock < last_edge) begin
            @(negedge clk);
            // 지난 상승 에지(clock) 뒤 출력
            if (pulse !== logic'(pulse_edges.exists(clock + 1)))
                fail($sformatf("%s pulse %0b at edge %0d", label, pulse, clock));
            if (tick_expect.exists(clock - 1)) begin
                if (speed_valid !== 1'b1)
                    fail($sformatf("%s tick at edge %0d speed_valid 0 expected 1", label, clock - 1));
                if (speed !== SPEED_W'(tick_expect[clock - 1]))
                    fail($sformatf("%s tick at edge %0d speed %0d expected %0d", label, clock - 1, speed, tick_expect[clock - 1]));
                if (tight_expect.exists(clock - 1) && speed_tight !== SPEED_W'(tight_expect[clock - 1]))
                    fail($sformatf("%s tick at edge %0d timeout 34 speed %0d expected %0d", label, clock - 1, speed_tight, tight_expect[clock - 1]));
                held_speed = speed;
                speed_checks++;
            end else begin
                if (speed_valid !== 1'b0)
                    fail($sformatf("%s speed_valid 1 at edge %0d without a tick two edges before", label, clock));
                if (speed !== held_speed)
                    fail($sformatf("%s speed changed to %0d at edge %0d without speed_valid", label, speed, clock));
            end
            // 다음 클럭 입력
            encoder_a   = pulse_edges.exists(clock + PULSE_DELAY);
            sample_tick = tick_edges.exists(clock + 1);
        end
        encoder_a   = 1'b0;
        sample_tick = 1'b0;
    endtask

    // A1 speed_valid는 한 클럭이다.
    a1_valid_one_clock : assert property (@(posedge clk) disable iff (!out_of_reset)
        speed_valid |=> !speed_valid)
        else fail("A1 speed_valid longer than one clock");

    // A2 speed는 speed_valid 클럭이나 리셋 뒤에만 바뀐다.
    a2_speed_hold : assert property (@(posedge clk) disable iff (!out_of_reset)
        $changed(speed) |-> speed_valid || $past(rst))
        else fail("A2 speed changed without speed_valid");

    // A3 speed는 4096 이하다.
    a3_speed_range : assert property (@(posedge clk) disable iff (!out_of_reset)
        speed <= FULL_SPEED)
        else fail("A3 speed above 4096");

    // A4 pulse는 한 클럭이다.
    a4_pulse_one_clock : assert property (@(posedge clk) disable iff (!out_of_reset)
        pulse |=> !pulse)
        else fail("A4 pulse longer than one clock");

    // A5 앞 클럭에 tick이 없던 tick은 2클럭 뒤 speed_valid다(사이에 리셋이 없으면).
    a5_valid_after_tick : assert property (@(posedge clk) disable iff (!out_of_reset)
        !rst && sample_tick && !$past(sample_tick) ##1 !rst |-> ##1 speed_valid)
        else fail("A5 no speed_valid two clocks after tick");

    // A6 speed_valid는 tick 2클럭 뒤에만 1이다.
    a6_valid_cause : assert property (@(posedge clk) disable iff (!out_of_reset)
        speed_valid |-> $past(sample_tick, 2))
        else fail("A6 speed_valid without tick");

    // A7 리셋 다음 클럭 값
    a7_reset_values : assert property (@(posedge clk) disable iff (!out_of_reset)
        rst |=> speed == 0 && speed_valid == 1'b0 && pulse == 1'b0)
        else fail("A7 reset values");

    initial begin : stim_proc
        int unsigned first;
        int unsigned edge_now;
        int unsigned tick_edge;
        int unsigned period_value;
        int unsigned hold_high_before;
        int unsigned hold_low_before;

        //----------------------------------------------------
        // TC1 리셋과 상수
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC1 reset");
        out_of_reset = 1'b1;
        wait_clocks(5);
        check_idle("TC1 idle after reset");
        if (dut.SPEED_NUMERATOR != NUMERATOR)
            fail($sformatf("TC1 numerator %0d expected %0d", dut.SPEED_NUMERATOR, NUMERATOR));
        if (dut.RECIP_Q12 != RECIPROCAL)
            fail($sformatf("TC1 reciprocal %0d expected %0d", dut.RECIP_Q12, RECIPROCAL));
        if (dut.TIMEOUT_CLOCKS != TIMEOUT_CLOCKS)
            fail($sformatf("TC1 timeout clocks %0d expected %0d", dut.TIMEOUT_CLOCKS, TIMEOUT_CLOCKS));
        if (dut_default.SPEED_NUMERATOR != DEFAULT_NUMERATOR)
            fail($sformatf("TC1 default numerator %0d expected %0d", dut_default.SPEED_NUMERATOR, DEFAULT_NUMERATOR));
        if (dut_default.RECIP_Q12 != DEFAULT_RECIPROCAL)
            fail($sformatf("TC1 default reciprocal %0d expected %0d", dut_default.RECIP_Q12, DEFAULT_RECIPROCAL));
        if (dut_default.TIMEOUT_CLOCKS != DEFAULT_TIMEOUT_CLOCKS)
            fail($sformatf("TC1 default timeout clocks %0d expected %0d", dut_default.TIMEOUT_CLOCKS, DEFAULT_TIMEOUT_CLOCKS));
        if (dut_tight.SPEED_NUMERATOR != TIGHT_NUMERATOR || dut_tight.TIMEOUT_CLOCKS != TIGHT_TIMEOUT_CLOCKS)
            fail($sformatf("TC1 timeout 34 numerator %0d timeout clocks %0d", dut_tight.SPEED_NUMERATOR, dut_tight.TIMEOUT_CLOCKS));

        //----------------------------------------------------
        // TC2 펄스 : A를 올린 하강 에지 뒤 둘째 에지 뒤에 한 클럭
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC2 reset");
        encoder_a = 1'b1;
        @(negedge clk);
        if (pulse !== 1'b0) fail("TC2 pulse one edge after A rose");
        @(negedge clk);
        if (pulse !== 1'b1) fail("TC2 no pulse two edges after A rose");
        @(negedge clk);
        if (pulse !== 1'b0) fail("TC2 pulse longer than one clock");
        repeat (20) begin
            @(negedge clk);
            if (pulse !== 1'b0) fail("TC2 pulse while A held high");
        end
        encoder_a = 1'b0;
        repeat (5) begin
            @(negedge clk);
            if (pulse !== 1'b0) fail("TC2 pulse on falling A");
        end

        //----------------------------------------------------
        // TC3 저속 값 없음 : 펄스가 없거나 하나뿐이면 0
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC3 reset");
        first = clock + 10;
        expect_tick(first, 1'b0, 0);
        add_pulse(first + 50);
        expect_tick(first + 150, 1'b0, 0);
        expect_tick(first + 400, 1'b0, 0);
        run_schedule("TC3 no period value", first + 402);

        //----------------------------------------------------
        // TC4 첫 나눗셈 반영 경계 : 둘째 펄스 + 34 에지 tick은 아직 0, + 35는 값
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC4 reset");
        first = clock + 10;
        add_pulse(first);
        add_pulse(first + 200);
        expect_tick(first + 200 + DIVIDE_CLOCKS, 1'b0, 0);
        run_schedule("TC4 tick at second pulse + 34", first + 200 + DIVIDE_CLOCKS + 2);

        apply_reset(RESET_CYCLES, "TC4 reset");
        first = clock + 10;
        add_pulse(first);
        add_pulse(first + 200);
        expect_tick(first + 200 + DIVIDE_CLOCKS + 1, 1'b1, reciprocal_speed(200));
        run_schedule("TC4 tick at second pulse + 35", first + 200 + DIVIDE_CLOCKS + 3);

        //----------------------------------------------------
        // TC5 저속 안정 : 주기 200, 창 1,000클럭
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC5 reset");
        first = clock + 10;
        add_pulse_train(first, 200, 30);
        tick_edge = first + 300;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(200));
        for (int i = 0; i < 5; i++) begin
            tick_edge += 1000;
            expect_tick(tick_edge, 1'b1, reciprocal_speed(200));
        end
        run_schedule("TC5 steady low speed", tick_edge + 2);

        //----------------------------------------------------
        // TC6 1/4 필터 : 펄스 40클럭 뒤마다 tick (창에 펄스 1개라 저속 값)
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC6 reset");
        edge_now = clock + 10;
        add_pulse(edge_now);
        edge_now += 200;
        add_pulse(edge_now);
        period_value = reciprocal_speed(200);                       // 첫 나눗셈은 그대로
        edge_now += 200;
        add_pulse(edge_now);
        period_value = filtered(period_value, reciprocal_speed(200));
        expect_tick(edge_now + 40, 1'b1, period_value);
        for (int i = 0; i < 6; i++) begin
            edge_now += 150;
            add_pulse(edge_now);
            period_value = filtered(period_value, reciprocal_speed(150));
            filter_up++;
            expect_tick(edge_now + 40, 1'b1, period_value);
        end
        for (int i = 0; i < 6; i++) begin
            edge_now += 400;
            add_pulse(edge_now);
            period_value = filtered(period_value, reciprocal_speed(400));
            filter_down++;
            expect_tick(edge_now + 40, 1'b1, period_value);
        end
        run_schedule("TC6 quarter filter", edge_now + 42);

        //----------------------------------------------------
        // TC7 역수 4096 제한 (창 펄스 10개 이하라 저속 값)
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC7 reset");
        first = clock + 10;
        add_pulse_train(first, 56, 40);
        tick_edge = first + 56 + 100;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(56));
        for (int i = 0; i < 5; i++) begin
            tick_edge += 300;
            expect_tick(tick_edge, 1'b1, reciprocal_speed(56));
        end
        run_schedule("TC7 period 56", tick_edge + 2);

        apply_reset(RESET_CYCLES, "TC7 reset");
        first = clock + 10;
        add_pulse_train(first, 55, 40);
        tick_edge = first + 55 + 100;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(55));
        for (int i = 0; i < 5; i++) begin
            tick_edge += 300;
            expect_tick(tick_edge, 1'b1, reciprocal_speed(55));
        end
        run_schedule("TC7 period 55", tick_edge + 2);

        apply_reset(RESET_CYCLES, "TC7 reset");
        first = clock + 10;
        add_pulse_train(first, 20, 120);
        tick_edge = first + 20 + 100;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(20));
        for (int i = 0; i < 9; i++) begin
            tick_edge += 200;
            expect_tick(tick_edge, 1'b1, reciprocal_speed(20));
        end
        run_schedule("TC7 period 20", tick_edge + 2);

        //----------------------------------------------------
        // TC8 고속 경로
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC8 reset");
        first = clock + 10;
        add_pulse_train(first, 60, 100);
        tick_edge = first + 160;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        tick_edge += 1020;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));     // 펄스 17개
        tick_edge += 1020;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        tick_edge += 900;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));     // 펄스 15개
        tick_edge += 900;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        run_schedule("TC8 period 60", tick_edge + 2);

        apply_reset(RESET_CYCLES, "TC8 reset");
        first = clock + 10;
        add_pulse_train(first, 50, 100);
        tick_edge = first + 150;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(50));
        tick_edge += 850;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(50));     // 펄스 17개
        tick_edge += 900;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(50));     // 펄스 18개 : 4096
        tick_edge += 1000;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(50));     // 펄스 20개 : 4096
        tick_edge += 850;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(50));
        run_schedule("TC8 period 50", tick_edge + 2);
        if (full_scale_windows < 2) fail($sformatf("TC8 full scale windows %0d", full_scale_windows));

        //----------------------------------------------------
        // TC9 문턱 사이(11 .. 13)는 직전 선택 유지
        //----------------------------------------------------
        hold_high_before = hold_high;
        hold_low_before  = hold_low;
        apply_reset(RESET_CYCLES, "TC9 reset");
        first = clock + 10;
        add_pulse_train(first, 60, 110);
        tick_edge = first + 160;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        foreach (HOLD_WINDOWS[i]) begin
            tick_edge += HOLD_WINDOWS[i];
            expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        end
        run_schedule("TC9 hysteresis", tick_edge + 2);
        if (hold_high - hold_high_before < 2 || hold_low - hold_low_before < 2)
            fail($sformatf("TC9 holds high %0d low %0d", hold_high - hold_high_before, hold_low - hold_low_before));

        //----------------------------------------------------
        // TC10 시간 초과
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC10 reset");
        first = clock + 10;
        add_pulse_train(first, 200, 3);
        edge_now = first + 400;                                       // 마지막 펄스
        expect_tick(edge_now + 40, 1'b1, reciprocal_speed(200));
        expect_tick(edge_now + TIMEOUT_CLOCKS - 1, 1'b1, reciprocal_speed(200));
        run_schedule("TC10 tick one clock before timeout", edge_now + TIMEOUT_CLOCKS + 1);

        apply_reset(RESET_CYCLES, "TC10 reset");
        first = clock + 10;
        add_pulse_train(first, 200, 3);
        edge_now = first + 400;
        expect_tick(edge_now + 40, 1'b1, reciprocal_speed(200));
        expect_tick(edge_now + TIMEOUT_CLOCKS, 1'b0, 0);
        // 시간 초과 뒤 첫 나눗셈 (주기 12,000)은 필터 없이 반영, 다음은 필터
        edge_now += 12_000;
        add_pulse(edge_now);
        period_value = reciprocal_speed(12_000);
        expect_tick(edge_now + 40, 1'b1, period_value);
        edge_now += 200;
        add_pulse(edge_now);
        period_value = filtered(period_value, reciprocal_speed(200));
        filter_up++;
        expect_tick(edge_now + 40, 1'b1, period_value);
        run_schedule("TC10 timeout and restart", edge_now + 42);

        //----------------------------------------------------
        // TC11 연속 tick
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC11 reset");
        first = clock + 10;
        add_pulse_train(first, 60, 60);
        expect_tick(first + 160, 1'b1, reciprocal_speed(60));
        // 두 클럭 연속 : 둘째 tick 에지에 펄스가 있다(버린 창에 들어간다)
        expect_tick(first + 599, 1'b1, reciprocal_speed(60));
        add_skipped_tick(first + 600);
        tick_edge = first + 600 + 840;                                 // 펄스 14개 : 고속
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        // 매 클럭 tick 여섯 번 : 첫째·셋째·다섯째만 2단계
        tick_edge += 100;
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        add_skipped_tick(tick_edge + 1);
        expect_tick(tick_edge + 2, 1'b1, reciprocal_speed(60));
        add_skipped_tick(tick_edge + 3);
        expect_tick(tick_edge + 4, 1'b1, reciprocal_speed(60));
        add_skipped_tick(tick_edge + 5);
        tick_edge += 5 + 840;                                          // 펄스 14개 : 고속
        expect_tick(tick_edge, 1'b1, reciprocal_speed(60));
        run_schedule("TC11 back-to-back ticks", tick_edge + 2);

        //----------------------------------------------------
        // TC12 tick 에지의 펄스는 그 창에 들어간다
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC12 reset");
        first = clock + 10;
        add_pulse_train(first, 60, 60);
        expect_tick(first + 160, 1'b1, reciprocal_speed(60));
        expect_tick(first + 600, 1'b1, reciprocal_speed(60));          // 펄스 8개 (tick 에지 펄스 포함)
        expect_tick(first + 1440, 1'b1, reciprocal_speed(60));         // 펄스 14개 (tick 에지 펄스 포함)
        expect_tick(first + 2280, 1'b1, reciprocal_speed(60));         // 펄스 14개 (앞 tick 에지 펄스 제외)
        expect_tick(first + 3121, 1'b1, reciprocal_speed(60));         // 펄스 에지 + 1 : 14개
        run_schedule("TC12 pulse on tick edge", first + 3123);

        //----------------------------------------------------
        // TC13 나눗셈 중 리셋
        //----------------------------------------------------
        apply_reset(RESET_CYCLES, "TC13 reset");
        first = clock + 10;
        add_pulse(first);
        add_pulse(first + 200);
        run_schedule("TC13 before reset", first + 200 + 9);
        if (dut.divider_busy !== 1'b1) fail("TC13 guard: divider not busy before reset");
        apply_reset(2, "TC13 reset during division");
        first = clock + 10;
        add_pulse(first);
        add_pulse(first + 300);
        expect_tick(first + 40, 1'b0, 0);                              // 리셋 뒤 첫 펄스 : 나눗셈 없음
        expect_tick(first + 300 + 40, 1'b1, reciprocal_speed(300));
        run_schedule("TC13 after reset", first + 300 + 42);

        //----------------------------------------------------
        // TC14 나눗셈 끝과 시간 초과가 같은 클럭 (dut_tight)
        //----------------------------------------------------
        // 주기 34 : 나눗셈은 펄스 에지 + 34에 끝나고, 그 에지에 시간 초과(33 이상)이며 다음 펄스도 온다.
        apply_reset(RESET_CYCLES, "TC14 reset");
        first = clock + 10;
        add_pulse_train(first, 34, 12);
        for (int k = 2; k <= 10; k++) begin
            tick_edge = first + k * 34 + 10;
            expect_tick(tick_edge, 1'b1, reciprocal_speed(34));
            tight_expect[tick_edge] = 0;
        end
        run_schedule("TC14 period 34", tick_edge + 2);

        // 주기 33 : 시간 초과 없음. 나눗셈 중에 온 펄스는 건너뛰어 두 펄스마다 나눗셈.
        apply_reset(RESET_CYCLES, "TC14 reset");
        first = clock + 10;
        add_pulse_train(first, 33, 12);
        for (int k = 3; k <= 10; k++) begin
            tick_edge = first + k * 33 + 10;
            expect_tick(tick_edge, 1'b1, reciprocal_speed(33));
            tight_expect[tick_edge] = TIGHT_NUMERATOR / 33;
        end
        run_schedule("TC14 period 33", tick_edge + 2);

        $display("TEST PASS tb_encoder_speed_hybrid reset and constants, pulse timing, no period value, first division at pulse + 35, steady low speed, quarter filter up %0d down %0d, reciprocal clamp, high speed, hysteresis, timeout at clock %0d and restart, back-to-back ticks, pulse on tick edge, reset during division, division end in the timeout clock (timeout 34: period 34 gives 0, period 33 gives %0d); speed checks %0d low %0d high %0d hold high %0d hold low %0d zero %0d full scale %0d",
                 filter_up, filter_down, TIMEOUT_CLOCKS, TIGHT_NUMERATOR / 33, speed_checks, low_picks, high_picks, hold_high, hold_low,
                 zero_picks, full_scale_windows);
        $finish;
    end
endmodule : tb_encoder_speed_hybrid
