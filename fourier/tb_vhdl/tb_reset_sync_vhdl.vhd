------------------------------------------------------------
-- reset_sync 모듈 단독 TB
------------------------------------------------------------
-- 목적 : 리셋 동기화기가 비동기로 인가하고 두 클럭에 걸쳐 동기 해제하는지 확인한다.
-- DUT  : common/reset_sync.vhd
-- 근거 : reset_sync의 비동기 인가/2클럭 동기 해제 계약
-- 대응 : ip/reset_sync/tb/tb_reset_sync.sv (TC1 ~ TC3 같음, TC4와 SVA 추가). 대응표 docs/tb_migration_map.md
-- 확인 : TC 3개, assert 8개 (TCn-m 하나가 assert 하나)
--        TC1  초기 FPGA 리셋과 비동기 리셋 인가        assert 2개
--        TC2  해제 후 첫 클럭은 유지, 두 번째 클럭에 해제   assert 2개
--        TC3  해제 도중 재인가하면 다시 두 클럭 유지       assert 4개
-- 판정 : 각 assert는 severity failure로 처음 실패에서 끝낸다.
--        끝까지 오면 "TEST PASS tb_reset_sync_vhdl: …"를 출력하고 stop으로 끝낸다.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use std.env.all;

library xil_defaultlib;

entity tb_reset_sync_vhdl is
end entity tb_reset_sync_vhdl;

architecture sim of tb_reset_sync_vhdl is

   ---------------------------------------------------------
   -- 시간 상수
   ---------------------------------------------------------
   constant CLK_PERIOD  : time := 10 ns;      -- 클럭 주기 (100 MHz)
   constant SETTLE_TIME : time := 1 ps;       -- 에지·대입 뒤 출력을 읽기 전 기다리는 시간

   ---------------------------------------------------------
   -- DUT 연결 신호
   ---------------------------------------------------------
   -- 넣는 선 (TB → DUT 입력)
   signal clk           : std_logic := '0';
   signal async_reset   : std_logic := '0';   -- 비동기 리셋 요청 ('1' = 리셋)

   -- 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   signal sync_reset    : std_logic;          -- 동기 해제된 리셋 (전원 투입 값 '1')

   ---------------------------------------------------------
   -- DUT 선언 : xil_defaultlib.reset_sync(rtl)에 연결한다.
   ---------------------------------------------------------
   component reset_sync is
      port (
         clk         : in  std_logic;
         async_reset : in  std_logic;
         sync_reset  : out std_logic
      );
   end component reset_sync;

   for all : reset_sync use entity xil_defaultlib.reset_sync(rtl);

