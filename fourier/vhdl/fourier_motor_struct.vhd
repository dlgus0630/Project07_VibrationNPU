------------------------------------------------------------
-- fourier_motor_impl : 모터 제어 최상위 구조 (리셋, 운전, 안전, 엔코더, PI, PWM 연결)
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 목적 : 하위 모듈을 연결한다. 상태와 연산은 하위 모듈에 있고, 이 파일에는 연결, 리셋 조합, 외부 출력만 있다.
--        포트와 generic은 블록 디자인이 쓰는 fourier_motor_control 계약이다.
-- 구조 : 제어 루프   U_RUN sample_tick → U_ENCODER speed_valid, measured_speed → U_RUN pid_start
--                    → U_PID pid_duty → U_RUN requested_duty → U_PWM motor_pwm
--        리셋        reset_n, stop_button → U_RESET → rst (모든 하위 모듈). U_PID만 controller_reset을 쓴다.
--        안전        U_SAFETY의 fault latch, derate → U_RUN의 구동 허가(enabled)와 duty 제한
--        직교 엔코더 U_QUADRATURE (관측 출력만 내고 제어 루프에는 쓰지 않는다)
-- 클럭 : clk 하나. encoder_a, encoder_b는 하위 모듈이 2단 동기화하고 sw는 U_RUN이 동기화한다.
--        reset_n, stop_button은 U_RESET이 동기 해제하지만 U_RUN의 enabled에는 동기화 없이 들어간다 (조합).
--        나머지 입력은 동기화하지 않으므로 clk 도메인 신호여야 한다.
-- generic : 시간과 주파수는 clk가 CLK_HZ와 같을 때의 값이다. 괄호 안은 기본값.
--           CLK_HZ          클럭 주파수 (100 MHz)
--           FAULT_HZ        sw(3) 토크 리플 사각파 주파수 (32 Hz)
--           FAULT_CONSEC    fault latch 기준 연속 이상 분류 수 (3). U_SAFETY TRIP_CONSEC로 넘긴다.
--           WATCHDOG_CYCLES PS heartbeat watchdog 한도 클럭 수 (CLK_HZ / 2 = 0.5초)
-- 고정 값 : sample_tick 100 Hz (U_RUN 안 CLK_HZ / 100), PWM 20 kHz (PERIOD = CLK_HZ / 20000),
--           derate 때 duty 상한 1024 (4096 = 100%)
-- 스위치 : sw(0) 구동, sw(2 downto 1) 속도 기준 (0, 1024, 2048, 3072), sw(3) 토크 리플 주입 (duty 3072 ↔ 1024)
-- 생성물 : tools/generate_vhdl_wrappers.py가 이 entity를 주석까지 복사해 fourier_motor_control.vhd를 만든다.
--          생성기가 주석 속 영문, ':', ';'까지 이름으로 읽으므로 entity 안 주석에는 이것들을 쓰지 않는다.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

------------------------------------------------------------
-- generic과 입출력 포트
-- 포트 순서는 기능 묶음 순서다 (입력과 출력이 묶음마다 바뀐다). 블록 디자인 계약이라 바꾸지 않는다.
------------------------------------------------------------
entity fourier_motor_impl is
   generic (
      CLK_HZ          : integer := 100000000;
      FAULT_HZ        : integer := 32;
      FAULT_CONSEC    : integer := 3;
      WATCHDOG_CYCLES : integer := CLK_HZ / 2
   );
   port (
      -- 클럭, 리셋, 정지 버튼, 운전 스위치 (입력)
      clk                    : in  std_logic;
      reset_n                : in  std_logic;
      stop_button            : in  std_logic;
      sw                     : in  std_logic_vector(3 downto 0);

      -- 모터 구동 (출력)
      motor_pwm              : out std_logic;
      motor_in1              : out std_logic;
      motor_in2              : out std_logic;
      motor_armed            : out std_logic;

      -- 진동 분류 결과와 처리 시스템 생존 신호 (입력)
      class_valid            : in  std_logic;
      class_id               : in  std_logic;
      ps_heartbeat           : in  std_logic;

      -- 안전 감시 상태와 진단 카운터 (출력)
      motor_fault            : out std_logic;
      motor_warning          : out std_logic;
      motor_derated          : out std_logic;
      motor_watchdog_fault   : out std_logic;
      motor_fault_cause      : out std_logic_vector(1 downto 0);
      motor_fault_consec     : out std_logic_vector(7 downto 0);
      motor_abnormal_count   : out std_logic_vector(15 downto 0);

      -- 엔코더 신호와 직교 위치 쓰기 (입력)
      encoder_a              : in  std_logic;
      encoder_b              : in  std_logic;
      quad_position_wr_en    : in  std_logic;
      quad_position_wr_value : in  std_logic_vector(31 downto 0);

      -- 직교 엔코더 상태와 속도, 제어 관측 값 (출력)
      quad_direction         : out std_logic;
      quad_position          : out std_logic_vector(31 downto 0);
      quad_illegal_fault     : out std_logic;
      quad_illegal_count     : out std_logic_vector(15 downto 0);
      quad_timeout_fault     : out std_logic;
      quad_overflow_fault    : out std_logic;
      motor_speed_reference  : out std_logic_vector(12 downto 0);
      motor_measured_speed   : out std_logic_vector(12 downto 0);
      motor_requested_duty   : out std_logic_vector(12 downto 0);
      motor_pid_integral     : out std_logic_vector(31 downto 0);
      motor_watchdog_count   : out std_logic_vector(31 downto 0);

      -- 제어 이득과 개루프 운전 설정 (입력)
      kp_gain                : in  std_logic_vector(17 downto 0);
      ki_gain                : in  std_logic_vector(17 downto 0);
      anti_windup_enable     : in  std_logic;
      open_loop_enable       : in  std_logic;
      open_loop_duty         : in  std_logic_vector(12 downto 0)
   );
