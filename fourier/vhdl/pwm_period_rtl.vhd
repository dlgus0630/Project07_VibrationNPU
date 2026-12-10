------------------------------------------------------------
-- pwm_period : 주기 경계에서 duty를 반영하는 PWM
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 단위 : duty 4096 = 100 %. 4096보다 크면 4096으로 자른다.
--        한 주기는 PERIOD클럭이고 high 클럭 수는 ⌊duty × PERIOD / 4096⌋이다.
--        PWM 주파수 = clk 주파수 / PERIOD (기본 PERIOD 5,000 : 100 MHz에서 20 kHz).
-- 동작 : count는 0 ~ PERIOD - 1을 돈다. count = PERIOD - 1인 에지에 duty를 저장해 다음 주기 처음부터 낸다.
--        주기 도중 duty가 바뀌어도 그 주기의 펄스 폭은 그대로다.
--        enable = '0'이나 rst = '1'이면 pwm은 바로 '0'(조합)이고, 다음 에지에 count·threshold·active_duty가 0이 된다.
--        그래서 enable이 '1'로 돌아온 뒤 첫 주기는 pwm = '0'이고 둘째 주기부터 duty가 나온다
--        (tb_pwm_scope_vhdl : enable 상승 → 첫 high 50 µs = 한 주기).
-- 폭   : duty 13비트 × PERIOD 32비트 = 45비트 곱을 12비트 내린다. duty ≤ 4096이라 threshold ≤ PERIOD다.
-- 사용 : fourier_motor_struct의 U_PWM (PERIOD = CLK_HZ / 20000)
-- 기준 : tb_pwm_scope_vhdl (20 kHz, 50 %, 25 %), tb_motor_equivalence
-- 구성 : generic·port → 신호 → 조합 논리(duty 환산, 출력) → 순차 논리(주기 카운터, duty 저장)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity pwm_period is
   generic (
      PERIOD : integer := 5000   -- 한 주기 클럭 수
   );
   port (
      -- 입력 신호
      clk         : in  std_logic;
      rst         : in  std_logic;                       -- 동기 리셋 ('1' = 리셋). pwm은 바로 '0'
      enable      : in  std_logic;                       -- '0'이면 pwm은 바로 '0', 카운터와 duty는 다음 에지에 0
      duty        : in  std_logic_vector(12 downto 0);   -- 요청 duty (4096 = 100 %)

      -- 출력 신호
      pwm         : out std_logic;
      active_duty : out std_logic_vector(12 downto 0)    -- 지금 주기에 쓰는 duty (0 ~ 4096)
   );
end entity pwm_period;

architecture rtl of pwm_period is

   signal count     : unsigned(31 downto 0);   -- 주기 안 클럭 순번 (0 ~ PERIOD - 1)
   signal threshold : unsigned(31 downto 0);   -- 지금 주기의 high 클럭 수
   signal limited   : unsigned(12 downto 0);   -- 4096으로 자른 duty
   signal scaled    : unsigned(63 downto 0);   -- ⌊limited × PERIOD / 4096⌋

begin

   -- 조합 논리 : duty를 4096으로 자르고 한 주기의 high 클럭 수로 환산한다.
   duty_scale_comb_proc : process (ALL) is

      variable requested        : unsigned(12 downto 0);
      variable duty_product     : unsigned(44 downto 0);
      variable extended_product : unsigned(63 downto 0);

   begin

      requested := unsigned(duty);

      if (requested > 4096) then
         requested := to_unsigned(4096, 13);
      end if;

      duty_product     := requested * to_unsigned(PERIOD, 32);
      extended_product := resize(duty_product, 64);
      limited          <= requested;
      scaled           <= shift_right(extended_product, 12);

   end process duty_scale_comb_proc;

   -- 조합 논리 : 출력. enable = '0'이나 rst = '1'이면 주기를 기다리지 않고 바로 '0'이다.
   pwm_output_comb_proc : process (ALL) is
   begin

      pwm <= '0';

      if (enable = '1' and rst = '0') then
         if (count < threshold) then
            pwm <= '1';
         end if;
      end if;

   end process pwm_output_comb_proc;

   -- 순차 논리 : 주기 카운터. 우선순위 rst·enable = '0'(0으로) → 주기 끝(0으로) → 증가
   period_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or enable = '0') then
            count <= (others => '0');
         elsif (count = PERIOD - 1) then
            count <= (others => '0');
         else
            count <= count + 1;
         end if;
      end if;

   end process period_count_proc;

   -- 순차 논리 : duty 저장. 우선순위 rst·enable = '0'(0으로) → 주기 끝 에지에 저장
   -- 주기 도중 duty가 바뀌어도 현재 펄스 폭은 바뀌지 않는다.
   duty_latch_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or enable = '0') then
            threshold   <= (others => '0');
            active_duty <= (others => '0');
         elsif (count = PERIOD - 1) then
            threshold   <= scaled(31 downto 0);
            active_duty <= std_logic_vector(limited);
         end if;
      end if;

   end process duty_latch_proc;

end architecture rtl;
