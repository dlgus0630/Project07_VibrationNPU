// funct3 0..3 selects MUL/MULH/MULHSU/MULHU.
module rv32_multiplier #(
    parameter bit SERIAL = 0
) (
    input logic clk, reset, start, consume,
    input logic [1:0] operation,
    input logic [31:0] lhs, rhs,
    output logic busy, valid,
    output logic [31:0] result
);
    logic lhs_negative, rhs_negative;
    assign lhs_negative = (operation == 1 || operation == 2) && lhs[31];
    assign rhs_negative = operation == 1 && rhs[31];

    if (!SERIAL) begin : parallel_multiplier
        logic signed [32:0] left_operand, right_operand;
        (* use_dsp = "yes" *) logic signed [65:0] product;
        logic high_half;

        assign product = left_operand * right_operand;

        always_ff @(posedge clk) begin : multiply_proc
            if (reset) begin
                busy <= 0;
                valid <= 0;
                result <= '0;
                left_operand <= '0;
                right_operand <= '0;
                high_half <= 0;
            end else if (start && !busy && !valid) begin
                left_operand <= $signed({lhs_negative, lhs});
                right_operand <= $signed({rhs_negative, rhs});
                high_half <= operation != 0;
                busy <= 1;
            end else if (busy) begin
                result <= high_half ? product[63:32] : product[31:0];
                busy <= 0;
                valid <= 1;
            end else if (consume) begin
                valid <= 0;
            end
        end
    end else begin : serial_multiplier
        logic [31:0] multiplier;
        logic [63:0] multiplicand, accumulator, sum, corrected;
        logic [4:0] step_count;
        logic negative_product, high_half;

        assign sum = accumulator + (multiplier[0] ? multiplicand : 64'b0);
        assign corrected = negative_product ? -sum : sum;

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
            end else if (start && !busy && !valid) begin
                multiplier <= rhs_negative ? -rhs : rhs;
                multiplicand <= {32'b0, lhs_negative ? -lhs : lhs};
                accumulator <= '0;
                step_count <= '0;
                negative_product <= lhs_negative ^ rhs_negative;
                high_half <= operation != 0;
                busy <= 1;
            end else if (busy) begin
                multiplier <= multiplier >> 1;
                multiplicand <= multiplicand << 1;
                accumulator <= sum;
                step_count <= step_count + 1'b1;
                if (step_count == 31) begin
                    result <= high_half ? corrected[63:32] : corrected[31:0];
                    busy <= 0;
                    valid <= 1;
                end
            end else if (consume) begin
                valid <= 0;
            end
        end
    end
endmodule
