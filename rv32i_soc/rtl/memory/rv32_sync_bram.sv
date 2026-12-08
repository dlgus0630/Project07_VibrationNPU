// One native port. CPU IF and data each use a separate instance.
module rv32_sync_bram #(
    parameter int WORDS = 4096,
    parameter logic [31:0] BASE_ADDRESS = 32'h0000_0000,
    parameter INIT_FILE = ""
) (
    input  logic clk, reset,
    input  logic req_valid,
    output logic req_ready,
    input  logic [31:0] req_addr, req_wdata,
    input  logic [3:0] req_wstrb,
    output logic resp_valid,
    input  logic resp_ready,
    output logic [31:0] resp_rdata,
    output logic resp_error
);
    localparam int INDEX_WIDTH = (WORDS < 2) ? 1 : $clog2(WORDS);
    (* ram_style = "block" *) logic [31:0] memory [0:WORDS-1];
    logic [31:0] offset, read_data;
    logic [INDEX_WIDTH-1:0] word_index;
    logic address_ok, accepted, read_response;

    initial begin : initialize_memory
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, memory);
    end

    assign offset = req_addr - BASE_ADDRESS;
    assign word_index = offset[2 +: INDEX_WIDTH];
    assign address_ok = req_addr >= BASE_ADDRESS && offset[1:0] == 0 &&
                        offset[31:2] < WORDS;
    assign req_ready = !reset && !resp_valid;
    assign accepted = req_ready && req_valid;
    assign resp_rdata = read_response ? read_data : 32'b0;

    // No memory or read-data reset. The response register controls visibility.
    always_ff @(posedge clk) begin : memory_access_proc
        if (accepted && address_ok) begin
            if (req_wstrb == 0) begin
                read_data <= memory[word_index];
            end else begin
                for (int lane = 0; lane < 4; lane++)
                    if (req_wstrb[lane])
                        memory[word_index][lane*8 +: 8] <= req_wdata[lane*8 +: 8];
            end
        end
    end

    always_ff @(posedge clk) begin : response_proc
        if (reset) begin
            resp_valid <= 1'b0;
            resp_error <= 1'b0;
            read_response <= 1'b0;
        end else if (accepted) begin
            resp_valid <= 1'b1;
            resp_error <= !address_ok;
            read_response <= address_ok && req_wstrb == 0;
        end else if (resp_ready) begin
            resp_valid <= 1'b0;
        end
    end
endmodule
