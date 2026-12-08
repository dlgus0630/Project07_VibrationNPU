// Implementation-comparison wrapper: one core plus 16 KiB IMEM and 16 KiB DMEM.
// This is "CPU + local memory", not the full SoC. The retire trace is exposed as
// top ports so that implementation cannot trim the datapath.
// Core selection: define PPA_CORE_M2 for rv32_pipeline_core, otherwise
// rv32_reference_core. A drop-in core must keep the module name and ports.
module ppa_sys_top #(
    parameter int WORDS = 4096,
    parameter IMEM_INIT = "ppa_imem_init.mem"
) (
    input  logic        clk, reset,
    output logic        halted,
    output logic        trace_valid, trace_trap,
    output logic [31:0] trace_pc, trace_instruction,
    output logic [3:0]  trace_cause,
    output logic [4:0]  trace_rd,
    output logic [31:0] trace_rd_value,
    output logic [31:0] trace_store_addr, trace_store_data,
    output logic [3:0]  trace_store_mask
);
    logic        if_req_valid, if_req_ready, if_resp_valid, if_resp_ready, if_resp_error;
    logic [31:0] if_req_addr, if_resp_data;
    logic        data_req_valid, data_req_ready, data_resp_valid, data_resp_ready, data_resp_error;
    logic [31:0] data_req_addr, data_req_wdata, data_resp_data;
    logic [3:0]  data_req_wstrb;

`ifdef PPA_CORE_M2
    rv32_pipeline_core u_core (
`else
    rv32_reference_core u_core (
`endif
        .clk, .reset,
        .if_req_valid, .if_req_ready, .if_req_addr,
        .if_resp_valid, .if_resp_ready, .if_resp_data, .if_resp_error,
        .data_req_valid, .data_req_ready, .data_req_addr, .data_req_wdata, .data_req_wstrb,
        .data_resp_valid, .data_resp_ready, .data_resp_data, .data_resp_error,
        .halted, .trace_valid, .trace_trap, .trace_pc, .trace_instruction, .trace_cause,
        .trace_rd, .trace_rd_value, .trace_store_addr, .trace_store_data, .trace_store_mask
    );

    rv32_sync_bram #(.WORDS(WORDS), .BASE_ADDRESS(32'h0000_0000), .INIT_FILE(IMEM_INIT)) u_imem (
        .clk, .reset,
        .req_valid(if_req_valid), .req_ready(if_req_ready), .req_addr(if_req_addr),
        .req_wdata(32'b0), .req_wstrb(4'b0),
        .resp_valid(if_resp_valid), .resp_ready(if_resp_ready),
        .resp_rdata(if_resp_data), .resp_error(if_resp_error)
    );

    rv32_sync_bram #(.WORDS(WORDS), .BASE_ADDRESS(32'h1000_0000)) u_dmem (
        .clk, .reset,
        .req_valid(data_req_valid), .req_ready(data_req_ready), .req_addr(data_req_addr),
        .req_wdata(data_req_wdata), .req_wstrb(data_req_wstrb),
        .resp_valid(data_resp_valid), .resp_ready(data_resp_ready),
        .resp_rdata(data_resp_data), .resp_error(data_resp_error)
    );
endmodule
