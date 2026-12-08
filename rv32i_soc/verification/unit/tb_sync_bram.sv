module tb_sync_bram;
    logic clk = 0, reset;
    logic req_valid, req_ready, resp_valid, resp_ready, resp_error;
    logic [31:0] req_addr, req_wdata, resp_rdata;
    logic [3:0] req_wstrb;

    rv32_sync_bram #(.WORDS(5), .BASE_ADDRESS(32'h1000_0000)) dut (.*);

    always #5 clk = !clk;

    task automatic request_word(logic [31:0] address, data,
                                logic [3:0] lanes, logic failed,
                                logic [31:0] expected, int hold_cycles);
        @(negedge clk);
        req_valid = 1;
        req_addr = address;
        req_wdata = data;
        req_wstrb = lanes;
        #1;
        if (req_ready !== 1 || resp_valid !== 0)
            $fatal(1, "Expected idle target");
        @(posedge clk);
        #1;
        if (resp_valid !== 1 || resp_error !== failed || resp_rdata !== expected || req_ready !== 0)
            $fatal(1, "Synchronous BRAM response at %h", address);
        @(negedge clk);
        req_valid = 0;
        repeat (hold_cycles) begin
            @(posedge clk);
            #1;
            if (resp_valid !== 1 || resp_rdata !== expected || resp_error !== failed)
                $fatal(1, "BRAM response changed under backpressure");
        end
        @(negedge clk);
        resp_ready = 1;
        @(posedge clk);
        #1;
        if (resp_valid !== 0 || req_ready !== 1)
            $fatal(1, "Response was not consumed");
        @(negedge clk);
        resp_ready = 0;
    endtask

    initial begin : test_proc
        reset = 1;
        req_valid = 0;
        resp_ready = 0;
        req_addr = 0;
        req_wdata = 0;
        req_wstrb = 0;
        @(negedge clk);
        reset = 0;
        request_word(32'h1000_0010, 32'h1020_3040, 4'b1111, 0, 0, 0);
        request_word(32'h1000_0010, 32'haabb_ccdd, 4'b0101, 0, 0, 0);
        request_word(32'h1000_0010, 0, 0, 0, 32'h10bb_30dd, 4);
        request_word(32'h0fff_fffc, '1, 4'b1111, 1, 0, 0);
        request_word(32'h1000_0014, '1, 4'b1111, 1, 0, 2);
        request_word(32'h1000_0011, 0, 0, 1, 0, 0);

        @(negedge clk);
        req_addr = 32'h1000_0010;
        req_valid = 1;
        @(negedge clk);
        reset = 1;
        req_valid = 0;
        @(negedge clk);
        if (resp_valid !== 0 || req_ready !== 0)
            $fatal(1, "Reset did not abort the pending response");
        reset = 0;
        request_word(32'h1000_0010, 0, 0, 0, 32'h10bb_30dd, 0);
        $display("PASS tb_sync_bram");
        $finish;
    end
endmodule
