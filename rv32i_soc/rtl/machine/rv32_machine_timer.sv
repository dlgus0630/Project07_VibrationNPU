// Single-hart timer window. Native request/response follows the BRAM port contract.
module rv32_machine_timer (
    input logic clk, reset, tick,
    input logic req_valid,
    output logic req_ready,
    input logic [31:0] req_addr, req_wdata,
    input logic [3:0] req_wstrb,
    output logic resp_valid,
    input logic resp_ready,
    output logic [31:0] resp_rdata,
    output logic resp_error, timer_irq
);
    localparam logic [31:0] COMPARE_LOW  = 32'h0200_4000;
    localparam logic [31:0] COMPARE_HIGH = 32'h0200_4004;
    localparam logic [31:0] TIME_LOW     = 32'h0200_bff8;
    localparam logic [31:0] TIME_HIGH    = 32'h0200_bffc;
    logic [63:0] mtime, mtimecmp;
    logic accepted, address_match, write_request;
    logic [31:0] selected_word, merged_word;

    assign timer_irq = mtime >= mtimecmp;
    assign req_ready = !reset && !resp_valid;
    assign accepted = req_valid && req_ready;
    assign write_request = req_wstrb != 0;

    always_comb begin : register_select_comb
        address_match = 1;
        case (req_addr)
            COMPARE_LOW: selected_word = mtimecmp[31:0];
            COMPARE_HIGH: selected_word = mtimecmp[63:32];
            TIME_LOW: selected_word = mtime[31:0];
            TIME_HIGH: selected_word = mtime[63:32];
            default: begin
                address_match = 0;
                selected_word = '0;
            end
        endcase
        merged_word = selected_word;
        for (int lane = 0; lane < 4; lane++)
            if (req_wstrb[lane]) merged_word[lane*8 +: 8] = req_wdata[lane*8 +: 8];
    end

    always_ff @(posedge clk) begin : timer_registers_proc
        if (reset) begin
            mtime <= 0;
            mtimecmp <= '1;
            resp_valid <= 0;
            resp_rdata <= 0;
            resp_error <= 0;
        end else begin
            if (accepted && write_request && req_addr == TIME_LOW)
                mtime <= {mtime[63:32], merged_word};
            else if (accepted && write_request && req_addr == TIME_HIGH)
                mtime <= {merged_word, mtime[31:0]};
            else if (tick)
                mtime <= mtime + 1'b1;

            if (accepted) begin
                resp_valid <= 1;
                resp_error <= !address_match;
                resp_rdata <= write_request ? 32'b0 : selected_word;
                if (write_request && req_addr == COMPARE_LOW) mtimecmp[31:0] <= merged_word;
                if (write_request && req_addr == COMPARE_HIGH) mtimecmp[63:32] <= merged_word;
            end else if (resp_ready) begin
                resp_valid <= 0;
            end
        end
    end
endmodule
