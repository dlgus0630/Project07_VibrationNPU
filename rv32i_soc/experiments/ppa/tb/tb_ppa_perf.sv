// Cycle measurement bench shared by both cores.
//   default         : rv32_reference_core (M1, multi-cycle)
//   -d PPA_CORE_M2  : rv32_pipeline_core  (M2, 5-stage)
// Both cores see the same rv32_sync_bram IMEM/DMEM and the same ppa_wait_gate
// windows. The manifest perf_suite.txt lists one run per line:
//   <run> <if_req_period> <if_resp_period> <data_req_period> <data_resp_period> <flags> <image>
// flags bit 0 prints one CYC line per clock for cycle tables.
// Plusarg +vcd=<file> dumps a small set of signals to a VCD file.
//
// Termination: the clock edge at which `halted` rises (the trap/EBREAK/ECALL
// retire event is registered on that same edge). `cycles` counts clock edges
// from the first edge after reset release up to and including that edge.
// `retired` counts trace events without trace_trap (the final trap is excluded).
module tb_ppa_perf;
    import rv32_pkg::*;
    localparam int WORDS = 1024;
    localparam int MAX_CYCLES = 400000;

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

    logic if_ram_req_valid, if_ram_req_ready, if_ram_resp_valid, if_ram_resp_ready;
    logic data_ram_req_valid, data_ram_req_ready, data_ram_resp_valid, data_ram_resp_ready;
    int cycle;
    int if_req_period = 0, if_resp_period = 0, data_req_period = 0, data_resp_period = 0;
    logic report_events = 0, cycle_trace = 0;

`ifdef PPA_CORE_M2
    rv32_pipeline_core dut (.*);
`else
    rv32_reference_core dut (.*);
