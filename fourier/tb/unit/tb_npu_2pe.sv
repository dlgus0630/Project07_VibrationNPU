//------------------------------------------------------------
// TB: tb_npu_2pe (단위 시험, DUT : fourier/rtl/accel/npu_2pe.sv)
// TC1 reset : 리셋 뒤 모든 출력 0
// TC2 Golden : data/features.mem 20개 입력 → hidden.mem, logits.mem, class.mem, cycles = 18, done 때 busy = 0
//              start 수락 다음 클럭부터 features를 바꿔도 결과가 같다(입력 저장 확인)
// TC3 바쁜 중 start : 처리 중 start는 무시한다(결과와 18클럭 그대로)
// TC4 연속 처리 : start를 계속 1로 두면 done 다음 클럭에 다음 처리를 시작한다(busy가 한 클럭만 0)
// TC5 처리 중 리셋 : 모든 출력이 0이 되고 done이 나오지 않으며, 다음 start는 정상 처리한다
// TC6 모델 비교 : 무작위·극단 입력을 TB 정수 모델과 비교하고, 양자화 분기를 모두 실행했는지 센다
// SVA A1 done은 한 클럭, A2 done이면 busy = 0이고 cycles = 18, A3 busy는 올라간 뒤 정확히 18클럭 유지
// 원래 위치 : NPU 검사는 fourier/tb_vhdl/tb_fft_npu_vhdl.sv, tb_fft_npu_native_vhdl.vhd 안에 FFT와 묶여 있었다.
//             FFT 검사는 FFT 차례에 옮긴다. 대응은 docs/tb_migration_map.md
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_npu_2pe;
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import npu_pkg::*;

    localparam realtime     CLK_HALF      = 5ns;
    localparam realtime     TIMEOUT       = 10ms;
    localparam int unsigned GOLDEN_CASES  = 20;
    localparam int unsigned RESET_CYCLES  = 4;
    localparam int unsigned RANDOM_CASES  = 2_000;
    localparam int unsigned SEED          = 20261207;
    localparam int unsigned BUSY_START_AT = 7;      // TC3 : start를 넣는 처리 중 클럭
    localparam int unsigned RESET_AT      = 9;      // TC5 : 리셋을 넣는 처리 중 클럭
    localparam int unsigned IDLE_CHECK    = 25;     // TC5 : 리셋 뒤 done이 없는지 보는 클럭 수
    localparam int unsigned MIN_DONES     = 2;
    localparam logic [NPU_FEATURE_W-1:0] EXTREME_FEATURES [4] = '{
        {NPU_INPUTS{8'h80}}, {NPU_INPUTS{8'h7F}}, {NPU_INPUTS{8'h00}}, {2{8'h80, 8'h7F}}
    };

    logic                     clk      = 1'b0;
    logic                     rst      = 1'b1;
    logic                     start    = 1'b0;
    logic [NPU_FEATURE_W-1:0] features = '0;
    logic                     busy;
    logic                     done;
    logic [NPU_HIDDEN_W-1:0]  hidden;
    logic [NPU_LOGITS_W-1:0]  logits;
    logic                     class_id;
    logic [NPU_CYCLES_W-1:0]  cycles;

    // Golden 자료와 모델이 읽는 가중치 (DUT와 따로 읽는다)
    logic [INT8_W-1:0] golden_features [GOLDEN_CASES * NPU_INPUTS];
    logic [INT8_W-1:0] golden_hidden   [GOLDEN_CASES * NPU_HIDDEN];
    logic [INT8_W-1:0] golden_logits   [GOLDEN_CASES * NPU_OUTPUTS];
    logic [INT8_W-1:0] golden_class    [GOLDEN_CASES];
    int8_t             model_w0        [NPU_WEIGHT_DEPTH];
    int8_t             model_w1        [NPU_WEIGHT_DEPTH];
    int32_t            model_bias      [NPU_BIAS_DEPTH];
    npu_shift_t        model_shift     [NPU_SHIFT_DEPTH];

    int          seed = SEED;
    int unsigned dones            = 0;
    int unsigned busy_runs        = 0;
    int unsigned hidden_saturated = 0;
    int unsigned hidden_relu      = 0;
    int unsigned hidden_passed    = 0;
    int unsigned output_high      = 0;
    int unsigned output_low       = 0;
    int unsigned output_passed    = 0;
    int unsigned class_one        = 0;

    npu_2pe dut (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .features (features),
        .busy     (busy),
        .done     (done),
        .hidden   (hidden),
        .logits   (logits),
        .class_id (class_id),
        .cycles   (cycles)
    );

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic fail(input string message);
        $display("TEST FAIL tb_npu_2pe %s at %0t ps", message, $realtime);
        $finish;
    endtask

    a_done_pulse : assert property (@(posedge clk) done |=> !done)
        else fail("A1 done longer than one clock");
    a_done_state : assert property (@(posedge clk) done |-> !busy && cycles == NPU_LATENCY)
        else fail("A2 done without busy release or 18 cycles");
    a_busy_length : assert property (@(posedge clk) disable iff (rst)
                                     $rose(busy) |-> busy [*NPU_LATENCY] ##1 !busy)
        else fail("A3 busy length");

    always @(posedge clk) begin : assertion_count_proc
        dones     += done;
        busy_runs += $rose(busy);
    end

    //------------------------------------------------------------
    // TB 정수 모델 : 뉴런마다 따로 반복한다 (DUT의 group·PE 순서와 다른 구조)
    //------------------------------------------------------------
    function automatic int8_t model_quantize(input int value, input int shift, input bit relu,
                                             input bit output_layer);
        int scaled;
        scaled = value >>> shift;
        if (scaled > INT8_MAX) begin
            if (output_layer) output_high++; else hidden_saturated++;
            return int8_t'(INT8_MAX);
        end
        if (relu && scaled < 0) begin
            hidden_relu++;
            return '0;
        end
        if (scaled < INT8_MIN) begin
            output_low++;
            return int8_t'(INT8_MIN);
        end
        if (output_layer) output_passed++; else hidden_passed++;
        return int8_t'(scaled);
    endfunction

    function automatic int model_weight(input int neuron_pe, input int address);
        return (neuron_pe == 0) ? int'(model_w0[address]) : int'(model_w1[address]);
    endfunction

    task automatic npu_model(input  logic [NPU_FEATURE_W-1:0] in_features,
                             output logic [NPU_HIDDEN_W-1:0]  out_hidden,
                             output logic [NPU_LOGITS_W-1:0]  out_logits,
                             output logic                     out_class);
        int    sum;
        int    group;
        int    neuron_pe;
        int8_t hidden_value [NPU_HIDDEN];
        int8_t logit_value  [NPU_OUTPUTS];
        for (int neuron = 0; neuron < NPU_HIDDEN; neuron++) begin
            group     = neuron / NPU_PE_COUNT;
            neuron_pe = neuron % NPU_PE_COUNT;
            sum       = int'(model_bias[group * NPU_PE_COUNT + neuron_pe]);
            for (int input_id = 0; input_id < NPU_INPUTS; input_id++) begin
                sum += int'(int8_t'(in_features[input_id * INT8_W +: INT8_W]))
                     * model_weight(neuron_pe, group * NPU_INPUTS + input_id);
            end
            hidden_value[neuron] = model_quantize(sum, model_shift[NPU_HIDDEN_SHIFT], 1'b1, 1'b0);
        end
        for (int neuron = 0; neuron < NPU_OUTPUTS; neuron++) begin
            sum = int'(model_bias[NPU_OUTPUT_GROUP * NPU_PE_COUNT + neuron]);
            for (int input_id = 0; input_id < NPU_HIDDEN; input_id++) begin
                sum += int'(hidden_value[input_id])
                     * model_weight(neuron, NPU_OUTPUT_GROUP * NPU_INPUTS + input_id);
            end
            logit_value[neuron] = model_quantize(sum, model_shift[NPU_OUTPUT_SHIFT], 1'b0, 1'b1);
        end
        for (int neuron = 0; neuron < NPU_HIDDEN; neuron++) begin
            out_hidden[neuron * INT8_W +: INT8_W] = hidden_value[neuron];
        end
        for (int neuron = 0; neuron < NPU_OUTPUTS; neuron++) begin
            out_logits[neuron * INT8_W +: INT8_W] = logit_value[neuron];
        end
        out_class = (logit_value[1] > logit_value[0]);
    endtask

    //------------------------------------------------------------
    // 한 번 처리 : 하강 에지에서 start를 한 클럭 주고 done을 기다린다
    //------------------------------------------------------------
    task automatic run_once(input logic [NPU_FEATURE_W-1:0] in_features, input string label);
        features = in_features;
        start    = 1'b1;
        @(negedge clk);
        start    = 1'b0;
        if (busy !== 1'b1 || cycles !== '0) fail($sformatf("%s start not accepted", label));
        features = ~in_features;                       // 수락 뒤 입력이 바뀌어도 결과는 같아야 한다
        for (int unsigned clock = 1; clock < NPU_LATENCY; clock++) begin
            @(negedge clk);
            if (done !== 1'b0) fail($sformatf("%s done too early at clock %0d", label, clock));
        end
        @(negedge clk);
        if (done !== 1'b1) fail($sformatf("%s done not at clock %0d", label, NPU_LATENCY));
        if (busy !== 1'b0 || cycles !== NPU_LATENCY) fail($sformatf("%s busy/cycles at done", label));
    endtask

    task automatic check_model(input logic [NPU_FEATURE_W-1:0] in_features, input string label);
        logic [NPU_HIDDEN_W-1:0] expected_hidden;
        logic [NPU_LOGITS_W-1:0] expected_logits;
        logic                    expected_class;
        npu_model(in_features, expected_hidden, expected_logits, expected_class);
        run_once(in_features, label);
        if (hidden !== expected_hidden || logits !== expected_logits || class_id !== expected_class) begin
            fail($sformatf("%s features %h : hidden %h/%h logits %h/%h class %b/%b", label, in_features,
                           hidden, expected_hidden, logits, expected_logits, class_id, expected_class));
        end
        class_one += class_id;
    endtask

    initial begin : stim_proc
        logic [NPU_FEATURE_W-1:0] case_features;
        logic [NPU_HIDDEN_W-1:0]  expected_hidden;
        logic [NPU_LOGITS_W-1:0]  expected_logits;
        logic                     expected_class;

        $readmemh("features.mem", golden_features);
        $readmemh("hidden.mem", golden_hidden);
        $readmemh("logits.mem", golden_logits);
        $readmemh("class.mem", golden_class);
        $readmemh(NPU_W0_FILE, model_w0);
        $readmemh(NPU_W1_FILE, model_w1);
        $readmemh(NPU_BIAS_FILE, model_bias);
        $readmemh(NPU_SHIFT_FILE, model_shift);
        foreach (golden_features[k]) if ($isunknown(golden_features[k]) || $isunknown(golden_hidden[k]))
            fail("missing Golden feature or hidden value");
        foreach (golden_logits[k]) if ($isunknown(golden_logits[k])) fail("missing Golden logit");
        foreach (golden_class[k]) if ($isunknown(golden_class[k])) fail("missing Golden class");

        // TC1
        repeat (RESET_CYCLES) @(negedge clk);
        if ({busy, done, hidden, logits, class_id, cycles} !== '0) fail("TC1 outputs after reset");
        rst = 1'b0;

        // TC2 : Golden 20개
        for (int unsigned case_id = 0; case_id < GOLDEN_CASES; case_id++) begin
            for (int unsigned k = 0; k < NPU_INPUTS; k++) begin
                case_features[k * INT8_W +: INT8_W] = golden_features[case_id * NPU_INPUTS + k];
            end
            run_once(case_features, $sformatf("TC2 case %0d", case_id));
            for (int unsigned k = 0; k < NPU_HIDDEN; k++) begin
                if (hidden[k * INT8_W +: INT8_W] !== golden_hidden[case_id * NPU_HIDDEN + k])
                    fail($sformatf("TC2 case %0d hidden %0d", case_id, k));
            end
            if (logits !== {golden_logits[case_id * NPU_OUTPUTS + 1], golden_logits[case_id * NPU_OUTPUTS]})
                fail($sformatf("TC2 case %0d logits", case_id));
            if (class_id !== golden_class[case_id][0]) fail($sformatf("TC2 case %0d class", case_id));
            // 모델도 Golden과 같아야 모델 비교(TC6)를 믿을 수 있다
            npu_model(case_features, expected_hidden, expected_logits, expected_class);
            if (expected_hidden !== hidden || expected_logits !== logits || expected_class !== class_id)
                fail($sformatf("TC2 case %0d TB model differs from Golden", case_id));
        end

        // TC3 : 처리 중 start
        case_features = {golden_features[3], golden_features[2], golden_features[1], golden_features[0]};
        features = case_features;
        start    = 1'b1;
        @(negedge clk);
        start    = 1'b0;
        repeat (BUSY_START_AT - 1) @(negedge clk);
        features = ~case_features;
        start    = 1'b1;
        @(negedge clk);
        start    = 1'b0;
        repeat (NPU_LATENCY - BUSY_START_AT - 1) @(negedge clk);
        if (done !== 1'b0) fail("TC3 done too early");
        @(negedge clk);
        if (done !== 1'b1 || cycles !== NPU_LATENCY) fail("TC3 start during busy restarted the NPU");
        if (hidden !== {golden_hidden[3], golden_hidden[2], golden_hidden[1], golden_hidden[0]})
            fail("TC3 hidden changed by start during busy");

        // TC4 : start를 계속 1로 둔 연속 처리
        features = case_features;
        start    = 1'b1;
        @(negedge clk);
        repeat (NPU_LATENCY) @(negedge clk);
        if (done !== 1'b1) fail("TC4 first done");
        @(negedge clk);
        if (busy !== 1'b1 || done !== 1'b0 || cycles !== '0) fail("TC4 next run did not start after done");
        start = 1'b0;
        repeat (NPU_LATENCY) @(negedge clk);
        if (done !== 1'b1) fail("TC4 second done");
        if (hidden !== {golden_hidden[3], golden_hidden[2], golden_hidden[1], golden_hidden[0]})
            fail("TC4 second result");

        // TC5 : 처리 중 리셋
        features = case_features;
        start    = 1'b1;
        @(negedge clk);
        start    = 1'b0;
        repeat (RESET_AT - 1) @(negedge clk);
        rst = 1'b1;
        @(negedge clk);
        rst = 1'b0;
        if ({busy, done, hidden, logits, class_id, cycles} !== '0) fail("TC5 outputs after reset during busy");
        repeat (IDLE_CHECK) begin
            @(negedge clk);
            if (busy !== 1'b0 || done !== 1'b0) fail("TC5 NPU continued after reset");
        end
        check_model(case_features, "TC5 restart");

        // TC6 : 극단 입력과 무작위 입력을 모델과 비교
        foreach (EXTREME_FEATURES[k]) check_model(EXTREME_FEATURES[k], $sformatf("TC6 extreme %0d", k));
        for (int unsigned case_id = 0; case_id < RANDOM_CASES; case_id++) begin
            check_model($random(seed), $sformatf("TC6 random %0d", case_id));
        end
        if (hidden_saturated == 0 || hidden_relu == 0 || hidden_passed == 0 ||
            output_high == 0 || output_low == 0 || output_passed == 0 || class_one == 0)
            fail("TC6 quantization branches or classes not all exercised");

        if (dones < MIN_DONES || busy_runs < MIN_DONES) fail("SVA was not exercised");
        $display("TEST PASS tb_npu_2pe reset, 20 Golden cases, 18 cycles, start during busy, back-to-back, reset during busy, %0d model cases; quantize hidden sat %0d relu %0d pass %0d, output high %0d low %0d pass %0d, class 1 %0d; SVA done %0d busy runs %0d",
                 RANDOM_CASES + $size(EXTREME_FEATURES) + 1, hidden_saturated, hidden_relu, hidden_passed,
                 output_high, output_low, output_passed, class_one, dones, busy_runs);
        $finish;
    end

    initial begin : timeout_proc
        #TIMEOUT;
        fail("timeout");
    end

endmodule : tb_npu_2pe
