------------------------------------------------------------
-- motor_run_control : 모터 운전 명령 생성
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 목적 : 스위치 동기화, SW0 OFF → ON arm, 구동 허가, 100 Hz sample_tick, PI 시작, duty 선택과 출력 제한.
--        PI 연산, 안전 판정, PWM 생성은 fourier_motor_struct의 다른 하위 모듈이 한다.
-- 스위치 : sw(0) 운전 (OFF면 clear_fault = '1'), sw(2 downto 1) 목표 속도 0·1024·2048·3072,
--        sw(3) 토크 리플 시험 (duty 3072 ↔ 1024를 FAULT_HZ로 바꾼다)
-- 단위 : duty·목표 속도 4096 = 100 %
-- 클럭 : clk 하나. sw는 비동기 입력이며 안에서 2단 동기화한다.
--        reset_n과 stop_button도 비동기 입력인데 동기화 없이 enabled 조합식에 바로 들어간다
--        (docs/VHDL_FOLLOWUPS.md).
-- 지연 : sw_meta가 SW0의 새 값을 표본한 에지 S → 에지 S + 2에 armed가 바뀐다 (enabled는 armed를 따라 조합).
--        speed_valid를 받은 에지에 pid_start = '1' (한 클럭).
--        sample_tick은 CLK_HZ / 100클럭마다 한 클럭 '1'이다 (기본 1,000,000클럭 = 10 ms).
-- 사용 : fourier_motor_struct의 U_RUN
-- 기준 : tb_motor_equivalence (fourier_motor_control 전체를 Verilog 참조와 클럭 단위로 비교)
-- 구성 : generic·port → 상수·신호 → 조합 출력(clear_fault, enabled, 목표 속도) → 스위치 동기화
--        → 제어 경로(arm, tick, PI 시작, 리플 위상) → 출력(duty 선택)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity motor_run_control is
   generic (
      CLK_HZ   : integer := 100000000;   -- 클럭 주파수 (Hz)
      FAULT_HZ : integer := 32           -- 토크 리플 주파수 (Hz)
   );
   port (
      -- 입력 신호
      clk              : in  std_logic;
      rst              : in  std_logic;                       -- 동기 리셋 ('1' = 리셋)
      reset_n          : in  std_logic;                       -- 외부 리셋 ('0' = 리셋, 비동기). enabled에 바로 쓴다
      stop_button      : in  std_logic;                       -- 정지 ('1' = 정지, 비동기). enabled에 바로 쓴다
      sw               : in  std_logic_vector(3 downto 0);    -- 스위치 (비동기)
      fault_latched    : in  std_logic;                       -- 안전 차단 ('1'이면 enabled = '0')
      derated          : in  std_logic;                       -- '1'이면 duty를 1024 이하로 제한
      speed_valid      : in  std_logic;                       -- 속도 갱신 (한 클럭 '1')
      pid_busy         : in  std_logic;                       -- PI 계산 중
      pid_duty         : in  std_logic_vector(12 downto 0);   -- PI 출력 duty
      open_loop_enable : in  std_logic;                       -- '1'이면 open_loop_duty를 쓴다
      open_loop_duty   : in  std_logic_vector(12 downto 0);

      -- 출력 신호
      armed            : out std_logic;                       -- SW0 OFF → ON을 거친 운전 상태
      enabled          : out std_logic;                       -- 구동 허가 (조합)
      clear_fault      : out std_logic;                       -- SW0 OFF ('1' 레벨)
      sample_tick      : out std_logic;                       -- 100 Hz tick (한 클럭 '1')
      pid_start        : out std_logic;                       -- PI 시작 (한 클럭 '1')
      speed_reference  : out std_logic_vector(12 downto 0);   -- 목표 속도 = sw(2 downto 1) × 1024
      duty             : out std_logic_vector(12 downto 0)    -- 선택하고 제한한 duty (조합)
   );
end entity motor_run_control;

architecture rtl of motor_run_control is

   ---------------------------------------------------------
   -- 내부 상수
   ---------------------------------------------------------
   -- 리플 반주기 클럭 수. 기본 100,000,000 / 64 = 1,562,500
   constant FAULT_HALF_CYCLES : integer := CLK_HZ / (2 * FAULT_HZ);

   ---------------------------------------------------------
   -- 내부 신호
   ---------------------------------------------------------
   -- 스위치 동기화 (sw → sw_meta → sw_sync)
   signal sw_meta        : std_logic_vector(3 downto 0);
   signal sw_sync        : std_logic_vector(3 downto 0);
   attribute async_reg : string;
   attribute async_reg of sw_meta, sw_sync : signal is "TRUE";

   -- arm
   signal warmup_count   : unsigned(2 downto 0);          -- rst 뒤 대기 클럭 수 (0 ~ 4)
   signal seen_off       : std_logic;                     -- 대기 뒤 SW0 OFF를 본 적 있음

   -- tick과 리플 위상
   signal tick_count     : unsigned(31 downto 0);         -- 0 ~ CLK_HZ / 100 - 1
   signal fault_count    : unsigned(31 downto 0);         -- 0 ~ FAULT_HALF_CYCLES - 1
   signal fault_phase    : std_logic;                     -- '1'이면 리플 duty 3072, '0'이면 1024

   -- duty 선택
   signal requested_duty : std_logic_vector(12 downto 0);   -- 제한 전 duty

