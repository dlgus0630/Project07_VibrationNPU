// Comparison variant DF. Same priority as rv32_forwarding, plus one source:
// an EX/MEM load forwards its aligned response in the cycle the response is
// accepted without error. Until then EX waits exactly as in the base design.
module rv32_forwarding_df (
    input  logic [4:0] rs1, rs2, mem_rd, wb_rd,
    input  logic use_rs1, use_rs2, mem_write, mem_load, wb_write,
    input  logic load_ready,
    input  logic [31:0] latched_rs1, latched_rs2, mem_value, load_value, wb_value,
    output logic [31:0] operand_a, operand_b,
    output logic load_use_stall,
    output logic forward_mem, forward_wb, forward_load
);
    logic mem_a, mem_b, wb_a, wb_b;

    assign mem_a = use_rs1 && rs1 != 0 && mem_write && mem_rd == rs1;
    assign mem_b = use_rs2 && rs2 != 0 && mem_write && mem_rd == rs2;
    assign wb_a = use_rs1 && rs1 != 0 && wb_write && wb_rd == rs1 && !mem_a;
    assign wb_b = use_rs2 && rs2 != 0 && wb_write && wb_rd == rs2 && !mem_b;
    assign load_use_stall = mem_load && (mem_a || mem_b) && !load_ready;
    assign forward_mem = !mem_load && (mem_a || mem_b);
    assign forward_load = mem_load && load_ready && (mem_a || mem_b);
    assign forward_wb = wb_a || wb_b;

    always_comb begin : operand_select_comb
        operand_a = latched_rs1;
        operand_b = latched_rs2;
        if (mem_a && !mem_load) operand_a = mem_value;
        if (mem_b && !mem_load) operand_b = mem_value;
        if (mem_a && mem_load && load_ready) operand_a = load_value;
        if (mem_b && mem_load && load_ready) operand_b = load_value;
        if (wb_a) operand_a = wb_value;
        if (wb_b) operand_b = wb_value;
    end
endmodule
