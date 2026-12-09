//------------------------------------------------------------
// rv32_divider : RV32M 나눗셈 (DIV, DIVU, REM, REMU)
//------------------------------------------------------------
// 영역 : RV32I SoC machine 확장 (rv32i_soc/rtl/machine)
// 동작 : 절댓값으로 복원 나눗셈을 하고 마지막에 부호를 붙인다. 한 클럭에 몫 STEPS비트(1 또는 2)를 구한다.
//        start는 busy와 valid가 모두 '0'일 때만 받는다. 결과를 내면 valid = '1'이고,
//        consume을 받으면 valid를 내린다.
//        특수한 경우는 busy 없이 받은 다음 클럭에 valid (RISC-V 규정 값) :
//          0으로 나눔        몫 = 모두 '1', 나머지 = lhs
//          부호 있는 넘침    -2^31 / -1 : 몫 = lhs, 나머지 = 0
//        그 밖에는 32 / STEPS 클럭 동안 busy이고, 마지막 클럭(step_count = FINAL_STEP)에 result를 저장한다.
//        몫의 부호 = 두 피연산자 부호의 XOR, 나머지의 부호 = lhs의 부호
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_divider #(
   parameter int STEPS = 1   // 한 클럭에 구하는 몫 비트 수 (1 또는 2)
) (
   // 입력 신호
   input  logic        clk,            // 클럭
   input  logic        reset,          // 동기 리셋 (active high : '1' = 리셋)
   input  logic        start,          // 나눗셈 시작
   input  logic        consume,        // 결과를 가져감 (valid를 내림)
   input  logic        unsigned_op,    // 부호 없는 연산 (DIVU, REMU)
   input  logic        remainder_op,   // 나머지를 돌려줌 (REM, REMU)
   input  logic [31:0] lhs,            // 피제수 rs1
   input  logic [31:0] rhs,            // 제수 rs2

   // 출력 신호
   output logic        busy,           // 나누는 중
   output logic        valid,          // result 유효 (consume까지 유지)
   output logic [31:0] result          // 몫 또는 나머지
);

   //---------------------------------------------------------
   // 내부 상수
   //---------------------------------------------------------
   localparam int FINAL_STEP = 32 / STEPS - 1;   // 마지막 클럭의 step_count

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [31:0] quotient;             // 처리 중인 피제수 → 몫 (왼쪽으로 밀려 나감)
   logic [31:0] divisor;              // |rhs|
   logic [31:0] remainder;            // 부분 나머지
   logic [31:0] quotient_next;        // 이번 클럭 STEPS비트를 처리한 뒤의 quotient
   logic [31:0] remainder_next;       // 이번 클럭 STEPS비트를 처리한 뒤의 remainder
   logic [32:0] trial;                // 부분 나머지에 피제수 한 비트를 붙인 값
   logic [32:0] reduced;              // trial - divisor (최상위 1이면 빌림)
   logic [4:0] step_count;            // 처리한 클럭 수
   logic lhs_negative;                // lhs가 음수 (부호 있는 연산)
   logic rhs_negative;                // rhs가 음수 (부호 있는 연산)
   logic quotient_negative;           // 몫에 음수 부호를 붙임
   logic remainder_negative;          // 나머지에 음수 부호를 붙임
   logic return_remainder;            // 나머지를 돌려줌

   assign lhs_negative = !unsigned_op && lhs[31];
   assign rhs_negative = !unsigned_op && rhs[31];

   //---------------------------------------------------------
   // 조합 논리 : 복원 나눗셈 STEPS비트
   //---------------------------------------------------------
   always_comb begin : restoring_steps_comb
      quotient_next = quotient;
      remainder_next = remainder;
      for (int bit_step = 0; bit_step < STEPS; bit_step++) begin
         trial = {remainder_next, quotient_next[31]};
         reduced = trial - {1'b0, divisor};
         // 빌림이 생기면(최상위 1) 빼기 전 trial로 되돌린다
         remainder_next = reduced[32] ? trial[31:0] : reduced[31:0];
         quotient_next = {quotient_next[30:0], !reduced[32]};
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : 나눗셈 제어
   // 우선순위 : reset → 시작(특수한 경우 포함) → 한 클럭 처리 → consume
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : divide_proc
      if (reset) begin
         quotient <= '0;
         divisor <= '0;
         remainder <= '0;
         step_count <= '0;
         quotient_negative <= 0;
         remainder_negative <= 0;
         return_remainder <= 0;
         busy <= 0;
         valid <= 0;
         result <= '0;
      end
      else if (start && !busy && !valid) begin
         if (rhs == 0) begin
            result <= remainder_op ? lhs : 32'hffff_ffff;
            valid <= 1;
         end
         else if (!unsigned_op && lhs == 32'h8000_0000 && rhs == 32'hffff_ffff) begin
            result <= remainder_op ? 32'b0 : lhs;
            valid <= 1;
         end
         else begin
            quotient <= lhs_negative ? -lhs : lhs;
            divisor <= rhs_negative ? -rhs : rhs;
            remainder <= '0;
            step_count <= '0;
            quotient_negative <= lhs_negative ^ rhs_negative;
            remainder_negative <= lhs_negative;
            return_remainder <= remainder_op;
            busy <= 1;
         end
      end
      else if (busy) begin
         quotient <= quotient_next;
         remainder <= remainder_next;
         step_count <= step_count + 1'b1;
         if (step_count == FINAL_STEP) begin
            if (return_remainder) begin
               result <= remainder_negative ? -remainder_next : remainder_next;
            end
            else begin
               result <= quotient_negative ? -quotient_next : quotient_next;
            end
            busy <= 0;
            valid <= 1;
         end
      end
      else if (consume) begin
         valid <= 0;
      end
   end
endmodule
