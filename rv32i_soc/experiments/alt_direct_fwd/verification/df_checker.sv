// Variant DF only: assertions and coverage for direct load forwarding.
// Second top level next to tb_pipeline; observation only. The dependency is
// recomputed from pipeline registers, so it does not trust load_use_stall.
module df_checker;
    import rv32_pkg::*;
    logic pending_load, dep_a, dep_b, dep, resp_ok, resp_err, issue;
    logic [4:0] mem_rd;
    int forwards, alu, branch_taken, branch_not_taken, jalr, load_base, store_base, store_data;
    int redirects, ex_traps, both_operands, older_wb_same_rd, error_with_dep, waited_forwards;
    int wait_age;
    bit reported;

    assign mem_rd = tb_pipeline.dut.ex_mem.instruction[11:7];
    assign pending_load = tb_pipeline.dut.ex_mem.valid && !tb_pipeline.dut.ex_mem.trap &&
                          tb_pipeline.dut.ex_mem.load && tb_pipeline.dut.ex_mem.rd_write && mem_rd != 0;
    assign dep_a = tb_pipeline.dut.id_ex.valid && pending_load &&
                   tb_pipeline.dut.id_ex.use_rs1 && tb_pipeline.dut.id_ex.rs1 == mem_rd;
    assign dep_b = tb_pipeline.dut.id_ex.valid && pending_load &&
                   tb_pipeline.dut.id_ex.use_rs2 && tb_pipeline.dut.id_ex.rs2 == mem_rd;
    assign dep = dep_a || dep_b;
    assign resp_ok = tb_pipeline.dut.mem_complete && !tb_pipeline.dut.mem_trap;
    assign resp_err = tb_pipeline.dut.data_resp_valid && tb_pipeline.dut.data_resp_ready &&
                      tb_pipeline.dut.data_resp_error;
    assign issue = tb_pipeline.dut.ex_issue;

    // DF-1: the new source is selected only for an accepted, error-free load response
    // that a valid EX instruction really depends on (x0 excluded by pending_load).
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        tb_pipeline.dut.forward_load |-> tb_pipeline.dut.load_data_valid && dep &&
        tb_pipeline.dut.data_resp_valid && tb_pipeline.dut.data_resp_ready &&
        !tb_pipeline.dut.data_resp_error && tb_pipeline.dut.ex_mem.load)
        else $fatal(1, "DF forwarded without an accepted load response");

    // DF-2: EX consumes a value of a load still in EX/MEM only in that response cycle.
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        dep && issue |-> resp_ok && tb_pipeline.dut.forward_load)
        else $fatal(1, "EX consumed an EX/MEM load before its response");

    // DF-3: the consumed operand is the aligned, extended response word.
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        dep_a && issue |-> tb_pipeline.dut.operand_a == tb_pipeline.dut.mem_load_value)
        else $fatal(1, "Forwarded rs1 differs from the load response");
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        dep_b && issue |-> tb_pipeline.dut.operand_b == tb_pipeline.dut.mem_load_value)
        else $fatal(1, "Forwarded rs2 differs from the load response");

    // DF-4: EX and WB receive the same value from one response.
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        dep_a && issue |=> tb_pipeline.dut.mem_wb.valid && !tb_pipeline.dut.mem_wb.trap &&
        tb_pipeline.dut.mem_wb.value == $past(tb_pipeline.dut.operand_a))
        else $fatal(1, "WB value differs from the rs1 value forwarded to EX");
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        dep_b && issue |=> tb_pipeline.dut.mem_wb.valid && !tb_pipeline.dut.mem_wb.trap &&
        tb_pipeline.dut.mem_wb.value == $past(tb_pipeline.dut.operand_b))
        else $fatal(1, "WB value differs from the rs2 value forwarded to EX");

    // DF-5: the purpose of the variant. A usable response never leaves EX waiting.
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        dep && resp_ok |-> issue)
        else $fatal(1, "Load-use bubble in the DF variant");

    // DF-6: an error response is never consumed and never forwarded.
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        resp_err |-> !issue && !tb_pipeline.dut.forward_load)
        else $fatal(1, "Error load response reached EX");

    // DF-7: with no usable response the operand path equals the base selection,
    // so a waiting EX instruction sees exactly the base operands.
    assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
        !tb_pipeline.dut.load_data_valid |-> !tb_pipeline.dut.forward_load)
        else $fatal(1, "Load source selected outside a response cycle");

    always @(posedge tb_pipeline.clk) begin : coverage_proc
        if (tb_pipeline.reset) begin
            forwards = 0; waited_forwards = 0; alu = 0; branch_taken = 0; branch_not_taken = 0;
            jalr = 0; load_base = 0; store_base = 0; store_data = 0; redirects = 0; ex_traps = 0;
            both_operands = 0; older_wb_same_rd = 0; error_with_dep = 0;
            wait_age = 0;
            reported = 0;
        end else if (!reported) begin
            if (resp_err && dep) error_with_dep++;
            // An older writer of the same register retires while EX waits for the younger load.
            if (dep && !issue && tb_pipeline.dut.wb_write && tb_pipeline.dut.wb_rd == mem_rd)
                older_wb_same_rd++;
            if (dep && issue) begin
                forwards++;
                if (wait_age > 0) waited_forwards++;
                if (dep_a && dep_b) both_operands++;
                if (tb_pipeline.dut.pipeline_redirect) redirects++;
                if (tb_pipeline.dut.ex_trap) ex_traps++;
                case (tb_pipeline.dut.id_ex.kind)
                    OP_ALU: alu++;
                    OP_BRANCH: if (tb_pipeline.dut.ex_redirect) branch_taken++; else branch_not_taken++;
                    OP_JALR: jalr++;
                    OP_LOAD: load_base++;
                    OP_STORE: begin
                        if (dep_a) store_base++;
                        if (dep_b) store_data++;
                    end
                    default: ;
                endcase
            end
            // Cycles a dependent EX instruction has already waited for this load.
            wait_age = (dep && !issue) ? wait_age + 1 : 0;
            if (tb_pipeline.dut.halted) begin
                reported = 1;
                $display("DFCHECK %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                         forwards, waited_forwards, alu, branch_taken, branch_not_taken, jalr,
                         load_base, store_base, store_data, redirects, ex_traps, both_operands,
                         older_wb_same_rd, error_with_dep);
            end
        end
    end
endmodule
