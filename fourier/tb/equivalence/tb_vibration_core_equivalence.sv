//------------------------------------------------------------
// TB: tb_vibration_core_equivalence
// SystemVerilog(vibration_core), Verilog 참조(vibration_core_ref), VHDL(vibration_core_vhd)에 같은 입력을 넣고
// 출력 12개(busy, done, cycles, npu_cycles, features, hidden, logits, class_id, bram_en, bram_we, bram_addr, bram_wdata)를 비교한다.
// 1단계 리셋 전 : SystemVerilog와 Verilog 참조는 모든 출력을 비교한다. VHDL은 상태가 integer라 리셋 전에도 IDLE이어서
//                 BRAM 포트 출력(bram_en, bram_we, bram_addr, bram_wdata)이 X가 아닌 값이다. 리셋 전에는 이 넷을 빼고 비교하고 기록한다.
// 2단계 무작위 : 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 출력을 세 판 모두 비교한다(매 클럭).
//               bram_rdata는 처리를 시작할 때 고른 방식(무작위, 하위 16비트 ±최대, 작은 진폭, 상수)으로 매 클럭 바꾼다.
//               상위 16비트도 무작위로 넣어 세 판 모두 무시하는지 본다.
//               리셋은 FFT 구간에서는 드물게, NPU·결과 기록 구간에서는 자주 넣어 단계마다 처리 중 리셋을 만든다.
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_vibration_core_equivalence;
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import fft_pkg::*;
    import npu_pkg::*;
    import core_pkg::*;

    localparam int unsigned CYCLES          = 400_000;
    localparam int unsigned SEED            = 20261207;
    localparam int unsigned RESET_CYCLES    = 2;
    localparam int unsigned RST_RANGE_FFT   = 8192;
    localparam int unsigned RST_RANGE_LATE  = 48;     // NPU·결과 기록 구간
    localparam int unsigned START_RANGE     = 8;
    localparam int unsigned HOLD_RANGE      = 4;
    localparam int unsigned HOLD_MAX        = 1000;
    localparam int unsigned MODES           = 4;
    localparam int unsigned SMALL_RANGE     = 256;
    localparam realtime     CLK_HALF        = 5ns;
    localparam realtime     PRE_RESET       = 1ns;
    localparam int unsigned BRAM_OUT_W      = 1 + BRAM_WE_W + BRAM_ADDR_W + BRAM_DATA_W;
    localparam int unsigned OUT_W           = 2 + CORE_CYCLES_W + NPU_CYCLES_W + FEATURE_W + NPU_HIDDEN_W
                                            + NPU_LOGITS_W + 1 + BRAM_OUT_W;

    logic                     clk        = 1'b0;
    logic                     rst        = 1'b1;
    logic                     start      = 1'b0;
    logic [BRAM_DATA_W-1:0]   bram_rdata = '0;

    logic                     busy_sv, busy_ref, busy_vhd;
    logic                     done_sv, done_ref, done_vhd;
    logic [CORE_CYCLES_W-1:0] cycles_sv, cycles_ref, cycles_vhd;
    logic [NPU_CYCLES_W-1:0]  npu_cycles_sv, npu_cycles_ref, npu_cycles_vhd;
    logic [FEATURE_W-1:0]     features_sv, features_ref, features_vhd;
    logic [NPU_HIDDEN_W-1:0]  hidden_sv, hidden_ref, hidden_vhd;
    logic [NPU_LOGITS_W-1:0]  logits_sv, logits_ref, logits_vhd;
    logic                     class_sv, class_ref, class_vhd;
    logic                     bram_en_sv, bram_en_ref, bram_en_vhd;
    logic [BRAM_WE_W-1:0]     bram_we_sv, bram_we_ref, bram_we_vhd;
    logic [BRAM_ADDR_W-1:0]   bram_addr_sv, bram_addr_ref, bram_addr_vhd;
    logic [BRAM_DATA_W-1:0]   bram_wdata_sv, bram_wdata_ref, bram_wdata_vhd;
    logic [OUT_W-1:0]         out_sv, out_ref, out_vhd;

    int          seed = SEED;
    int unsigned mode            = 0;
    logic [BRAM_DATA_W-1:0] constant_word = '0;
    int unsigned hold_left       = 0;
    int unsigned checks          = 0;
    int unsigned resets          = 0;
    int unsigned resets_fft      = 0;
    int unsigned resets_npu      = 0;
    int unsigned resets_store    = 0;
    int unsigned starts_accepted = 0;
    int unsigned starts_ignored  = 0;
    int unsigned back_to_back    = 0;
    int unsigned dones           = 0;
    int unsigned result_writes   = 0;
    int unsigned class_one       = 0;
    int unsigned mode_runs [MODES];

    function automatic int unsigned random_below(input int unsigned limit);
        return $unsigned($random(seed)) % limit;
    endfunction

    vibration_core u_sv (
        .clk (clk), .rst (rst), .start (start),
        .busy (busy_sv), .done (done_sv), .cycles (cycles_sv), .npu_cycles (npu_cycles_sv),
        .features (features_sv), .hidden (hidden_sv), .logits (logits_sv), .class_id (class_sv),
        .bram_en (bram_en_sv), .bram_we (bram_we_sv), .bram_addr (bram_addr_sv),
        .bram_wdata (bram_wdata_sv), .bram_rdata (bram_rdata)
    );

    vibration_core_ref u_ref (
        .clk (clk), .rst (rst), .start (start),
        .busy (busy_ref), .done (done_ref), .cycles (cycles_ref), .npu_cycles (npu_cycles_ref),
        .features (features_ref), .hidden (hidden_ref), .logits (logits_ref), .class_id (class_ref),
        .bram_en (bram_en_ref), .bram_we (bram_we_ref), .bram_addr (bram_addr_ref),
        .bram_wdata (bram_wdata_ref), .bram_rdata (bram_rdata)
    );

    vibration_core_vhd u_vhd (
        .clk (clk), .rst (rst), .start (start),
        .busy (busy_vhd), .done (done_vhd), .cycles (cycles_vhd), .npu_cycles (npu_cycles_vhd),
        .features (features_vhd), .hidden (hidden_vhd), .logits (logits_vhd), .class_id (class_vhd),
        .bram_en (bram_en_vhd), .bram_we (bram_we_vhd), .bram_addr (bram_addr_vhd),
        .bram_wdata (bram_wdata_vhd), .bram_rdata (bram_rdata)
    );

    assign out_sv  = {busy_sv, done_sv, cycles_sv, npu_cycles_sv, features_sv, hidden_sv, logits_sv, class_sv,
                      bram_en_sv, bram_we_sv, bram_addr_sv, bram_wdata_sv};
    assign out_ref = {busy_ref, done_ref, cycles_ref, npu_cycles_ref, features_ref, hidden_ref, logits_ref, class_ref,
                      bram_en_ref, bram_we_ref, bram_addr_ref, bram_wdata_ref};
    assign out_vhd = {busy_vhd, done_vhd, cycles_vhd, npu_cycles_vhd, features_vhd, hidden_vhd, logits_vhd, class_vhd,
                      bram_en_vhd, bram_we_vhd, bram_addr_vhd, bram_wdata_vhd};

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic report_mismatch(input int unsigned cycle, input string what);
        $display("TEST FAIL tb_vibration_core_equivalence %s cycle %0d at %0t ps", what, cycle, $realtime);
        $display("  sv : busy %b done %b cycles %0d npu %0d feat %h hid %h log %h cls %b en %b we %h addr %0d wdata %h",
                 busy_sv, done_sv, cycles_sv, npu_cycles_sv, features_sv, hidden_sv, logits_sv, class_sv,
                 bram_en_sv, bram_we_sv, bram_addr_sv, bram_wdata_sv);
        $display("  ref: busy %b done %b cycles %0d npu %0d feat %h hid %h log %h cls %b en %b we %h addr %0d wdata %h",
                 busy_ref, done_ref, cycles_ref, npu_cycles_ref, features_ref, hidden_ref, logits_ref, class_ref,
                 bram_en_ref, bram_we_ref, bram_addr_ref, bram_wdata_ref);
        $display("  vhd: busy %b done %b cycles %0d npu %0d feat %h hid %h log %h cls %b en %b we %h addr %0d wdata %h",
                 busy_vhd, done_vhd, cycles_vhd, npu_cycles_vhd, features_vhd, hidden_vhd, logits_vhd, class_vhd,
                 bram_en_vhd, bram_we_vhd, bram_addr_vhd, bram_wdata_vhd);
        $finish;
    endtask

    task automatic compare(input int unsigned cycle);
        checks++;
        if (out_sv !== out_ref || out_sv !== out_vhd) report_mismatch(cycle, "outputs");
    endtask

    function automatic logic [BRAM_DATA_W-1:0] next_word();
        logic [INT16_W-1:0] upper;
        upper = INT16_W'($random(seed));
        case (mode)
            0:       return {upper, INT16_W'($random(seed))};
            1:       return {upper, ($random(seed) & 1) ? INT16_W'(INT16_MAX) : INT16_W'(INT16_MIN)};
            2:       return {upper, INT16_W'(int'(random_below(SMALL_RANGE)) - int'(SMALL_RANGE / 2))};
            default: return constant_word;
        endcase
    endfunction

    initial begin : stim_proc
        logic [OUT_W-1:0] pre_reset_mask;
        logic             late_phase;

        foreach (mode_runs[k]) mode_runs[k] = 0;

        // 1단계 : 리셋 전
        // Verilog 참조의 bram_wdata는 always @(*)라 입력이 바뀌기 전에는 한 번도 계산되지 않아 32비트 모두 X다.
        // SystemVerilog always_comb는 시각 0에 한 번 계산되므로(IEEE 1800-2017 9.2.2.2.2) else 갈래 값 0000000X가 된다.
        // 시뮬레이터의 시각 0 평가 차이일 뿐이므로 리셋 전에는 bram_wdata만 빼고 비교하고 값을 기록한다.
        #PRE_RESET;
        checks++;
        pre_reset_mask = '1;
        pre_reset_mask[BRAM_DATA_W-1:0] = '0;
        if ((out_sv & pre_reset_mask) !== (out_ref & pre_reset_mask))
            report_mismatch(0, "before reset (SystemVerilog vs Verilog reference)");
        pre_reset_mask[BRAM_OUT_W-1:0] = '0;
        if ((out_sv & pre_reset_mask) !== (out_vhd & pre_reset_mask)) report_mismatch(0, "before reset (VHDL)");
        $display("tb_vibration_core_equivalence before first reset: bram_wdata sv=%h ref=%h (always_comb evaluates at time 0, always @(*) does not); BRAM port sv=%h ref=%h vhd=%h (VHDL integer state starts at IDLE); other outputs all equal",
                 bram_wdata_sv, bram_wdata_ref, out_sv[BRAM_OUT_W-1:0], out_ref[BRAM_OUT_W-1:0], out_vhd[BRAM_OUT_W-1:0]);

        repeat (RESET_CYCLES) @(negedge clk);
        compare(0);

        // 2단계 : 무작위
        for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
            late_phase = (u_sv.state == CORE_NSTART || u_sv.state == CORE_NWAIT || u_sv.state == CORE_STORE);
            rst = (random_below(late_phase ? RST_RANGE_LATE : RST_RANGE_FFT) == 0);
            if (hold_left > 0) begin
                start = 1'b1;
                hold_left--;
            end else if (random_below(START_RANGE) == 0) begin
                start = 1'b1;
                if (random_below(HOLD_RANGE) == 0) hold_left = random_below(HOLD_MAX);
            end else begin
                start = 1'b0;
            end

            resets += rst;
            if (rst && busy_sv) begin
                if (u_sv.state == CORE_STORE)    resets_store++;
                else if (late_phase)             resets_npu++;
                else                             resets_fft++;
            end
            if (!rst && start) begin
                if (busy_sv) begin
                    starts_ignored++;
                end else begin
                    starts_accepted++;
                    back_to_back += done_sv;
                    mode = random_below(MODES);
                    constant_word = $random(seed);
                    mode_runs[mode]++;
                end
            end
            bram_rdata = next_word();
            @(negedge clk);
            compare(cycle);
            result_writes += (bram_we_sv == '1);
            if (done_sv) begin
                dones++;
                class_one += class_sv;
            end
        end

        if (resets_fft == 0 || resets_npu == 0 || resets_store == 0 || starts_ignored == 0 || back_to_back == 0 ||
            class_one == 0 || class_one == dones ||
            mode_runs[0] == 0 || mode_runs[1] == 0 || mode_runs[2] == 0 || mode_runs[3] == 0) begin
            $display("TEST FAIL tb_vibration_core_equivalence coverage: resets FFT %0d NPU %0d store %0d, ignored start %0d, back-to-back %0d, class 1 %0d of %0d, modes %0d %0d %0d %0d",
                     resets_fft, resets_npu, resets_store, starts_ignored, back_to_back, class_one, dones,
                     mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3]);
            $finish;
        end
        $display("TEST PASS tb_vibration_core_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles); %0d starts (modes %0d/%0d/%0d/%0d), %0d done, %0d result writes, %0d back-to-back, %0d ignored starts, %0d resets (during FFT %0d, NPU %0d, store %0d), class 1 %0d",
                 checks, CYCLES, starts_accepted, mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3],
                 dones, result_writes, back_to_back, starts_ignored, resets, resets_fft, resets_npu, resets_store, class_one);
        $finish;
    end

endmodule : tb_vibration_core_equivalence
