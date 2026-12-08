package native_mem_agent_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    class native_config extends uvm_object;
        `uvm_object_utils(native_config)
        virtual native_mem_if bus;
        bit active = 1;
        bit [31:0] base_address;
        int unsigned words;

        function new(string name = "native_config");
            super.new(name);
        endfunction
    endclass

    class native_request extends uvm_sequence_item;
        `uvm_object_utils(native_request)
        bit [31:0] address, data;
        bit [3:0] lanes;
        int unsigned hold_cycles;

        function new(string name = "native_request");
            super.new(name);
        endfunction
    endclass

    typedef enum {MEM_RESET, MEM_REQUEST, MEM_RESPONSE, MEM_WAIT} native_event_kind;

    class native_event extends uvm_sequence_item;
        `uvm_object_utils(native_event)
        native_event_kind kind;
        logic [31:0] address, data;
        logic [3:0] lanes;
        logic error;

        function new(string name = "native_event");
            super.new(name);
        endfunction
    endclass

    class native_driver extends uvm_driver #(native_request);
        `uvm_component_utils(native_driver)
        native_config cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            native_request transaction;
            cfg.bus.req_valid = 0;
            cfg.bus.req_addr = 0;
            cfg.bus.req_wdata = 0;
            cfg.bus.req_wstrb = 0;
            cfg.bus.resp_ready = 0;
            forever begin
                seq_item_port.get_next_item(transaction);
                transfer(transaction);
                seq_item_port.item_done();
            end
        endtask

        task transfer(native_request item);
            do @(negedge cfg.bus.clk); while (cfg.bus.reset);
            cfg.bus.req_addr = item.address;
            cfg.bus.req_wdata = item.data;
            cfg.bus.req_wstrb = item.lanes;
            cfg.bus.req_valid = 1;
            do @(posedge cfg.bus.clk); while (!cfg.bus.req_ready && !cfg.bus.reset);
            @(negedge cfg.bus.clk);
            cfg.bus.req_valid = 0;
            if (cfg.bus.reset) return;

            repeat (item.hold_cycles) begin
                @(negedge cfg.bus.clk);
                if (cfg.bus.reset) return;
            end
            cfg.bus.resp_ready = 1;
            do @(posedge cfg.bus.clk); while (!cfg.bus.resp_valid && !cfg.bus.reset);
            @(negedge cfg.bus.clk);
            cfg.bus.resp_ready = 0;
        endtask
    endclass

    class native_monitor extends uvm_monitor;
        `uvm_component_utils(native_monitor)
        native_config cfg;
        uvm_analysis_port #(native_event) events;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            events = new("events", this);
        endfunction

        task run_phase(uvm_phase phase);
            native_event item;
            bit in_reset = 0;
            forever begin
                @(posedge cfg.bus.clk);
                if (cfg.bus.reset) begin
                    if (!in_reset) begin
                        item = new("reset");
                        item.kind = MEM_RESET;
                        events.write(item);
                    end
                    in_reset = 1;
                end else begin
                    in_reset = 0;
                    if (cfg.bus.req_valid && cfg.bus.req_ready) begin
                        item = new("request");
                        item.kind = MEM_REQUEST;
                        item.address = cfg.bus.req_addr;
                        item.data = cfg.bus.req_wdata;
                        item.lanes = cfg.bus.req_wstrb;
                        events.write(item);
                    end
                    if (cfg.bus.resp_valid) begin
                        item = new("response");
                        item.kind = cfg.bus.resp_ready ? MEM_RESPONSE : MEM_WAIT;
                        item.data = cfg.bus.resp_rdata;
                        item.error = cfg.bus.resp_error;
                        events.write(item);
                    end
                end
            end
        endtask
    endclass

    class native_agent extends uvm_agent;
        `uvm_component_utils(native_agent)
        native_config cfg;
        native_monitor monitor;
        native_driver driver;
        uvm_sequencer #(native_request) sequencer;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(native_config)::get(this, "", "cfg", cfg))
                `uvm_fatal("CONFIG", "native_config missing")
            monitor = native_monitor::type_id::create("monitor", this);
            monitor.cfg = cfg;
            if (cfg.active) begin
                driver = native_driver::type_id::create("driver", this);
                sequencer = new("sequencer", this);
                driver.cfg = cfg;
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            if (cfg.active)
                driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass
endpackage
