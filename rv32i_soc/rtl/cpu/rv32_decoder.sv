module rv32_decoder (
    input  logic [31:0] instruction,
    output rv32_pkg::op_kind_t kind,
    output rv32_pkg::imm_fmt_t imm_format,
    output rv32_pkg::alu_op_t alu_op
);
    import rv32_pkg::*;
    logic [6:0] opcode, funct7;
    logic [2:0] funct3;

    assign opcode = instruction[6:0];
    assign funct3 = instruction[14:12];
    assign funct7 = instruction[31:25];

    function automatic alu_op_t integer_op(input logic [2:0] fn);
        case (fn)
            3'd0: return ALU_ADD;
            3'd1: return ALU_SLL;
            3'd2: return ALU_SLT;
            3'd3: return ALU_SLTU;
            3'd4: return ALU_XOR;
            3'd5: return ALU_SRL;
            3'd6: return ALU_OR;
            3'd7: return ALU_AND;
            default: return ALU_ADD;
        endcase
    endfunction

    always_comb begin : decode_comb
        kind = OP_ILLEGAL;
        imm_format = IMM_NONE;
        alu_op = ALU_ADD;

        case (opcode)
            7'h33: begin
                alu_op = integer_op(funct3);
                if (funct7 == 7'h00) begin
                    kind = OP_ALU;
                end else if (funct7 == 7'h20) begin
                    case (funct3)
                        3'd0: begin kind = OP_ALU; alu_op = ALU_SUB; end
                        3'd5: begin kind = OP_ALU; alu_op = ALU_SRA; end
                        default: kind = OP_ILLEGAL;
                    endcase
                end
            end
            7'h13: begin
                kind = OP_ALU;
                imm_format = IMM_I;
                alu_op = integer_op(funct3);
                case (funct3)
                    3'd1: if (funct7 != 7'h00) kind = OP_ILLEGAL;
                    3'd5: begin
                        case (funct7)
                            7'h00: alu_op = ALU_SRL;
                            7'h20: alu_op = ALU_SRA;
                            default: kind = OP_ILLEGAL;
                        endcase
                    end
                    default: ;
                endcase
            end
            7'h37: begin kind = OP_LUI; imm_format = IMM_U; end
            7'h17: begin kind = OP_AUIPC; imm_format = IMM_U; end
            7'h6f: begin kind = OP_JAL; imm_format = IMM_J; end
            7'h67: if (funct3 == 0) begin kind = OP_JALR; imm_format = IMM_I; end
            7'h63: case (funct3)
                3'd0, 3'd1, 3'd4, 3'd5, 3'd6, 3'd7: begin
                    kind = OP_BRANCH;
                    imm_format = IMM_B;
                end
                default: ;
            endcase
            7'h03: case (funct3)
                3'd0, 3'd1, 3'd2, 3'd4, 3'd5: begin
                    kind = OP_LOAD;
                    imm_format = IMM_I;
                end
                default: ;
            endcase
            7'h23: if (funct3 <= 3'd2) begin kind = OP_STORE; imm_format = IMM_S; end
            7'h0f: if (funct3 == 0) kind = OP_FENCE;
            7'h73: case (instruction)
                32'h00000073: kind = OP_ECALL;
                32'h00100073: kind = OP_EBREAK;
                default: ;
            endcase
            default: ;
        endcase
    end
endmodule
