module rv32_regfile (
    input  logic clk, reset,
    input  logic [4:0] rs1, rs2, rd,
    input  logic write_enable,
    input  logic [31:0] write_data,
    output logic [31:0] rs1_data, rs2_data
);
    logic [31:0] registers [1:31];

    assign rs1_data = (rs1 == 0) ? 32'b0 : registers[rs1];
    assign rs2_data = (rs2 == 0) ? 32'b0 : registers[rs2];

    always_ff @(posedge clk) begin : register_write_proc
        if (reset) begin
            for (int index = 1; index < 32; index++)
                registers[index] <= 32'b0;
        end else if (write_enable && rd != 0) begin
            registers[rd] <= write_data;
        end
    end
endmodule