`endif
    always #5 clk = !clk;

    always @(posedge clk) begin : cycle_counter_proc
        if (reset) cycle <= 0;
        else cycle <= cycle + 1;
    end

    ppa_wait_gate if_gate (
        .clk, .reset, .cycle, .req_period(if_req_period), .resp_period(if_resp_period),
        .cpu_req_valid(if_req_valid), .cpu_req_ready(if_req_ready),
        .cpu_resp_valid(if_resp_valid), .cpu_resp_ready(if_resp_ready),
        .ram_req_valid(if_ram_req_valid), .ram_req_ready(if_ram_req_ready),
        .ram_resp_valid(if_ram_resp_valid), .ram_resp_ready(if_ram_resp_ready)
    );
    ppa_wait_gate data_gate (
        .clk, .reset, .cycle, .req_period(data_req_period), .resp_period(data_resp_period),
        .cpu_req_valid(data_req_valid), .cpu_req_ready(data_req_ready),
        .cpu_resp_valid(data_resp_valid), .cpu_resp_ready(data_resp_ready),
        .ram_req_valid(data_ram_req_valid), .ram_req_ready(data_ram_req_ready),
        .ram_resp_valid(data_ram_resp_valid), .ram_resp_ready(data_ram_resp_ready)
    );

    rv32_sync_bram #(.WORDS(WORDS)) imem (
        .clk, .reset, .req_valid(if_ram_req_valid), .req_ready(if_ram_req_ready),
        .req_addr(if_req_addr), .req_wdata(32'b0), .req_wstrb(4'b0),
        .resp_valid(if_ram_resp_valid), .resp_ready(if_ram_resp_ready),
        .resp_rdata(if_resp_data), .resp_error(if_resp_error)
    );
    rv32_sync_bram #(.WORDS(WORDS), .BASE_ADDRESS(32'h1000_0000)) dmem (
        .clk, .reset, .req_valid(data_ram_req_valid), .req_ready(data_ram_req_ready),
        .req_addr(data_req_addr), .req_wdata(data_req_wdata), .req_wstrb(data_req_wstrb),
        .resp_valid(data_ram_resp_valid), .resp_ready(data_ram_resp_ready),
        .resp_rdata(data_resp_data), .resp_error(data_resp_error)
    );

    // Contract checks copied from the existing benches (sanity only).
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

    // Port-level counters, identical for both cores.
    int c_cycles, c_retired;
    int c_if_req, c_if_req_wait, c_if_resp_wait, c_if_resp_hold;
    int c_data_req, c_data_store, c_data_req_wait, c_data_resp_wait, c_data_resp_hold;
    logic if_outstanding, data_outstanding;

`ifdef PPA_CORE_M2
    // Hierarchical observation of M2 internals. Alternative M2 RTL must keep these names.
    wire        w_ifid_valid = dut.if_id.valid;
    wire [31:0] w_ifid_pc = dut.if_id.pc;
    wire [31:0] w_ifid_ir = dut.if_id.instruction;
    wire        w_idex_valid = dut.id_ex.valid;
    wire [31:0] w_idex_pc = dut.id_ex.pc;
    wire [31:0] w_idex_ir = dut.id_ex.instruction;
    wire        w_exmem_valid = dut.ex_mem.valid;
    wire [31:0] w_exmem_pc = dut.ex_mem.pc;
    wire [31:0] w_exmem_ir = dut.ex_mem.instruction;
    wire        w_memwb_valid = dut.mem_wb.valid;
    wire [31:0] w_memwb_pc = dut.mem_wb.pc;
    wire [31:0] w_memwb_ir = dut.mem_wb.instruction;
    wire        w_ex_issue = dut.ex_issue;
    wire        w_id_issue = dut.id_issue;
    wire        w_load_use_stall = dut.load_use_stall;
    wire        w_mem_ready = dut.mem_ready;
    wire        w_mem_complete = dut.mem_complete;
    wire        w_mem_trap = dut.mem_trap;
    wire        w_redirect = dut.pipeline_redirect;
    wire        w_flush = dut.flush_younger;
    wire        w_fetch_discard = dut.fetch_discarding;
    wire        w_forward_mem = dut.forward_mem;
    wire        w_forward_wb = dut.forward_wb;
    wire        w_redirect_branch = dut.pipeline_redirect && dut.id_ex.kind == OP_BRANCH;

    int m2_ex_issue, m2_ex_mem_hold, m2_ex_load_use, m2_ex_other_hold;
    int m2_ex_empty_startup, m2_ex_empty_refill, m2_ex_empty_fetch;
    int m2_mem_busy, m2_mem_ops, m2_redirects, m2_redirect_branch, m2_flushed_ifid, m2_fetch_discard;
    int m2_ex_forward, m2_wb_forward, m2_load_use_mem_wait;
    logic m2_startup, m2_refill;
`else
    wire [2:0]  w_m1_state = dut.state;
    wire [31:0] w_m1_pc = dut.pc;
    wire [31:0] w_m1_ir = dut.instruction;
    int m1_fetch_req, m1_fetch_resp, m1_execute, m1_data_req, m1_data_resp;
`endif

    always @(posedge clk) begin : count_proc
        if (reset) begin
            c_cycles <= 0; c_retired <= 0;
            c_if_req <= 0; c_if_req_wait <= 0; c_if_resp_wait <= 0; c_if_resp_hold <= 0;
            c_data_req <= 0; c_data_store <= 0; c_data_req_wait <= 0; c_data_resp_wait <= 0;
            c_data_resp_hold <= 0;
            if_outstanding <= 1'b0; data_outstanding <= 1'b0;
`ifdef PPA_CORE_M2
            m2_ex_issue <= 0; m2_ex_mem_hold <= 0; m2_ex_load_use <= 0; m2_ex_other_hold <= 0;
            m2_ex_empty_startup <= 0; m2_ex_empty_refill <= 0; m2_ex_empty_fetch <= 0;
            m2_mem_busy <= 0; m2_mem_ops <= 0; m2_redirects <= 0; m2_redirect_branch <= 0;
            m2_flushed_ifid <= 0; m2_fetch_discard <= 0; m2_ex_forward <= 0; m2_wb_forward <= 0;
            m2_load_use_mem_wait <= 0;
            m2_startup <= 1'b1; m2_refill <= 1'b0;
`else
            m1_fetch_req <= 0; m1_fetch_resp <= 0; m1_execute <= 0; m1_data_req <= 0; m1_data_resp <= 0;
