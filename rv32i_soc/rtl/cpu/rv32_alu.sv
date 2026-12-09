//------------------------------------------------------------
// rv32_alu : RV32I 정수 산술·논리 연산과 분기 비교
//------------------------------------------------------------
// 영역 : RV32I SoC CPU (rv32i_soc/rtl/cpu). 조합 논리만 있다.
// 동작 : op에 따라 result를 구한다. 시프트 양은 rhs의 아래 5비트다.
//        같은 비교 결과(equal, less_signed, less_unsigned)를 SLT·SLTU와 조건 분기가 함께 쓴다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_alu (
   // 입력 신호
   input  rv32_pkg::alu_op_t op,              // 연산 (rv32_decoder)
   input  logic [31:0]       lhs,             // 왼쪽 피연산자
   input  logic [31:0]       rhs,             // 오른쪽 피연산자

   // 출력 신호
   output logic [31:0]       result,          // 연산 결과
   output logic              equal,           // lhs = rhs
   output logic              less_signed,     // lhs < rhs (부호 있음)
   output logic              less_unsigned    // lhs < rhs (부호 없음)
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 조합 논리 : 비교 (SLT·SLTU와 조건 분기가 함께 쓴다)
   //---------------------------------------------------------
   assign equal = lhs == rhs;
   assign less_signed = $signed(lhs) < $signed(rhs);
   assign less_unsigned = lhs < rhs;

   //---------------------------------------------------------
   // 조합 논리 : 연산 결과
   //---------------------------------------------------------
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
