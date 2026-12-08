module tb_pipeline;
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
    logic if_resp_seen, report_events = 0;
    logic if_request_window, if_response_window, data_request_window, data_response_window;
    int cycle_count, profile;
    int ex_forward, wb_forward, load_bubble, redirects, discarded;
    int branch_during_mem_wait, fault_beats_redirect;

    rv32_pipeline_core dut (.*);
    always #5 clk = !clk;

    assign if_request_window = profile != 2 || cycle_count % 4 == 0;
    assign if_response_window = profile != 2 || cycle_count % 5 == 0 || if_resp_seen;
    assign data_request_window = profile == 0 || cycle_count % 5 == 0;
    assign data_response_window = profile == 0 || cycle_count % 13 == 0;
    assign if_req_ready = if_ram_req_ready && if_request_window;
    assign if_resp_valid = if_ram_resp_valid && if_response_window;
    assign data_req_ready = data_ram_req_ready && data_request_window;
    assign data_resp_valid = data_ram_resp_valid && data_response_window;

    // Once released, an IF response must stay valid even while IF/ID is full.
    always @(posedge clk) begin : hold_if_response_proc
        if (reset) if_resp_seen <= 1'b0;
        else if (if_resp_valid) if_resp_seen <= !if_resp_ready;
    end

    rv32_sync_bram #(.WORDS(1024)) imem (
        .clk, .reset, .req_valid(if_req_valid && if_request_window), .req_ready(if_ram_req_ready),
        .req_addr(if_req_addr), .req_wdata(32'b0), .req_wstrb(4'b0),
        .resp_valid(if_ram_resp_valid), .resp_ready(if_resp_ready && if_response_window),
        .resp_rdata(if_resp_data), .resp_error(if_resp_error)
    );
    rv32_sync_bram #(.WORDS(1024), .BASE_ADDRESS(32'h1000_0000)) dmem (
        .clk, .reset, .req_valid(data_req_valid && data_request_window), .req_ready(data_ram_req_ready),
        .req_addr(data_req_addr), .req_wdata(data_req_wdata), .req_wstrb(data_req_wstrb),
        .resp_valid(data_ram_resp_valid), .resp_ready(data_resp_ready && data_response_window),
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
        dut.ex_mem.valid && !dut.mem_complete |=> $stable(dut.ex_mem))
        else $fatal(1, "MEM payload changed before completion");

    assert property (@(posedge clk) disable iff (reset)
        dut.id_ex.valid && dut.load_use_stall |-> !dut.ex_issue)
        else $fatal(1, "EX consumed an unfinished load");

    assert property (@(posedge clk) disable iff (reset)
        dut.flush_younger |=> !dut.if_id.valid && !dut.id_ex.valid)
        else $fatal(1, "Flush left a younger instruction valid");

    assert property (@(posedge clk) disable iff (reset)
        dut.mem_trap |-> !dut.pipeline_redirect && !dut.ex_issue)
        else $fatal(1, "Younger EX overtook a MEM fault");

    assert property (@(posedge clk) disable iff (reset)
        trace_valid && trace_trap |-> trace_rd == 0 && trace_store_mask == 0)
        else $fatal(1, "Trap produced a retire side effect");

    always @(posedge clk) begin : observe_pipeline_proc
        if (reset) begin
            cycle_count <= 0;
            ex_forward <= 0;
            wb_forward <= 0;
            load_bubble <= 0;
            redirects <= 0;
            discarded <= 0;
            branch_during_mem_wait <= 0;
            fault_beats_redirect <= 0;
        end else begin
            cycle_count <= cycle_count + 1;
            if (dut.ex_issue && dut.forward_mem) ex_forward <= ex_forward + 1;
            if (dut.ex_issue && dut.forward_wb) wb_forward <= wb_forward + 1;
            if (dut.id_ex.valid && dut.load_use_stall && dut.mem_complete && !dut.mem_trap)
                load_bubble <= load_bubble + 1;
            if (dut.pipeline_redirect) redirects <= redirects + 1;
            if (dut.fetch_discarding) discarded <= discarded + 1;
            if (dut.id_ex.valid && dut.ex_redirect && !dut.mem_ready)
                branch_during_mem_wait <= branch_during_mem_wait + 1;
            if (dut.mem_trap && dut.id_ex.valid && dut.ex_redirect)
                fault_beats_redirect <= fault_beats_redirect + 1;
            if (report_events && data_req_valid && data_req_ready)
                $display("DATA %08x %08x %01x", data_req_addr, data_req_wdata, data_req_wstrb);
        end
    end

    always @(negedge clk) begin : print_trace_proc
        if (report_events && !reset && trace_valid)
            $display("TRACE %08x %08x %01x %01x %02x %08x %08x %08x %01x",
                     trace_pc, trace_instruction, trace_trap, trace_cause, trace_rd,
                     trace_rd_value, trace_store_addr, trace_store_data, trace_store_mask);
    end

    initial begin : test_proc
        int descriptor, test_count, run_number, unused;
        string image;

        descriptor = $fopen("pipeline_suite.txt", "r");
        if (descriptor == 0) $fatal(1, "Cannot open pipeline suite manifest");
        unused = $fscanf(descriptor, "%d", test_count);
        if (unused != 1 || test_count < 1) $fatal(1, "Invalid pipeline suite manifest");

        for (int index = 0; index < test_count; index++) begin
            unused = $fscanf(descriptor, "%d %d %s", run_number, profile, image);
            if (unused != 3 || run_number != index) $fatal(1, "Invalid case manifest");
            @(negedge clk);
            $readmemh(image, imem.memory);
            repeat (2) @(posedge clk);
            #1 reset = 0;
            if (profile == 3) begin
                // Abort a load while memory still owns its response; boot the same image again.
                for (int wait_cycles = 0; wait_cycles < 200; wait_cycles++) begin
                    @(negedge clk);
                    if (data_resp_ready && dut.ex_mem.load && !data_resp_valid) break;
                end
                if (!data_resp_ready || !dut.ex_mem.load || data_resp_valid)
                    $fatal(1, "Reset case did not reach a pending load");
                reset = 1;
                repeat (2) @(posedge clk);
                #1;
                if (trace_valid || if_ram_resp_valid || data_ram_resp_valid)
                    $fatal(1, "Reset left a pending response or retire event");
                reset = 0;
                $display("RESET_ABORT %0d", run_number);
            end
            report_events = 1;
            $display("CASE %0d", run_number);
            for (int wait_cycles = 0; !halted && wait_cycles < 10000; wait_cycles++) begin
                @(posedge clk);
                #1;
            end
            if (!halted) $fatal(1, "Pipeline timeout in case %0d", run_number);
            repeat (25) @(posedge clk);
            #1;
            if (if_req_valid || if_ram_resp_valid || data_req_valid || data_ram_resp_valid)
                $fatal(1, "Stopped pipeline did not drain");
            $display("HAZARDS %0d %0d %0d %0d %0d %0d %0d",
                     ex_forward, wb_forward, load_bubble, redirects, discarded,
                     branch_during_mem_wait, fault_beats_redirect);
            report_events = 0;
            reset = 1;
        end
        $fclose(descriptor);
        $display("PASS tb_pipeline");
        $finish;
    end
endmodule