begin

   ---------------------------------------------------------
   -- 조합 출력 : clear_fault, enabled, 목표 속도
   ---------------------------------------------------------
   clear_fault     <= not sw_sync(0);
   enabled         <= armed and not rst and reset_n and not stop_button and not fault_latched;
   speed_reference <= '0' & sw_sync(2 downto 1) & "0000000000";

   ---------------------------------------------------------
   -- 스위치 동기화 (순차)
   ---------------------------------------------------------
   -- 실제 입력은 셋업·홀드를 지키면 변화 → sw_sync 변화가 1클럭 초과 2클럭 이하다.
   -- 변화가 에지 가까이 오면 sw_meta가 준안정이 될 수 있고, 이때 지연은 정해지지 않는다.
   -- 2단 동기화는 준안정이 퍼질 확률을 낮출 뿐 풀리는 시간의 상한은 보장하지 않는다. 네 비트는 따로 동기화된다.
   switch_sync_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            sw_meta <= (others => '0');
            sw_sync <= (others => '0');
         else
            sw_meta <= sw;
            sw_sync <= sw_meta;
         end if;
      end if;

   end process switch_sync_proc;

   ---------------------------------------------------------
   -- 제어 경로 (순차)
   ---------------------------------------------------------
   -- arm : rst 뒤 4클럭 대기 → SW0 OFF 확인 → SW0 ON이면 armed = '1'. SW0 OFF면 바로 armed = '0'.
   -- 우선순위 : rst → 대기 → SW0 OFF → seen_off
   arm_control_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            warmup_count <= (others => '0');
            seen_off     <= '0';
            armed        <= '0';
         elsif (warmup_count < 4) then
            warmup_count <= warmup_count + 1;
         elsif (sw_sync(0) = '0') then
            seen_off <= '1';
            armed    <= '0';
         elsif (seen_off = '1') then
            armed <= '1';
         end if;
      end if;

   end process arm_control_proc;

   -- CLK_HZ / 100클럭마다 sample_tick 한 클럭. sample_tick은 기본 '0' (마지막 대입이 이김).
   sample_tick_proc : process (clk) is
   begin

      if rising_edge(clk) then
         sample_tick <= '0';
         if (rst = '1') then
            tick_count <= (others => '0');
         elsif (tick_count = CLK_HZ / 100 - 1) then
            tick_count  <= (others => '0');
            sample_tick <= '1';
         else
            tick_count <= tick_count + 1;
         end if;
      end if;

   end process sample_tick_proc;

   -- 속도 갱신이 끝난 뒤 PI를 시작한다 (tick에 바로 시작하지 않는다). rst 조건은 enabled에 들어 있다.
   pid_start_proc : process (clk) is
   begin

      if rising_edge(clk) then
         pid_start <= '0';
         if (speed_valid = '1' and enabled = '1' and pid_busy = '0') then
            pid_start <= '1';
         end if;
      end if;

   end process pid_start_proc;

   -- 토크 리플 위상 : 구동 중이고 SW3 ON이면 FAULT_HALF_CYCLES클럭마다 fault_phase를 뒤집는다.
   -- 우선순위 : rst → 구동 아님·SW3 OFF(0으로) → 반주기 끝 → 증가
   fault_injection_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            fault_count <= (others => '0');
            fault_phase <= '0';
         elsif (enabled = '0' or sw_sync(3) = '0') then
            fault_count <= (others => '0');
            fault_phase <= '0';
         elsif (fault_count = FAULT_HALF_CYCLES - 1) then
            fault_count <= (others => '0');
            fault_phase <= not fault_phase;
         else
            fault_count <= fault_count + 1;
         end if;
      end if;

   end process fault_injection_proc;

   ---------------------------------------------------------
   -- 출력 처리 : duty 선택과 제한 (조합)
   ---------------------------------------------------------
   -- 선택 우선순위 : open-loop → SW3 리플 → PI. 선택한 값에 derated 제한(1024 = 25 %)을 건다.
   drive_select_proc : process (ALL) is
   begin

      if (open_loop_enable = '1') then
         requested_duty <= open_loop_duty;
      elsif (sw_sync(3) = '1') then
         if (fault_phase = '1') then
            requested_duty <= std_logic_vector(to_unsigned(3072, 13));
         else
            requested_duty <= std_logic_vector(to_unsigned(1024, 13));
         end if;
      else
         requested_duty <= pid_duty;
      end if;

      if (derated = '1' and unsigned(requested_duty) > 1024) then
         duty <= std_logic_vector(to_unsigned(1024, 13));
      else
         duty <= requested_duty;
      end if;

   end process drive_select_proc;

end architecture rtl;
