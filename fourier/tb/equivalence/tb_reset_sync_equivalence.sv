//------------------------------------------------------------
// reset_sync 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : reset_sync     (SV, ip/reset_sync/rtl/reset_sync.sv)
//        reset_sync_ref (Verilog 참조, reference/verilog_2026-09/rtl/reset_sync.v)
//        reset_sync_vhd (VHDL, common/reset_sync.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 확인 : 세 판에 같은 async_reset을 넣고 1 ns마다 세 출력을 비교한다.
//        1단계 전원 투입 → 첫 인가 전 30 ns 동안 자극 없이 비교하고, 전원 투입 값 1이 두 번째 상승 에지(15 ns)에서
//                         저절로 풀리는지 기대값으로도 확인한다.
//        2단계 무작위 → async_reset을 클럭 에지와 겹치지 않는 시각(n + 0.5 ns)에 무작위로 바꾸고,
//                       가끔 1 ps 펄스를 넣는다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_reset_sync_equivalence …"를 출력하고 끝낸다.
//        모두 같으면 "TEST PASS tb_reset_sync_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_reset_sync_equivalence;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned POWER_ON_STEPS = 30;        // 상승 에지 5, 15, 25 ns를 지난다
   localparam int unsigned RELEASE_CLOCKS = 2;
   localparam int unsigned STEPS          = 200_000;
   localparam int unsigned SEED           = 20261207;
   localparam int unsigned TOGGLE_RANGE   = 16;
   localparam int unsigned PULSE_RANGE    = 64;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns), STEP_PERIOD : 2단계 한 단계, STEP_OFFSET : 단계 안 자극 시각
   // CHECK_DELAY : 자극 뒤 비교까지, PULSE_WIDTH : 짧은 펄스 폭
   localparam realtime     CLK_HALF       = 5ns;
   localparam realtime     STEP_PERIOD    = 1ns;
   localparam realtime     STEP_OFFSET    = 500ps;
   localparam realtime     CHECK_DELAY    = 250ps;
   localparam realtime     PULSE_WIDTH    = 1ps;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 세 판 공통 입력)
   logic clk         = 1'b0;
   logic async_reset = 1'b0;

   // 읽는 선 (각 판 출력 → TB)
   logic sync_sv;
   logic sync_ref;
   logic sync_vhd;

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   int unsigned edges         = 0;      // async_reset을 바꾼 횟수
   int unsigned pulses        = 0;      // 짧은 펄스 수
   int unsigned checks        = 0;      // 비교 횟수
   int unsigned clock_edges   = 0;      // 지난 상승 에지 수
   int unsigned power_on_high = 0;      // 1단계에서 1을 본 횟수
   int unsigned power_on_low  = 0;      // 1단계에서 풀린 뒤 0을 본 횟수
   realtime     used;                   // 이번 단계에서 펄스로 쓴 시간
   int          seed = SEED;


   //---------------------------------------------------------
   // 재현 가능한 난수
   // 시드 변수를 쓰는 $random (XSim은 $urandom 시드 지정을 지원하지 않는다)
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = reset_sync 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   reset_sync u_sv (
      .clk         (clk),
      .async_reset (async_reset),
      .sync_reset  (sync_sv)
   );

   reset_sync_ref u_ref (
      .clk         (clk),
      .async_reset (async_reset),
      .sync_reset  (sync_ref)
   );

   reset_sync_vhd u_vhd (
      .clk         (clk),
      .async_reset (async_reset),
      .sync_reset  (sync_vhd)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task : 세 출력 비교
   //---------------------------------------------------------
   task automatic compare();
      checks++;
      if (sync_sv !== sync_ref || sync_sv !== sync_vhd) begin
         $display("TEST FAIL tb_reset_sync_equivalence sv=%b ref=%b vhd=%b at %0t ps",
                  sync_sv, sync_ref, sync_vhd, $realtime);
         $finish;
      end
   endtask


   //---------------------------------------------------------
   // 연속 감시 : 상승 에지 수
   //---------------------------------------------------------
   always @(posedge clk) begin : edge_count_proc
      clock_edges++;
   end


   //---------------------------------------------------------
   // 공통 task : 전원 투입 구간의 기대값
   // 인가가 없으면 두 번째 상승 에지 전까지 1, 그 뒤 0
   //---------------------------------------------------------
   task automatic check_power_on();
      compare();
      if (sync_sv !== (clock_edges < RELEASE_CLOCKS)) begin
         $display("TEST FAIL tb_reset_sync_equivalence power-on sync=%b after %0d clock edges at %0t ps",
                  sync_sv, clock_edges, $realtime);
         $finish;
      end
      if (sync_sv) begin
         power_on_high++;
      end
      else begin
         power_on_low++;
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // 1단계 : 비교는 n + 0.25 ns (n = 0 .. POWER_ON_STEPS-1), async_reset은 0으로 둔다
      #CHECK_DELAY;
      for (int unsigned step = 0; step < POWER_ON_STEPS; step++) begin
         check_power_on();
         #STEP_PERIOD;
      end
      if (power_on_high == 0 || power_on_low == 0) begin
         $display("TEST FAIL tb_reset_sync_equivalence power-on release was not observed");
         $finish;
      end
      #(STEP_OFFSET - CHECK_DELAY);

      // 2단계 : 매 단계는 정확히 STEP_PERIOD. 자극은 n + 0.5 ns, 비교는 n + 0.75 ns (n은 POWER_ON_STEPS부터).
      // 클럭 에지(5 ns의 배수)와 자극 시각이 겹치지 않게 펄스 폭만큼 기다린 시간을 빼 준다.
      for (int unsigned step = 0; step < STEPS; step++) begin
         used = 0;
         if (random_below(TOGGLE_RANGE) == 0) begin
            async_reset = ~async_reset;
            edges++;
         end
         else if (random_below(PULSE_RANGE) == 0) begin
            async_reset = ~async_reset;
            #PULSE_WIDTH;
            async_reset = ~async_reset;
            used = PULSE_WIDTH;
            pulses++;
         end
         #(CHECK_DELAY - used);
         compare();
         #(STEP_PERIOD - CHECK_DELAY);
      end
      $display("TEST PASS tb_reset_sync_equivalence: SV, Verilog reference and VHDL equal at %0d checks (power-on %0d high, %0d released), %0d edges, %0d pulses",
               checks, power_on_high, power_on_low, edges, pulses);
      $finish;
   end

endmodule : tb_reset_sync_equivalence
