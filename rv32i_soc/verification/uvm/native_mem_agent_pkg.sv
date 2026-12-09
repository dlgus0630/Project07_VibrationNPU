//------------------------------------------------------------
// native_mem_agent_pkg : 요청·응답 메모리 포트 UVM agent
//------------------------------------------------------------
// 영역 : RV32I SoC UVM 검증 (rv32i_soc/verification/uvm)
// 내용 : native_config   interface와 agent 설정 (active, 주소 범위)
//        native_request  driver가 낼 요청 하나 (주소, 데이터, strobe, 응답을 붙잡을 클럭 수)
//        native_event    monitor가 본 일 하나 (리셋, 요청 받음, 응답 받음, 응답 대기)
//        native_driver   요청을 내고, 정한 클럭 동안 응답을 붙잡은 뒤 받는다.
//        native_monitor  매 상승 에지에 버스를 보고 native_event를 analysis port로 보낸다.
//        native_agent    monitor 하나, active면 driver와 sequencer도 둔다.
//------------------------------------------------------------

package native_mem_agent_pkg;
   import uvm_pkg::*;
   `include "uvm_macros.svh"

   //---------------------------------------------------------
   // 설정
   //---------------------------------------------------------
   class native_config extends uvm_object;
      `uvm_object_utils(native_config)
      virtual native_mem_if bus;       // 버스 interface
      bit active = 1;                  // 1 = driver·sequencer 둠, 0 = 감시만
      bit [31:0] base_address;         // 메모리 첫 바이트 주소
      int unsigned words;              // 메모리 워드 수

      function new(string name = "native_config");
         super.new(name);
      endfunction
   endclass


   //---------------------------------------------------------
   // 요청 (sequence item)
   //---------------------------------------------------------
   class native_request extends uvm_sequence_item;
      `uvm_object_utils(native_request)
      bit [31:0] address;              // 바이트 주소
      bit [31:0] data;                 // 쓰기 데이터
      bit [3:0] lanes;                 // 바이트 쓰기 허가 (0이면 읽기)
      int unsigned hold_cycles;        // 응답을 받기 전에 붙잡을 클럭 수

      function new(string name = "native_request");
         super.new(name);
      endfunction
   endclass


   //---------------------------------------------------------
   // monitor가 본 일
   //---------------------------------------------------------
   // MEM_RESET    리셋 시작 (리셋 첫 클럭에 한 번)
   // MEM_REQUEST  요청 받음 (req_valid·req_ready)
   // MEM_RESPONSE 응답 받음 (resp_valid·resp_ready)
   // MEM_WAIT     응답이 나왔지만 받지 않음 (resp_valid, resp_ready '0')
   typedef enum {MEM_RESET, MEM_REQUEST, MEM_RESPONSE, MEM_WAIT} native_event_kind;

   class native_event extends uvm_sequence_item;
      `uvm_object_utils(native_event)
      native_event_kind kind;          // 일 종류
      logic [31:0] address;            // 요청 주소 (MEM_REQUEST)
      logic [31:0] data;               // 쓰기 데이터 또는 응답 데이터
      logic [3:0] lanes;               // 요청 strobe (MEM_REQUEST)
      logic error;                     // 응답 오류 (MEM_RESPONSE, MEM_WAIT)

      function new(string name = "native_event");
         super.new(name);
      endfunction
   endclass


   //---------------------------------------------------------
   // driver
   //---------------------------------------------------------
   class native_driver extends uvm_driver #(native_request);
      `uvm_component_utils(native_driver)
      native_config cfg;               // 버스와 설정

      function new(string name, uvm_component parent);
         super.new(name, parent);
      endfunction

      // 버스 출력을 0으로 두고 sequencer의 요청을 하나씩 보낸다.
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

      // 요청 하나
      //   1. 리셋이 아닌 하강 에지에 요청을 낸다.
      //   2. req_ready를 본 상승 에지(또는 리셋) 다음 하강 에지에 req_valid를 내린다.
      //   3. hold_cycles 하강 에지 동안 resp_ready '0'으로 응답을 붙잡는다.
      //   4. resp_ready를 올려 resp_valid를 본 상승 에지 다음 하강 에지에 내린다.
      //   리셋을 보면 그 자리에서 끝낸다.
      task transfer(native_request item);
         do @(negedge cfg.bus.clk); while (cfg.bus.reset);
         cfg.bus.req_addr = item.address;
         cfg.bus.req_wdata = item.data;
         cfg.bus.req_wstrb = item.lanes;
         cfg.bus.req_valid = 1;
         do @(posedge cfg.bus.clk); while (!cfg.bus.req_ready && !cfg.bus.reset);
         @(negedge cfg.bus.clk);
         cfg.bus.req_valid = 0;
         if (cfg.bus.reset) begin
            return;
         end

         repeat (item.hold_cycles) begin
            @(negedge cfg.bus.clk);
            if (cfg.bus.reset) begin
               return;
            end
         end
         cfg.bus.resp_ready = 1;
         do @(posedge cfg.bus.clk); while (!cfg.bus.resp_valid && !cfg.bus.reset);
         @(negedge cfg.bus.clk);
         cfg.bus.resp_ready = 0;
      endtask
   endclass


   //---------------------------------------------------------
   // monitor
   //---------------------------------------------------------
   class native_monitor extends uvm_monitor;
      `uvm_component_utils(native_monitor)
      native_config cfg;                          // 버스와 설정
      uvm_analysis_port #(native_event) events;   // 본 일을 보내는 곳

      function new(string name, uvm_component parent);
         super.new(name, parent);
         events = new("events", this);
      endfunction

      // 매 상승 에지 : 리셋이면 리셋 첫 클럭에만 MEM_RESET,
      //                아니면 요청 받음과 응답(받음 또는 대기)을 각각 보낸다.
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
            end
            else begin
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


   //---------------------------------------------------------
   // agent
   //---------------------------------------------------------
   class native_agent extends uvm_agent;
      `uvm_component_utils(native_agent)
      native_config cfg;                          // uvm_config_db에서 받은 설정
      native_monitor monitor;                     // 늘 둔다
      native_driver driver;                       // active일 때만
      uvm_sequencer #(native_request) sequencer;  // active일 때만

      function new(string name, uvm_component parent);
         super.new(name, parent);
      endfunction

      function void build_phase(uvm_phase phase);
         super.build_phase(phase);
         if (!uvm_config_db#(native_config)::get(this, "", "cfg", cfg)) begin
            `uvm_fatal("CONFIG", "native_config missing")
         end
         monitor = native_monitor::type_id::create("monitor", this);
         monitor.cfg = cfg;
         if (cfg.active) begin
            driver = native_driver::type_id::create("driver", this);
            sequencer = new("sequencer", this);
            driver.cfg = cfg;
         end
      endfunction

      function void connect_phase(uvm_phase phase);
         if (cfg.active) begin
            driver.seq_item_port.connect(sequencer.seq_item_export);
         end
      endfunction
   endclass
endpackage
