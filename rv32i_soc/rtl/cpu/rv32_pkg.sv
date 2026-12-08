package rv32_pkg;
    typedef enum logic [3:0] {
        ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU,
        ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND
    } alu_op_t;

    typedef enum logic [2:0] {
        IMM_NONE, IMM_I, IMM_S, IMM_B, IMM_U, IMM_J
    } imm_fmt_t;

    typedef enum logic [3:0] {
        OP_ILLEGAL, OP_ALU, OP_LUI, OP_AUIPC, OP_JAL, OP_JALR,
        OP_BRANCH, OP_LOAD, OP_STORE, OP_FENCE, OP_ECALL, OP_EBREAK
    } op_kind_t;

    typedef enum logic [3:0] {
        CAUSE_TARGET_ALIGN = 0, CAUSE_FETCH_ACCESS = 1, CAUSE_ILLEGAL = 2,
        CAUSE_BREAKPOINT = 3, CAUSE_LOAD_ALIGN = 4, CAUSE_LOAD_ACCESS = 5,
        CAUSE_STORE_ALIGN = 6, CAUSE_STORE_ACCESS = 7, CAUSE_ECALL = 11
    } trap_cause_t;
endpackage
