module rv32_execute (
    input  rv32_pkg::op_kind_t kind,
    input  rv32_pkg::alu_op_t alu_op,
    input  rv32_pkg::imm_fmt_t imm_format,
    input  logic [2:0] funct3,
    input  logic [31:0] pc, immediate, operand_a, operand_b,
    output logic        rd_write, load, store, redirect, fault,
    output rv32_pkg::trap_cause_t cause,
    output logic [31:0] result, effective_address, target_pc
);
    import rv32_pkg::*;
    logic [31:0] alu_rhs, alu_result;
    logic equal, less_signed, less_unsigned, taken;

    assign alu_rhs = (imm_format == IMM_I || kind == OP_STORE) ? immediate : operand_b;
    assign effective_address = alu_result;

    rv32_alu u_alu (
        .op(alu_op), .lhs(operand_a), .rhs(alu_rhs), .result(alu_result),
        .equal, .less_signed, .less_unsigned
    );

    always_comb begin : branch_decision_comb
        case (funct3)
            3'd0: taken = equal;
            3'd1: taken = !equal;
            3'd4: taken = less_signed;
            3'd5: taken = !less_signed;
            3'd6: taken = less_unsigned;
            3'd7: taken = !less_unsigned;
            default: taken = 1'b0;
        endcase
    end

    always_comb begin : execute_result_comb
        rd_write = 1'b0;
        load = 1'b0;
        store = 1'b0;
        redirect = 1'b0;
        fault = 1'b0;
        cause = CAUSE_ILLEGAL;
        result = alu_result;
        target_pc = pc + immediate;

        case (kind)
            OP_ALU: rd_write = 1'b1;
            OP_LUI: begin
                rd_write = 1'b1;
                result = immediate;
            end
            OP_AUIPC: begin
                rd_write = 1'b1;
                result = target_pc;
            end
            OP_JAL, OP_JALR: begin
                rd_write = 1'b1;
                result = pc + 32'd4;
                if (kind == OP_JALR) target_pc = alu_result & 32'hffff_fffe;
                redirect = 1'b1;
            end
            OP_BRANCH: redirect = taken;
            OP_LOAD: begin
                rd_write = 1'b1;
                load = 1'b1;
            end
            OP_STORE: store = 1'b1;
            OP_FENCE: ; // Older memory access completes before this instruction advances.
            OP_ECALL: begin
                fault = 1'b1;
                cause = CAUSE_ECALL;
            end
            OP_EBREAK: begin
                fault = 1'b1;
                cause = CAUSE_BREAKPOINT;
            end
            default: fault = 1'b1;
        endcase

        if (redirect && target_pc[1:0] != 0) begin
            fault = 1'b1;
            cause = CAUSE_TARGET_ALIGN;
            redirect = 1'b0;
            rd_write = 1'b0;
        end
    end
endmodule
