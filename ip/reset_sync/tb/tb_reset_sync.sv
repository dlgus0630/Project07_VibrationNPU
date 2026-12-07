//------------------------------------------------------------
// TB: tb_reset_sync (IP 단독 시험, DUT : ip/reset_sync/rtl/reset_sync.sv)
// TC1 : 전원 투입 리셋, 비동기 인가
// TC2 : 해제는 첫 상승 에지에서 일어나지 않고 두 번째 상승 에지에서 일어난다
// TC3 : 해제 도중 재인가는 비동기이고, 해제를 처음부터 다시 센다
// TC4 : 여러 클럭에 걸친 인가 뒤 해제 (SVA A2를 한 번 더 실행)
// SVA A1 : async_reset이 1로 표본화되면 sync_reset도 1
// SVA A2 : 마지막 인가(클럭 사이의 짧은 펄스 포함) 뒤 정확히 두 번째 상승 에지에서 해제.
//          TB의 기준 카운터(edges_since_assert)와 매 상승 에지에 비교한다.
// 원래 위치 : fourier/tb_vhdl/tb_reset_sync_vhdl.vhd (TC1~TC3). 대응은 docs/tb_migration_map.md
//------------------------------------------------------------
`timescale 1ns/1ps
module tb_reset_sync;

    localparam realtime CLK_HALF = 5ns;
    localparam realtime SETTLE   = 1ps;
    localparam int unsigned RELEASE_CLOCKS     = 2;
    localparam int unsigned MIN_RELEASE_CHECKS = 2;

    logic clk         = 1'b0;
    logic async_reset = 1'b0;
    logic sync_reset;
    int unsigned edges_since_assert = 0;
    int unsigned release_checks     = 0;

    reset_sync dut (
        .clk         (clk),
        .async_reset (async_reset),
        .sync_reset  (sync_reset)
    );

    // VHDL TB와 같은 클럭 : 0에서 시작해 5 ns에 첫 상승 에지
    always begin : clock_gen_proc
        #CLK_HALF clk = 1'b1;
        #CLK_HALF clk = 1'b0;
    end

    task automatic fail(input string message);
        $display("TEST FAIL tb_reset_sync %s at %0t", message, $time);
        $finish;
    endtask

    a_async_assert : assert property (@(posedge clk) async_reset |-> sync_reset)
        else fail("A1 sync_reset low while async_reset high");

    // 기준 카운터 : 마지막 인가 뒤 지난 상승 에지 수. 인가(짧은 펄스 포함)는 즉시 0으로 되돌린다.
    // release_checks는 카운터가 RELEASE_CLOCKS에 닿은 횟수, 즉 A2가 실제로 해제를 검사한 횟수다.
    always @(posedge clk or posedge async_reset) begin : release_model_proc
        if (async_reset) begin
            edges_since_assert = 0;
        end else if (edges_since_assert < RELEASE_CLOCKS) begin
            edges_since_assert++;
            if (edges_since_assert == RELEASE_CLOCKS) release_checks++;
        end
    end

    a_release_two_clocks : assert property (@(posedge clk)
        sync_reset == (edges_since_assert < RELEASE_CLOCKS))
        else fail("A2 release was not exactly two clocks");

    initial begin : stim_proc
        #SETTLE;
        if (sync_reset !== 1'b1) fail("TC1 power-on reset missing");
        #2ns;
        async_reset = 1'b1;
        #SETTLE;
        if (sync_reset !== 1'b1) fail("TC1 asynchronous assertion");

        @(negedge clk);
        async_reset = 1'b0;
        @(posedge clk);
        #SETTLE;
        if (sync_reset !== 1'b1) fail("TC2 released on first clock");
        @(posedge clk);
        #SETTLE;
        if (sync_reset !== 1'b0) fail("TC2 not released on second clock");

        #2ns;
        async_reset = 1'b1;
        #SETTLE;
        if (sync_reset !== 1'b1) fail("TC3 reassertion was not asynchronous");
        async_reset = 1'b0;
        @(posedge clk);
        #SETTLE;
        if (sync_reset !== 1'b1) fail("TC3 first release clock");
        #1ns;
        async_reset = 1'b1;
        #SETTLE;
        async_reset = 1'b0;
        @(posedge clk);
        #SETTLE;
        if (sync_reset !== 1'b1) fail("TC3 release did not restart");
        @(posedge clk);
        #SETTLE;
        if (sync_reset !== 1'b0) fail("TC3 restarted release incomplete");

        @(negedge clk);
        async_reset = 1'b1;
        repeat (3) @(negedge clk);
        async_reset = 1'b0;
        repeat (4) @(negedge clk);
        if (sync_reset !== 1'b0) fail("TC4 release after multi-cycle assertion");

        if (release_checks < MIN_RELEASE_CHECKS) fail("A2 was not exercised");
        $display("TEST PASS tb_reset_sync power-on, async assertion, two-clock release, retrigger; SVA release checks %0d",
                 release_checks);
        $finish;
    end

endmodule : tb_reset_sync
