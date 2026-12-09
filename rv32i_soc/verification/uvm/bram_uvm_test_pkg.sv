//------------------------------------------------------------
// bram_uvm_test_pkg : rv32_sync_bram 요청·응답 규약 UVM 시험
//------------------------------------------------------------
// 영역 : RV32I SoC UVM 검증 (rv32i_soc/verification/uvm)
// 내용 : native_scoreboard     바이트 단위 기준 메모리로 응답 데이터·오류를 예측해 비교한다.
//        lane_access_sequence  워드 쓰기, strobe 15가지 쓰기·읽기, 범위 밖·어긋난 주소, 전체 읽기
//        bram_protocol_test    active agent와 감시만 하는 passive agent를 같은 버스에 두고
//                              요청·응답 수, 오류 3건, 응답 대기 발생, 두 scoreboard 일치를 확인한다.
// 판정 : 맞지 않으면 `uvm_fatal 또는 `uvm_error. 끝나면 "UVM_NATIVE 요청 응답 읽기 쓰기 오류 대기" 줄을 낸다.
//------------------------------------------------------------

package bram_uvm_test_pkg;
   import uvm_pkg::*;
   import native_mem_agent_pkg::*;
   `include "uvm_macros.svh"

   //---------------------------------------------------------
   // scoreboard
   //---------------------------------------------------------
   class native_scoreboard extends uvm_component;
      `uvm_component_utils(native_scoreboard)
      native_config cfg;                                          // 주소 범위
      uvm_analysis_imp #(native_event, native_scoreboard) events; // monitor가 본 일을 받는 곳

      // 기준 메모리는 바이트 주소로 둔다 (RTL은 워드 단위 저장에 lane별 쓰기 허가).
      byte unsigned contents [bit [31:0]];    // 바이트 주소 → 값 (쓴 바이트만 있음)
      bit pending;                            // 받은 요청의 응답을 아직 받지 않음
      logic expected_error;                   // 기다리는 응답의 오류 예측
      logic [31:0] expected_data;             // 기다리는 응답의 데이터 예측 (쓰기·오류면 0)
      int requests;                           // 받은 요청 수
      int responses;                          // 받은 응답 수
      int reads;                              // 정상 읽기 수
      int writes;                             // 정상 쓰기 수
      int errors;                             // 오류 응답 예측 수
      int wait_cycles;                        // 응답 대기(MEM_WAIT) 클럭 수

      function new(string name, uvm_component parent);
         super.new(name, parent);
         events = new("events", this);
      endfunction

      // 요청 하나 : 오류 여부(범위 아래, 4의 배수 아님, 범위 위)와 응답 데이터를 예측하고 기준 메모리를 고친다.
      //             읽기는 쓴 적 없는 바이트를 읽으면 시험 자극 잘못으로 본다.
      function void accept(native_event item);
         bit [31:0] offset;
         bit [31:0] address;
         if (pending) begin
            `uvm_fatal("ORDER", "Duplicate or overlapping request")
         end
         pending = 1;
         requests++;
         offset = item.address - cfg.base_address;
         expected_error = item.address < cfg.base_address || item.address % 4 != 0 ||
                          offset / 4 >= cfg.words;
         expected_data = '0;
         if (expected_error) begin
            errors++;
         end
         else if (item.lanes == 0) begin
            reads++;
            for (int lane = 0; lane < 4; lane++) begin
               address = item.address + lane;
               if (!contents.exists(address)) begin
                  `uvm_fatal("STIMULUS", "Read from an uninitialized reference byte")
               end
               expected_data[lane*8 +: 8] = contents[address];
            end
         end
         else begin
            writes++;
            for (int lane = 0; lane < 4; lane++) begin
               if (item.lanes[lane]) begin
                  contents[item.address + lane] = item.data[lane*8 +: 8];
               end
            end
         end
      endfunction

      // monitor가 본 일 하나
      //   MEM_RESET               기다리던 응답을 버린다.
      //   MEM_REQUEST             accept
      //   MEM_RESPONSE, MEM_WAIT  기다리는 요청이 있어야 하고 데이터·오류가 예측과 같아야 한다.
      //                           MEM_RESPONSE면 응답 하나를 끝내고, MEM_WAIT면 대기 클럭을 센다.
      function void write(native_event item);
         case (item.kind)
            MEM_RESET: pending = 0;
            MEM_REQUEST: accept(item);
            MEM_RESPONSE, MEM_WAIT: begin
               if (!pending) begin
                  `uvm_fatal("ORDER", "Unsolicited response")
               end
               if ({item.error, item.data} !== {expected_error, expected_data}) begin
                  `uvm_error("COMPARE", $sformatf("Expected %b:%08h, received %b:%08h",
                             expected_error, expected_data, item.error, item.data))
               end
               if (item.kind == MEM_RESPONSE) begin
                  responses++;
                  pending = 0;
               end
               else begin
                  wait_cycles++;
               end
            end
            default: `uvm_fatal("EVENT", "Unrecognized monitor event")
         endcase
      endfunction
   endclass


   //---------------------------------------------------------
   // sequence
   //---------------------------------------------------------
   class lane_access_sequence extends uvm_sequence #(native_request);
      `uvm_object_utils(lane_access_sequence)
      bit [31:0] base_address;     // 메모리 첫 바이트 주소
      int unsigned words;          // 메모리 워드 수

      function new(string name = "lane_access_sequence");
         super.new(name);
      endfunction

      // 요청 하나를 driver로 보낸다 (delay_cycles = 응답을 붙잡을 클럭 수).
      task access(bit [31:0] address, data, bit [3:0] lanes, int unsigned delay_cycles);
         native_request request_item = native_request::type_id::create("request_item");
         start_item(request_item);
         request_item.address = address;
         request_item.data = data;
         request_item.lanes = lanes;
         request_item.hold_cycles = delay_cycles;
         finish_item(request_item);
      endtask

      // 요청 수 = words + 15 × 2 + 3 + words = 2 × words + 33, 그중 오류 3
      task body();
         // 모든 워드를 한 번 쓴다 (뒤 읽기가 쓴 바이트만 읽도록).
         for (int index = 0; index < words; index++) begin
            access(base_address + 4*index, 32'h1234_ff00 + index, 4'hf, 0);
         end

         // strobe 1 ~ 15 : 일부 바이트 쓰기 뒤 같은 워드 읽기, 붙잡는 클럭 0 ~ 4
         for (int mask = 1; mask <= 15; mask++) begin
            access(base_address + 4*(mask % words), 32'hca53_7e16 ^ (mask * 32'h0102_0304),
                   4'(mask), mask % 4);
            access(base_address + 4*(mask % words), 0, 0, (mask + 1) % 5);
         end

         // 오류 : 범위 아래 쓰기, 범위 위 읽기, 4의 배수 아닌 주소 쓰기
         access(base_address - 4, '1, 4'hf, 3);
         access(base_address + 4*words, 0, 0, 4);
         access(base_address + 1, '1, 4'hf, 2);

         // 모든 워드를 읽는다 (오류 요청이 메모리를 바꾸지 않았는지).
         for (int index = 0; index < words; index++) begin
            access(base_address + 4*index, 0, 0, 1);
         end
      endtask
   endclass


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   class bram_protocol_test extends uvm_test;
      `uvm_component_utils(bram_protocol_test)
      native_agent agent;                    // 요청을 내는 agent
      native_agent passive_agent;            // 같은 버스를 감시만 하는 agent
      native_scoreboard scoreboard;          // agent monitor용
      native_scoreboard passive_scoreboard;  // passive_agent monitor용
      native_config cfg;                     // TB가 넘긴 설정
      native_config passive_cfg;             // cfg와 같고 active 0

      function new(string name, uvm_component parent);
         super.new(name, parent);
      endfunction

      function void build_phase(uvm_phase phase);
         super.build_phase(phase);
         if (!uvm_config_db#(native_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("CONFIG", "Test configuration missing")
         end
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

      // sequence를 끝까지 돌린 뒤 수를 확인한다.
      //   COVERAGE : 남은 요청 없음, 요청 2 × words + 33, 응답 = 요청, 오류 3, 응답 대기 1번 이상
      //   PASSIVE  : passive agent에 driver·sequencer 없음, 두 scoreboard의 응답·대기 수가 같음
      task run_phase(uvm_phase phase);
         lane_access_sequence stimulus;
         phase.raise_objection(this);
         stimulus = lane_access_sequence::type_id::create("stimulus");
         stimulus.base_address = cfg.base_address;
         stimulus.words = cfg.words;
         stimulus.start(agent.sequencer);
         if (scoreboard.pending || scoreboard.requests != 2*cfg.words + 33 ||
             scoreboard.responses != scoreboard.requests || scoreboard.errors != 3 ||
             scoreboard.wait_cycles == 0) begin
            `uvm_fatal("COVERAGE", "Required requests, responses or backpressure were absent")
         end
         if (passive_agent.driver != null || passive_agent.sequencer != null ||
             passive_scoreboard.pending || passive_scoreboard.responses != scoreboard.responses ||
             passive_scoreboard.wait_cycles != scoreboard.wait_cycles) begin
            `uvm_fatal("PASSIVE", "Passive monitor did not match the active monitor")
         end
         `uvm_info("RESULT", $sformatf("UVM_NATIVE %0d %0d %0d %0d %0d %0d",
                   scoreboard.requests, scoreboard.responses, scoreboard.reads, scoreboard.writes,
                   scoreboard.errors, scoreboard.wait_cycles), UVM_NONE)
         phase.drop_objection(this);
      endtask
   endclass
endpackage
