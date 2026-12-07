//------------------------------------------------------------
// TB: tb_fft64_features (단위 시험, DUT : fourier/rtl/accel/fft64_features.sv)
// TC1 reset : 리셋 뒤 출력 0
// TC2 Golden : data/samples.mem 20개 프레임 → 64개 bin 전체(fft_re.mem, fft_im.mem)와 특징(features.mem)
//              매 프레임 BRAM 읽기 주소 0 .. 63 순서, 정확히 800클럭째 done, done 때 busy = 0
// TC3 처리 중 start : 무시한다(결과와 처리 시간 그대로)
// TC4 연속 처리 : start를 계속 1로 두면 done 다음 클럭에 다음 처리를 시작한다
// TC5 처리 중 리셋 : 출력이 0이 되고 done이 나오지 않으며, 다음 start는 정상 처리한다
// TC6 모델 비교 : 극단·무작위 프레임을 TB 정수 모델(bin 64개, 특징)과 비교하고 포화 분기 실행 횟수를 센다
// TC7 방어 분기 : butterfly 포화는 정상 입력으로 닿지 않으므로(각 단 /2, |twiddle| < 1) 포화 함수와
//                 특징 양자화 함수를 계층 이름으로 직접 불러 경계값을 확인한다
// SVA A1 done은 한 클럭, A2 done이면 busy = 0, A3 busy는 올라간 뒤 정확히 800클럭 유지, A4 sample_en은 busy 중에만
// 원래 위치 : FFT 검사는 reference/verilog_2026-09/tb/tb_fft_npu.v(bin 전체), fourier/tb_vhdl/tb_fft_npu_vhdl.sv,
//             tb_fft_npu_native_vhdl.vhd(특징)에 NPU와 묶여 있었다. 대응은 docs/tb_migration_map.md
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_fft64_features;
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import fft_pkg::*;

    localparam realtime     CLK_HALF      = 5ns;
    localparam realtime     TIMEOUT       = 50ms;
    localparam int unsigned GOLDEN_CASES  = 20;
    localparam int unsigned RESET_CYCLES  = 4;
    localparam int unsigned RANDOM_FRAMES = 200;
    localparam int unsigned SEED          = 20261207;
    localparam int unsigned BUSY_START_AT = 300;     // TC3 : start를 넣는 처리 중 클럭 (butterfly 구간)
    localparam int unsigned RESET_AT      = 500;     // TC5 : 리셋을 넣는 처리 중 클럭 (butterfly 구간)
    localparam int unsigned IDLE_CHECK    = 900;     // TC5 : 리셋 뒤 done이 없는지 보는 클럭 수
    localparam int unsigned MIN_DONES     = 2;
    localparam int unsigned EXTREME_KINDS = 8;
    // TC7 경계값 : 2 × 32767 부근, 2 × (-32768) 부근, 34비트 끝값, 0과 -1
    localparam logic signed [FFT_SUM_W-1:0] HALF_CASES [10] = '{
        34'sd65534, 34'sd65535, 34'sd65536, 34'sd65537,
        -34'sd65536, -34'sd65537, -34'sd65538,
        34'sh1_FFFF_FFFF, 34'sh2_0000_0000, 34'sd0     // 34비트 최대, 최소(-2^33), 0
    };
    // 특징 경계값 : >> 5가 127이 되는 끝(4095)과 128(4096), 작은 값, 32비트 끝값
    localparam logic [INT32_W-1:0] FEATURE_CASES [8] = '{
        32'd0, 32'd31, 32'd32, 32'd4064, 32'd4095, 32'd4096, 32'h8000_0000, 32'hFFFF_FFFF
    };

    logic                  clk         = 1'b0;
    logic                  rst         = 1'b1;
    logic                  start       = 1'b0;
    logic                  sample_en;
    logic [FFT_ADDR_W-1:0] sample_addr;
    int16_t                sample_data = '0;
    logic                  busy;
    logic                  done;
    logic [FEATURE_W-1:0]  features;

    // Golden 자료와 모델이 읽는 twiddle (DUT와 따로 읽는다)
    logic [INT16_W-1:0] golden_samples  [GOLDEN_CASES * FFT_POINTS];
    logic [INT16_W-1:0] golden_re       [GOLDEN_CASES * FFT_POINTS];
    logic [INT16_W-1:0] golden_im       [GOLDEN_CASES * FFT_POINTS];
    logic [INT8_W-1:0]  golden_features [GOLDEN_CASES * FEATURE_BANDS];
    int16_t             model_tw_re     [FFT_TWIDDLES];
    int16_t             model_tw_im     [FFT_TWIDDLES];

    // BRAM 모델 : sample_en 다음 클럭에 sample_data
    int16_t      frame [FFT_POINTS];
    int unsigned reads_in_run = 0;

    int          seed = SEED;
    int unsigned dones            = 0;
    int unsigned busy_runs        = 0;
    int unsigned butterfly_high   = 0;
    int unsigned butterfly_low    = 0;
    int unsigned butterfly_passed = 0;
    int unsigned feature_high     = 0;
    int unsigned feature_passed   = 0;

    fft64_features dut (
        .clk         (clk),
        .rst         (rst),
        .start       (start),
        .sample_en   (sample_en),
        .sample_addr (sample_addr),
        .sample_data (sample_data),
        .busy        (busy),
        .done        (done),
        .features    (features)
    );

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic fail(input string message);
        $display("TEST FAIL tb_fft64_features %s at %0t ps", message, $realtime);
        $finish;
    endtask

    // BRAM 모델과 읽기 순서 확인 : 한 번 처리에서 주소 0 .. 63을 차례로 읽는다
    always @(posedge clk) begin : bram_model_proc
        if (sample_en) begin
            sample_data <= frame[sample_addr];
            if (sample_addr !== reads_in_run[FFT_ADDR_W-1:0] || reads_in_run >= FFT_POINTS) begin
                fail($sformatf("BRAM read order: address %0d at read %0d", sample_addr, reads_in_run));
            end
            reads_in_run++;
        end
    end

    a_done_pulse : assert property (@(posedge clk) done |=> !done)
        else fail("A1 done longer than one clock");
    a_done_idle : assert property (@(posedge clk) done |-> !busy)
        else fail("A2 done while busy");
    a_busy_length : assert property (@(posedge clk) disable iff (rst)
                                     $rose(busy) |-> busy [*FFT_LATENCY] ##1 !busy)
        else fail("A3 busy length");
    a_sample_in_busy : assert property (@(posedge clk) sample_en |-> busy)
        else fail("A4 sample_en outside busy");

    always @(posedge clk) begin : assertion_count_proc
        dones     += done;
        busy_runs += $rose(busy);
    end

    //------------------------------------------------------------
    // TB 정수 모델 : 단·group·쌍을 정수 반복문으로 계산한다 (폭 확장 대신 int·longint 연산)
    //------------------------------------------------------------
    function automatic int model_reverse(input int value);
        int reversed = 0;
        for (int bit_id = 0; bit_id < FFT_ADDR_W; bit_id++) begin
            if (value & (1 << bit_id)) reversed |= 1 << (FFT_ADDR_W - 1 - bit_id);
        end
        return reversed;
    endfunction

    function automatic int model_half(input longint value);
        longint halved;
        halved = value >>> 1;                              // 내림 (산술 시프트)
        if (halved > INT16_MAX) begin
            butterfly_high++;
            return INT16_MAX;
        end
        if (halved < INT16_MIN) begin
            butterfly_low++;
            return INT16_MIN;
        end
        butterfly_passed++;
        return int'(halved);
    endfunction

    // TC7 기대값 : 내림 /2 뒤 INT16 범위로 자른다 / >> 5 뒤 127로 자른다
    function automatic int16_t expected_half(input logic signed [FFT_SUM_W-1:0] value);
        longint halved;
        halved = longint'(value) >>> 1;
        return (halved > INT16_MAX) ? int16_t'(INT16_MAX) : (halved < INT16_MIN) ? int16_t'(INT16_MIN) : int16_t'(halved);
    endfunction

    function automatic logic [INT8_W-1:0] expected_feature(input logic [INT32_W-1:0] value);
        return ((value >> FEATURE_SHIFT) > INT8_MAX) ? INT8_W'(INT8_MAX) : INT8_W'(value >> FEATURE_SHIFT);
    endfunction

    task automatic fft_model(input  int16_t               in_frame [FFT_POINTS],
                             output int                   out_re   [FFT_POINTS],
                             output int                   out_im   [FFT_POINTS],
                             output logic [FEATURE_W-1:0] out_features);
        int     span_value;
        int     half_value;
        int     upper;
        int     lower;
        int     twiddle;
        int     a_re;
        int     a_im;
        longint rotated_re_value;
        longint rotated_im_value;
        longint band_total [FEATURE_BANDS];
        int     band_id;
        for (int n = 0; n < FFT_POINTS; n++) begin
            out_re[model_reverse(n)] = in_frame[n];
            out_im[model_reverse(n)] = 0;
        end
        for (int stage_id = 1; stage_id <= FFT_STAGES; stage_id++) begin
            span_value = 1 << stage_id;
            half_value = span_value / 2;
            for (int group = 0; group < FFT_POINTS; group += span_value) begin
                for (int pair = 0; pair < half_value; pair++) begin
                    upper   = group + pair;
                    lower   = upper + half_value;
                    twiddle = pair * (FFT_POINTS / span_value);
                    rotated_re_value = (longint'(out_re[lower]) * model_tw_re[twiddle]
                                      - longint'(out_im[lower]) * model_tw_im[twiddle]) >>> TWIDDLE_FRAC;
                    rotated_im_value = (longint'(out_re[lower]) * model_tw_im[twiddle]
                                      + longint'(out_im[lower]) * model_tw_re[twiddle]) >>> TWIDDLE_FRAC;
                    a_re = out_re[upper];
                    a_im = out_im[upper];
                    out_re[upper] = model_half(a_re + rotated_re_value);
                    out_im[upper] = model_half(a_im + rotated_im_value);
                    out_re[lower] = model_half(a_re - rotated_re_value);
                    out_im[lower] = model_half(a_im - rotated_im_value);
                end
            end
        end
        foreach (band_total[k]) band_total[k] = 0;
        for (int bin = FEATURE_FIRST_BIN; bin <= FEATURE_LAST_BIN; bin++) begin
            band_id = (bin <= BAND0_LAST_BIN) ? 0 : (bin <= BAND1_LAST_BIN) ? 1 : (bin <= BAND2_LAST_BIN) ? 2 : 3;
            band_total[band_id] += (out_re[bin] < 0 ? -out_re[bin] : out_re[bin])
                                 + (out_im[bin] < 0 ? -out_im[bin] : out_im[bin]);
        end
        for (int k = 0; k < FEATURE_BANDS; k++) begin
            if ((band_total[k] >> FEATURE_SHIFT) > INT8_MAX) begin
                feature_high++;
                out_features[k * INT8_W +: INT8_W] = INT8_MAX;
            end else begin
                feature_passed++;
                out_features[k * INT8_W +: INT8_W] = band_total[k] >> FEATURE_SHIFT;
            end
        end
    endtask

    //------------------------------------------------------------
    // 한 번 처리 : 하강 에지에서 start를 한 클럭 주고 정확히 FFT_LATENCY 클럭째 done을 확인한다
    //------------------------------------------------------------
    task automatic run_once(input string label);
        reads_in_run = 0;
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        if (busy !== 1'b1) fail($sformatf("%s start not accepted", label));
        for (int unsigned clock = 1; clock < FFT_LATENCY; clock++) begin
            @(negedge clk);
            if (done !== 1'b0) fail($sformatf("%s done too early at clock %0d", label, clock));
        end
        @(negedge clk);
        if (done !== 1'b1) fail($sformatf("%s done not at clock %0d", label, FFT_LATENCY));
        if (busy !== 1'b0) fail($sformatf("%s busy at done", label));
        if (reads_in_run != FFT_POINTS) fail($sformatf("%s read %0d samples", label, reads_in_run));
    endtask

    task automatic check_bins(input int expected_re [FFT_POINTS], input int expected_im [FFT_POINTS],
                              input string label);
        for (int k = 0; k < FFT_POINTS; k++) begin
            if (dut.bin_re[k] !== int16_t'(expected_re[k]) || dut.bin_im[k] !== int16_t'(expected_im[k])) begin
                fail($sformatf("%s bin %0d got %0d %0d expected %0d %0d", label, k,
                               dut.bin_re[k], dut.bin_im[k], expected_re[k], expected_im[k]));
            end
        end
    endtask

    task automatic check_model(input string label);
        int                   expected_re [FFT_POINTS];
        int                   expected_im [FFT_POINTS];
        logic [FEATURE_W-1:0] expected_features;
        fft_model(frame, expected_re, expected_im, expected_features);
        run_once(label);
        check_bins(expected_re, expected_im, label);
        if (features !== expected_features)
            fail($sformatf("%s features %h expected %h", label, features, expected_features));
    endtask

    task automatic load_golden(input int unsigned case_id);
        for (int n = 0; n < FFT_POINTS; n++) frame[n] = golden_samples[case_id * FFT_POINTS + n];
    endtask

    // 극단 프레임 : 상수 최대·최소, ±교대 두 가지, 주기 4 사각파, 임펄스, 최대 진폭 bin 32, 무작위 ±최대
    task automatic load_extreme(input int unsigned kind);
        for (int n = 0; n < FFT_POINTS; n++) begin
            case (kind)
                0:       frame[n] = int16_t'(INT16_MAX);
                1:       frame[n] = int16_t'(INT16_MIN);
                2:       frame[n] = (n % 2) ? int16_t'(INT16_MAX) : int16_t'(INT16_MIN);
                3:       frame[n] = (n % 2) ? int16_t'(INT16_MIN) : int16_t'(INT16_MAX);
                4:       frame[n] = ((n / 2) % 2) ? int16_t'(INT16_MIN) : int16_t'(INT16_MAX);
                5:       frame[n] = (n == 0) ? int16_t'(INT16_MIN) : '0;
                6:       frame[n] = (n % 2) ? int16_t'(INT16_MIN) : '0;
                default: frame[n] = ($random(seed) & 1) ? int16_t'(INT16_MAX) : int16_t'(INT16_MIN);
            endcase
        end
    endtask

    initial begin : stim_proc
        int                   golden_bins_re [FFT_POINTS];
        int                   golden_bins_im [FFT_POINTS];
        int                   model_re [FFT_POINTS];
        int                   model_im [FFT_POINTS];
        logic [FEATURE_W-1:0] model_features;
        logic [FEATURE_W-1:0] golden_feature_word;

        $readmemh("samples.mem", golden_samples);
        $readmemh("fft_re.mem", golden_re);
        $readmemh("fft_im.mem", golden_im);
        $readmemh("features.mem", golden_features);
        $readmemh(FFT_TW_RE_FILE, model_tw_re);
        $readmemh(FFT_TW_IM_FILE, model_tw_im);
        foreach (golden_samples[k])
            if ($isunknown({golden_samples[k], golden_re[k], golden_im[k]})) fail("missing Golden FFT vector");
        foreach (golden_features[k]) if ($isunknown(golden_features[k])) fail("missing Golden feature");

        // TC1
        repeat (RESET_CYCLES) @(negedge clk);
        if ({sample_en, sample_addr, busy, done, features} !== '0) fail("TC1 outputs after reset");
        rst = 1'b0;

        // TC2 : Golden 20개 프레임
        for (int unsigned case_id = 0; case_id < GOLDEN_CASES; case_id++) begin
            load_golden(case_id);
            run_once($sformatf("TC2 case %0d", case_id));
            for (int k = 0; k < FFT_POINTS; k++) begin
                golden_bins_re[k] = int16_t'(golden_re[case_id * FFT_POINTS + k]);
                golden_bins_im[k] = int16_t'(golden_im[case_id * FFT_POINTS + k]);
            end
            check_bins(golden_bins_re, golden_bins_im, $sformatf("TC2 case %0d", case_id));
            for (int k = 0; k < FEATURE_BANDS; k++)
                golden_feature_word[k * INT8_W +: INT8_W] = golden_features[case_id * FEATURE_BANDS + k];
            if (features !== golden_feature_word) fail($sformatf("TC2 case %0d features", case_id));
            // 모델도 Golden과 같아야 모델 비교(TC6)를 믿을 수 있다
            fft_model(frame, model_re, model_im, model_features);
            if (model_re != golden_bins_re || model_im != golden_bins_im || model_features !== golden_feature_word)
                fail($sformatf("TC2 case %0d TB model differs from Golden", case_id));
        end

        // TC3 : 처리 중 start
        load_golden(0);
        reads_in_run = 0;
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        repeat (BUSY_START_AT - 1) @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        repeat (FFT_LATENCY - BUSY_START_AT - 1) @(negedge clk);
        if (done !== 1'b0) fail("TC3 done too early");
        @(negedge clk);
        if (done !== 1'b1) fail("TC3 start during busy restarted the FFT");
        for (int k = 0; k < FEATURE_BANDS; k++)
            golden_feature_word[k * INT8_W +: INT8_W] = golden_features[k];
        if (features !== golden_feature_word) fail("TC3 features changed by start during busy");

        // TC4 : start를 계속 1로 둔 연속 처리
        reads_in_run = 0;
        start = 1'b1;
        @(negedge clk);
        repeat (FFT_LATENCY) @(negedge clk);
        if (done !== 1'b1) fail("TC4 first done");
        reads_in_run = 0;
        @(negedge clk);
        if (busy !== 1'b1 || done !== 1'b0) fail("TC4 next run did not start after done");
        start = 1'b0;
        repeat (FFT_LATENCY) @(negedge clk);
        if (done !== 1'b1 || features !== golden_feature_word) fail("TC4 second result");

        // TC5 : 처리 중 리셋
        reads_in_run = 0;
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        repeat (RESET_AT - 1) @(negedge clk);
        rst = 1'b1;
        @(negedge clk);
        rst = 1'b0;
        if ({sample_en, sample_addr, busy, done, features} !== '0) fail("TC5 outputs after reset during busy");
        repeat (IDLE_CHECK) begin
            @(negedge clk);
            if (busy !== 1'b0 || done !== 1'b0 || sample_en !== 1'b0) fail("TC5 FFT continued after reset");
        end
        check_model("TC5 restart");

        // TC6 : 극단 프레임과 무작위 프레임
        for (int unsigned kind = 0; kind < EXTREME_KINDS; kind++) begin
            load_extreme(kind);
            check_model($sformatf("TC6 extreme %0d", kind));
        end
        for (int unsigned frame_id = 0; frame_id < RANDOM_FRAMES; frame_id++) begin
            for (int n = 0; n < FFT_POINTS; n++) frame[n] = int16_t'($random(seed));
            check_model($sformatf("TC6 random %0d", frame_id));
        end
        for (int unsigned frame_id = 0; frame_id < RANDOM_FRAMES; frame_id++) begin
            load_extreme(EXTREME_KINDS - 1);
            check_model($sformatf("TC6 random full-scale %0d", frame_id));
        end

        // TC7 : 방어 분기 (함수 직접 호출)
        foreach (HALF_CASES[k]) begin
            if (dut.saturate_half(HALF_CASES[k]) !== expected_half(HALF_CASES[k]))
                fail($sformatf("TC7 saturate_half(%0d) = %0d expected %0d", $signed(HALF_CASES[k]),
                               $signed(dut.saturate_half(HALF_CASES[k])), $signed(expected_half(HALF_CASES[k]))));
        end
        foreach (FEATURE_CASES[k]) begin
            if (dut.quantize_feature(FEATURE_CASES[k]) !== expected_feature(FEATURE_CASES[k]))
                fail($sformatf("TC7 quantize_feature(%0d)", FEATURE_CASES[k]));
        end

        if (dones < MIN_DONES || busy_runs < MIN_DONES) fail("SVA was not exercised");
        $display("TEST PASS tb_fft64_features reset, 20 Golden frames (all bins and features), BRAM read order, %0d cycles, start during busy, back-to-back, reset during busy, %0d model frames; butterfly high %0d low %0d pass %0d, feature 127 %0d pass %0d; saturation functions %0d + %0d boundary values; SVA done %0d busy runs %0d",
                 FFT_LATENCY, EXTREME_KINDS + 2 * RANDOM_FRAMES + 1, butterfly_high, butterfly_low, butterfly_passed,
                 feature_high, feature_passed, $size(HALF_CASES), $size(FEATURE_CASES), dones, busy_runs);
        $finish;
    end

    initial begin : timeout_proc
        #TIMEOUT;
        fail("timeout");
    end

endmodule : tb_fft64_features
