//------------------------------------------------------------
// rv32_multiplier : RV32M 곱셈 (MUL, MULH, MULHSU, MULHU)
//------------------------------------------------------------
// 영역 : RV32I SoC machine 확장 (rv32i_soc/rtl/machine)
// 동작 : operation = funct3[1:0]
//          0 MUL     곱의 아래 32비트
//          1 MULH    부호 × 부호, 위 32비트
//          2 MULHSU  부호 × 부호 없음, 위 32비트
//          3 MULHU   부호 없음 × 부호 없음, 위 32비트
//        start는 busy와 valid가 모두 '0'일 때만 받는다. 결과를 내면 valid = '1'이고,
//        consume을 받으면 valid를 내린다.
//        SERIAL = 0 : 피연산자를 33비트(부호 있는 쪽은 부호 확장, 없는 쪽은 0)로 저장하고
//                     다음 클럭에 DSP 곱을 result에 저장한다 (busy 1클럭).
//        SERIAL = 1 : 절댓값을 시프트·덧셈으로 32클럭 동안 곱하고 마지막 클럭에 부호를 붙인다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_multiplier #(
   parameter bit SERIAL = 0   // 0 = DSP 곱 1클럭, 1 = 시프트·덧셈 32클럭
) (
   // 입력 신호
   input  logic        clk,         // 클럭
   input  logic        reset,       // 동기 리셋 (active high : '1' = 리셋)
   input  logic        start,       // 곱셈 시작
   input  logic        consume,     // 결과를 가져감 (valid를 내림)
   input  logic [1:0]  operation,   // funct3[1:0]
   input  logic [31:0] lhs,         // rs1
   input  logic [31:0] rhs,         // rs2

   // 출력 신호
   output logic        busy,        // 곱하는 중
   output logic        valid,       // result 유효 (consume까지 유지)
   output logic [31:0] result       // 곱의 아래 또는 위 32비트
);

   //---------------------------------------------------------
   // 내부 신호 : 피연산자 부호
   //---------------------------------------------------------
   logic lhs_negative;   // lhs를 부호 있는 수로 보고 음수 (MULH, MULHSU)
   logic rhs_negative;   // rhs를 부호 있는 수로 보고 음수 (MULH)

   assign lhs_negative = (operation == 1 || operation == 2) && lhs[31];
   assign rhs_negative = operation == 1 && rhs[31];

   if (!SERIAL) begin : parallel_multiplier
      //------------------------------------------------------
      // SERIAL = 0 : DSP 곱
      // 받은 클럭에 피연산자 저장 → 다음 클럭에 곱을 result에 저장하고 valid
      //------------------------------------------------------
      logic signed [32:0] left_operand;    // {lhs_negative, lhs}
      logic signed [32:0] right_operand;   // {rhs_negative, rhs}
      (* use_dsp = "yes" *) logic signed [65:0] product;
      logic high_half;                     // 위 32비트를 고름 (MUL이 아님)

      assign product = left_operand * right_operand;

      // 우선순위 : reset → 시작 → 결과 저장 → consume
      always_ff @(posedge clk) begin : multiply_proc
         if (reset) begin
            busy <= 0;
            valid <= 0;
            result <= '0;
            left_operand <= '0;
            right_operand <= '0;
            high_half <= 0;
         end
         else if (start && !busy && !valid) begin
            left_operand <= $signed({lhs_negative, lhs});
            right_operand <= $signed({rhs_negative, rhs});
            high_half <= operation != 0;
            busy <= 1;
         end
         else if (busy) begin
            result <= high_half ? product[63:32] : product[31:0];
            busy <= 0;
            valid <= 1;
         end
         else if (consume) begin
            valid <= 0;
         end
      end
   end
   else begin : serial_multiplier
      //------------------------------------------------------
      // SERIAL = 1 : 시프트·덧셈
      // 한 클럭에 multiplier 한 비트. step_count 31인 클럭에 부호를 붙여 result에 저장하고 valid
      //------------------------------------------------------
      logic [31:0] multiplier;     // |rhs|, 클럭마다 오른쪽으로 1비트
      logic [63:0] multiplicand;   // |lhs|, 클럭마다 왼쪽으로 1비트
      logic [63:0] accumulator;    // 부분 곱의 합
      logic [63:0] sum;            // 이번 클럭까지의 합
      logic [63:0] corrected;      // 부호를 붙인 합
      logic [4:0] step_count;      // 처리한 비트 수 0 ~ 31
      logic negative_product;      // 곱이 음수
      logic high_half;             // 위 32비트를 고름 (MUL이 아님)

      assign sum = accumulator + (multiplier[0] ? multiplicand : 64'b0);
      assign corrected = negative_product ? -sum : sum;

      // 우선순위 : reset → 시작 → 한 비트 처리 → consume
      always_ff @(posedge clk) begin : multiply_proc
         if (reset) begin
            busy <= 0;
            valid <= 0;
            result <= '0;
            multiplier <= '0;
            multiplicand <= '0;
            accumulator <= '0;
            step_count <= '0;
            negative_product <= 0;
            high_half <= 0;
         end
         else if (start && !busy && !valid) begin
            multiplier <= rhs_negative ? -rhs : rhs;
            multiplicand <= {32'b0, lhs_negative ? -lhs : lhs};
            accumulator <= '0;
            step_count <= '0;
            negative_product <= lhs_negative ^ rhs_negative;
            high_half <= operation != 0;
            busy <= 1;
         end
         else if (busy) begin
            multiplier <= multiplier >> 1;
            multiplicand <= multiplicand << 1;
            accumulator <= sum;
            step_count <= step_count + 1'b1;
            if (step_count == 31) begin
               result <= high_half ? corrected[63:32] : corrected[31:0];
               busy <= 0;
               valid <= 1;
            end
         end
         else if (consume) begin
            valid <= 0;
         end
      end
   end
endmodule
