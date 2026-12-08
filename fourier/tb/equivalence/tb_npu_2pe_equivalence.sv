//------------------------------------------------------------
// TB: tb_npu_2pe_equivalence
// SystemVerilog(npu_2pe), Verilog 참조(npu_2pe_ref), VHDL(npu_2pe_vhd)에 같은 입력을 넣고
// busy, done, hidden, logits, class_id, cycles를 신호마다 따로 비교한다(check_signal 한 줄에 신호 하나).
// 1단계 리셋 전 : 첫 상승 에지(5 ns) 전에 한 번 비교한다.
// 2단계 무작위 : 입력은 하강 에지에서 바꾸고, 다음 하강 에지에서 비교한다(매 클럭).
//               start는 한 클럭 펄스 또는 여러 클럭 유지, rst는 가끔(처리 중 리셋 포함), features는 매 클럭 무작위.
// 세 판의 mac_pe도 각자의 판을 쓴다(_ref, _vhd 이름은 tools/run_sv_regression.py가 붙인다).
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_npu_2pe_equivalence;
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import npu_pkg::*;

    localparam int unsigned CYCLES       = 200_000;
    localparam int unsigned SEED         = 20261207;
    localparam int unsigned RESET_CYCLES = 2;
    localparam int unsigned RST_RANGE    = 512;    // rst = 1 확률 1/512
    localparam int unsigned START_RANGE  = 4;      // 새 start 확률 1/4
    localparam int unsigned HOLD_RANGE   = 8;      // start를 여러 클럭 유지할 확률 1/8
    localparam int unsigned HOLD_MAX     = 40;     // 유지 길이 1~40클럭 (두 번 이상 처리 가능)
    localparam realtime     CLK_HALF     = 5ns;
    localparam realtime     PRE_RESET    = 1ns;
    localparam int unsigned VALUE_W      = INT32_W;  // 비교 task의 값 폭 (가장 넓은 출력 hidden, cycles)
    localparam logic [INT8_W-1:0] BYTE_MAX = 8'h7F;
    localparam logic [INT8_W-1:0] BYTE_MIN = 8'h80;

    logic                     clk      = 1'b0;
    logic                     rst      = 1'b1;
    logic                     start    = 1'b0;
    logic [NPU_FEATURE_W-1:0] features = '0;

    // SystemVerilog판 출력
    logic                    busy_sv;
    logic                    done_sv;
    logic [NPU_HIDDEN_W-1:0] hidden_sv;
    logic [NPU_LOGITS_W-1:0] logits_sv;
    logic                    class_sv;
    logic [NPU_CYCLES_W-1:0] cycles_sv;

    // Verilog 참조 출력
    logic                    busy_ref;
    logic                    done_ref;
    logic [NPU_HIDDEN_W-1:0] hidden_ref;
    logic [NPU_LOGITS_W-1:0] logits_ref;
    logic                    class_ref;
    logic [NPU_CYCLES_W-1:0] cycles_ref;

    // VHDL 출력
    logic                    busy_vhd;
    logic                    done_vhd;
    logic [NPU_HIDDEN_W-1:0] hidden_vhd;
    logic [NPU_LOGITS_W-1:0] logits_vhd;
    logic                    class_vhd;
    logic [NPU_CYCLES_W-1:0] cycles_vhd;

    int          seed = SEED;
    int unsigned hold_left        = 0;
    int unsigned checks           = 0;
    int unsigned resets           = 0;
    int unsigned resets_busy      = 0;
    int unsigned starts_accepted  = 0;
    int unsigned starts_ignored   = 0;
    int unsigned dones            = 0;
    int unsigned back_to_back     = 0;
    int unsigned class_one        = 0;
    int unsigned hidden_max_bytes = 0;
    int unsigned hidden_zero_bytes = 0;
    int unsigned logit_max_bytes  = 0;
    int unsigned logit_min_bytes  = 0;

    function automatic int unsigned random_below(input int unsigned limit);
        return $unsigned($random(seed)) % limit;
    endfunction

    npu_2pe u_sv (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .features (features),
        .busy     (busy_sv),
        .done     (done_sv),
        .hidden   (hidden_sv),
        .logits   (logits_sv),
        .class_id (class_sv),
        .cycles   (cycles_sv)
    );

    npu_2pe_ref u_ref (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .features (features),
        .busy     (busy_ref),
        .done     (done_ref),
        .hidden   (hidden_ref),
        .logits   (logits_ref),
        .class_id (class_ref),
        .cycles   (cycles_ref)
    );

    npu_2pe_vhd u_vhd (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .features (features),
        .busy     (busy_vhd),
        .done     (done_vhd),
        .hidden   (hidden_vhd),
        .logits   (logits_vhd),
        .class_id (class_vhd),
        .cycles   (cycles_vhd)
    );

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    // 신호 하나를 세 판에서 비교한다. 다르면 신호 이름과 세 값을 보이고 멈춘다.
    task automatic check_signal(input string                name,
                                input int unsigned          cycle,
                                input logic [VALUE_W-1:0]   value_sv,
                                input logic [VALUE_W-1:0]   value_ref,
                                input logic [VALUE_W-1:0]   value_vhd);
        if (value_sv !== value_ref || value_sv !== value_vhd) begin
            $display("TEST FAIL tb_npu_2pe_equivalence %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                     name, cycle, $realtime, value_sv, value_ref, value_vhd);
            $finish;
        end
    endtask

    task automatic compare(input int unsigned cycle);
        checks++;
        check_signal("busy",     cycle, busy_sv,   busy_ref,   busy_vhd);
        check_signal("done",     cycle, done_sv,   done_ref,   done_vhd);
        check_signal("hidden",   cycle, hidden_sv, hidden_ref, hidden_vhd);
        check_signal("logits",   cycle, logits_sv, logits_ref, logits_vhd);
        check_signal("class_id", cycle, class_sv,  class_ref,  class_vhd);
        check_signal("cycles",   cycle, cycles_sv, cycles_ref, cycles_vhd);
    endtask

    // 리셋 뒤 출력이 모두 0인지 확인한다(SystemVerilog판, 세 판이 같은 것은 compare가 확인).
    task automatic check_reset_zero(input string name, input logic [VALUE_W-1:0] value_sv);
        if (value_sv !== '0) begin
            $display("TEST FAIL tb_npu_2pe_equivalence %s not cleared by reset at %0t ps: %h", name, $realtime, value_sv);
            $finish;
        end
    endtask

    // 결과가 나온 클럭의 값을 센다 (양자화 끝값과 class)
    task automatic count_result();
        dones++;
        class_one += class_sv;
        for (int unsigned k = 0; k < NPU_HIDDEN; k++) begin
            hidden_max_bytes  += (hidden_sv[k * INT8_W +: INT8_W] == BYTE_MAX);
            hidden_zero_bytes += (hidden_sv[k * INT8_W +: INT8_W] == '0);
        end
        for (int unsigned k = 0; k < NPU_OUTPUTS; k++) begin
            logit_max_bytes += (logits_sv[k * INT8_W +: INT8_W] == BYTE_MAX);
            logit_min_bytes += (logits_sv[k * INT8_W +: INT8_W] == BYTE_MIN);
        end
    endtask

    initial begin : stim_proc
        // 1단계 : 리셋 전
        #PRE_RESET;
        compare(0);
        $display("tb_npu_2pe_equivalence before first reset: busy %b done %b hidden %h logits %h class %b cycles %h (three versions equal)",
                 busy_sv, done_sv, hidden_sv, logits_sv, class_sv, cycles_sv);

        repeat (RESET_CYCLES) @(negedge clk);
        compare(0);
        check_reset_zero("busy",     busy_sv);
        check_reset_zero("done",     done_sv);
        check_reset_zero("hidden",   hidden_sv);
        check_reset_zero("logits",   logits_sv);
        check_reset_zero("class_id", class_sv);
        check_reset_zero("cycles",   cycles_sv);

        // 2단계 : 무작위. 이번 클럭 입력을 놓고, 다음 하강 에지에서 그 결과를 비교한다.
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
            features = $random(seed);

            // 이번 클럭에 일어날 일을 센다 (busy_sv는 지금 상태, done_sv는 마지막 PACK 바로 뒤)
            resets      += rst;
            resets_busy += (rst && busy_sv);
            if (!rst && start) begin
                if (!busy_sv) starts_accepted++;
                else          starts_ignored++;
                back_to_back += (!busy_sv && done_sv);
            end
            @(negedge clk);
            compare(cycle);
            if (done_sv) count_result();
        end

        if (resets_busy == 0 || starts_ignored == 0 || back_to_back == 0 || class_one == 0 ||
            hidden_max_bytes == 0 || hidden_zero_bytes == 0 || logit_max_bytes == 0 || logit_min_bytes == 0) begin
            $display("TEST FAIL tb_npu_2pe_equivalence coverage: reset in busy %0d, ignored start %0d, back-to-back %0d, class 1 %0d, hidden 127 %0d, hidden 0 %0d, logit 127 %0d, logit -128 %0d",
                     resets_busy, starts_ignored, back_to_back, class_one,
                     hidden_max_bytes, hidden_zero_bytes, logit_max_bytes, logit_min_bytes);
            $finish;
        end
        $display("TEST PASS tb_npu_2pe_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles); %0d starts, %0d done, %0d back-to-back, %0d ignored starts, %0d resets (%0d during busy), class 1 %0d, hidden bytes 127 %0d / 0 %0d, logit bytes 127 %0d / -128 %0d",
                 checks, CYCLES, starts_accepted, dones, back_to_back, starts_ignored, resets, resets_busy,
                 class_one, hidden_max_bytes, hidden_zero_bytes, logit_max_bytes, logit_min_bytes);
        $finish;
    end

endmodule : tb_npu_2pe_equivalence
