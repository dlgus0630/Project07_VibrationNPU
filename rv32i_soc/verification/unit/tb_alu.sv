module tb_alu;
    import rv32_pkg::*;
    alu_op_t op;
    logic [31:0] lhs, rhs, result;
    logic equal, less_signed, less_unsigned;

    rv32_alu dut (.*);

    task automatic check(alu_op_t function_code, logic [31:0] a, b, expected);
        op = function_code;
        lhs = a;
        rhs = b;
        #1;
        if (result !== expected)
            $fatal(1, "ALU op=%0d a=%h b=%h expected=%h actual=%h",
                   op, a, b, expected, result);
    endtask

    initial begin : test_proc
        check(ALU_ADD, 32'hffff_ffff, 1, 0);
        check(ALU_ADD, 32'h7fff_ffff, 1, 32'h8000_0000);
        check(ALU_SUB, 0, 1, 32'hffff_ffff);
        check(ALU_SLL, 1, 63, 32'h8000_0000);
        check(ALU_SRL, 32'h8000_0000, 0, 32'h8000_0000);
        check(ALU_SRL, 32'h8000_0000, 31, 1);
        check(ALU_SRA, 32'h8000_0000, 63, 32'hffff_ffff);
        check(ALU_SRA, 32'h7fff_ffff, 31, 0);
        check(ALU_SLT, 32'h8000_0000, 0, 1);
        if ({equal, less_signed, less_unsigned} !== 3'b010)
            $fatal(1, "Signed and unsigned comparisons must disagree");
        check(ALU_SLTU, 32'h8000_0000, 0, 0);
        check(ALU_XOR, 32'hffff_0000, 32'hff00_ff00, 32'h00ff_ff00);
        check(ALU_OR, 32'hffff_0000, 32'hff00_ff00, 32'hffff_ff00);
        check(ALU_AND, 32'hffff_0000, 32'hff00_ff00, 32'hff00_0000);
        check(ALU_SLT, 32'h8000_0000, 32'h8000_0000, 0);
        if ({equal, less_signed, less_unsigned} !== 3'b100)
            $fatal(1, "Equal operands must not compare less");
        $display("PASS tb_alu");
        $finish;
    end
endmodule