end entity fourier_motor_impl;

architecture structural of fourier_motor_impl is

   ---------------------------------------------------------
   -- 내부 신호
   ---------------------------------------------------------
   -- 리셋
   signal rst              : std_logic;                       -- '1' = 리셋 (U_RESET, 동기 해제)
   signal async_reset      : std_logic;

   -- 운전 명령과 안전 상태
   signal armed_command    : std_logic;                       -- U_RUN → U_SAFETY armed
   signal enabled          : std_logic;                       -- 구동 허가 (U_RUN, 조합)
   signal clear_fault      : std_logic;                       -- 고장 해제 (동기화된 sw(0) = '0')
   signal fault_latched    : std_logic;                       -- U_SAFETY → U_RUN
   signal sample_tick      : std_logic;                       -- 속도 갱신 tick (U_RUN, 한 클럭 '1')

   -- 속도 측정과 PI 제어
   signal speed_valid      : std_logic;                       -- U_ENCODER, 한 클럭 '1'
   signal encoder_pulse    : std_logic;                       -- 읽지 않음
   signal speed_reference  : std_logic_vector(12 downto 0);   -- U_RUN, sw(2 downto 1) × 1024
   signal measured_speed   : std_logic_vector(12 downto 0);   -- U_ENCODER, 0 ~ 4096
   signal requested_duty   : std_logic_vector(12 downto 0);   -- U_RUN 최종 duty (4096 = 100%, derate 제한 적용)
   signal pid_start        : std_logic;                       -- 한 클럭 '1'
   signal pid_busy         : std_logic;
   signal pid_done         : std_logic;                       -- 읽지 않음
   signal controller_reset : std_logic;
   signal pid_duty         : std_logic_vector(12 downto 0);   -- U_PID → U_RUN
   signal active_duty      : std_logic_vector(12 downto 0);   -- PWM이 주기 시작에 적재한 duty (읽지 않음)
   signal pid_integral     : std_logic_vector(31 downto 0);   -- 관측 출력
   signal pid_derivative   : std_logic_vector(17 downto 0);   -- 읽지 않음

