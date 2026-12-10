------------------------------------------------------------
-- fault_latch : 연속 이상 분류 latch
------------------------------------------------------------
-- 영역 : 안전 (fourier/vhdl)
-- 동작 : class_valid = '1'인 클럭에서만 판정을 갱신한다. 우선순위 rst·clear → class_valid
--          class_id = '1' : consec_count + 1 (CONSEC에서 멈춤). 더하기 전 값이 CONSEC - 1 이상이면 latched = '1'
--          class_id = '0' : consec_count = 0, latched는 그대로
--        latched는 정상 판정으로 풀리지 않고 rst나 clear로만 '0'이 된다.
-- 지연 : CONSEC번째 연속 이상(class_id = '1')을 받은 에지에 latched = '1'
-- 범위 : consec_count가 8비트라 CONSEC은 1 ~ 255여야 한다 (256 이상이면 255 다음 0으로 넘친다).
--        검사하는 assert는 없다.
-- 사용 : 상위 RTL에서 인스턴스하지 않는다. 통합 안전 경로는 safety_supervisor다 (DESIGN.md).
-- 기준 : tb_fault_latch (CONSEC 3)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity fault_latch is
   generic (
      CONSEC : integer := 3   -- latch를 세우는 연속 이상 횟수
   );
   port (
      -- 입력 신호
      clk          : in  std_logic;
      rst          : in  std_logic;                      -- 동기 리셋 ('1' = 리셋)
      class_valid  : in  std_logic;                      -- '1'인 클럭마다 class_id를 판정에 넣는다
      class_id     : in  std_logic;                      -- '1' = 이상, '0' = 정상
      clear        : in  std_logic;                      -- '1'이면 latch와 횟수를 0으로 (레벨)

      -- 출력 신호
      latched      : out std_logic;                      -- '1' = 연속 이상 확정
      consec_count : out std_logic_vector(7 downto 0)    -- 연속 이상 횟수 (0 ~ CONSEC)
   );
end entity fault_latch;

architecture rtl of fault_latch is

begin

   fault_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or clear = '1') then
            latched      <= '0';
            consec_count <= (others => '0');
         elsif (class_valid = '1') then
            if (class_id = '1') then
               if (unsigned(consec_count) < CONSEC) then
                  consec_count <= std_logic_vector(unsigned(consec_count) + 1);
               end if;
               if (unsigned(consec_count) >= CONSEC - 1) then
                  latched <= '1';
               end if;
            else
               consec_count <= (others => '0');
            end if;
         end if;
      end if;

   end process fault_count_proc;

end architecture rtl;
