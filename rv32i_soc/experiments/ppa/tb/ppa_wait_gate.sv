// Deterministic wait injection between one core port and one rv32_sync_bram port.
// Same window scheme as the existing benches: a request is accepted only when
// cycle % req_period == 0, a response becomes visible only when
// cycle % resp_period == 0. A period of 0 disables the window (native BRAM).
// Once a response is visible it stays visible until the core consumes it, so
// the memory side of the native contract (valid/payload held) is preserved.
// Both cores see this module with identical periods and an identical cycle
// counter that restarts at reset release.
module ppa_wait_gate (
    input  logic clk, reset,
    input  int   cycle,
    input  int   req_period, resp_period,
    input  logic cpu_req_valid,
    output logic cpu_req_ready,
    output logic cpu_resp_valid,
    input  logic cpu_resp_ready,
    output logic ram_req_valid,
    input  logic ram_req_ready,
    input  logic ram_resp_valid,
    output logic ram_resp_ready
);
    logic req_window, resp_window, resp_seen;

    assign req_window = req_period == 0 || cycle % req_period == 0;
    assign resp_window = resp_period == 0 || cycle % resp_period == 0 || resp_seen;
    assign ram_req_valid = cpu_req_valid && req_window;
    assign cpu_req_ready = ram_req_ready && req_window;
    assign cpu_resp_valid = ram_resp_valid && resp_window;
    assign ram_resp_ready = cpu_resp_ready && resp_window;

    always_ff @(posedge clk) begin : hold_visible_response_proc
        if (reset) resp_seen <= 1'b0;
        else if (cpu_resp_valid) resp_seen <= !cpu_resp_ready;
    end
endmodule
