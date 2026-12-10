------------------------------------------------------------
-- mac_pe 모듈 단독 TB
------------------------------------------------------------
-- 목적 : MAC PE의 우선순위 (rst → clear → enable → 유지), signed 곱, INT32 wrap을 확인한다.
-- DUT  : fourier/vhdl/mac_pe_rtl.vhd
-- 근거 : DESIGN.md 수치 형식 (weight signed INT8, accumulator/bias signed INT32)
-- 관련 : tb_mac (같은 DUT, signed INT8 65,536쌍 전수), tb_mac_pe_equivalence (SV · Verilog 참조 · VHDL 비교)
-- 확인 : TC 5개, assert 5개 (TCn-m 하나가 assert 하나)
--        TC1  리셋에서 누산기 0                         assert 1개
--        TC2  clear와 enable이 같이 '1'이면 clear 우선   assert 1개
--        TC3  signed 곱 누산 (-128 × 127)               assert 1개
--        TC4  enable = '0'이면 유지                      assert 1개
--        TC5  INT32 최댓값 + 1 → 최솟값 (wrap)           assert 1개
-- 판정 : 각 assert는 severity failure로 처음 실패에서 끝낸다.
--        끝까지 오면 "TEST PASS tb_mac_pe_vhdl: …"를 출력하고 stop으로 끝낸다.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

library xil_defaultlib;

entity tb_mac_pe_vhdl is
end entity tb_mac_pe_vhdl;

architecture sim of tb_mac_pe_vhdl is

   ---------------------------------------------------------
   -- 시간 상수
   ---------------------------------------------------------
   constant CLK_PERIOD : time := 10 ns;   -- 클럭 주기 (100 MHz)

   ---------------------------------------------------------
   -- DUT 연결 신호
   ---------------------------------------------------------
   -- 넣는 선 (TB → DUT 입력)
   signal clk         : std_logic                     := '0';
   signal rst         : std_logic                     := '1';               -- 동기 리셋 ('1' = 리셋)
   signal clear       : std_logic                     := '0';               -- 누산기 ← bias
   signal enable      : std_logic                     := '0';               -- 누산기 += x × weight
   signal input_value : std_logic_vector(7 downto 0)  := (others => '0');   -- x (signed INT8)
   signal weight      : std_logic_vector(7 downto 0)  := (others => '0');   -- signed INT8
   signal bias        : std_logic_vector(31 downto 0) := (others => '0');   -- signed INT32

   -- 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   signal accumulator : std_logic_vector(31 downto 0);                      -- acc (signed INT32)

   ---------------------------------------------------------
   -- DUT 선언 : xil_defaultlib.mac_pe(rtl)에 연결한다.
   ---------------------------------------------------------
   component mac_pe is
      port (
         clk    : in  std_logic;
         rst    : in  std_logic;
         clear  : in  std_logic;
         enable : in  std_logic;
         x      : in  std_logic_vector(7 downto 0);
         weight : in  std_logic_vector(7 downto 0);
         bias   : in  std_logic_vector(31 downto 0);
         acc    : out std_logic_vector(31 downto 0)
      );
   end component mac_pe;

   for all : mac_pe use entity xil_defaultlib.mac_pe(rtl);

begin

   ---------------------------------------------------------
   -- DUT 인스턴스 (왼쪽 = 포트, 오른쪽 = TB 신호)
   ---------------------------------------------------------
   U_DUT : component mac_pe
      port map (
         clk    => clk,
         rst    => rst,
         clear  => clear,
         enable => enable,
         x      => input_value,
         weight => weight,
         bias   => bias,
         acc    => accumulator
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
   -- 입력은 하강 에지에서 바꾸고, 다음 상승 에지의 결과를 그다음 하강 에지에서 읽는다. [ ]는 읽는 시점이다.
   ---------------------------------------------------------
   stim_proc : process is
   begin

      ------------------------------------------------------
      -- TC1 : 리셋
      ------------------------------------------------------
      -- TC1-1 : rst = '1' → accumulator = 0 [하강 에지 1, 상승 에지 1의 리셋 결과]
      wait until falling_edge(clk);
      assert signed(accumulator) = 0
         report "TC1 FAIL: reset"
         severity failure;
      rst <= '0';

      ------------------------------------------------------
      -- TC2 : clear 우선
      ------------------------------------------------------
      -- TC2-1 : clear = '1', enable = '1', bias = 123,456 → accumulator = 123,456 [하강 에지 2]
      --         곱(-128 × 127)을 더하지 않고 bias를 넣어야 한다.
      clear       <= '1';
      enable      <= '1';
      bias        <= std_logic_vector(to_signed(123456, 32));
      input_value <= std_logic_vector(to_signed(-128, 8));
      weight      <= std_logic_vector(to_signed(127, 8));
      wait until falling_edge(clk);
      assert signed(accumulator) = 123456
         report "TC2 FAIL: clear priority"
         severity failure;

      ------------------------------------------------------
      -- TC3 : signed 곱 누산
      ------------------------------------------------------
      -- TC3-1 : clear = '0', enable = '1' → accumulator = 123,456 + (-128 × 127) = 107,200 [하강 에지 3]
      clear <= '0';
      wait until falling_edge(clk);
      assert signed(accumulator) = 107200
         report "TC3 FAIL: signed product"
         severity failure;

      ------------------------------------------------------
      -- TC4 : 유지
      ------------------------------------------------------
      -- TC4-1 : enable = '0' → accumulator = 107,200 유지 [하강 에지 4]
      enable <= '0';
      wait until falling_edge(clk);
      assert signed(accumulator) = 107200
         report "TC4 FAIL: hold"
         severity failure;

      ------------------------------------------------------
      -- TC5 : INT32 wrap
      ------------------------------------------------------
      -- TC5-1 : clear로 0x7FFFFFFF를 넣고 [하강 에지 5], 1 × 1을 한 번 누산
      --         → accumulator = 0x80000000 [하강 에지 6]. 포화하지 않고 wrap해야 한다.
      clear       <= '1';
      bias        <= x"7FFFFFFF";
      wait until falling_edge(clk);
      clear       <= '0';
      enable      <= '1';
      input_value <= x"01";
      weight      <= x"01";
      wait until falling_edge(clk);
      assert accumulator = x"80000000"
         report "TC5 FAIL: INT32 wrap"
         severity failure;

      ------------------------------------------------------
      -- 시험 종료
      ------------------------------------------------------
      report "TEST PASS tb_mac_pe_vhdl: reset, clear priority, signed MAC, hold, wrap"
         severity note;
      stop;
      wait;

   end process stim_proc;

end architecture sim;
