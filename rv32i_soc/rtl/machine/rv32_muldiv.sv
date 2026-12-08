module rv32_muldiv #(
    parameter bit SERIAL_MULTIPLY = 0,
    parameter int DIVIDE_STEPS = 1
) (
    input logic clk, reset, start, consume,
    input logic [2:0] operation,
    input logic [31:0] lhs, rhs,
    output logic busy, valid,
    output logic [31:0] result
);
    logic mul_busy, mul_valid, div_busy, div_valid;
    logic [31:0] mul_result, div_result;
    logic accept;

    assign busy = mul_busy || div_busy;
    assign valid = mul_valid || div_valid;
    assign accept = start && !busy && !valid;
    assign result = div_valid ? div_result : mul_result;

    rv32_multiplier #(.SERIAL(SERIAL_MULTIPLY)) u_multiplier (
        .clk, .reset, .start(accept && !operation[2]), .consume,
        .operation(operation[1:0]), .lhs, .rhs, .busy(mul_busy), .valid(mul_valid), .result(mul_result)
    );
    rv32_divider #(.STEPS(DIVIDE_STEPS)) u_divider (
        .clk, .reset, .start(accept && operation[2]), .consume,
        .unsigned_op(operation[0]), .remainder_op(operation[1]), .lhs, .rhs,
        .busy(div_busy), .valid(div_valid), .result(div_result)
    );
endmodule
