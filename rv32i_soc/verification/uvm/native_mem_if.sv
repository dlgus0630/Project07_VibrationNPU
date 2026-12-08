interface native_mem_if (input logic clk);
    logic reset;
    logic req_valid, req_ready, resp_valid, resp_ready, resp_error;
    logic [31:0] req_addr, req_wdata, resp_rdata;
    logic [3:0] req_wstrb;

    assert property (@(posedge clk) disable iff (reset)
        req_valid && !req_ready |=> req_valid && $stable({req_addr, req_wdata, req_wstrb}))
        else $fatal(1, "Native memory request changed under backpressure");

    assert property (@(posedge clk) disable iff (reset)
        resp_valid && !resp_ready |=> resp_valid && $stable({resp_rdata, resp_error}))
        else $fatal(1, "Native memory response changed under backpressure");
endinterface
