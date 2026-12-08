module tb_reference_core;
    logic clk = 0, reset = 1;
    logic if_req_valid, if_req_ready, if_resp_valid, if_resp_ready, if_resp_error;
    logic [31:0] if_req_addr, if_resp_data;
    logic data_req_valid, data_req_ready, data_resp_valid, data_resp_ready, data_resp_error;
    logic [31:0] data_req_addr, data_req_wdata, data_resp_data;
    logic [3:0] data_req_wstrb;
    logic halted, trace_valid, trace_trap;
    logic [31:0] trace_pc, trace_instruction, trace_rd_value, trace_store_addr, trace_store_data;
    logic [3:0] trace_cause, trace_store_mask;
    logic [4:0] trace_rd;
    logic if_ram_req_ready, if_ram_resp_valid, data_ram_req_ready, data_ram_resp_valid;
    logic request_window, response_window;
    int cycle_count = 0;
    int instruction_requests = 0, data_requests = 0, stores = 0;
    int request_waits = 0, response_waits = 0;

    rv32_reference_core dut (.*);
    always #5 clk = !clk;

    // Have both memories wait several deterministic cycles per transaction.
    // From the CPU side a request is held, and a response only becomes visible
    // when the CPU is already in its response state.
    assign request_window = cycle_count % 4 == 0;
    assign response_window = cycle_count % 5 == 0;
    assign if_req_ready = if_ram_req_ready && request_window;
    assign if_resp_valid = if_ram_resp_valid && response_window;
    assign data_req_ready = data_ram_req_ready && request_window;
    assign data_resp_valid = data_ram_resp_valid && response_window;

    rv32_sync_bram #(.WORDS(1024), .INIT_FILE("program.mem")) imem (
        .clk, .reset,
        .req_valid(if_req_valid && request_window), .req_ready(if_ram_req_ready),
        .req_addr(if_req_addr), .req_wdata(32'b0), .req_wstrb(4'b0),
        .resp_valid(if_ram_resp_valid), .resp_ready(if_resp_ready && response_window),
        .resp_rdata(if_resp_data), .resp_error(if_resp_error)
    );

    rv32_sync_bram #(.WORDS(1024), .BASE_ADDRESS(32'h1000_0000)) dmem (
        .clk, .reset,
        .req_valid(data_req_valid && request_window), .req_ready(data_ram_req_ready),
        .req_addr(data_req_addr), .req_wdata(data_req_wdata), .req_wstrb(data_req_wstrb),
        .resp_valid(data_ram_resp_valid), .resp_ready(data_resp_ready && response_window),
        .resp_rdata(data_resp_data), .resp_error(data_resp_error)
    );

    assert property (@(posedge clk) disable iff (reset)
        if_req_valid && !if_req_ready |=> if_req_valid && $stable(if_req_addr))
        else $fatal(1, "IF request changed while stalled");

    assert property (@(posedge clk) disable iff (reset)
        data_req_valid && !data_req_ready |=> data_req_valid &&
        $stable({data_req_addr, data_req_wdata, data_req_wstrb}))
        else $fatal(1, "LSU request changed while stalled");

    assert property (@(posedge clk) disable iff (reset)
        trace_valid && trace_trap |-> trace_rd == 0 && trace_store_mask == 0)
        else $fatal(1, "Trap produced a retire side effect");

    assert property (@(posedge clk) disable iff (reset)
        halted |-> !if_req_valid && !data_req_valid)
        else $fatal(1, "Halted core issued a request");

    always @(posedge clk) begin : count_bus_events
        if (!reset) begin
            if (if_req_valid && if_req_ready) instruction_requests <= instruction_requests + 1;
            if (data_req_valid && data_req_ready) begin
                data_requests <= data_requests + 1;
                if (data_req_wstrb != 0) stores <= stores + 1;
            end
            if ((if_req_valid && !if_req_ready) || (data_req_valid && !data_req_ready))
                request_waits <= request_waits + 1;
            if ((if_resp_ready && !if_resp_valid) || (data_resp_ready && !data_resp_valid))
                response_waits <= response_waits + 1;
            cycle_count <= cycle_count + 1;
        end
    end

    always @(negedge clk) begin : print_trace
        if (!reset && trace_valid)
            $display("TRACE %08x %08x %01x %01x %02x %08x %08x %08x %01x",
                     trace_pc, trace_instruction, trace_trap, trace_cause, trace_rd,
                     trace_rd_value, trace_store_addr, trace_store_data, trace_store_mask);
    end

    initial begin : test_proc
        repeat (3) @(posedge clk);
        #1 reset = 0;
        wait (halted);
        repeat (3) @(posedge clk);
        #1;
        $display("BUS %0d %0d %0d %0d %0d",
                 instruction_requests, data_requests, stores, request_waits, response_waits);
        $display("PASS tb_reference_core");
        $finish;
    end

    initial begin : timeout_proc
        #150000;
        $fatal(1, "Reference core timeout");
    end
endmodule