`endif
        end else begin
            if (if_resp_valid && if_resp_ready) if_outstanding <= 1'b0;
            if (if_req_valid && if_req_ready) if_outstanding <= 1'b1;
            if (data_resp_valid && data_resp_ready) data_outstanding <= 1'b0;
            if (data_req_valid && data_req_ready) data_outstanding <= 1'b1;
            if (!halted) begin
                c_cycles <= c_cycles + 1;
                if (trace_valid && !trace_trap) c_retired <= c_retired + 1;
                if (if_req_valid && if_req_ready) c_if_req <= c_if_req + 1;
                if (if_req_valid && !if_req_ready) c_if_req_wait <= c_if_req_wait + 1;
                if (if_outstanding && !if_resp_valid) c_if_resp_wait <= c_if_resp_wait + 1;
                if (if_resp_valid && !if_resp_ready) c_if_resp_hold <= c_if_resp_hold + 1;
                if (data_req_valid && data_req_ready) begin
                    c_data_req <= c_data_req + 1;
                    if (data_req_wstrb != 0) c_data_store <= c_data_store + 1;
                end
                if (data_req_valid && !data_req_ready) c_data_req_wait <= c_data_req_wait + 1;
                if (data_outstanding && !data_resp_valid) c_data_resp_wait <= c_data_resp_wait + 1;
                if (data_resp_valid && !data_resp_ready) c_data_resp_hold <= c_data_resp_hold + 1;
`ifdef PPA_CORE_M2
                // EX-slot accounting: every cycle falls in exactly one bucket.
                if (w_idex_valid) begin
                    if (w_ex_issue) m2_ex_issue <= m2_ex_issue + 1;
                    else if (!w_mem_ready) m2_ex_mem_hold <= m2_ex_mem_hold + 1;
                    else if (w_load_use_stall && !w_mem_trap) m2_ex_load_use <= m2_ex_load_use + 1;
                    else m2_ex_other_hold <= m2_ex_other_hold + 1;
                end else if (m2_startup) m2_ex_empty_startup <= m2_ex_empty_startup + 1;
                else if (m2_refill) m2_ex_empty_refill <= m2_ex_empty_refill + 1;
                else m2_ex_empty_fetch <= m2_ex_empty_fetch + 1;
                if (w_idex_valid && w_load_use_stall && !w_mem_ready)
                    m2_load_use_mem_wait <= m2_load_use_mem_wait + 1;
                if (w_exmem_valid && !w_mem_complete) m2_mem_busy <= m2_mem_busy + 1;
                if (w_mem_complete && w_exmem_valid && !dut.ex_mem.trap && (dut.ex_mem.load || dut.ex_mem.store))
                    m2_mem_ops <= m2_mem_ops + 1;
                if (w_redirect) begin
                    m2_redirects <= m2_redirects + 1;
                    if (w_redirect_branch) m2_redirect_branch <= m2_redirect_branch + 1;
                    if (w_ifid_valid) m2_flushed_ifid <= m2_flushed_ifid + 1;
                end
                if (w_fetch_discard) m2_fetch_discard <= m2_fetch_discard + 1;
                if (w_ex_issue && w_forward_mem) m2_ex_forward <= m2_ex_forward + 1;
                if (w_ex_issue && w_forward_wb) m2_wb_forward <= m2_wb_forward + 1;
                if (w_id_issue) begin
                    m2_startup <= 1'b0;
                    m2_refill <= 1'b0;
                end
                if (w_redirect) m2_refill <= 1'b1;
