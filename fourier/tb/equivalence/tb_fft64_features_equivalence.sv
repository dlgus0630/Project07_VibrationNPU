//------------------------------------------------------------
// TB: tb_fft64_features_equivalence
// SystemVerilog(fft64_features), Verilog 참조(fft64_features_ref), VHDL(fft64_features_vhd)에 같은 입력을 넣고
// sample_en, sample_addr, busy, done, features를 비교한다.
// 1단계 리셋 전 : 첫 상승 에지 전에 한 번 비교한다. SystemVerilog와 Verilog 참조는 모든 출력을 비교한다.
//                 VHDL은 상태가 integer라 리셋 전에도 IDLE이어서 sample_en이 0이다(Verilog 참조는 X).
//                 그래서 리셋 전에는 VHDL의 sample_en만 빼고 비교하고 그 값을 기록한다.
// 2단계 무작위 : 입력은 하강 에지에서 바꾸고, 다음 하강 에지에서 모든 출력을 세 판 모두 비교한다(매 클럭).
//               done마다 SystemVerilog와 Verilog 참조의 64개 bin(내부 작업 메모리)도 비교한다.
//               sample_data는 처리를 시작할 때 고른 방식(무작위, ±최대, 작은 진폭, 상수)으로 매 클럭 바꾼다.
// 3단계 함수 : butterfly 포화는 정상 입력으로 닿지 않으므로, 포화·특징 양자화·bit-reverse 함수를
//              SystemVerilog와 Verilog 참조에서 각각 계층 이름으로 불러 무작위·경계값으로 비교한다.
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_fft64_features_equivalence;
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import fft_pkg::*;

    localparam int unsigned CYCLES       = 400_000;
    localparam int unsigned SEED         = 20261207;
    localparam int unsigned RESET_CYCLES = 2;
    localparam int unsigned RST_RANGE    = 4096;   // rst = 1 확률 1/4096 (처리 중 리셋 포함)
    localparam int unsigned START_RANGE  = 8;      // 새 start 확률 1/8
    localparam int unsigned HOLD_RANGE   = 4;      // start를 여러 클럭 유지할 확률 1/4
    localparam int unsigned HOLD_MAX     = 1000;   // 유지 길이 (처리 중 무시되는 start, 연속 처리)
    localparam int unsigned MODES        = 4;      // 0 무작위, 1 ±최대, 2 작은 진폭, 3 상수
    localparam int unsigned SMALL_RANGE  = 256;
    localparam int unsigned FUNCTION_CHECKS = 100_000;
    localparam realtime     CLK_HALF     = 5ns;
    localparam realtime     PRE_RESET    = 1ns;
    localparam int unsigned OUT_W        = 1 + FFT_ADDR_W + 1 + 1 + FEATURE_W;
    localparam int unsigned SAMPLE_EN_BIT = OUT_W - 1;

    logic                  clk         = 1'b0;
    logic                  rst         = 1'b1;
    logic                  start       = 1'b0;
    int16_t                sample_data = '0;

    logic                  sample_en_sv,   sample_en_ref,   sample_en_vhd;
    logic [FFT_ADDR_W-1:0] sample_addr_sv, sample_addr_ref, sample_addr_vhd;
    logic                  busy_sv,        busy_ref,        busy_vhd;
    logic                  done_sv,        done_ref,        done_vhd;
    logic [FEATURE_W-1:0]  features_sv,    features_ref,    features_vhd;
    logic [OUT_W-1:0]      out_sv, out_ref, out_vhd;

    int          seed = SEED;
    int unsigned mode           = 0;
    int16_t      constant_value = '0;
    int unsigned hold_left      = 0;
    int unsigned checks         = 0;
    int unsigned resets         = 0;
    int unsigned resets_busy    = 0;
    int unsigned starts_accepted = 0;
    int unsigned starts_ignored = 0;
    int unsigned back_to_back   = 0;
    int unsigned dones          = 0;
    int unsigned bin_checks     = 0;
    int unsigned bins_at_max    = 0;
    int unsigned bins_at_min    = 0;
    int unsigned features_at_max = 0;
    int unsigned mode_runs [MODES];
    int unsigned half_saturated  = 0;
    logic signed [FFT_SUM_W-1:0] half_input;
    logic [INT32_W-1:0]          feature_input;

    function automatic int unsigned random_below(input int unsigned limit);
        return $unsigned($random(seed)) % limit;
    endfunction

    fft64_features u_sv (
        .clk         (clk),
        .rst         (rst),
        .start       (start),
        .sample_en   (sample_en_sv),
        .sample_addr (sample_addr_sv),
        .sample_data (sample_data),
        .busy        (busy_sv),
        .done        (done_sv),
        .features    (features_sv)
    );

    fft64_features_ref u_ref (
        .clk         (clk),
        .rst         (rst),
        .start       (start),
        .sample_en   (sample_en_ref),
        .sample_addr (sample_addr_ref),
        .sample_data (sample_data),
        .busy        (busy_ref),
        .done        (done_ref),
        .features    (features_ref)
    );

    fft64_features_vhd u_vhd (
        .clk         (clk),
        .rst         (rst),
        .start       (start),
        .sample_en   (sample_en_vhd),
        .sample_addr (sample_addr_vhd),
        .sample_data (sample_data),
        .busy        (busy_vhd),
        .done        (done_vhd),
        .features    (features_vhd)
    );

    assign out_sv  = {sample_en_sv,  sample_addr_sv,  busy_sv,  done_sv,  features_sv};
    assign out_ref = {sample_en_ref, sample_addr_ref, busy_ref, done_ref, features_ref};
    assign out_vhd = {sample_en_vhd, sample_addr_vhd, busy_vhd, done_vhd, features_vhd};

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic report_mismatch(input int unsigned cycle, input string what);
        $display("TEST FAIL tb_fft64_features_equivalence %s cycle %0d at %0t ps", what, cycle, $realtime);
        $display("  sv : en %b addr %0d busy %b done %b features %h", sample_en_sv, sample_addr_sv, busy_sv, done_sv, features_sv);
        $display("  ref: en %b addr %0d busy %b done %b features %h", sample_en_ref, sample_addr_ref, busy_ref, done_ref, features_ref);
        $display("  vhd: en %b addr %0d busy %b done %b features %h", sample_en_vhd, sample_addr_vhd, busy_vhd, done_vhd, features_vhd);
        $finish;
    endtask

    task automatic compare(input int unsigned cycle);
        checks++;
        if (out_sv !== out_ref || out_sv !== out_vhd) report_mismatch(cycle, "outputs");
    endtask

    // done 때 내부 작업 메모리 64개 bin : SystemVerilog와 Verilog 참조
    task automatic compare_bins(input int unsigned cycle);
        for (int k = 0; k < FFT_POINTS; k++) begin
            bin_checks++;
            if (u_sv.bin_re[k] !== u_ref.re[k] || u_sv.bin_im[k] !== u_ref.im[k]) begin
                $display("  bin %0d sv %0d %0d ref %0d %0d", k, u_sv.bin_re[k], u_sv.bin_im[k], u_ref.re[k], u_ref.im[k]);
                report_mismatch(cycle, "internal bins");
            end
            bins_at_max += (u_sv.bin_re[k] == int16_t'(INT16_MAX)) + (u_sv.bin_im[k] == int16_t'(INT16_MAX));
            bins_at_min += (u_sv.bin_re[k] == int16_t'(INT16_MIN)) + (u_sv.bin_im[k] == int16_t'(INT16_MIN));
        end
        for (int k = 0; k < FEATURE_BANDS; k++) begin
            features_at_max += (features_sv[k * INT8_W +: INT8_W] == INT8_W'(INT8_MAX));
        end
    endtask

    function automatic int16_t next_sample();
        case (mode)
            0:       return int16_t'($random(seed));
            1:       return ($random(seed) & 1) ? int16_t'(INT16_MAX) : int16_t'(INT16_MIN);
            2:       return int16_t'(random_below(SMALL_RANGE)) - int16_t'(SMALL_RANGE / 2);
            default: return constant_value;
        endcase
    endfunction

    initial begin : stim_proc
        logic [OUT_W-1:0] pre_reset_mask;

        foreach (mode_runs[k]) mode_runs[k] = 0;

        // 1단계 : 리셋 전
        #PRE_RESET;
        checks++;
        pre_reset_mask = '1;
        pre_reset_mask[SAMPLE_EN_BIT] = 1'b0;
        if (out_sv !== out_ref) report_mismatch(0, "before reset (SystemVerilog vs Verilog reference)");
        if ((out_sv & pre_reset_mask) !== (out_vhd & pre_reset_mask)) report_mismatch(0, "before reset (VHDL)");
        $display("tb_fft64_features_equivalence before first reset: sv=%h ref=%h vhd=%h (VHDL sample_en=%b, integer state starts at IDLE)",
                 out_sv, out_ref, out_vhd, sample_en_vhd);

        repeat (RESET_CYCLES) @(negedge clk);
        compare(0);
        if (out_sv !== '0) report_mismatch(0, "outputs not cleared by reset");

        // 2단계 : 무작위
        for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
            rst = (random_below(RST_RANGE) == 0);
            if (hold_left > 0) begin
                start = 1'b1;
                hold_left--;
            end else if (random_below(START_RANGE) == 0) begin
                start = 1'b1;
                if (random_below(HOLD_RANGE) == 0) hold_left = random_below(HOLD_MAX);
            end else begin
                start = 1'b0;
            end

            resets      += rst;
            resets_busy += (rst && busy_sv);
            if (!rst && start) begin
                if (busy_sv) begin
                    starts_ignored++;
                end else begin
                    starts_accepted++;
                    back_to_back += done_sv;
                    mode = random_below(MODES);
                    constant_value = int16_t'($random(seed));
                    mode_runs[mode]++;
                end
            end
            sample_data = next_sample();
            @(negedge clk);
            compare(cycle);
            if (done_sv) begin
                dones++;
                compare_bins(cycle);
            end
        end

        // 3단계 : 함수 비교
        for (int unsigned n = 0; n < FUNCTION_CHECKS; n++) begin
            // 크기를 고르게 : 32비트 난수를 오른쪽(작은 값) 또는 왼쪽(34비트 끝까지)으로 시프트
            if (random_below(2) == 0) half_input = FFT_SUM_W'(longint'($random(seed)) >>> random_below(INT32_W));
            else                      half_input = FFT_SUM_W'(longint'($random(seed)) <<< random_below(FFT_SUM_W - INT32_W + 1));
            feature_input = $unsigned($random(seed)) >> random_below(INT32_W);
            if (u_sv.saturate_half(half_input) !== u_ref.sat16_half(half_input)) begin
                $display("TEST FAIL tb_fft64_features_equivalence saturate_half(%0d) sv %0d ref %0d",
                         $signed(half_input), $signed(u_sv.saturate_half(half_input)), $signed(u_ref.sat16_half(half_input)));
                $finish;
            end
            if (u_sv.quantize_feature(feature_input) !== u_ref.feature_q(feature_input)) begin
                $display("TEST FAIL tb_fft64_features_equivalence quantize_feature(%0d)", feature_input);
                $finish;
            end
            half_saturated += (u_sv.saturate_half(half_input) == int16_t'(INT16_MAX)) ||
                              (u_sv.saturate_half(half_input) == int16_t'(INT16_MIN));
        end
        for (int unsigned address = 0; address < FFT_POINTS; address++) begin
            if (u_sv.reverse_bits(FFT_ADDR_W'(address)) !== u_ref.reverse6(FFT_ADDR_W'(address))) begin
                $display("TEST FAIL tb_fft64_features_equivalence reverse_bits(%0d)", address);
                $finish;
            end
        end

        if (resets_busy == 0 || starts_ignored == 0 || back_to_back == 0 || features_at_max == 0 ||
            half_saturated == 0 || half_saturated == FUNCTION_CHECKS ||
            mode_runs[0] == 0 || mode_runs[1] == 0 || mode_runs[2] == 0 || mode_runs[3] == 0) begin
            $display("TEST FAIL tb_fft64_features_equivalence coverage: reset in busy %0d, ignored start %0d, back-to-back %0d, features 127 %0d, saturated function inputs %0d of %0d, modes %0d %0d %0d %0d",
                     resets_busy, starts_ignored, back_to_back, features_at_max, half_saturated, FUNCTION_CHECKS,
                     mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3]);
            $finish;
        end
        $display("TEST PASS tb_fft64_features_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles), SV and Verilog reference bins equal at %0d bin checks, functions equal at %0d inputs (%0d saturated) and 64 bit-reverse addresses; %0d starts (modes %0d/%0d/%0d/%0d), %0d done, %0d back-to-back, %0d ignored starts, %0d resets (%0d during busy), bins at 32767 %0d / -32768 %0d, features 127 %0d",
                 checks, CYCLES, bin_checks, FUNCTION_CHECKS, half_saturated, starts_accepted,
                 mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3],
                 dones, back_to_back, starts_ignored, resets, resets_busy, bins_at_max, bins_at_min, features_at_max);
        $finish;
    end

endmodule : tb_fft64_features_equivalence
