//------------------------------------------------------------
// mac_pe 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : mac_pe     (SV, fourier/rtl/npu/mac_pe.sv)
//        mac_pe_ref (Verilog 참조, reference/verilog_2026-09/rtl/mac_pe.v)
//        mac_pe_vhd (VHDL, fourier/vhdl/mac_pe_rtl.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 확인 : 세 판에 같은 입력을 넣고 세 acc를 비교한다.
//        1단계 리셋 전 → 첫 상승 에지(5 ns) 전에 한 번 비교한다. 세 판 모두 acc 초기값이 없어 X로 같아야 한다.
//        2단계 무작위 → 입력은 하강 에지에서 바꾸고, 다음 하강 에지에서 비교한다(매 클럭).
//                       rst·clear·enable을 서로 독립으로 뽑아 우선순위 조합을 모두 만든다.
//                       bias는 가끔 INT32 끝값(0x7FFFFFFF, 0x80000000, 0, -1)을 넣어 누산 wrap을 만든다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_mac_pe_equivalence …"를 출력하고 끝낸다.
//        모두 같고 조합이 모두 나오면 "TEST PASS tb_mac_pe_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_mac_pe_equivalence;
   import vibration_types_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned CYCLES       = 200_000;
   localparam int unsigned SEED         = 20261207;
   localparam int unsigned RESET_CYCLES = 2;
   localparam int unsigned RST_RANGE    = 64;     // rst = 1 확률 1/64
   localparam int unsigned CLEAR_RANGE  = 8;      // clear = 1 확률 1/8
   localparam int unsigned HOLD_RANGE   = 4;      // enable = 0 확률 1/4
   localparam int unsigned EDGE_RANGE   = 8;      // bias 끝값 확률 1/8
   localparam int unsigned EDGE_COUNT   = 4;
   // 시간 상수 : CLK_HALF는 반 주기 (주기 10 ns)
   localparam realtime     CLK_HALF     = 5ns;
   localparam realtime     PRE_RESET    = 1ns;    // 첫 상승 에지 전 비교 시각
   // bias 끝값과 INT32 범위 (wrap 판정용)
   localparam int32_t      EDGE_BIAS [EDGE_COUNT] =
      '{32'sh7FFF_FFFF, 32'sh8000_0000, 32'sh0000_0000, 32'shFFFF_FFFF};
   localparam longint      INT32_MAX    = 64'sh0000_0000_7FFF_FFFF;
   localparam longint      INT32_MIN    = -64'sh0000_0000_8000_0000;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 세 판 공통 입력)
   logic   clk    = 1'b0;
   logic   rst    = 1'b1;
   logic   clear  = 1'b0;
   logic   enable = 1'b0;
   int8_t  x      = '0;
   int8_t  weight = '0;
   int32_t bias   = '0;

   // 읽는 선 (각 판 acc → TB)
   int32_t acc_sv;
   int32_t acc_ref;
   int32_t acc_vhd;

   //---------------------------------------------------------
   // 판정·감시용 변수 : 난수 시드와 조합별 실행 횟수
   //---------------------------------------------------------
   int     seed = SEED;
   int unsigned checks           = 0;
   int unsigned resets           = 0;
   int unsigned reset_over_clear = 0;
   int unsigned clear_and_enable = 0;
   int unsigned edge_bias_loads  = 0;
   int unsigned accumulations    = 0;
   int unsigned wraps            = 0;
   longint      next_sum;              // 이번 누산의 64비트 합 (wrap 판정)


   //---------------------------------------------------------
   // 재현 가능한 난수
   // 시드 변수를 쓰는 $random (XSim은 $urandom 시드 지정을 지원하지 않는다)
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = mac_pe 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   mac_pe u_sv (
      .clk    (clk),
      .rst    (rst),
      .clear  (clear),
      .enable (enable),
      .x      (x),
      .weight (weight),
      .bias   (bias),
      .acc    (acc_sv)
   );

   mac_pe_ref u_ref (
      .clk    (clk),
      .rst    (rst),
      .clear  (clear),
      .enable (enable),
      .x      (x),
      .weight (weight),
      .bias   (bias),
      .acc    (acc_ref)
   );

   mac_pe_vhd u_vhd (
      .clk    (clk),
      .rst    (rst),
      .clear  (clear),
      .enable (enable),
      .x      (x),
      .weight (weight),
      .bias   (bias),
      .acc    (acc_vhd)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task : 세 acc 비교
   //---------------------------------------------------------
   task automatic compare(input int unsigned cycle);
      checks++;
      if (acc_sv !== acc_ref || acc_sv !== acc_vhd) begin
         $display("TEST FAIL tb_mac_pe_equivalence cycle %0d sv=%h ref=%h vhd=%h at %0t ps",
                  cycle, acc_sv, acc_ref, acc_vhd, $realtime);
         $finish;
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // 1단계 : 리셋 전
      #PRE_RESET;
      compare(0);
      $display("tb_mac_pe_equivalence before first reset: sv=%h ref=%h vhd=%h", acc_sv, acc_ref, acc_vhd);

      // 리셋 해제 전까지 rst = 1 유지, 끝나면 세 판 모두 0이어야 한다
      repeat (RESET_CYCLES) @(negedge clk);
      compare(0);
      if (acc_sv !== '0) begin
         $display("TEST FAIL tb_mac_pe_equivalence acc not cleared by reset at %0t ps", $realtime);
         $finish;
      end

      // 2단계 : 무작위. 이번 클럭 입력을 놓고, 다음 하강 에지에서 그 결과를 비교한다.
      for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
         rst    = (random_below(RST_RANGE) == 0);
         clear  = (random_below(CLEAR_RANGE) == 0);
         enable = (random_below(HOLD_RANGE) != 0);
         x      = int8_t'($random(seed));
         weight = int8_t'($random(seed));
         if (random_below(EDGE_RANGE) == 0) begin
            bias = EDGE_BIAS[random_below(EDGE_COUNT)];
            edge_bias_loads += (clear && !rst);
         end
         else begin
            bias = int32_t'($random(seed));
         end

         // 이번 클럭에 일어날 동작을 센다 (우선순위 rst > clear > enable)
         resets           += rst;
         reset_over_clear += (rst && clear);
         clear_and_enable += (!rst && clear && enable);
         if (!rst && !clear && enable) begin
            accumulations++;
            next_sum = longint'(acc_sv) + longint'(x) * longint'(weight);
            wraps   += (next_sum > INT32_MAX || next_sum < INT32_MIN);
         end
         @(negedge clk);
         compare(cycle);
      end

      if (reset_over_clear == 0 || clear_and_enable == 0 || edge_bias_loads == 0 || wraps == 0) begin
         $display("TEST FAIL tb_mac_pe_equivalence coverage: rst+clear %0d, clear+enable %0d, edge bias %0d, wraps %0d",
                  reset_over_clear, clear_and_enable, edge_bias_loads, wraps);
         $finish;
      end
      $display("TEST PASS tb_mac_pe_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles); %0d resets, %0d rst-with-clear, %0d clear-with-enable, %0d edge-bias loads, %0d accumulations, %0d INT32 wraps",
               checks, CYCLES, resets, reset_over_clear, clear_and_enable, edge_bias_loads, accumulations,
               wraps);
      $finish;
   end

endmodule : tb_mac_pe_equivalence