`else
                case (w_m1_state)
                    3'd0: m1_fetch_req <= m1_fetch_req + 1;
                    3'd1: m1_fetch_resp <= m1_fetch_resp + 1;
                    3'd2: m1_execute <= m1_execute + 1;
                    3'd3: m1_data_req <= m1_data_req + 1;
                    3'd4: m1_data_resp <= m1_data_resp + 1;
                    default: ;
                endcase
`endif
            end
        end
    end

    // One line per clock (values before the edge) for cycle tables.
    always @(posedge clk) begin : cycle_trace_proc
        if (cycle_trace && !reset && !halted) begin
`ifdef PPA_CORE_M2
            $display("CYC %0d ifq=%0d%0d ifa=%08x ifr=%0d%0d ifd=%08x disc=%0d id=%0d %08x %08x ex=%0d %08x %08x iss=%0d mem=%0d %08x %08x cpl=%0d wb=%0d %08x %08x lu=%0d mrdy=%0d red=%0d dq=%0d%0d da=%08x dw=%01x dr=%0d%0d tr=%0d %08x",
                     cycle, if_req_valid, if_req_ready, if_req_addr, if_resp_valid, if_resp_ready, if_resp_data,
                     w_fetch_discard, w_ifid_valid, w_ifid_pc, w_ifid_ir, w_idex_valid, w_idex_pc, w_idex_ir,
                     w_ex_issue, w_exmem_valid, w_exmem_pc, w_exmem_ir, w_mem_complete,
                     w_memwb_valid, w_memwb_pc, w_memwb_ir, w_load_use_stall, w_mem_ready, w_redirect,
                     data_req_valid, data_req_ready, data_req_addr, data_req_wstrb,
                     data_resp_valid, data_resp_ready, trace_valid, trace_pc);
`else
            $display("CYC %0d st=%0d pc=%08x ir=%08x ifq=%0d%0d ifa=%08x ifr=%0d%0d ifd=%08x dq=%0d%0d da=%08x dw=%01x dr=%0d%0d tr=%0d %08x",
                     cycle, w_m1_state, w_m1_pc, w_m1_ir, if_req_valid, if_req_ready, if_req_addr,
                     if_resp_valid, if_resp_ready, if_resp_data, data_req_valid, data_req_ready,
                     data_req_addr, data_req_wstrb, data_resp_valid, data_resp_ready, trace_valid, trace_pc);
`endif
        end
    end

    always @(posedge clk) begin : data_event_proc
        if (report_events && !reset && data_req_valid && data_req_ready)
            $display("DATA %08x %08x %01x", data_req_addr, data_req_wdata, data_req_wstrb);
    end

    always @(negedge clk) begin : print_trace_proc
        if (report_events && !reset && trace_valid)
            $display("TRACE %08x %08x %01x %01x %02x %08x %08x %08x %01x",
                     trace_pc, trace_instruction, trace_trap, trace_cause, trace_rd,
                     trace_rd_value, trace_store_addr, trace_store_data, trace_store_mask);
    end

    initial begin : test_proc
        int descriptor, run_count, run_id, flags, scanned;
        string image, vcd_name;

        if ($value$plusargs("vcd=%s", vcd_name)) begin
            $dumpfile(vcd_name);
`ifdef PPA_CORE_M2
            $dumpvars(0, clk, reset, cycle, if_req_valid, if_req_ready, if_req_addr,
                      if_resp_valid, if_resp_ready, if_resp_data,
                      data_req_valid, data_req_ready, data_req_addr, data_req_wdata, data_req_wstrb,
                      data_resp_valid, data_resp_ready, data_resp_data,
                      trace_valid, trace_trap, trace_pc, halted,
                      w_ifid_valid, w_ifid_pc, w_idex_valid, w_idex_pc, w_exmem_valid, w_exmem_pc,
                      w_memwb_valid, w_memwb_pc, w_ex_issue, w_load_use_stall, w_mem_ready,
                      w_redirect, w_flush, w_fetch_discard);
