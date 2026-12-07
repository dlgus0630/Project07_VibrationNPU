//------------------------------------------------------------
// TB: tb_mpu_reg_spi_equivalence
// SystemVerilog(mpu_reg_spi), Verilog 참조(mpu_reg_spi_ref), VHDL(mpu_reg_spi_vhd)에 같은 입력을 넣고
// 출력 7개(busy, done, sclk, mosi, cs_n, rdata, rdata16)를 비교한다.
// 분주 설정 5가지를 함께 돌린다 : 반주기 10클럭(100 MHz / 5 MHz, 나누어떨어짐), 17클럭(100 MHz / 3 MHz, 올림),
//   63클럭(parameter 기본값 125 MHz / 1 MHz), 2클럭, 1클럭(매 클럭 SCLK 반전).
// 1단계 리셋 전 : 시각 1 ns에 모든 출력을 세 판 모두 비교한다.
// 2단계 무작위 : 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 설정의 모든 출력을 비교한다(매 클럭).
//   start는 무작위로 넣거나 여러 클럭 유지하고, rd·read_two·addr·wdata·miso는 매 클럭 무작위로 바꾼다
//   (전송 중 입력 변경과 start 무시, MISO 표본 시점 확인). 리셋은 드물게 넣는다.
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_mpu_reg_spi_equivalence;
    import constants_pkg::*;
    import spi_pkg::*;

    localparam int unsigned CYCLES       = 400_000;
    localparam int unsigned SEED         = 20261208;
    localparam int unsigned RESET_CYCLES = 2;
    localparam int unsigned RST_RANGE    = 2048;
    localparam int unsigned START_RANGE  = 8;
    localparam int unsigned HOLD_RANGE   = 8;
    localparam int unsigned HOLD_MAX     = 200;
    localparam realtime     CLK_HALF     = 5ns;
    localparam realtime     PRE_RESET    = 1ns;
    localparam int unsigned OUT_W        = 5 + SPI_BYTE_W + SPI_WORD_W;
    localparam int unsigned BUSY_BIT     = OUT_W - 1;
    localparam int unsigned DONE_BIT     = OUT_W - 2;

    // parameter를 넘기는 설정 4개와 기본값 설정 1개(마지막 번호)
    localparam int unsigned CONFIGS     = 5;
    localparam int unsigned DEFAULT_CFG = CONFIGS - 1;
    localparam int unsigned CFG_CLK_HZ [CONFIGS - 1] = '{100_000_000, 100_000_000, 4, 2};
    localparam int unsigned CFG_SPI_HZ [CONFIGS - 1] = '{5_000_000, 3_000_000, 1, 1};
    localparam int unsigned CFG_HALF   [CONFIGS]     = '{10, 17, 2, 1, 63};

    logic                  clk      = 1'b0;
    logic                  rst      = 1'b1;
    logic                  start    = 1'b0;
    logic                  rd       = 1'b0;
    logic                  read_two = 1'b0;
    logic [SPI_ADDR_W-1:0] addr     = '0;
    logic [SPI_BYTE_W-1:0] wdata    = '0;
    logic                  miso     = 1'b0;

    logic [OUT_W-1:0] out_sv  [CONFIGS];
    logic [OUT_W-1:0] out_ref [CONFIGS];
    logic [OUT_W-1:0] out_vhd [CONFIGS];
    int unsigned      half_sv [CONFIGS];
    int unsigned      half_ref [CONFIGS];

    int          seed      = SEED;
    int unsigned hold_left = 0;
    int unsigned checks    = 0;
    int unsigned resets    = 0;
    int unsigned accepted_short [CONFIGS];
    int unsigned accepted_long  [CONFIGS];
    int unsigned ignored_starts [CONFIGS];
    int unsigned dones          [CONFIGS];
    int unsigned resets_busy    [CONFIGS];

    function automatic int unsigned random_below(input int unsigned limit);
        return $unsigned($random(seed)) % limit;
    endfunction

    // 세 판 묶음 : 출력은 {busy, done, sclk, mosi, cs_n, rdata, rdata16}
    for (genvar c = 0; c < CONFIGS - 1; c++) begin : g_config
        logic                  busy_sv, done_sv, sclk_sv, mosi_sv, cs_n_sv;
        logic                  busy_ref, done_ref, sclk_ref, mosi_ref, cs_n_ref;
        logic                  busy_vhd, done_vhd, sclk_vhd, mosi_vhd, cs_n_vhd;
        logic [SPI_BYTE_W-1:0] rdata_sv, rdata_ref, rdata_vhd;
        logic [SPI_WORD_W-1:0] rdata16_sv, rdata16_ref, rdata16_vhd;

        mpu_reg_spi #(.CLK_HZ (CFG_CLK_HZ[c]), .SPI_HZ (CFG_SPI_HZ[c])) u_sv (
            .clk (clk), .rst (rst), .start (start), .rd (rd), .read_two (read_two), .addr (addr), .wdata (wdata),
            .rdata (rdata_sv), .rdata16 (rdata16_sv), .busy (busy_sv), .done (done_sv),
            .sclk (sclk_sv), .mosi (mosi_sv), .miso (miso), .cs_n (cs_n_sv)
        );
        mpu_reg_spi_ref #(.CLK_HZ (CFG_CLK_HZ[c]), .SPI_HZ (CFG_SPI_HZ[c])) u_ref (
            .clk (clk), .rst (rst), .start (start), .rd (rd), .read_two (read_two), .addr (addr), .wdata (wdata),
            .rdata (rdata_ref), .rdata16 (rdata16_ref), .busy (busy_ref), .done (done_ref),
            .sclk (sclk_ref), .mosi (mosi_ref), .miso (miso), .cs_n (cs_n_ref)
        );
        mpu_reg_spi_vhd #(.CLK_HZ (CFG_CLK_HZ[c]), .SPI_HZ (CFG_SPI_HZ[c])) u_vhd (
            .clk (clk), .rst (rst), .start (start), .rd (rd), .read_two (read_two), .addr (addr), .wdata (wdata),
            .rdata (rdata_vhd), .rdata16 (rdata16_vhd), .busy (busy_vhd), .done (done_vhd),
            .sclk (sclk_vhd), .mosi (mosi_vhd), .miso (miso), .cs_n (cs_n_vhd)
        );

        assign out_sv[c]  = {busy_sv, done_sv, sclk_sv, mosi_sv, cs_n_sv, rdata_sv, rdata16_sv};
        assign out_ref[c] = {busy_ref, done_ref, sclk_ref, mosi_ref, cs_n_ref, rdata_ref, rdata16_ref};
        assign out_vhd[c] = {busy_vhd, done_vhd, sclk_vhd, mosi_vhd, cs_n_vhd, rdata_vhd, rdata16_vhd};
        assign half_sv[c]  = u_sv.HALF_DIV;
        assign half_ref[c] = u_ref.HALF_DIV;
    end

    if (1) begin : g_default
        logic                  busy_sv, done_sv, sclk_sv, mosi_sv, cs_n_sv;
        logic                  busy_ref, done_ref, sclk_ref, mosi_ref, cs_n_ref;
        logic                  busy_vhd, done_vhd, sclk_vhd, mosi_vhd, cs_n_vhd;
        logic [SPI_BYTE_W-1:0] rdata_sv, rdata_ref, rdata_vhd;
        logic [SPI_WORD_W-1:0] rdata16_sv, rdata16_ref, rdata16_vhd;

        mpu_reg_spi u_sv (
            .clk (clk), .rst (rst), .start (start), .rd (rd), .read_two (read_two), .addr (addr), .wdata (wdata),
            .rdata (rdata_sv), .rdata16 (rdata16_sv), .busy (busy_sv), .done (done_sv),
            .sclk (sclk_sv), .mosi (mosi_sv), .miso (miso), .cs_n (cs_n_sv)
        );
        mpu_reg_spi_ref u_ref (
            .clk (clk), .rst (rst), .start (start), .rd (rd), .read_two (read_two), .addr (addr), .wdata (wdata),
            .rdata (rdata_ref), .rdata16 (rdata16_ref), .busy (busy_ref), .done (done_ref),
            .sclk (sclk_ref), .mosi (mosi_ref), .miso (miso), .cs_n (cs_n_ref)
        );
        mpu_reg_spi_vhd u_vhd (
            .clk (clk), .rst (rst), .start (start), .rd (rd), .read_two (read_two), .addr (addr), .wdata (wdata),
            .rdata (rdata_vhd), .rdata16 (rdata16_vhd), .busy (busy_vhd), .done (done_vhd),
            .sclk (sclk_vhd), .mosi (mosi_vhd), .miso (miso), .cs_n (cs_n_vhd)
        );

        assign out_sv[DEFAULT_CFG]  = {busy_sv, done_sv, sclk_sv, mosi_sv, cs_n_sv, rdata_sv, rdata16_sv};
        assign out_ref[DEFAULT_CFG] = {busy_ref, done_ref, sclk_ref, mosi_ref, cs_n_ref, rdata_ref, rdata16_ref};
        assign out_vhd[DEFAULT_CFG] = {busy_vhd, done_vhd, sclk_vhd, mosi_vhd, cs_n_vhd, rdata_vhd, rdata16_vhd};
        assign half_sv[DEFAULT_CFG]  = u_sv.HALF_DIV;
        assign half_ref[DEFAULT_CFG] = u_ref.HALF_DIV;
    end

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic report_mismatch(input int unsigned config_id, input int unsigned cycle, input string what);
        $display("TEST FAIL tb_mpu_reg_spi_equivalence %s config %0d (half period %0d) cycle %0d at %0t ps",
                 what, config_id, CFG_HALF[config_id], cycle, $realtime);
        $display("  {busy, done, sclk, mosi, cs_n, rdata, rdata16} sv %b ref %b vhd %b",
                 out_sv[config_id], out_ref[config_id], out_vhd[config_id]);
        $finish;
    endtask

    task automatic compare(input int unsigned cycle);
        checks++;
        for (int unsigned c = 0; c < CONFIGS; c++) begin
            if (out_sv[c] !== out_ref[c] || out_sv[c] !== out_vhd[c]) report_mismatch(c, cycle, "outputs");
        end
    endtask

    initial begin : stim_proc
        logic coverage_ok;

        foreach (dones[c]) begin
            accepted_short[c] = 0; accepted_long[c] = 0; ignored_starts[c] = 0; dones[c] = 0; resets_busy[c] = 0;
        end

        // 1단계 : 리셋 전
        #PRE_RESET;
        compare(0);
        for (int unsigned c = 0; c < CONFIGS; c++) begin
            if (half_sv[c] != CFG_HALF[c] || half_ref[c] != CFG_HALF[c])
                report_mismatch(c, 0, $sformatf("half period sv %0d ref %0d", half_sv[c], half_ref[c]));
        end

        repeat (RESET_CYCLES) @(negedge clk);
        compare(0);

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
            rd       = random_below(2);
            read_two = random_below(2);
            addr     = SPI_ADDR_W'($random(seed));
            wdata    = SPI_BYTE_W'($random(seed));
            miso     = random_below(2);

            resets += rst;
            for (int unsigned c = 0; c < CONFIGS; c++) begin
                if (rst && out_sv[c][BUSY_BIT]) resets_busy[c]++;
                if (!rst && start) begin
                    if (out_sv[c][BUSY_BIT])  ignored_starts[c]++;
                    else if (read_two)        accepted_long[c]++;
                    else                      accepted_short[c]++;
                end
            end
            @(negedge clk);
            compare(cycle);
            for (int unsigned c = 0; c < CONFIGS; c++) dones[c] += out_sv[c][DONE_BIT];
        end

        coverage_ok = 1'b1;
        for (int unsigned c = 0; c < CONFIGS; c++) begin
            $display("tb_mpu_reg_spi_equivalence config %0d half period %0d: %0d short / %0d long starts, %0d done, %0d ignored starts, %0d resets during transfer",
                     c, CFG_HALF[c], accepted_short[c], accepted_long[c], dones[c], ignored_starts[c], resets_busy[c]);
            if (accepted_short[c] == 0 || accepted_long[c] == 0 || dones[c] == 0 || ignored_starts[c] == 0 || resets_busy[c] == 0)
                coverage_ok = 1'b0;
        end
        if (!coverage_ok) begin
            $display("TEST FAIL tb_mpu_reg_spi_equivalence coverage");
            $finish;
        end
        $display("TEST PASS tb_mpu_reg_spi_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles) in 5 divider settings (half period 10, 17, 63, 2, 1 clocks); %0d resets; done %0d / %0d / %0d / %0d / %0d",
                 checks, CYCLES, resets, dones[0], dones[1], dones[DEFAULT_CFG], dones[2], dones[3]);
        $finish;
    end

endmodule : tb_mpu_reg_spi_equivalence
