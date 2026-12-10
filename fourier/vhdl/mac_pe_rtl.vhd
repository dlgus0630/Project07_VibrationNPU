------------------------------------------------------------
-- mac_pe : signed INT8 곱셈-누산기 하나 (NPU PE)
------------------------------------------------------------
-- 영역 : NPU (fourier/vhdl)
-- 동작 : 우선순위 rst → clear → enable → 유지
--          rst    : acc = 0
--          clear  : acc = bias
--          enable : acc = acc + x × weight
-- 폭   : 곱은 signed 16비트(-16,256 ~ 16,384)라 넘치지 않는다. 더할 때 32비트로 부호 확장하고,
--        INT32 범위를 넘으면 하위 32비트만 남는다 (wrap, 포화 없음).
-- 지연 : 곱은 조합이고, enable을 받은 에지에 acc가 바뀐다.
-- 사용 : npu_2pe의 U_PE0, U_PE1
-- 기준 : SystemVerilog판 fourier/rtl/accel/mac_pe.sv, Verilog 참조와 출력이 같다 (tb_mac_pe_equivalence).
--        VHDL판 시험은 tb_mac, tb_mac_pe_vhdl.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity mac_pe is
   port (
      -- 입력 신호
      clk    : in  std_logic;
      rst    : in  std_logic;                       -- 동기 리셋 ('1' = 리셋)
      clear  : in  std_logic;                       -- '1'이면 acc에 bias를 싣는다
      enable : in  std_logic;                       -- '1'이면 곱을 더한다
      x      : in  std_logic_vector(7 downto 0);    -- 입력 (signed INT8)
      weight : in  std_logic_vector(7 downto 0);    -- 가중치 (signed INT8)
      bias   : in  std_logic_vector(31 downto 0);   -- clear 때 싣는 값 (signed INT32)

      -- 출력 신호
      acc    : out std_logic_vector(31 downto 0)    -- 누산 값 (signed INT32)
   );
end entity mac_pe;

architecture rtl of mac_pe is

   signal product : signed(15 downto 0);   -- x × weight

begin

   product <= signed(x) * signed(weight);

   mac_accumulate_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            acc <= (others => '0');
         elsif (clear = '1') then
            acc <= bias;
         elsif (enable = '1') then
            acc <= std_logic_vector(signed(acc) + resize(product, 32));
         end if;
      end if;

   end process mac_accumulate_proc;

end architecture rtl;
