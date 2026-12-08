// Restoring division over unsigned magnitudes. STEPS is 1 or 2 bits per clock.
module rv32_divider #(
    parameter int STEPS = 1
) (
    input logic clk, reset, start, consume,
    input logic unsigned_op, remainder_op,
    input logic [31:0] lhs, rhs,
    output logic busy, valid,
    output logic [31:0] result
);
    localparam int FINAL_STEP = 32 / STEPS - 1;
    logic [31:0] quotient, divisor, remainder;
    logic [31:0] quotient_next, remainder_next;
    logic [32:0] trial, reduced;
    logic [4:0] step_count;
    logic lhs_negative, rhs_negative;
    logic quotient_negative, remainder_negative, return_remainder;

    assign lhs_negative = !unsigned_op && lhs[31];
    assign rhs_negative = !unsigned_op && rhs[31];

    always_comb begin : restoring_steps_comb
        quotient_next = quotient;
        remainder_next = remainder;
        for (int bit_step = 0; bit_step < STEPS; bit_step++) begin
            trial = {remainder_next, quotient_next[31]};
            reduced = trial - {1'b0, divisor};
            // A borrow leaves the high bit set; restore the unmodified trial.
            remainder_next = reduced[32] ? trial[31:0] : reduced[31:0];
            quotient_next = {quotient_next[30:0], !reduced[32]};
        end
    end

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
        end else if (start && !busy && !valid) begin
            if (rhs == 0) begin
                result <= remainder_op ? lhs : 32'hffff_ffff;
                valid <= 1;
            end else if (!unsigned_op && lhs == 32'h8000_0000 && rhs == 32'hffff_ffff) begin
                result <= remainder_op ? 32'b0 : lhs;
                valid <= 1;
            end else begin
                quotient <= lhs_negative ? -lhs : lhs;
                divisor <= rhs_negative ? -rhs : rhs;
                remainder <= '0;
                step_count <= '0;
                quotient_negative <= lhs_negative ^ rhs_negative;
                remainder_negative <= lhs_negative;
                return_remainder <= remainder_op;
                busy <= 1;
            end
        end else if (busy) begin
            quotient <= quotient_next;
            remainder <= remainder_next;
            step_count <= step_count + 1'b1;
            if (step_count == FINAL_STEP) begin
                if (return_remainder)
                    result <= remainder_negative ? -remainder_next : remainder_next;
                else
                    result <= quotient_negative ? -quotient_next : quotient_next;
                busy <= 0;
                valid <= 1;
            end
        end else if (consume) begin
            valid <= 0;
        end
    end
endmodule
