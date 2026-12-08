module rv32_alu (
    input  rv32_pkg::alu_op_t op,
    input  logic [31:0] lhs, rhs,
    output logic [31:0] result,
    output logic equal,
    output logic less_signed,
    output logic less_unsigned
);
    import rv32_pkg::*;

    // The same comparisons serve SLT/SLTU and conditional branches.
    assign equal = lhs == rhs;
    assign less_signed = $signed(lhs) < $signed(rhs);
    assign less_unsigned = lhs < rhs;

    always_comb begin : result_comb
        case (op)
            ALU_ADD:  result = lhs + rhs;
            ALU_SUB:  result = lhs - rhs;
            ALU_SLL:  result = lhs << rhs[4:0];
            ALU_SLT:  result = {31'b0, less_signed};
            ALU_SLTU: result = {31'b0, less_unsigned};
            ALU_XOR:  result = lhs ^ rhs;
            ALU_SRL:  result = lhs >> rhs[4:0];
            ALU_SRA:  result = $signed(lhs) >>> rhs[4:0];
            ALU_OR:   result = lhs | rhs;
            ALU_AND:  result = lhs & rhs;
            default:  result = 32'b0;
        endcase
    end
endmodule
