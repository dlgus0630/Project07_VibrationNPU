module tb_machine_timer;
    logic clk = 0, reset = 1, tick = 0;
    logic req_valid = 0, req_ready, resp_valid, resp_ready = 0, resp_error, timer_irq;
    logic [31:0] req_addr = 0, req_wdata = 0, resp_rdata;
    logic [3:0] req_wstrb = 0;

    rv32_machine_timer dut (.*);
    always #5 clk = !clk;

    task automatic transfer(input logic [31:0] address, data, expected,
                            input logic [3:0] lanes, input logic error_expected = 0);
        req_addr = address;
        req_wdata = data;
        req_wstrb = lanes;
        req_valid = 1;
        @(negedge clk);
        req_valid = 0;
        repeat (3) begin
            if (!resp_valid || resp_error !== error_expected || resp_rdata !== expected || req_ready)
                $fatal(1, "Timer response or hold failed at %h", address);
            @(negedge clk);
        end
        resp_ready = 1;
        @(negedge clk);
        resp_ready = 0;
        if (resp_valid || !req_ready) $fatal(1, "Timer did not release response");
    endtask

    initial begin : test_proc
        repeat (2) @(negedge clk);
        reset = 0;
        if (timer_irq) $fatal(1, "Spurious timer IRQ on reset");
        transfer(32'h02004004, 1, 0, 4'hf);
        transfer(32'h02004000, 1, 0, 4'hf);
        transfer(32'h0200bff8, 32'hffff_fffe, 0, 4'hf);
        tick = 1;
        repeat (2) @(negedge clk);
        tick = 0;
        if (timer_irq) $fatal(1, "IRQ early at low half carry");
        transfer(32'h0200bffc, 0, 1, 0);
        transfer(32'h0200bff8, 0, 0, 0);
        tick = 1;
        @(negedge clk);
        tick = 0;
        if (!timer_irq) $fatal(1, "IRQ missing at equality");
        transfer(32'h02004000, 3, 0, 4'b0001);
        if (timer_irq) $fatal(1, "IRQ not cleared by a new compare value");
        transfer(32'h02004002, 0, 0, 0, 1);
        $display("PASS tb_machine_timer");
        $finish;
    end
endmodule