`else
            $dumpvars(0, clk, reset, cycle, if_req_valid, if_req_ready, if_req_addr,
                      if_resp_valid, if_resp_ready, if_resp_data,
                      data_req_valid, data_req_ready, data_req_addr, data_req_wdata, data_req_wstrb,
                      data_resp_valid, data_resp_ready, data_resp_data,
                      trace_valid, trace_trap, trace_pc, halted,
                      w_m1_state, w_m1_pc, w_m1_ir);
`endif
        end

        descriptor = $fopen("perf_suite.txt", "r");
        if (descriptor == 0) $fatal(1, "Cannot open perf_suite.txt");
        scanned = $fscanf(descriptor, "%d", run_count);
        if (scanned != 1 || run_count < 1) $fatal(1, "Invalid manifest");

        for (int index = 0; index < run_count; index++) begin
            scanned = $fscanf(descriptor, "%d %d %d %d %d %d %s", run_id, if_req_period, if_resp_period,
                              data_req_period, data_resp_period, flags, image);
            if (scanned != 7 || run_id != index) $fatal(1, "Invalid manifest line %0d", index);
            @(negedge clk);
            $readmemh(image, imem.memory);
            for (int word = 0; word < WORDS; word++) dmem.memory[word] = 32'b0;
            cycle_trace = flags[0];
            repeat (2) @(posedge clk);
            #1 reset = 0;
            report_events = 1;
            $display("CASE %0d", run_id);
            for (int wait_cycles = 0; !halted && wait_cycles < MAX_CYCLES; wait_cycles++) begin
                @(posedge clk);
                #1;
            end
            if (!halted) $fatal(1, "Timeout in case %0d", run_id);
            repeat (25) @(posedge clk);
            #1;
            if (if_req_valid || if_ram_resp_valid || data_req_valid || data_ram_resp_valid)
                $fatal(1, "Stopped core did not drain in case %0d", run_id);
`ifdef PPA_CORE_M2
            $display("STATS %0d core=m2 cycles=%0d retired=%0d if_req=%0d if_req_wait=%0d if_resp_wait=%0d if_resp_hold=%0d data_req=%0d data_store=%0d data_req_wait=%0d data_resp_wait=%0d data_resp_hold=%0d ex_issue=%0d ex_mem_hold=%0d ex_load_use=%0d ex_other_hold=%0d ex_empty_startup=%0d ex_empty_refill=%0d ex_empty_fetch=%0d load_use_mem_wait=%0d mem_busy=%0d mem_ops=%0d redirects=%0d redirect_branch=%0d flushed_ifid=%0d fetch_discard=%0d ex_forward=%0d wb_forward=%0d",
                     run_id, c_cycles, c_retired, c_if_req, c_if_req_wait, c_if_resp_wait, c_if_resp_hold,
                     c_data_req, c_data_store, c_data_req_wait, c_data_resp_wait, c_data_resp_hold,
                     m2_ex_issue, m2_ex_mem_hold, m2_ex_load_use, m2_ex_other_hold,
                     m2_ex_empty_startup, m2_ex_empty_refill, m2_ex_empty_fetch, m2_load_use_mem_wait,
                     m2_mem_busy, m2_mem_ops, m2_redirects, m2_redirect_branch, m2_flushed_ifid,
                     m2_fetch_discard, m2_ex_forward, m2_wb_forward);
`else
            $display("STATS %0d core=m1 cycles=%0d retired=%0d if_req=%0d if_req_wait=%0d if_resp_wait=%0d if_resp_hold=%0d data_req=%0d data_store=%0d data_req_wait=%0d data_resp_wait=%0d data_resp_hold=%0d st_fetch_req=%0d st_fetch_resp=%0d st_execute=%0d st_data_req=%0d st_data_resp=%0d",
                     run_id, c_cycles, c_retired, c_if_req, c_if_req_wait, c_if_resp_wait, c_if_resp_hold,
                     c_data_req, c_data_store, c_data_req_wait, c_data_resp_wait, c_data_resp_hold,
                     m1_fetch_req, m1_fetch_resp, m1_execute, m1_data_req, m1_data_resp);
`endif
            report_events = 0;
            cycle_trace = 0;
            reset = 1;
        end
        $fclose(descriptor);
        $display("PASS tb_ppa_perf");
        $finish;
    end
endmodule
