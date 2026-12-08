package bram_uvm_test_pkg;
    import uvm_pkg::*;
    import native_mem_agent_pkg::*;
    `include "uvm_macros.svh"

    class native_scoreboard extends uvm_component;
        `uvm_component_utils(native_scoreboard)
        native_config cfg;
        uvm_analysis_imp #(native_event, native_scoreboard) events;

        // Byte-indexed reference; the RTL storage is word-indexed with lane enables.
        byte unsigned contents [bit [31:0]];
        bit pending;
        logic expected_error;
        logic [31:0] expected_data;
        int requests, responses, reads, writes, errors, wait_cycles;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            events = new("events", this);
        endfunction

        function void accept(native_event item);
            bit [31:0] offset, address;
            if (pending) `uvm_fatal("ORDER", "Duplicate or overlapping request")
            pending = 1;
            requests++;
            offset = item.address - cfg.base_address;
            expected_error = item.address < cfg.base_address || item.address % 4 != 0 ||
                             offset / 4 >= cfg.words;
            expected_data = '0;
            if (expected_error) begin
                errors++;
            end else if (item.lanes == 0) begin
                reads++;
                for (int lane = 0; lane < 4; lane++) begin
                    address = item.address + lane;
                    if (!contents.exists(address))
                        `uvm_fatal("STIMULUS", "Read from an uninitialized reference byte")
                    expected_data[lane*8 +: 8] = contents[address];
                end
            end else begin
                writes++;
                for (int lane = 0; lane < 4; lane++)
                    if (item.lanes[lane]) contents[item.address + lane] = item.data[lane*8 +: 8];
            end
        endfunction

        function void write(native_event item);
            case (item.kind)
                MEM_RESET: pending = 0;
                MEM_REQUEST: accept(item);
                MEM_RESPONSE, MEM_WAIT: begin
                    if (!pending) `uvm_fatal("ORDER", "Unsolicited response")
                    if ({item.error, item.data} !== {expected_error, expected_data})
                        `uvm_error("COMPARE", $sformatf("Expected %b:%08h, received %b:%08h",
                                   expected_error, expected_data, item.error, item.data))
                    if (item.kind == MEM_RESPONSE) begin
                        responses++;
                        pending = 0;
                    end else begin
                        wait_cycles++;
                    end
                end
                default: `uvm_fatal("EVENT", "Unrecognized monitor event")
            endcase
        endfunction
    endclass

    class lane_access_sequence extends uvm_sequence #(native_request);
        `uvm_object_utils(lane_access_sequence)
        bit [31:0] base_address;
        int unsigned words;

        function new(string name = "lane_access_sequence");
            super.new(name);
        endfunction

        task access(bit [31:0] address, data, bit [3:0] lanes, int unsigned delay_cycles);
            native_request request_item = native_request::type_id::create("request_item");
            start_item(request_item);
            request_item.address = address;
            request_item.data = data;
            request_item.lanes = lanes;
            request_item.hold_cycles = delay_cycles;
            finish_item(request_item);
        endtask

        task body();
            for (int index = 0; index < words; index++)
                access(base_address + 4*index, 32'h1234_ff00 + index, 4'hf, 0);
            for (int mask = 1; mask <= 15; mask++) begin
                access(base_address + 4*(mask % words), 32'hca53_7e16 ^ (mask * 32'h0102_0304),
                       4'(mask), mask % 4);
                access(base_address + 4*(mask % words), 0, 0, (mask + 1) % 5);
            end
            access(base_address - 4, '1, 4'hf, 3);
            access(base_address + 4*words, 0, 0, 4);
            access(base_address + 1, '1, 4'hf, 2);
            for (int index = 0; index < words; index++)
                access(base_address + 4*index, 0, 0, 1);
        endtask
    endclass

    class bram_protocol_test extends uvm_test;
        `uvm_component_utils(bram_protocol_test)
        native_agent agent, passive_agent;
        native_scoreboard scoreboard, passive_scoreboard;
        native_config cfg, passive_cfg;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(native_config)::get(this, "", "cfg", cfg))
                `uvm_fatal("CONFIG", "Test configuration missing")
            uvm_config_db#(native_config)::set(this, "agent", "cfg", cfg);
            agent = native_agent::type_id::create("agent", this);
            scoreboard = native_scoreboard::type_id::create("scoreboard", this);
            scoreboard.cfg = cfg;
            passive_cfg = native_config::type_id::create("passive_cfg");
            passive_cfg.bus = cfg.bus;
            passive_cfg.base_address = cfg.base_address;
            passive_cfg.words = cfg.words;
            passive_cfg.active = 0;
            uvm_config_db#(native_config)::set(this, "passive_agent", "cfg", passive_cfg);
            passive_agent = native_agent::type_id::create("passive_agent", this);
            passive_scoreboard = native_scoreboard::type_id::create("passive_scoreboard", this);
            passive_scoreboard.cfg = passive_cfg;
        endfunction

        function void connect_phase(uvm_phase phase);
            agent.monitor.events.connect(scoreboard.events);
            passive_agent.monitor.events.connect(passive_scoreboard.events);
        endfunction

        task run_phase(uvm_phase phase);
            lane_access_sequence stimulus;
            phase.raise_objection(this);
            stimulus = lane_access_sequence::type_id::create("stimulus");
            stimulus.base_address = cfg.base_address;
            stimulus.words = cfg.words;
            stimulus.start(agent.sequencer);
            if (scoreboard.pending || scoreboard.requests != 2*cfg.words + 33 ||
                scoreboard.responses != scoreboard.requests || scoreboard.errors != 3 ||
                scoreboard.wait_cycles == 0)
                `uvm_fatal("COVERAGE", "Required requests, responses or backpressure were absent")
            if (passive_agent.driver != null || passive_agent.sequencer != null ||
                passive_scoreboard.pending || passive_scoreboard.responses != scoreboard.responses ||
                passive_scoreboard.wait_cycles != scoreboard.wait_cycles)
                `uvm_fatal("PASSIVE", "Passive monitor did not match the active monitor")
            `uvm_info("RESULT", $sformatf("UVM_NATIVE %0d %0d %0d %0d %0d %0d",
                      scoreboard.requests, scoreboard.responses, scoreboard.reads, scoreboard.writes,
                      scoreboard.errors, scoreboard.wait_cycles), UVM_NONE)
            phase.drop_objection(this);
        endtask
    endclass
endpackage
