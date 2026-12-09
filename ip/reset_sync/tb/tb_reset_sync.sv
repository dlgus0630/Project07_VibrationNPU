//------------------------------------------------------------
// reset_sync IP 단독 TB
//------------------------------------------------------------
// DUT  : ip/reset_sync/rtl/reset_sync.sv
// 확인 : TC1 전원 투입 리셋, 비동기 인가
//        TC2 해제는 첫 상승 에지에서 일어나지 않고 두 번째 상승 에지에서 일어난다
//        TC3 해제 도중 재인가는 비동기이고, 해제를 처음부터 다시 센다
//        TC4 여러 클럭에 걸친 인가 뒤 해제 (SVA A2를 한 번 더 실행)
//        A1 (SVA) async_reset이 '1'로 표본화되면 sync_reset도 '1'
//        A2 (SVA) 마지막 인가(클럭 사이의 짧은 펄스 포함) 뒤 정확히 두 번째 상승 에지에서 해제.
//                 TB의 기준 카운터(edges_since_assert)와 매 상승 에지에 비교한다.
// 근거 : 원래 위치 fourier/tb_vhdl/tb_reset_sync_vhdl.vhd (TC1 ~ TC3). 대응은 docs/tb_migration_map.md
// 판정 : 처음 FAIL에서 "TEST FAIL tb_reset_sync …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_reset_sync …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_reset_sync;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns), SETTLE : 에지나 인가 뒤 출력을 읽기 전 기다리는 시간
   localparam realtime CLK_HALF = 5ns;
   localparam realtime SETTLE   = 1ps;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned RELEASE_CLOCKS     = 2;   // 해제까지 상승 에지 수
   localparam int unsigned MIN_RELEASE_CHECKS = 2;   // A2가 해제를 검사해야 하는 최소 횟수

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic clk         = 1'b0;   // 클럭
   logic async_reset = 1'b0;   // 비동기 리셋 입력 (active high)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic sync_reset;           // 동기화한 리셋

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   int unsigned edges_since_assert = 0;   // 기준 카운터 : 마지막 인가 뒤 지난 상승 에지 수
   int unsigned release_checks     = 0;   // A2가 실제로 해제를 검사한 횟수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = reset_sync 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   reset_sync dut (
      .clk         (clk),
      .async_reset (async_reset),
      .sync_reset  (sync_reset)
   );


   //---------------------------------------------------------
   // 클럭 생성 : VHDL TB와 같은 클럭. 0에서 시작해 5 ns에 첫 상승 에지
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = 1'b1;
      #CLK_HALF clk = 1'b0;
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // FAIL : 메시지와 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_reset_sync %s at %0t", message, $time);
      $finish;
   endtask


   //---------------------------------------------------------
   // 연속 감시 : SVA와 기준 카운터
   //---------------------------------------------------------
   a_async_assert : assert property (@(posedge clk) async_reset |-> sync_reset)
      else fail("A1 sync_reset low while async_reset high");

   // 기준 카운터 : 마지막 인가 뒤 지난 상승 에지 수. 인가(짧은 펄스 포함)는 즉시 0으로 되돌린다.
   // release_checks는 카운터가 RELEASE_CLOCKS에 닿은 횟수, 즉 A2가 실제로 해제를 검사한 횟수다.
   always @(posedge clk or posedge async_reset) begin : release_model_proc
      if (async_reset) begin
         edges_since_assert = 0;
      end
      else if (edges_since_assert < RELEASE_CLOCKS) begin
         edges_since_assert++;
         if (edges_since_assert == RELEASE_CLOCKS) begin
            release_checks++;
         end
      end
   end

   a_release_two_clocks : assert property (@(posedge clk)
      sync_reset == (edges_since_assert < RELEASE_CLOCKS))
      else fail("A2 release was not exactly two clocks");


   //---------------------------------------------------------
   // 시험 순서
   // 출력은 에지나 인가 뒤 SETTLE만큼 기다렸다가 읽는다.
   //---------------------------------------------------------
   initial begin : stim_proc
      // TC1 : 전원 투입 리셋과 비동기 인가
      #SETTLE;
      if (sync_reset !== 1'b1) begin
         fail("TC1 power-on reset missing");
      end
      #2ns;
      async_reset = 1'b1;
      #SETTLE;
      if (sync_reset !== 1'b1) begin
         fail("TC1 asynchronous assertion");
      end

      // TC2 : 해제는 두 번째 상승 에지에서
      @(negedge clk);
      async_reset = 1'b0;
      @(posedge clk);
      #SETTLE;
      if (sync_reset !== 1'b1) begin
         fail("TC2 released on first clock");
      end
      @(posedge clk);
      #SETTLE;
      if (sync_reset !== 1'b0) begin
         fail("TC2 not released on second clock");
      end

      // TC3 : 비동기 재인가, 해제 도중 짧은 펄스로 해제를 다시 센다
      #2ns;
      async_reset = 1'b1;
      #SETTLE;
      if (sync_reset !== 1'b1) begin
         fail("TC3 reassertion was not asynchronous");
      end
      async_reset = 1'b0;
      @(posedge clk);
      #SETTLE;
      if (sync_reset !== 1'b1) begin
         fail("TC3 first release clock");
      end
      #1ns;
      async_reset = 1'b1;
      #SETTLE;
      async_reset = 1'b0;
      @(posedge clk);
      #SETTLE;
      if (sync_reset !== 1'b1) begin
         fail("TC3 release did not restart");
      end
      @(posedge clk);
      #SETTLE;
      if (sync_reset !== 1'b0) begin
         fail("TC3 restarted release incomplete");
      end

      // TC4 : 세 클럭 인가 뒤 해제
      @(negedge clk);
      async_reset = 1'b1;
      repeat (3) @(negedge clk);
      async_reset = 1'b0;
      repeat (4) @(negedge clk);
      if (sync_reset !== 1'b0) begin
         fail("TC4 release after multi-cycle assertion");
      end

      if (release_checks < MIN_RELEASE_CHECKS) begin
         fail("A2 was not exercised");
      end
      $display("TEST PASS tb_reset_sync power-on, async assertion, two-clock release, retrigger; SVA release checks %0d",
               release_checks);
      $finish;
   end

endmodule : tb_reset_sync
