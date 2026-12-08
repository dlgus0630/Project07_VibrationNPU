// Unit check for rv32_forwarding_df.
// 1. With load_ready = 0 the variant must equal the base rv32_forwarding.
// 2. With load_ready = 1 a matching EX/MEM load supplies load_value and
//    clears the stall; every other source keeps the base priority.
module tb_forwarding_df;
    logic [4:0] rs1, rs2, mem_rd, wb_rd;
    logic use_rs1, use_rs2, mem_write, mem_load, wb_write, load_ready;
    logic [31:0] latched_rs1, latched_rs2, mem_value, load_value, wb_value;
    logic [31:0] operand_a, operand_b, base_a, base_b;
    logic load_use_stall, forward_mem, forward_wb, forward_load;
    logic base_stall, base_mem, base_wb;
    int equal_checks, direct_checks;

    rv32_forwarding_df dut (.*);
    rv32_forwarding base (
        .rs1, .rs2, .mem_rd, .wb_rd, .use_rs1, .use_rs2, .mem_write, .mem_load, .wb_write,
        .latched_rs1, .latched_rs2, .mem_value, .wb_value,
        .operand_a(base_a), .operand_b(base_b), .load_use_stall(base_stall),
        .forward_mem(base_mem), .forward_wb(base_wb)
    );

    task automatic check(logic [31:0] a, b, logic stall, from_mem, from_wb, from_load);
        #1;
        if ({operand_a, operand_b, load_use_stall, forward_mem, forward_wb, forward_load} !==
            {a, b, stall, from_mem, from_wb, from_load})
            $fatal(1, "DF forwarding A=%h B=%h stall=%b MEM=%b WB=%b LOAD=%b",
                      operand_a, operand_b, load_use_stall, forward_mem, forward_wb, forward_load);
    endtask

    // Independent reference for the variant priority: EX/MEM (ALU or ready load) > WB > latched.
    function automatic logic [31:0] expect_operand(logic use_rs, logic [4:0] rs, logic [31:0] latched);
        if (use_rs && rs != 0 && mem_write && mem_rd == rs)
            return mem_load ? (load_ready ? load_value : latched) : mem_value;
        if (use_rs && rs != 0 && wb_write && wb_rd == rs)
            return wb_value;
        return latched;
    endfunction

    initial begin : test_proc
        logic hit_a, hit_b;
        // Directed vectors of the base unit bench, load_ready = 0.
        rs1 = 1; rs2 = 2; mem_rd = 1; wb_rd = 2;
        use_rs1 = 1; use_rs2 = 1; mem_write = 1; mem_load = 0; wb_write = 1; load_ready = 0;
        latched_rs1 = 10; latched_rs2 = 20; mem_value = 30; load_value = 50; wb_value = 40;
        check(30, 40, 0, 1, 1, 0);
        wb_rd = 1;
        check(30, 20, 0, 1, 0, 0);
        mem_load = 1;
        check(10, 20, 1, 0, 0, 0);     // Response not accepted: wait, older WB stays masked.
        load_ready = 1;
        check(50, 20, 0, 0, 0, 1);     // Response accepted: aligned load value, no stall.
        rs2 = 1;
        check(50, 50, 0, 0, 0, 1);     // Both operands from the same load.
        rs2 = 2;
        use_rs1 = 0;
        check(10, 20, 0, 0, 0, 0);     // Immediate field aliases rs1.
        use_rs1 = 1;
        mem_write = 0;
        check(40, 20, 0, 0, 1, 0);     // Trapped or non-writing EX/MEM: no load source.
        rs1 = 0; wb_rd = 0; mem_rd = 0; mem_write = 1;
        check(10, 20, 0, 0, 0, 0);     // x0 is never a dependency, even with a ready load.

        // Random comparison against the base module and the reference priority.
        for (int trial = 0; trial < 20000; trial++) begin
            rs1 = $urandom_range(0, 3); rs2 = $urandom_range(0, 3);
            mem_rd = $urandom_range(0, 3); wb_rd = $urandom_range(0, 3);
            {use_rs1, use_rs2, mem_write, mem_load, wb_write} = $urandom;
            load_ready = trial % 2;
            latched_rs1 = $urandom; latched_rs2 = $urandom; mem_value = $urandom;
            load_value = $urandom; wb_value = $urandom;
            #1;
            hit_a = use_rs1 && rs1 != 0 && mem_write && mem_rd == rs1;
            hit_b = use_rs2 && rs2 != 0 && mem_write && mem_rd == rs2;
            if (!load_ready) begin
                if ({operand_a, operand_b, load_use_stall, forward_mem, forward_wb, forward_load} !==
                    {base_a, base_b, base_stall, base_mem, base_wb, 1'b0})
                    $fatal(1, "DF forwarding differs from base with no load response");
                equal_checks++;
            end
            if (operand_a !== expect_operand(use_rs1, rs1, latched_rs1) ||
                operand_b !== expect_operand(use_rs2, rs2, latched_rs2) ||
                load_use_stall !== (mem_load && (hit_a || hit_b) && !load_ready) ||
                forward_load !== (mem_load && load_ready && (hit_a || hit_b)) ||
                forward_mem !== base_mem || forward_wb !== base_wb)
                $fatal(1, "DF forwarding priority mismatch");
            if (forward_load) direct_checks++;
        end
        if (equal_checks == 0 || direct_checks == 0) $fatal(1, "DF forwarding random bins empty");
        $display("DF_UNIT %0d %0d", equal_checks, direct_checks);
        $display("PASS tb_forwarding_df");
        $finish;
    end
endmodule
