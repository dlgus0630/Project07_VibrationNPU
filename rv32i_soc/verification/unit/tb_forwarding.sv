module tb_forwarding;
    logic [4:0] rs1, rs2, mem_rd, wb_rd;
    logic use_rs1, use_rs2, mem_write, mem_load, wb_write;
    logic [31:0] latched_rs1, latched_rs2, mem_value, wb_value, operand_a, operand_b;
    logic load_use_stall, forward_mem, forward_wb;

    rv32_forwarding dut (.*);

    task automatic check(logic [31:0] a, b, logic stall, from_mem, from_wb);
        #1;
        if ({operand_a, operand_b, load_use_stall, forward_mem, forward_wb} !==
            {a, b, stall, from_mem, from_wb})
            $fatal(1, "Forwarding A=%h B=%h stall=%b MEM=%b WB=%b",
                      operand_a, operand_b, load_use_stall, forward_mem, forward_wb);
    endtask

    initial begin : test_proc
        rs1 = 1;
        rs2 = 2;
        mem_rd = 1;
        wb_rd = 2;
        use_rs1 = 1;
        use_rs2 = 1;
        mem_write = 1;
        mem_load = 0;
        wb_write = 1;
        latched_rs1 = 10;
        latched_rs2 = 20;
        mem_value = 30;
        wb_value = 40;
        check(30, 40, 0, 1, 1);
        wb_rd = 1;
        check(30, 20, 0, 1, 0); // Newer producer wins.
        mem_load = 1;
        check(10, 20, 1, 0, 0); // Older WB value is stale.
        use_rs1 = 0;
        check(10, 20, 0, 0, 0); // Immediate field aliases rs1.
        use_rs1 = 1;
        mem_write = 0;
        check(40, 20, 0, 0, 1);
        rs1 = 0;
        wb_rd = 0;
        mem_rd = 0;
        mem_write = 1;
        check(10, 20, 0, 0, 0); // x0 is never a dependency.
        $display("PASS tb_forwarding");
        $finish;
    end
endmodule
