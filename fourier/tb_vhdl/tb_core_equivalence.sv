//------------------------------------------------------------
// vibration_core 동등성 TB (VHDL · Verilog 참조)
//------------------------------------------------------------
// DUT  : vibration_core     (VHDL, fourier/vhdl/vibration_core_fsm.vhd) → 출력 이름 끝 _v
//        vibration_core_ref (Verilog 참조, reference/verilog_2026-09/rtl/vibration_core.v) → 출력 이름 끝 _r
//        _ref 이름은 tools/run_vhdl_validation.py가 컴파일 사본을 만들 때 붙인다.
// 구성 : 두 DUT에 같은 BRAM 입력과 start 펄스를 넣고, BRAM 모델은 Verilog 참조의 주소·쓰기를 따른다.
// 확인 : 모든 외부 출력을 매 클럭 비교한다.
//        TC1 → 20개 입력의 모든 외부 포트 클록별 비교
//        TC2 → 연산 도중 reset 중단 동작 비교
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "TEST PASS tb_core_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_core_equivalence;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 두 DUT 입력)
   reg clk = 0;
   reg rst = 1;
   reg start = 0;

   // 비교 시작 표시 : reset을 푼 뒤 1
   reg checking = 0;

   // 읽는 선 (DUT 출력 → TB) : _v = VHDL, _r = Verilog 참조
   wire busy_v;
   wire done_v;
   wire class_v;
   wire en_v;
   wire busy_r;
   wire done_r;
   wire class_r;
   wire en_r;
   wire [31:0] cycles_v;
   wire [31:0] ncycles_v;
   wire [31:0] features_v;
   wire [31:0] hidden_v;
   wire [31:0] wdata_v;
   wire [31:0] cycles_r;
   wire [31:0] ncycles_r;
   wire [31:0] features_r;
   wire [31:0] hidden_r;
   wire [31:0] wdata_r;
   wire [15:0] logits_v;
   wire [15:0] logits_r;
   wire [3:0] we_v;
   wire [3:0] we_r;
   wire [9:0] addr_v;
   wire [9:0] addr_r;

   // BRAM 모델 : 읽기 데이터는 두 DUT에 똑같이 들어간다
   reg [31:0] bram_read_data = 0;
   reg [31:0] bram_memory[0:1023];

   //---------------------------------------------------------
   // 시험 데이터·순서 변수
   //---------------------------------------------------------
   // 입력 20개 × 64샘플 (samples.mem)
   reg [15:0] samples[0:1279];
   integer case_index, element_index;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = vibration_core 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // VHDL판
   vibration_core dut (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .busy       (busy_v),
      .done       (done_v),
      .cycles     (cycles_v),
      .npu_cycles (ncycles_v),
      .features   (features_v),
      .hidden     (hidden_v),
      .logits     (logits_v),
      .class_id   (class_v),
      .bram_en    (en_v),
      .bram_we    (we_v),
      .bram_addr  (addr_v),
      .bram_wdata (wdata_v),
      .bram_rdata (bram_read_data)
   );

   // Verilog 참조
   vibration_core_ref refdut (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .busy       (busy_r),
      .done       (done_r),
      .cycles     (cycles_r),
      .npu_cycles (ncycles_r),
      .features   (features_r),
      .hidden     (hidden_r),
      .logits     (logits_r),
      .class_id   (class_r),
      .bram_en    (en_r),
      .bram_we    (we_r),
      .bram_addr  (addr_r),
      .bram_wdata (wdata_r),
      .bram_rdata (bram_read_data)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // BRAM 모델 : Verilog 참조의 요청을 클럭마다 처리한다
   // 우선순위 : 전체 쓰기(we = 4'hf) → 읽기(we = 0)
   //---------------------------------------------------------
   always begin : bram_model_proc
      @(posedge clk) if (en_r) begin
         if (we_r == 4'hf) begin
            bram_memory[addr_r] <= wdata_r;
         end
         else if (we_r == 0) begin
            bram_read_data <= bram_memory[addr_r];
         end
      end
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 한 신호씩 비교해 불일치한 이름과 값을 즉시 출력한다.
   task check_signal(input string signal_name, input [31:0] actual, input [31:0] expected);
      begin
         if (actual !== expected) begin
            $fatal(1, "%s mismatch at %0t: actual=%h expected=%h", signal_name, $time, actual, expected);
         end
      end
   endtask


   //---------------------------------------------------------
   // 연속 감시 : 상승 에지 2 ns 뒤 모든 외부 출력 비교
   //---------------------------------------------------------
   always begin : output_check_proc
      @(posedge clk);
      #2;
      if (checking) begin
         check_signal("busy", busy_v, busy_r);
         check_signal("done", done_v, done_r);
         check_signal("cycles", cycles_v, cycles_r);
         check_signal("ncycles", ncycles_v, ncycles_r);
         check_signal("features", features_v, features_r);
         check_signal("hidden", hidden_v, hidden_r);
         check_signal("logits", logits_v, logits_r);
         check_signal("class", class_v, class_r);
         check_signal("en", en_v, en_r);
         check_signal("we", we_v, we_r);
         check_signal("addr", addr_v, addr_r);
         check_signal("wdata", wdata_v, wdata_r);
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // 입력 파일 확인 : X가 남은 샘플이 있으면 중단
      $readmemh("samples.mem", samples);
      for (element_index = 0; element_index < 1280; element_index = element_index + 1) begin
         if ((^samples[element_index]) === 1'bx) begin
            $fatal(1, "missing input");
         end
      end
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;
      checking = 1;

      // TC1 : 입력 20개를 차례로 처리하며 모든 출력 비교
      for (case_index = 0; case_index < 20; case_index = case_index + 1) begin
         for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
            bram_memory[element_index] = {16'd0, samples[case_index * 64 + element_index]};
         end
         @(negedge clk);
         start = 1;
         @(negedge clk);
         start = 0;
         wait (done_r);
         @(negedge clk);
      end

      // TC2 : 연산 40클럭 뒤 reset으로 중단하고 다시 풀었을 때 비교
      @(negedge clk);
      start = 1;
      @(negedge clk);
      start = 0;
      repeat (40) begin
         @(negedge clk);
      end
      rst = 1;
      repeat (3) begin
         @(negedge clk);
      end
      rst = 0;
      repeat (3) begin
         @(negedge clk);
      end
      $display("TEST PASS tb_core_equivalence: 20 inputs, every output and cycle, reset abort");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 1 ms 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #1000000;
      $fatal(1, "core timeout");
   end
endmodule
