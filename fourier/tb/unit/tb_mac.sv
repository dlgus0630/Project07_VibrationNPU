//------------------------------------------------------------
// TB: tb_mac (단위 시험, DUT : fourier/rtl/accel/mac_pe.sv)
// TC1 reset : rst 동안 acc = 0
// TC2 clear 우선 : clear와 enable이 함께 1이면 bias를 싣는다
// TC3 signed 곱 : 123456 + (-128 × 127) = 107200
// TC4 hold : enable = 0이면 유지
// TC5 INT32 wrap : 0x7FFFFFFF + 1 × 1 = 0x80000000
// TC6 전수 : signed INT8 65,536쌍 × bias 123456, 이어서 hold
// TC7 rst 우선 : rst, clear, enable이 함께 1이면 acc = 0
// SVA A1 rst → 다음 클럭 acc = 0, A2 clear → bias, A3 enable → acc + x × weight (INT32 wrap), A4 그 밖에는 유지.
//     기대값은 DUT와 다른 방식(32비트 int 연산)으로 계산한다.
// 원래 위치 : fourier/tb_vhdl/tb_mac_pe_vhdl.vhd (TC1~TC5), fourier/tb_vhdl/tb_mac.sv (TC6)
// 대응은 docs/tb_migration_map.md
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_mac;
    import vibration_types_pkg::*;

    localparam realtime     CLK_HALF    = 5ns;
    localparam realtime     TIMEOUT     = 5ms;
    localparam int          INT8_MIN    = -(2 ** (INT8_W - 1));
    localparam int          INT8_MAX    = 2 ** (INT8_W - 1) - 1;
    localparam int32_t      INT32_MAX   = 32'sh7FFF_FFFF;
    localparam int32_t      INT32_MIN   = 32'sh8000_0000;
    localparam int32_t      TEST_BIAS   = 123_456;
    localparam int32_t      TC3_EXPECT  = 107_200;           // 123456 + (-128 × 127)
    localparam int8_t       ONE         = 8'sd1;
    localparam int unsigned HOLD_CYCLES = 3;
    localparam int unsigned MIN_CHECKS  = 2;

    logic   clk    = 1'b0;
    logic   rst    = 1'b1;
    logic   clear  = 1'b0;
    logic   enable = 1'b0;
    int8_t  x      = '0;
    int8_t  weight = '0;
    int32_t bias   = '0;
    int32_t acc;
    int32_t expected_acc;
    int unsigned reset_checks      = 0;
    int unsigned clear_checks      = 0;
    int unsigned accumulate_checks = 0;
    int unsigned hold_checks       = 0;

    mac_pe dut (
        .clk    (clk),
        .rst    (rst),
        .clear  (clear),
        .enable (enable),
        .x      (x),
        .weight (weight),
        .bias   (bias),
        .acc    (acc)
    );

    // VHDL TB와 같은 클럭 : 0에서 시작해 5 ns에 첫 상승 에지
    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    task automatic fail(input string message);
        $display("TEST FAIL tb_mac %s at %0t ps", message, $realtime);
        $finish;
    endtask

    // 기대 누산값 : 32비트 int로 더해 INT32 wrap을 그대로 얻는다
    function automatic int32_t mac_model(input int32_t acc_in, input int8_t a, input int8_t b);
        return int32_t'(int'(acc_in) + int'(a) * int'(b));
    endfunction

    a_reset : assert property (@(posedge clk) rst |=> acc == '0)
        else fail("A1 rst did not clear acc");
    a_clear : assert property (@(posedge clk) !rst && clear |=> acc == $past(bias))
        else fail("A2 clear did not load bias");
    a_accumulate : assert property (@(posedge clk) !rst && !clear && enable
                                    |=> acc == mac_model($past(acc), $past(x), $past(weight)))
        else fail("A3 accumulate");
    a_hold : assert property (@(posedge clk) !rst && !clear && !enable |=> acc == $past(acc))
        else fail("A4 hold");

    // 각 assertion의 앞 조건이 실제로 참이었던 횟수
    always @(posedge clk) begin : assertion_count_proc
        if (rst)          reset_checks++;
        else if (clear)   clear_checks++;
        else if (enable)  accumulate_checks++;
        else              hold_checks++;
    end

    initial begin : stim_proc
        @(negedge clk);
        if (acc !== '0) fail("TC1 reset");

        rst    = 1'b0;
        clear  = 1'b1;
        enable = 1'b1;
        bias   = TEST_BIAS;
        x      = int8_t'(INT8_MIN);
        weight = int8_t'(INT8_MAX);
        @(negedge clk);
        if (acc !== TEST_BIAS) fail("TC2 clear priority");

        clear = 1'b0;
        @(negedge clk);
        if (acc !== TC3_EXPECT) fail("TC3 signed product");

        enable = 1'b0;
        @(negedge clk);
        if (acc !== TC3_EXPECT) fail("TC4 hold");

        clear = 1'b1;
        bias  = INT32_MAX;
        @(negedge clk);
        clear  = 1'b0;
        enable = 1'b1;
        x      = ONE;
        weight = ONE;
        @(negedge clk);
        if (acc !== INT32_MIN) fail("TC5 INT32 wrap");

        rst    = 1'b1;
        clear  = 1'b1;
        bias   = TEST_BIAS;
        @(negedge clk);
        if (acc !== '0) fail("TC7 rst priority over clear and enable");
        rst = 1'b0;

        for (int signed_input = INT8_MIN; signed_input <= INT8_MAX; signed_input++) begin
            for (int signed_weight = INT8_MIN; signed_weight <= INT8_MAX; signed_weight++) begin
                clear  = 1'b1;
                enable = 1'b0;
                x      = int8_t'(signed_input);
                weight = int8_t'(signed_weight);
                @(negedge clk);
                clear  = 1'b0;
                enable = 1'b1;
                @(negedge clk);
                expected_acc = TEST_BIAS + int32_t'(signed_input * signed_weight);
                if (acc !== expected_acc) begin
                    fail($sformatf("TC6 signed MAC %0d x %0d", signed_input, signed_weight));
                end
            end
        end
        enable = 1'b0;
        repeat (HOLD_CYCLES) @(negedge clk);
        if (acc !== expected_acc) fail("TC6 hold");

        if (reset_checks < MIN_CHECKS || clear_checks < MIN_CHECKS ||
            accumulate_checks < MIN_CHECKS || hold_checks < MIN_CHECKS) begin
            fail("SVA was not exercised");
        end
        $display("TEST PASS tb_mac reset, clear priority, signed MAC, hold, INT32 wrap, rst priority, 65536 signed INT8 products plus bias and hold; SVA checks rst %0d, clear %0d, accumulate %0d, hold %0d",
                 reset_checks, clear_checks, accumulate_checks, hold_checks);
        $finish;
    end

    initial begin : timeout_proc
        #TIMEOUT;
        fail("timeout");
    end

endmodule : tb_mac
