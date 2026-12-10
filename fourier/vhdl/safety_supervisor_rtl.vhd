------------------------------------------------------------
-- safety_supervisor : 연속 이상 분류와 PS heartbeat watchdog 안전 감시
------------------------------------------------------------
-- 영역 : 안전 (fourier/vhdl)
-- 근거 : DESIGN.md 안전 supervisor와 연속 이상 판정 (연속 분류, heartbeat 안전 상태 계약)
-- 동작 : 연속 이상(class_id = '1') 1회 warning, DERATE_CONSEC회 derated, TRIP_CONSEC회 latched (원인 비트 0).
--        armed 동안 heartbeat가 WATCHDOG_CYCLES클럭 없으면 latched (원인 비트 1).
--        latched가 '1'이면 warning·derated는 '0'이다. latched와 원인은 rst나 clear로만 풀린다.
--        clear는 연속 횟수, latch, 원인, watchdog 카운터를 지우고 누적 이상 횟수는 남긴다.
-- 지연 : TRIP_CONSEC번째 연속 이상을 받은 에지에 latched = '1' (warning·derated는 연속 횟수를 따라 조합).
--        armed = '1', heartbeat = '0'인 첫 에지 D(watchdog_count = 0에서 시작)부터 세어
--        에지 D + WATCHDOG_CYCLES - 1에 latched = '1'이다.
-- 알려진 동작 : clear와 이상 판정이 같은 에지면 clear가 이기고, 그 판정은 연속·누적 횟수와 latch에 들어가지 않는다.
-- 범위 : TRIP_CONSEC 1 ~ 255 (consec_count 8비트). 검사하는 assert는 없다.
-- 사용 : fourier_motor_struct의 U_SAFETY (TRIP_CONSEC과 WATCHDOG_CYCLES는 그 generic, 기본 3과 CLK_HZ / 2 = 0.5초.
--        DERATE_CONSEC = 2)
-- 기준 : tb_safety_supervisor, tb_motor_equivalence
-- 구성 : generic·port → 신호 → 조합 출력(warning, derated) → 이상 횟수 → watchdog 카운터 → latch와 원인
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity safety_supervisor is
   generic (
      TRIP_CONSEC     : integer := 3;          -- latch를 세우는 연속 이상 횟수
      DERATE_CONSEC   : integer := 2;          -- derated를 세우는 연속 이상 횟수
      WATCHDOG_CYCLES : integer := 50000000    -- heartbeat 시간 초과 클럭 수 (100 MHz에서 0.5초)
   );
   port (
      -- 입력 신호
      clk                : in  std_logic;
      rst                : in  std_logic;                       -- 동기 리셋 ('1' = 리셋)
      clear              : in  std_logic;                       -- '1'이면 latch·원인·연속 횟수·watchdog을 지운다 (레벨)
      armed              : in  std_logic;                       -- '1' 동안 watchdog 감시
      class_valid        : in  std_logic;                       -- '1'인 클럭마다 class_id를 판정에 넣는다
      class_id           : in  std_logic;                       -- '1' = 이상, '0' = 정상
      heartbeat          : in  std_logic;                       -- PS heartbeat ('1'이면 watchdog 카운터 0)

      -- 출력 신호
      warning            : out std_logic;                       -- 연속 이상 1회 이상, latch 전 (조합)
      derated            : out std_logic;                       -- 연속 이상 DERATE_CONSEC회 이상, latch 전 (조합)
      latched            : out std_logic;                       -- 안전 차단
      watchdog_fault     : out std_logic;                       -- fault_cause(1)
      fault_cause        : out std_logic_vector(1 downto 0);    -- (0) 연속 이상, (1) watchdog
      consec_count       : out std_logic_vector(7 downto 0);    -- 연속 이상 횟수 (TRIP_CONSEC에서 멈춤)
      abnormal_count     : out std_logic_vector(15 downto 0);   -- 누적 이상 횟수 (65535에서 멈춤, rst로만 0)
      watchdog_count_out : out std_logic_vector(31 downto 0)    -- heartbeat 없는 클럭 수
   );
end entity safety_supervisor;

architecture rtl of safety_supervisor is

   -- armed 동안 heartbeat 없는 클럭 수 (WATCHDOG_CYCLES - 1에서 멈추고 latch 뒤에는 그대로)
   signal watchdog_count : unsigned(31 downto 0);

begin

   ---------------------------------------------------------
   -- 조합 출력
   ---------------------------------------------------------
   warning            <= '1' when latched = '0' and unsigned(consec_count) >= 1 else
                         '0';
   derated            <= '1' when latched = '0' and unsigned(consec_count) >= DERATE_CONSEC else
                         '0';
   watchdog_fault     <= fault_cause(1);
   watchdog_count_out <= std_logic_vector(watchdog_count);

   ---------------------------------------------------------
   -- 이상 횟수와 watchdog 카운터 (순차)
   ---------------------------------------------------------
   -- 우선순위 : rst(둘 다 0) → clear(연속 횟수만 0) → class_valid
   -- 이상이면 누적·연속 횟수 + 1, 정상이면 연속 횟수만 0이다.
   classification_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            consec_count   <= (others => '0');
            abnormal_count <= (others => '0');
         elsif (clear = '1') then
            consec_count <= (others => '0');
         elsif (class_valid = '1') then
            if (class_id = '1') then
               if (unsigned(abnormal_count) /= 65535) then
                  abnormal_count <= std_logic_vector(unsigned(abnormal_count) + 1);
               end if;
               if (unsigned(consec_count) < TRIP_CONSEC) then
                  consec_count <= std_logic_vector(unsigned(consec_count) + 1);
               end if;
            else
               consec_count <= (others => '0');
            end if;
         end if;
      end if;

   end process classification_count_proc;

   -- 우선순위 : rst·clear(0으로) → armed = '0'이나 heartbeat(0으로) → latch 전이면 증가
   watchdog_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or clear = '1') then
            watchdog_count <= (others => '0');
         elsif (armed = '0' or heartbeat = '1') then
            watchdog_count <= (others => '0');
         elsif (latched = '0' and watchdog_count < WATCHDOG_CYCLES - 1) then
            watchdog_count <= watchdog_count + 1;
         end if;
      end if;

   end process watchdog_count_proc;

   ---------------------------------------------------------
   -- 안전 차단 latch와 원인 (순차)
   ---------------------------------------------------------
   -- 우선순위 : rst·clear(0으로) → 새 차단. clear와 같은 에지의 새 차단은 기록하지 않는다.
   -- 연속 이상 차단과 watchdog 차단은 같은 에지에 둘 다 기록될 수 있다.
   fault_latch_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or clear = '1') then
            latched     <= '0';
            fault_cause <= (others => '0');
         else
            if (class_valid = '1' and class_id = '1' and unsigned(consec_count) >= TRIP_CONSEC - 1) then
               latched        <= '1';
               fault_cause(0) <= '1';
            end if;
            if (armed = '1' and heartbeat = '0' and latched = '0' and watchdog_count >= WATCHDOG_CYCLES - 1) then
               latched        <= '1';
               fault_cause(1) <= '1';
            end if;
         end if;
      end if;

   end process fault_latch_proc;

end architecture rtl;
