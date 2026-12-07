//------------------------------------------------------------
// TB: tb_vibration_core (단위 시험, DUT : fourier/rtl/accel/vibration_core.sv)
// BRAM 모델 : 포트 B. 4바이트 쓰기는 word 256..266만, 부분 쓰기는 금지. sample 읽기는 다음 클럭에 데이터.
// TC1 reset : 리셋 뒤 출력 0
// TC2 Golden : samples.mem 20개 창 → BRAM 결과 11 word(feature·hidden 0 확장, logit 부호 확장, class),
//              출력 포트(features, hidden, logits, class_id), 입력 word 0..63 보존, npu_cycles 18,
//              정확히 833클럭째 done과 cycles 833, 읽기 주소 0..63 순서, 쓰기 주소 256..266 순서
// TC3 처리 중 start 무시, TC4 연속 처리(start 유지), TC5 단계별 리셋(FFT 입력·FFT 계산·NPU·결과 기록)
// SVA A1 done 한 클럭, A2 done이면 busy 0, A3 busy 833클럭 유지, A4 쓰기는 bram_en과 함께 4바이트 모두,
//     A5 busy 중 끊김 없음(옛 busy gap 검사)
// 원래 위치 : fourier/tb_vhdl/tb_core.sv, reference/verilog_2026-09/tb/tb_core.v. 대응은 docs/tb_migration_map.md
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_vibration_core;
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import fft_pkg::*;
    import npu_pkg::*;
    import core_pkg::*;

    localparam realtime     CLK_HALF     = 5ns;
    localparam realtime     TIMEOUT      = 50ms;
    localparam int unsigned GOLDEN_CASES = 20;
    localparam int unsigned RESET_CYCLES = 4;
    localparam int unsigned BRAM_WORDS   = 2 ** BRAM_ADDR_W;
    localparam logic [BRAM_DATA_W-1:0] POISON = 32'hDEAD_BEEF;
    localparam int unsigned BUSY_START_AT = 400;
    localparam int unsigned IDLE_CHECK    = 900;
    localparam int unsigned MIN_DONES     = 2;
    // TC5 리셋 시점 : FFT 입력 중, FFT 계산 중, NPU 중, 결과 기록 중 (start 수락 뒤 클럭)
    localparam int unsigned RESET_POINTS [4] = '{40, 500, 1 + FFT_LATENCY + 1 + 1 + 5, CORE_LATENCY - 3};

    logic                     clk        = 1'b0;
    logic                     rst        = 1'b1;
    logic                     start      = 1'b0;
    logic                     busy;
    logic                     done;
    logic [CORE_CYCLES_W-1:0] cycles;
    logic [NPU_CYCLES_W-1:0]  npu_cycles;
    logic [FEATURE_W-1:0]     features;
    logic [NPU_HIDDEN_W-1:0]  hidden;
    logic [NPU_LOGITS_W-1:0]  logits;
    logic                     class_id;
    logic                     bram_en;
    logic [BRAM_WE_W-1:0]     bram_we;
    logic [BRAM_ADDR_W-1:0]   bram_addr;
    logic [BRAM_DATA_W-1:0]   bram_wdata;
    logic [BRAM_DATA_W-1:0]   bram_rdata = '0;

    logic [BRAM_DATA_W-1:0] bram_memory [BRAM_WORDS];
    logic [INT16_W-1:0]     golden_samples  [GOLDEN_CASES * FFT_POINTS];
    logic [INT8_W-1:0]      golden_features [GOLDEN_CASES * FEATURE_BANDS];
    logic [INT8_W-1:0]      golden_hidden   [GOLDEN_CASES * NPU_HIDDEN];
    logic [INT8_W-1:0]      golden_logits   [GOLDEN_CASES * NPU_OUTPUTS];
    logic [INT8_W-1:0]      golden_class    [GOLDEN_CASES];

    int unsigned reads        = 0;
    int unsigned writes       = 0;
    int unsigned dones        = 0;
    int unsigned busy_runs    = 0;
    logic        launched     = 1'b0;

    vibration_core dut (
        .clk        (clk),
        .rst        (rst),
        .start      (start),
        .busy       (busy),
        .done       (done),
        .cycles     (cycles),
        .npu_cycles (npu_cycles),
        .features   (features),
        .hidden     (hidden),
        .logits     (logits),
        .class_id   (class_id),
        .bram_en    (bram_en),
        .bram_we    (bram_we),
        .bram_addr  (bram_addr),
        .bram_wdata (bram_wdata),
        .bram_rdata (bram_rdata)
    );

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic fail(input string message);
        $display("TEST FAIL tb_vibration_core %s at %0t ps", message, $realtime);
        $finish;
    endtask

    // BRAM 포트 B 모델과 주소 순서 확인
    always @(posedge clk) begin : bram_model_proc
        if (bram_en) begin
            if (bram_we == '1) begin
                if (bram_addr < RESULT_BASE || bram_addr > RESULT_BASE + RESULT_LAST) fail("illegal write");
                if (bram_addr !== BRAM_ADDR_W'(RESULT_BASE + writes)) fail($sformatf("write order: %0d at write %0d", bram_addr, writes));
                bram_memory[bram_addr] <= bram_wdata;
                writes++;
            end else if (bram_we == '0) begin
                if (bram_addr !== BRAM_ADDR_W'(reads) || reads >= FFT_POINTS) fail($sformatf("read order: %0d at read %0d", bram_addr, reads));
                bram_rdata <= bram_memory[bram_addr];
                reads++;
            end else begin
                fail("byte enable");
            end
        end
    end

    a_done_pulse : assert property (@(posedge clk) done |=> !done)
        else fail("A1 done longer than one clock");
    a_done_idle : assert property (@(posedge clk) done |-> !busy && cycles == CORE_LATENCY)
        else fail("A2 done while busy or cycles not 833");
    a_busy_length : assert property (@(posedge clk) disable iff (rst)
                                     $rose(busy) |-> busy [*CORE_LATENCY] ##1 !busy)
        else fail("A3 busy length");
    a_write_full : assert property (@(posedge clk) bram_we != '0 |-> bram_en && bram_we == '1)
        else fail("A4 partial or disabled write");
    a_no_busy_gap : assert property (@(posedge clk) disable iff (rst) launched |-> busy || done)
        else fail("A5 busy gap");

    always @(posedge clk) begin : assertion_count_proc
        dones     += done;
        busy_runs += $rose(busy);
    end

    task automatic load_window(input int unsigned case_id);
        for (int unsigned k = 0; k < FFT_POINTS; k++) begin
            bram_memory[k] = BRAM_DATA_W'(golden_samples[case_id * FFT_POINTS + k]);
        end
        for (int unsigned k = 0; k < RESULT_WORDS; k++) bram_memory[RESULT_BASE + k] = POISON;
    endtask

    // 한 번 처리 : start 한 클럭, 정확히 CORE_LATENCY 클럭째 done
    task automatic run_once(input string label);
        reads  = 0;
        writes = 0;
        start  = 1'b1;
        @(negedge clk);
        start    = 1'b0;
        launched = 1'b1;
        if (busy !== 1'b1) fail($sformatf("%s start not accepted", label));
        for (int unsigned clock = 1; clock < CORE_LATENCY; clock++) begin
            @(negedge clk);
            if (done !== 1'b0) fail($sformatf("%s done too early at clock %0d", label, clock));
        end
        @(negedge clk);
        launched = 1'b0;
        if (done !== 1'b1) fail($sformatf("%s done not at clock %0d", label, CORE_LATENCY));
        if (busy !== 1'b0 || cycles !== CORE_LATENCY || npu_cycles !== NPU_LATENCY)
            fail($sformatf("%s completion contract (cycles %0d, npu_cycles %0d)", label, cycles, npu_cycles));
        if (reads != FFT_POINTS || writes != RESULT_WORDS) fail($sformatf("%s reads %0d writes %0d", label, reads, writes));
    endtask

    task automatic check_window(input int unsigned case_id, input string label);
        logic [FEATURE_W-1:0]    expected_features;
        logic [NPU_HIDDEN_W-1:0] expected_hidden;
        logic [NPU_LOGITS_W-1:0] expected_logits;
        for (int unsigned k = 0; k < FEATURE_BANDS; k++) begin
            expected_features[k * INT8_W +: INT8_W] = golden_features[case_id * FEATURE_BANDS + k];
            if (bram_memory[RESULT_BASE + RESULT_FEATURE + k] !== BRAM_DATA_W'(golden_features[case_id * FEATURE_BANDS + k]))
                fail($sformatf("%s BRAM feature %0d", label, k));
        end
        for (int unsigned k = 0; k < NPU_HIDDEN; k++) begin
            expected_hidden[k * INT8_W +: INT8_W] = golden_hidden[case_id * NPU_HIDDEN + k];
            if (bram_memory[RESULT_BASE + RESULT_HIDDEN + k] !== BRAM_DATA_W'(golden_hidden[case_id * NPU_HIDDEN + k]))
                fail($sformatf("%s BRAM hidden %0d", label, k));
        end
        for (int unsigned k = 0; k < NPU_OUTPUTS; k++) begin
            expected_logits[k * INT8_W +: INT8_W] = golden_logits[case_id * NPU_OUTPUTS + k];
            if (bram_memory[RESULT_BASE + RESULT_LOGIT + k] !== BRAM_DATA_W'(int8_t'(golden_logits[case_id * NPU_OUTPUTS + k])))
                fail($sformatf("%s BRAM logit %0d", label, k));
        end
        if (bram_memory[RESULT_BASE + RESULT_CLASS] !== BRAM_DATA_W'(golden_class[case_id][0]))
            fail($sformatf("%s BRAM class", label));
        if (features !== expected_features || hidden !== expected_hidden || logits !== expected_logits ||
            class_id !== golden_class[case_id][0])
            fail($sformatf("%s output ports", label));
        for (int unsigned k = 0; k < FFT_POINTS; k++) begin
            if (bram_memory[k] !== BRAM_DATA_W'(golden_samples[case_id * FFT_POINTS + k]))
                fail($sformatf("%s input word %0d modified", label, k));
        end
    endtask

    initial begin : stim_proc
        $readmemh("samples.mem", golden_samples);
        $readmemh("features.mem", golden_features);
        $readmemh("hidden.mem", golden_hidden);
        $readmemh("logits.mem", golden_logits);
        $readmemh("class.mem", golden_class);
        foreach (golden_samples[k]) if ($isunknown(golden_samples[k])) fail("missing input");
        foreach (golden_features[k]) if ($isunknown({golden_features[k], golden_hidden[k]})) fail("missing tensor");
        foreach (golden_logits[k]) if ($isunknown(golden_logits[k])) fail("missing logit");
        foreach (golden_class[k]) if ($isunknown(golden_class[k])) fail("missing class");

        // TC1
        repeat (RESET_CYCLES) @(negedge clk);
        if ({busy, done, cycles, npu_cycles, features, hidden, logits, class_id} !== '0) fail("TC1 outputs after reset");
        rst = 1'b0;
        @(negedge clk);
        if (bram_en !== 1'b0 || bram_we !== '0) fail("TC1 BRAM port active while idle");

        // TC2 : Golden 20개 창
        for (int unsigned case_id = 0; case_id < GOLDEN_CASES; case_id++) begin
            load_window(case_id);
            run_once($sformatf("TC2 case %0d", case_id));
            check_window(case_id, $sformatf("TC2 case %0d", case_id));
        end

        // TC3 : 처리 중 start
        load_window(0);
        reads  = 0;
        writes = 0;
        start  = 1'b1;
        @(negedge clk);
        start    = 1'b0;
        launched = 1'b1;
        repeat (BUSY_START_AT - 1) @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        repeat (CORE_LATENCY - BUSY_START_AT - 1) @(negedge clk);
        if (done !== 1'b0) fail("TC3 done too early");
        @(negedge clk);
        launched = 1'b0;
        if (done !== 1'b1 || cycles !== CORE_LATENCY) fail("TC3 start during busy restarted the core");
        check_window(0, "TC3");

        // TC4 : start를 계속 1로 둔 연속 처리
        load_window(1);
        reads  = 0;
        writes = 0;
        start  = 1'b1;
        @(negedge clk);
        repeat (CORE_LATENCY) @(negedge clk);
        if (done !== 1'b1) fail("TC4 first done");
        check_window(1, "TC4 first");
        load_window(2);
        reads  = 0;
        writes = 0;
        @(negedge clk);
        if (busy !== 1'b1 || done !== 1'b0 || cycles !== '0) fail("TC4 next run did not start after done");
        start = 1'b0;
        repeat (CORE_LATENCY) @(negedge clk);
        if (done !== 1'b1) fail("TC4 second done");
        check_window(2, "TC4 second");

        // TC5 : 단계별 리셋
        foreach (RESET_POINTS[point]) begin
            load_window(3);
            reads  = 0;
            writes = 0;
            start  = 1'b1;
            @(negedge clk);
            start = 1'b0;
            repeat (RESET_POINTS[point] - 1) @(negedge clk);
            rst = 1'b1;
            @(negedge clk);
            rst = 1'b0;
            if ({busy, done, cycles, features, hidden, logits, class_id, bram_en, bram_we} !== '0)
                fail($sformatf("TC5 outputs after reset at clock %0d", RESET_POINTS[point]));
            repeat (IDLE_CHECK) begin
                @(negedge clk);
                if (busy !== 1'b0 || done !== 1'b0 || bram_en !== 1'b0)
                    fail($sformatf("TC5 core continued after reset at clock %0d", RESET_POINTS[point]));
            end
            load_window(4);
            run_once($sformatf("TC5 restart after reset at clock %0d", RESET_POINTS[point]));
            check_window(4, "TC5 restart");
        end

        if (dones < MIN_DONES || busy_runs < MIN_DONES) fail("SVA was not exercised");
        $display("TEST PASS tb_vibration_core reset, 20 Golden windows (BRAM results, output ports, input preserved), %0d cycles, BRAM read/write order and ownership, start during busy, back-to-back, reset in FFT load/FFT/NPU/store; SVA done %0d busy runs %0d",
                 CORE_LATENCY, dones, busy_runs);
        $finish;
    end

    initial begin : timeout_proc
        #TIMEOUT;
        fail("timeout");
    end

endmodule : tb_vibration_core
