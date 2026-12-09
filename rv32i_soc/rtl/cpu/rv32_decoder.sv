//------------------------------------------------------------
// rv32_decoder : RV32I 명령 해독 (명령 종류, 즉시값 형식, ALU 연산)
//------------------------------------------------------------
// 영역 : RV32I SoC CPU (rv32i_soc/rtl/cpu). 조합 논리만 있다.
// 동작 : opcode = instruction[6:0], funct3 = instruction[14:12], funct7 = instruction[31:25]
//        RV32I 기본 명령만 받는다. 그 밖의 인코딩은 kind = OP_ILLEGAL이다.
//        0x33 OP       레지스터끼리 연산 (funct7 0x00, SUB·SRA는 0x20)
//        0x13 OP-IMM   즉시값 연산 (SLLI는 funct7 0x00, SRLI·SRAI는 0x00·0x20만)
//        0x37 LUI, 0x17 AUIPC, 0x6f JAL, 0x67 JALR (funct3 0)
//        0x63 BRANCH   funct3 0·1·4·5·6·7 (BEQ, BNE, BLT, BGE, BLTU, BGEU)
//        0x03 LOAD     funct3 0·1·2·4·5 (LB, LH, LW, LBU, LHU)
//        0x23 STORE    funct3 0·1·2 (SB, SH, SW)
//        0x0f FENCE (funct3 0), 0x73 ECALL·EBREAK (명령어 전체가 정해진 값일 때만)
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_decoder (
   // 입력 신호
   input  logic [31:0]        instruction,   // 명령어

   // 출력 신호
   output rv32_pkg::op_kind_t kind,          // 명령 종류
   output rv32_pkg::imm_fmt_t imm_format,    // 즉시값 형식 (rv32_immediate)
   output rv32_pkg::alu_op_t  alu_op         // ALU 연산 (rv32_alu)
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 내부 신호 : 명령어 필드
   //---------------------------------------------------------
   logic [6:0] opcode;   // instruction[6:0]
   logic [6:0] funct7;   // instruction[31:25]
   logic [2:0] funct3;   // instruction[14:12]

   assign opcode = instruction[6:0];
   assign funct3 = instruction[14:12];
   assign funct7 = instruction[31:25];

   //---------------------------------------------------------
   // funct3 → 기본 ALU 연산 (OP와 OP-IMM이 함께 쓴다)
   //---------------------------------------------------------
   function automatic alu_op_t integer_op(input logic [2:0] fn);
      case (fn)
         3'd0:    return ALU_ADD;
         3'd1:    return ALU_SLL;
         3'd2:    return ALU_SLT;
         3'd3:    return ALU_SLTU;
         3'd4:    return ALU_XOR;
         3'd5:    return ALU_SRL;
         3'd6:    return ALU_OR;
         3'd7:    return ALU_AND;
         default: return ALU_ADD;
      endcase
   endfunction

   //---------------------------------------------------------
   // 조합 논리 : 해독
   // 기본값은 OP_ILLEGAL, IMM_NONE, ALU_ADD이고 opcode별로 덮어쓴다.
   //---------------------------------------------------------
   always_comb begin : decode_comb
      kind = OP_ILLEGAL;
      imm_format = IMM_NONE;
      alu_op = ALU_ADD;

      case (opcode)
         // OP : funct7 0x00이면 기본 연산, 0x20이면 SUB(funct3 0)·SRA(funct3 5)만
         7'h33: begin
            alu_op = integer_op(funct3);
            if (funct7 == 7'h00) begin
               kind = OP_ALU;
            end
            else if (funct7 == 7'h20) begin
               case (funct3)
                  3'd0: begin
                     kind = OP_ALU;
                     alu_op = ALU_SUB;
                  end
                  3'd5: begin
                     kind = OP_ALU;
                     alu_op = ALU_SRA;
                  end
                  default: kind = OP_ILLEGAL;
               endcase
            end
         end

         // OP-IMM : 시프트만 funct7을 본다
         7'h13: begin
            kind = OP_ALU;
            imm_format = IMM_I;
            alu_op = integer_op(funct3);
            case (funct3)
               3'd1: begin
                  if (funct7 != 7'h00) begin
                     kind = OP_ILLEGAL;
                  end
               end
               3'd5: begin
                  case (funct7)
                     7'h00:   alu_op = ALU_SRL;
                     7'h20:   alu_op = ALU_SRA;
                     default: kind = OP_ILLEGAL;
                  endcase
               end
               default: ;
            endcase
         end

         // LUI, AUIPC, JAL, JALR
         7'h37: begin
            kind = OP_LUI;
            imm_format = IMM_U;
         end
         7'h17: begin
            kind = OP_AUIPC;
            imm_format = IMM_U;
         end
         7'h6f: begin
            kind = OP_JAL;
            imm_format = IMM_J;
         end
         7'h67: begin
            if (funct3 == 0) begin
               kind = OP_JALR;
               imm_format = IMM_I;
            end
         end

         // BRANCH : funct3 2·3은 없는 명령
         7'h63: begin
            case (funct3)
               3'd0, 3'd1, 3'd4, 3'd5, 3'd6, 3'd7: begin
                  kind = OP_BRANCH;
                  imm_format = IMM_B;
               end
               default: ;
            endcase
         end

         // LOAD : LB, LH, LW, LBU, LHU
         7'h03: begin
            case (funct3)
               3'd0, 3'd1, 3'd2, 3'd4, 3'd5: begin
                  kind = OP_LOAD;
                  imm_format = IMM_I;
               end
               default: ;
            endcase
         end

         // STORE : SB, SH, SW
         7'h23: begin
            if (funct3 <= 3'd2) begin
               kind = OP_STORE;
               imm_format = IMM_S;
            end
         end

         // FENCE
         7'h0f: begin
            if (funct3 == 0) begin
               kind = OP_FENCE;
            end
         end

         // SYSTEM : ECALL, EBREAK
         7'h73: begin
            case (instruction)
               32'h00000073: kind = OP_ECALL;
               32'h00100073: kind = OP_EBREAK;
               default: ;
            endcase
         end
         default: ;
      endcase
   end
endmodule
