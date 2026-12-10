------------------------------------------------------------
-- input_sync : 비동기 입력 한 비트의 2단 동기화
------------------------------------------------------------
-- 영역 : 입출력 (fourier/vhdl)
-- 클럭 : clk 하나. async_in만 비동기 입력이다.
-- 지연 : sync_pipe(0)이 async_in의 새 값을 표본한 에지 S → 에지 S + 1에 sync_out이 바뀐다.
--        실제 입력은 셋업·홀드를 지키면 변화 → sync_out 변화가 1클럭 초과 2클럭 이하다.
--        변화가 에지 가까이 오면 sync_pipe(0)이 준안정이 될 수 있고, 이때 지연은 정해지지 않는다.
--        2단 동기화는 준안정이 sync_out으로 퍼질 확률을 낮출 뿐 풀리는 시간의 상한은 보장하지 않는다.
-- 사용 : axi_vibration_struct의 U_MISO_SYNC (SPI MISO)
-- 기준 : axi_vibration_top 동등성 시험 (tb_axi_vibration_top_equivalence)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;

entity input_sync is
   port (
      -- 입력 신호
      clk      : in  std_logic;
      rst      : in  std_logic;   -- 동기 리셋 ('1' = 리셋)
      async_in : in  std_logic;   -- 비동기 입력

      -- 출력 신호
      sync_out : out std_logic    -- clk 도메인 값. rst를 받은 에지 뒤 '0'
   );
end entity input_sync;

architecture rtl of input_sync is

   signal sync_pipe : std_logic_vector(1 downto 0);
   attribute async_reg : string;
   attribute async_reg of sync_pipe : signal is "TRUE";

begin

   -- 우선순위 : rst → 이동. async_in → sync_pipe(0) → sync_pipe(1)
   input_sync_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            sync_pipe <= (others => '0');
         else
            sync_pipe <= sync_pipe(0) & async_in;
         end if;
      end if;

   end process input_sync_proc;

   sync_out <= sync_pipe(1);

end architecture rtl;
