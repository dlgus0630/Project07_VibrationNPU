------------------------------------------------------------
-- reset_sync : 비동기 인가, 동기 해제 리셋 동기화기
------------------------------------------------------------
-- 영역 : 공통 (common)
-- 목적 : 비동기 리셋 요청을 clk 에지에서 풀리는 리셋으로 바꾼다.
-- 동작 : async_reset = '1'이면 clk와 관계없이 바로 sync_reset = '1' (비동기 인가).
--        async_reset이 '0'이 된 뒤 두 번째 clk 상승 에지에 sync_reset = '0' (동기 해제).
--        FPGA 구성 직후에도 '1'로 시작한다 (reset_pipe 초기값 "11").
-- 클럭 : clk 하나. async_reset은 비동기 입력이다.
--        해제가 에지 가까이 오면(recovery·removal 위반) reset_pipe(0)이 준안정이 될 수 있고, 이때 해제 에지는
--        정해지지 않는다. 2단 구조는 준안정이 sync_reset으로 퍼질 확률을 낮출 뿐 풀리는 시간의 상한은 보장하지 않는다.
-- 사용 : fourier_motor_struct의 U_RESET (async_reset = not reset_n or stop_button)
-- 기준 : SystemVerilog판 ip/reset_sync/rtl/reset_sync.sv, Verilog 참조와 출력이 같다 (tb_reset_sync_equivalence).
--        VHDL 단독 시험은 tb_reset_sync_vhdl.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;

entity reset_sync is
   port (
      -- 입력 신호
      clk         : in  std_logic;
      async_reset : in  std_logic;   -- 리셋 요청 ('1' = 리셋, 비동기)

      -- 출력 신호
      sync_reset  : out std_logic    -- 리셋 ('1' = 리셋). 인가는 즉시, 해제는 clk 에지
   );
end entity reset_sync;

architecture rtl of reset_sync is

   -- 동기화 2단. 초기값 '1'은 FPGA 구성 직후 리셋 상태로 시작하게 한다.
   signal reset_pipe : std_logic_vector(1 downto 0) := "11";
   attribute async_reg : string;
   attribute async_reg of reset_pipe : signal is "TRUE";

begin

   -- async_reset = '1'이면 두 단 모두 바로 '1' (비동기 프리셋).
   -- 아니면 매 에지 '0'을 한 단씩 밀어 넣는다 : 해제 뒤 에지 1에 "10", 에지 2에 "00".
   reset_sync_proc : process (clk, async_reset) is
   begin

      if (async_reset = '1') then
         reset_pipe <= "11";
      elsif rising_edge(clk) then
         reset_pipe <= reset_pipe(0) & '0';
      end if;

   end process reset_sync_proc;

   sync_reset <= reset_pipe(1);

end architecture rtl;