begin

   ---------------------------------------------------------
   -- 리셋 조합
   -- 정지 버튼은 외부 리셋과 같이 전체 리셋을 건다. PI는 구동 허가가 없을 때도 리셋해 적분을 비운다.
   ---------------------------------------------------------
   async_reset      <= not reset_n or stop_button;
   controller_reset <= rst or not enabled;

   ---------------------------------------------------------
   -- 하위 모듈 : 리셋 동기화기 (async_reset이 오면 즉시 인가, 해제 뒤 두 번째 클럭 상승 에지에 해제)
   ---------------------------------------------------------
   U_RESET : entity work.reset_sync(rtl)
      port map (
         -- 입력 신호
         clk         => clk,
         async_reset => async_reset,

         -- 출력 신호
         sync_reset  => rst
      );

   ---------------------------------------------------------
   -- 하위 모듈 : 운전 명령 (스위치 동기화, arm, sample_tick, PI 시작, 리플 주입, derate 때 duty 1024 제한)
   -- enabled   : armed이고 rst, reset_n = '0', stop_button, fault_latched가 모두 없을 때 '1' (조합)
   -- pid_start : speed_valid 클럭에 구동 허가가 있고 PI가 쉬고 있으면 다음 클럭에 한 클럭 '1'
   ---------------------------------------------------------
   U_RUN : entity work.motor_run_control(rtl)
      generic map (
         CLK_HZ   => CLK_HZ,
         FAULT_HZ => FAULT_HZ
      )
      port map (
         -- 입력 신호
         clk              => clk,
         rst              => rst,
         reset_n          => reset_n,
         stop_button      => stop_button,
         sw               => sw,
         fault_latched    => fault_latched,
         derated          => motor_derated,
         speed_valid      => speed_valid,
         pid_busy         => pid_busy,
         pid_duty         => pid_duty,
         open_loop_enable => open_loop_enable,
         open_loop_duty   => open_loop_duty,

         -- 출력 신호
         armed            => armed_command,
         enabled          => enabled,
         clear_fault      => clear_fault,
         sample_tick      => sample_tick,
         pid_start        => pid_start,
         speed_reference  => speed_reference,
         duty             => requested_duty
      );

   ---------------------------------------------------------
   -- 하위 모듈 : 안전 감시 (연속 이상 분류 → warning → derate → fault latch, heartbeat watchdog)
   -- derate는 연속 이상 분류 2회부터 (상수 연결)
   ---------------------------------------------------------
   U_SAFETY : entity work.safety_supervisor(rtl)
      generic map (
         TRIP_CONSEC     => FAULT_CONSEC,
         DERATE_CONSEC   => 2,
         WATCHDOG_CYCLES => WATCHDOG_CYCLES
      )
      port map (
         -- 입력 신호
         clk                => clk,
         rst                => rst,
         clear              => clear_fault,
         armed              => armed_command,
         class_valid        => class_valid,
         class_id           => class_id,
         heartbeat          => ps_heartbeat,

         -- 출력 신호
         warning            => motor_warning,
         derated            => motor_derated,
         latched            => fault_latched,
         watchdog_fault     => motor_watchdog_fault,
         fault_cause        => motor_fault_cause,
         consec_count       => motor_fault_consec,
         abnormal_count     => motor_abnormal_count,
         watchdog_count_out => motor_watchdog_count
      );

   ---------------------------------------------------------
   -- 하위 모듈 : 엔코더 A 속도 추정 (sample_tick 다음 클럭에 speed_valid)
   -- CLK_HZ만 넘기므로 SAMPLE_HZ는 기본값 100이다. U_RUN의 tick 주파수(100 Hz)와 같아야 저속 값의 단위가 맞다.
   ---------------------------------------------------------
   U_ENCODER : entity work.encoder_speed_hybrid(rtl)
      generic map (
         CLK_HZ => CLK_HZ
      )
      port map (
         -- 입력 신호
         clk         => clk,
         rst         => rst,
         sample_tick => sample_tick,
         encoder_a   => encoder_a,

         -- 출력 신호
         speed       => measured_speed,
         pulse       => encoder_pulse,
         speed_valid => speed_valid
      );

   ---------------------------------------------------------
   -- 하위 모듈 : PI 제어
   ---------------------------------------------------------
   U_PID : entity work.pid_fixed(rtl)
      port map (
         -- 입력 신호
         clk                => clk,
         rst                => controller_reset,
         start              => pid_start,
         reference          => speed_reference,
         measured           => measured_speed,
         kp_gain            => kp_gain,
         ki_gain            => ki_gain,
         anti_windup_enable => anti_windup_enable,

         -- 출력 신호
         busy               => pid_busy,
         done               => pid_done,
         duty               => pid_duty,
         integral           => pid_integral,
         derivative         => pid_derivative
      );

   ---------------------------------------------------------
   -- 하위 모듈 : 직교 엔코더 (방향, 위치, 잘못된 전이·시간 초과·넘침 고장)
   ---------------------------------------------------------
   U_QUADRATURE : entity work.encoder_quadrature(rtl)
      generic map (
         CLK_HZ => CLK_HZ
      )
      port map (
         -- 입력 신호
         clk                      => clk,
         rst                      => rst,
         clear                    => clear_fault,
         enabled                  => enabled,
         duty                     => requested_duty,
         encoder_a                => encoder_a,
         encoder_b                => encoder_b,
         position_wr_en           => quad_position_wr_en,
         position_wr_value        => quad_position_wr_value,

         -- 출력 신호
         direction                => quad_direction,
         position                 => quad_position,
         illegal_transition_fault => quad_illegal_fault,
         illegal_transition_count => quad_illegal_count,
         timeout_fault            => quad_timeout_fault,
         overflow_fault           => quad_overflow_fault
      );

   ---------------------------------------------------------
   -- 하위 모듈 : PWM (주기 CLK_HZ / 20000클럭, 기본 5,000클럭 = 20 kHz. 주기 시작에 duty 적재)
   ---------------------------------------------------------
   U_PWM : entity work.pwm_period(rtl)
      generic map (
         PERIOD => CLK_HZ / 20000
      )
      port map (
         -- 입력 신호
         clk         => clk,
         rst         => rst,
         enable      => enabled,
         duty        => requested_duty,

         -- 출력 신호
         pwm         => motor_pwm,
         active_duty => active_duty
      );

   ---------------------------------------------------------
   -- 출력 처리 : 외부 출력 연결
   -- motor_in1·motor_armed는 구동 허가(enabled), motor_in2는 항상 '0'이다.
   ---------------------------------------------------------
   motor_in1             <= enabled;
   motor_in2             <= '0';
   motor_armed           <= enabled;
   motor_fault           <= fault_latched;
   motor_speed_reference <= speed_reference;
   motor_measured_speed  <= measured_speed;
   motor_requested_duty  <= requested_duty;
   motor_pid_integral    <= pid_integral;

end architecture structural;
