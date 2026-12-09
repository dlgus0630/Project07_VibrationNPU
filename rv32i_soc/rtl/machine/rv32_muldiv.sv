//------------------------------------------------------------
// rv32_muldiv : RV32M 곱셈기와 나눗셈기 묶음
//------------------------------------------------------------
// 영역 : RV32I SoC machine 확장 (rv32i_soc/rtl/machine)
// 동작 : operation = funct3. operation[2] = '0'이면 곱셈기, '1'이면 나눗셈기로 보낸다.
//        두 장치 중 하나라도 busy나 valid면 새 start를 받지 않는다 (한 번에 연산 하나).
//        result는 나눗셈 결과가 유효하면 나눗셈 결과, 아니면 곱셈 결과다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_muldiv #(
   parameter bit SERIAL_MULTIPLY = 0,   // 곱셈기 방식 (rv32_multiplier SERIAL)
   parameter int DIVIDE_STEPS = 1       // 나눗셈 한 클럭 비트 수 (rv32_divider STEPS)
) (
   // 입력 신호
   input  logic        clk,         // 클럭
   input  logic        reset,       // 동기 리셋 (active high : '1' = 리셋)
   input  logic        start,       // 연산 시작
   input  logic        consume,     // 결과를 가져감
   input  logic [2:0]  operation,   // funct3 (MUL … REMU)
   input  logic [31:0] lhs,         // rs1
   input  logic [31:0] rhs,         // rs2

   // 출력 신호
   output logic        busy,        // 연산 중
   output logic        valid,       // result 유효
   output logic [31:0] result       // 연산 결과
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic mul_busy;
   logic mul_valid;
   logic div_busy;
   logic div_valid;
   logic [31:0] mul_result;
   logic [31:0] div_result;
   logic accept;   // 이번 클럭에 start를 받음

   assign busy = mul_busy || div_busy;
   assign valid = mul_valid || div_valid;
   assign accept = start && !busy && !valid;
   assign result = div_valid ? div_result : mul_result;

   //---------------------------------------------------------
   // 하위 모듈 : 곱셈기 (operation[2] = '0')
   //---------------------------------------------------------
   rv32_multiplier #(
      .SERIAL (SERIAL_MULTIPLY)
   ) u_multiplier (
      // 입력 신호
      .clk       (clk),
      .reset     (reset),
      .start     (accept && !operation[2]),
      .consume   (consume),
      .operation (operation[1:0]),
      .lhs       (lhs),
      .rhs       (rhs),

      // 출력 신호
      .busy      (mul_busy),
      .valid     (mul_valid),
      .result    (mul_result)
   );

   //---------------------------------------------------------
   // 하위 모듈 : 나눗셈기 (operation[2] = '1', [0] = 부호 없음, [1] = 나머지)
   //---------------------------------------------------------
   rv32_divider #(
      .STEPS (DIVIDE_STEPS)
   ) u_divider (
      // 입력 신호
      .clk          (clk),
      .reset        (reset),
      .start        (accept && operation[2]),
      .consume      (consume),
      .unsigned_op  (operation[0]),
      .remainder_op (operation[1]),
      .lhs          (lhs),
      .rhs          (rhs),

      // 출력 신호
      .busy         (div_busy),
      .valid        (div_valid),
      .result       (div_result)
   );
endmodule
