module tb_decoder;
    import rv32_pkg::*;
    logic [31:0] instruction;
    op_kind_t kind;
    imm_fmt_t imm_format;
    alu_op_t alu_op;
    rv32_decoder dut (.*);

    task automatic check(logic [31:0] bits, op_kind_t expected_kind,
                         imm_fmt_t expected_format = IMM_NONE, alu_op_t expected_alu = ALU_ADD);
        instruction = bits;
        #1;
        if (kind !== expected_kind ||
            (kind != OP_ILLEGAL && (imm_format !== expected_format || alu_op !== expected_alu)))
            $fatal(1, "Decode insn=%h kind=%0d format=%0d alu=%0d", bits, kind, imm_format, alu_op);
    endtask

    initial begin : test_proc
        check(32'h0020_81b3, OP_ALU);
        check(32'h4020_81b3, OP_ALU, IMM_NONE, ALU_SUB);
        check(32'h4020_d193, OP_ALU, IMM_I, ALU_SRA);
        check(32'h0020_d193, OP_ALU, IMM_I, ALU_SRL);
        check(32'h0010_9193, OP_ALU, IMM_I, ALU_SLL);
        check(32'h4020_9193, OP_ILLEGAL);
        check(32'h0220_8193, OP_ALU, IMM_I);
        check(32'h0220_81b3, OP_ILLEGAL);
        check(32'h4020_91b3, OP_ILLEGAL);
        check(32'h0000_00b7, OP_LUI, IMM_U);
        check(32'h0000_0097, OP_AUIPC, IMM_U);
        check(32'h0000_00ef, OP_JAL, IMM_J);
        check(32'h0000_0067, OP_JALR, IMM_I);
        check(32'h0000_1067, OP_ILLEGAL);
        check(32'h0000_0063, OP_BRANCH, IMM_B);
        check(32'h0000_2063, OP_ILLEGAL);
        check(32'h0000_5003, OP_LOAD, IMM_I);
        check(32'h0000_6003, OP_ILLEGAL);
        check(32'h0000_2023, OP_STORE, IMM_S);
        check(32'h0000_3023, OP_ILLEGAL);
        check(32'h0ff0_000f, OP_FENCE);
        check(32'h0000_100f, OP_ILLEGAL);
        check(32'h0000_0073, OP_ECALL);
        check(32'h0010_0073, OP_EBREAK);
        check(32'h0010_8073, OP_ILLEGAL);
        check(32'hffff_ffff, OP_ILLEGAL);
        $display("PASS tb_decoder");
        $finish;
    end
endmodule
