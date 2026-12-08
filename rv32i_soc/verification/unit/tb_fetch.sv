module tb_fetch;
    import rv32_pkg::*;
    logic clk = 0, reset = 1;
    logic redirect, stop, req_valid, req_ready, resp_valid, resp_ready, resp_error;
    logic item_valid, item_ready, item_fault, discarding;
    logic [31:0] redirect_pc, req_addr, resp_data, item_pc, item_instruction;
    trap_cause_t item_cause;
    rv32_fetch dut (.*);
    always #5 clk = !clk;

    task automatic tick;
        @(posedge clk);
        @(negedge clk);
    endtask

    initial begin : test_proc
        redirect = 0;
        stop = 0;
        redirect_pc = 32'h40;
        req_ready = 0;
        resp_valid = 0;
        resp_data = 32'h1234;
        resp_error = 0;
        item_ready = 0;
        tick();
        reset = 0;
        tick();
        if (!req_valid || req_addr != 0) $fatal(1, "First request must target reset PC");

        redirect = 1;
        tick();
        redirect = 0;
        if (!req_valid || req_addr != 0) $fatal(1, "Stalled request changed on redirect");
        req_ready = 1;
        tick();
        req_ready = 0;
        resp_valid = 1;
        resp_error = 1;
        #1;
        if (!resp_ready || !discarding || item_valid)
            $fatal(1, "Wrong-path fetch fault was not drained");
        tick();
        resp_valid = 0;
        resp_error = 0;
        if (!req_valid || req_addr != 32'h40) $fatal(1, "Redirect target missing");

        req_ready = 1;
        tick();
        req_ready = 0;
        resp_valid = 1;
        #1;
        if (!item_valid || resp_ready || item_pc != 32'h40 || item_instruction != 32'h1234)
            $fatal(1, "Valid fetch response was not held");
        item_ready = 1;
        tick();
        resp_valid = 0;
        if (!req_valid || req_addr != 32'h44) $fatal(1, "Sequential PC incorrect");

        stop = 1;
        req_ready = 1;
        tick();
        stop = 0;
        req_ready = 0;
        resp_valid = 1;
        #1;
        if (!discarding || item_valid) $fatal(1, "Stop must drain outstanding response");
        tick();
        resp_valid = 0;
        repeat (3) tick();
        if (req_valid || item_valid) $fatal(1, "Stopped front end issued a request");

        reset = 1;
        tick();
        reset = 0;
        tick();
        if (!req_valid || req_addr != 0) $fatal(1, "Reset did not restart fetch");
        $display("PASS tb_fetch");
        $finish;
    end
endmodule
