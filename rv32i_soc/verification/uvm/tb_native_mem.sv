module tb_native_mem;
    import uvm_pkg::*;
    import native_mem_agent_pkg::*;
    import bram_uvm_test_pkg::*;

    logic clk = 0;
    native_mem_if bus(clk);
    always #5 clk = !clk;

    rv32_sync_bram #(.WORDS(9), .BASE_ADDRESS(32'h1000_0000)) dut (
        .clk, .reset(bus.reset),
        .req_valid(bus.req_valid), .req_ready(bus.req_ready),
        .req_addr(bus.req_addr), .req_wdata(bus.req_wdata), .req_wstrb(bus.req_wstrb),
        .resp_valid(bus.resp_valid), .resp_ready(bus.resp_ready),
        .resp_rdata(bus.resp_rdata), .resp_error(bus.resp_error)
    );

    initial begin : test_proc
        native_config cfg = native_config::type_id::create("cfg");
        cfg.bus = bus;
        cfg.words = 9;
        cfg.base_address = 32'h1000_0000;
        uvm_config_db#(native_config)::set(null, "uvm_test_top", "cfg", cfg);
        run_test("bram_protocol_test");
    end

    initial begin : reset_proc
        bus.reset = 1;
        repeat (3) @(posedge clk);
        #1 bus.reset = 0;
    end

    initial begin : timeout_proc
        #100000;
        $fatal(1, "Native memory UVM timeout");
    end
endmodule
