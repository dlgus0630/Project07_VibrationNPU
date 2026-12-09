//------------------------------------------------------------
// rv32_sync_bram UVM TB 최상위
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/memory/rv32_sync_bram.sv (WORDS 9, BASE_ADDRESS 0x1000_0000)
// 구성 : native_mem_if(bus)로 DUT를 잇고, 설정(native_config)을 uvm_config_db로 넘겨
//        bram_protocol_test(bram_uvm_test_pkg)를 돌린다.
// 리셋 : 상승 에지 3개 동안 '1', 셋째 상승 에지 1 ns 뒤 푼다.
// 판정 : 시험 결과는 bram_protocol_test가 낸다 (UVM_NATIVE 줄). 100 us 안에 끝나지 않으면 $fatal
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_native_mem;
   import uvm_pkg::*;
   import native_mem_agent_pkg::*;
   import bram_uvm_test_pkg::*;

   //---------------------------------------------------------
   // 클럭과 버스
   //---------------------------------------------------------
   logic clk = 0;             // 클럭 (10 ns)
   native_mem_if bus(clk);    // DUT 요청·응답 포트와 리셋

   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   always #5 clk = !clk;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_sync_bram 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // 워드 9개 : 0x1000_0000 ~ 0x1000_0023
   rv32_sync_bram #(
      .WORDS        (9),
      .BASE_ADDRESS (32'h1000_0000)
   ) dut (
      .clk        (clk),
      .reset      (bus.reset),
      .req_valid  (bus.req_valid),
      .req_ready  (bus.req_ready),
      .req_addr   (bus.req_addr),
      .req_wdata  (bus.req_wdata),
      .req_wstrb  (bus.req_wstrb),
      .resp_valid (bus.resp_valid),
      .resp_ready (bus.resp_ready),
      .resp_rdata (bus.resp_rdata),
      .resp_error (bus.resp_error)
   );


   //---------------------------------------------------------
   // 시험 시작 : 설정을 만들어 넘기고 bram_protocol_test를 돌린다.
   //---------------------------------------------------------
   initial begin : test_proc
      native_config cfg = native_config::type_id::create("cfg");
      cfg.bus = bus;
      cfg.words = 9;
      cfg.base_address = 32'h1000_0000;
      uvm_config_db#(native_config)::set(null, "uvm_test_top", "cfg", cfg);
      run_test("bram_protocol_test");
   end

   //---------------------------------------------------------
   // 리셋 : 상승 에지 3개 동안 '1', 그 뒤 1 ns에 푼다.
   //---------------------------------------------------------
   initial begin : reset_proc
      bus.reset = 1;
      repeat (3) @(posedge clk);
      #1 bus.reset = 0;
   end

   //---------------------------------------------------------
   // 시간 제한 : 100 us (100,000 ns)
   //---------------------------------------------------------
   initial begin : timeout_proc
      #100000;
      $fatal(1, "Native memory UVM timeout");
   end
endmodule
