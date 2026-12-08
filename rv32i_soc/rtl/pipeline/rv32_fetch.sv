// A request already visible to BRAM must be completed or drained after a flush.
module rv32_fetch #(
    parameter logic [31:0] RESET_PC = 32'h0000_0000
) (
    input  logic clk, reset,
    input  logic redirect, stop,
    input  logic [31:0] redirect_pc,

    output logic        req_valid,
    input  logic        req_ready,
    output logic [31:0] req_addr,
    input  logic        resp_valid,
    output logic        resp_ready,
    input  logic [31:0] resp_data,
    input  logic        resp_error,

    output logic        item_valid,
    input  logic        item_ready,
    output logic [31:0] item_pc, item_instruction,
    output logic        item_fault,
    output rv32_pkg::trap_cause_t item_cause,
    output logic        discarding
);
    import rv32_pkg::*;
    typedef enum logic [1:0] {IDLE, REQUEST, RESPONSE} state_t;
    state_t state;
    logic [31:0] next_pc, request_pc;
    logic killed, stopped, flush, aligned;

    assign aligned = request_pc[1:0] == 0;
    assign flush = redirect || stop;
    assign req_valid = !reset && state == REQUEST && aligned;
    assign req_addr = request_pc;
    assign resp_ready = !reset && state == RESPONSE && (killed || flush || item_ready);
    assign item_valid = !reset && !killed && !flush &&
                        ((state == RESPONSE && resp_valid) || (state == REQUEST && !aligned));
    assign item_pc = request_pc;
    assign item_fault = !aligned || resp_error;
    assign item_cause = aligned ? CAUSE_FETCH_ACCESS : CAUSE_TARGET_ALIGN;
    assign item_instruction = item_fault ? 32'b0 : resp_data;
    assign discarding = state == RESPONSE && resp_valid && resp_ready && (killed || flush);

    always_ff @(posedge clk) begin : fetch_state_proc
        if (reset) begin
            state <= IDLE;
            next_pc <= RESET_PC;
            request_pc <= RESET_PC;
            killed <= 1'b0;
            stopped <= 1'b0;
        end else begin
            if (redirect) next_pc <= redirect_pc;
            if (stop) stopped <= 1'b1;

            case (state)
                IDLE: if (!stopped && !flush) begin
                    request_pc <= next_pc;
                    next_pc <= next_pc + 32'd4;
                    killed <= 1'b0;
                    state <= REQUEST;
                end
                REQUEST: begin
                    if (flush) killed <= 1'b1;
                    if (aligned && req_ready) state <= RESPONSE;
                    if (!aligned && (flush || item_ready)) state <= IDLE;
                end
                RESPONSE: begin
                    if (flush) killed <= 1'b1;
                    if (resp_valid && resp_ready) begin
                        if (!flush && !stopped) begin
                            request_pc <= next_pc;
                            next_pc <= next_pc + 32'd4;
                            killed <= 1'b0;
                            state <= REQUEST;
                        end else begin
                            state <= IDLE;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