begin

   ---------------------------------------------------------
   -- DUT 인스턴스 (왼쪽 = 포트, 오른쪽 = TB 신호)
   ---------------------------------------------------------
   U_DUT : component reset_sync
      port map (
         clk         => clk,
         async_reset => async_reset,
         sync_reset  => sync_reset
      );

   ---------------------------------------------------------
   -- 클럭 생성 : 0 ns에 '0', CLK_PERIOD / 2 뒤 '1'을 주기마다 반복한다 (첫 상승 에지 5 ns).
   ---------------------------------------------------------
   clock_gen_proc : process is
   begin

      clk <= '0', '1' after CLK_PERIOD / 2;
      wait for CLK_PERIOD;

   end process clock_gen_proc;

   ---------------------------------------------------------
   -- 시험 순서
   -- 출력은 상승 에지나 입력 대입 뒤 SETTLE_TIME을 기다렸다가 읽는다. [ ]는 읽는 시점이다.
   ---------------------------------------------------------
   stim_proc : process is
   begin

      ------------------------------------------------------
      -- TC1 : 초기 FPGA 리셋과 비동기 리셋 인가
      ------------------------------------------------------
      -- TC1-1 : 자극 없음 → sync_reset = '1' [시작 + SETTLE_TIME, 첫 상승 에지 전]
      --         전원 투입 값("11")이 리셋을 걸고 있어야 한다.
      wait for SETTLE_TIME;
      assert sync_reset = '1'
         report "TC1 FAIL: power-on reset missing"
         severity failure;

      -- TC1-2 : 첫 상승 에지 전에 async_reset = '1' → sync_reset = '1' [대입 + SETTLE_TIME, 첫 상승 에지 전]
      --         출력이 이미 '1'(전원 투입 값)이라 이 assert만으로는 비동기 인가를 입증하지 못한다.
      --         '0'에서 '1'로 바뀌는 비동기 인가는 TC3-1이 확인한다.
      wait for 2 ns;
      async_reset <= '1';
      wait for SETTLE_TIME;
      assert sync_reset = '1'
         report "TC1 FAIL: asynchronous assertion"
         severity failure;

      ------------------------------------------------------
      -- TC2 : 해제 후 첫 클럭은 유지, 두 번째 클럭에 해제
      ------------------------------------------------------
      -- 해제를 클럭 에지 사이에 넣어 두 번의 상승 에지를 구분한다.
      -- TC2-1 : 하강 에지에 async_reset = '0' → sync_reset = '1' 유지 [해제 뒤 상승 에지 1 + SETTLE_TIME]
      wait until falling_edge(clk);
      async_reset <= '0';
      wait until rising_edge(clk);
      wait for SETTLE_TIME;
      assert sync_reset = '1'
         report "TC2 FAIL: released on first clock"
         severity failure;

      -- TC2-2 : sync_reset = '0' (해제) [해제 뒤 상승 에지 2 + SETTLE_TIME]
      wait until rising_edge(clk);
      wait for SETTLE_TIME;
      assert sync_reset = '0'
         report "TC2 FAIL: not released on second clock"
         severity failure;

      ------------------------------------------------------
      -- TC3 : 해제 도중 재인가하면 다시 두 클럭 유지
      ------------------------------------------------------
      -- TC3-1 : 해제 상태(sync_reset = '0')에서 에지 사이에 async_reset = '1' → sync_reset = '1'
      --         [대입 + SETTLE_TIME, 다음 상승 에지 전]
      --         출력이 '0'에서 '1'로 클럭 없이 바뀌는지 보므로 비동기 인가를 실제로 확인하는 assert다.
      wait for 2 ns;
      async_reset <= '1';
      wait for SETTLE_TIME;
      assert sync_reset = '1'
         report "TC3 FAIL: reassertion was not asynchronous"
         severity failure;

      -- TC3-2 : async_reset = '0' → sync_reset = '1' 유지 [해제 뒤 상승 에지 1 + SETTLE_TIME]
      async_reset <= '0';
      wait until rising_edge(clk);
      wait for SETTLE_TIME;
      assert sync_reset = '1'
         report "TC3 FAIL: first release clock"
         severity failure;

      -- TC3-3 : 해제 도중(상승 에지 1 뒤) SETTLE_TIME 동안 재인가 → sync_reset = '1'
      --         [재해제 뒤 상승 에지 1 + SETTLE_TIME]. 해제가 처음부터 다시 시작돼야 한다.
      wait for 1 ns;
      async_reset <= '1';
      wait for SETTLE_TIME;
      async_reset <= '0';
      wait until rising_edge(clk);
      wait for SETTLE_TIME;
      assert sync_reset = '1'
         report "TC3 FAIL: release did not restart"
         severity failure;

      -- TC3-4 : sync_reset = '0' (해제) [재해제 뒤 상승 에지 2 + SETTLE_TIME]
      wait until rising_edge(clk);
      wait for SETTLE_TIME;
      assert sync_reset = '0'
         report "TC3 FAIL: restarted release incomplete"
         severity failure;

      ------------------------------------------------------
      -- 시험 종료
      ------------------------------------------------------
      report "TEST PASS tb_reset_sync_vhdl: power-on, async assertion, two-clock release, retrigger"
         severity note;
      stop;
      wait;

   end process stim_proc;

end architecture sim;
