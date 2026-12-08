module tb_execute;
    import rv32_pkg::*;
    op_kind_t kind;
    alu_op_t alu_op;
    imm_fmt_t imm_format;
    trap_cause_t cause;
    logic [2:0] funct3;
    logic [31:0] pc, immediate, operand_a, operand_b, result, effective_address, target_pc;
    logic rd_write, load, store, redirect, fault;
    rv32_execute dut (.*);

    initial begin : test_proc
        pc = 32'h100;
        operand_a = 32'hffff_ffff;
        operand_b = 1;
        immediate = 2;
        kind = OP_BRANCH;
        imm_format = IMM_B;
        alu_op = ALU_ADD;
        funct3 = 3'd4;
        #1;
        if (!fault || cause != CAUSE_TARGET_ALIGN || redirect)
            $fatal(1, "Taken signed branch must trap on misaligned target");
        funct3 = 3'd6;
        #1;
        if (fault || redirect) $fatal(1, "Untaken unsigned branch must not trap");
        kind = OP_JALR;
        imm_format = IMM_I;
        operand_a = 32'h200;
        immediate = 5;
        #1;
        if (fault || !redirect || !rd_write || target_pc != 32'h204 || result != 32'h104)
            $fatal(1, "JALR target bit zero and link");
        kind = OP_AUIPC;
        immediate = 32'hffff_f000;
        #1;
        if (!rd_write || result != 32'hffff_f100) $fatal(1, "AUIPC wrap");
        kind = OP_STORE;
        immediate = 7;
        #1;
        if (!store || load || rd_write || effective_address != 32'h207)
            $fatal(1, "Store effective address");
        kind = OP_ECALL;
        #1;
        if (!fault || cause != CAUSE_ECALL || rd_write) $fatal(1, "ECALL");
        $display("PASS tb_execute");
        $finish;
    end
endmodule
