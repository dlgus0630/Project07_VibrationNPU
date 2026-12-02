------------------------------------------------------------
-- 오실로스코프 PWM 사진과 비교하는 모터 단독 TB
-- DUT : 현재 VHDL fourier_motor_control
-- 조건: 100 MHz, PWM 20 kHz, 고정 요청 2048/4096=50%
-- TC1 : 기본 50%와 첫 이상 판정 후 50% 유지
-- TC2 : 연속 두 번째 이상 -> 1024/4096=25%
-- TC3 : 연속 세 번째 이상 -> 래치 정지, PWM LOW
-- TC4 : 정상 판정으로 래치가 풀리지 않음, OFF/ON으로 재arm
-- 실제 보드 사진은 보관된 2026-09-15 계측 자료를 사용한다.
------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE std.env.ALL;

ENTITY tb_pwm_scope_vhdl IS
END ENTITY;

ARCHITECTURE sim OF tb_pwm_scope_vhdl IS
   CONSTANT CLK_PERIOD : time := 10 ns;
   CONSTANT PWM_CLOCKS : positive := 5000;
   SIGNAL clk : std_logic := '0';
   SIGNAL reset_n : std_logic := '0';
   SIGNAL switches : std_logic_vector(3 DOWNTO 0) := "0111";
   SIGNAL class_valid : std_logic := '0';
   SIGNAL class_id : std_logic := '0';
   SIGNAL pwm, armed, warning, derated, fault : std_logic;
   SIGNAL cause : std_logic_vector(1 DOWNTO 0);
   SIGNAL consecutive : std_logic_vector(7 DOWNTO 0);
   SIGNAL requested_duty : std_logic_vector(12 DOWNTO 0);
   SIGNAL phase : natural := 0;
   SIGNAL measured_high_clocks : natural := 0;
BEGIN
   U_MOTOR : ENTITY work.fourier_motor_control(rtl)
      GENERIC MAP (CLK_HZ => 100000000)
      PORT MAP (
         clk => clk, reset_n => reset_n, stop_button => '0', sw => switches,
         motor_pwm => pwm, motor_in1 => OPEN, motor_in2 => OPEN, motor_armed => armed,
         class_valid => class_valid, class_id => class_id, ps_heartbeat => '1',
         motor_fault => fault, motor_warning => warning, motor_derated => derated,
         motor_watchdog_fault => OPEN, motor_fault_cause => cause,
         motor_fault_consec => consecutive, motor_abnormal_count => OPEN,
         encoder_a => '0', encoder_b => '0', quad_position_wr_en => '0',
         quad_position_wr_value => (OTHERS => '0'), quad_direction => OPEN,
         quad_position => OPEN, quad_illegal_fault => OPEN, quad_illegal_count => OPEN,
         quad_timeout_fault => OPEN, quad_overflow_fault => OPEN,
         motor_speed_reference => OPEN, motor_measured_speed => OPEN,
         motor_requested_duty => requested_duty, motor_pid_integral => OPEN,
         motor_watchdog_count => OPEN,
         kp_gain => std_logic_vector(to_signed(58982, 18)),
         ki_gain => std_logic_vector(to_signed(3932, 18)),
         anti_windup_enable => '1', open_loop_enable => '1',
         open_loop_duty => std_logic_vector(to_unsigned(2048, 13))
      );

   clock_gen_proc : PROCESS
   BEGIN
      clk <= '0', '1' AFTER CLK_PERIOD / 2;
      WAIT FOR CLK_PERIOD;
   END PROCESS;

   stim_proc : PROCESS
      PROCEDURE classify(CONSTANT value : std_logic) IS
      BEGIN
         WAIT UNTIL falling_edge(clk);
         class_id <= value;
         class_valid <= '1';
         WAIT UNTIL falling_edge(clk);
         class_valid <= '0';
         class_id <= '0';
         WAIT FOR 1 us;
      END PROCEDURE;

      PROCEDURE check_pwm(CONSTANT expected_high : natural) IS
         VARIABLE high_clocks : natural := 0;
      BEGIN
         -- 다음 PWM 상승 에지를 기준으로 정확히 한 주기(5000클럭)를 센다.
         WAIT UNTIL rising_edge(pwm);
         FOR sample_index IN 1 TO PWM_CLOCKS LOOP
            WAIT UNTIL falling_edge(clk);
            IF pwm = '1' THEN
               high_clocks := high_clocks + 1;
            END IF;
         END LOOP;
         measured_high_clocks <= high_clocks;
         ASSERT high_clocks = expected_high
            REPORT "PWM HIGH clock count mismatch" SEVERITY FAILURE;
      END PROCEDURE;
   BEGIN
      WAIT FOR 1 us;
      reset_n <= '1';
      WAIT FOR 1 us;
      switches(0) <= '0';
      WAIT FOR 1 us;
      switches(0) <= '1';
      WAIT FOR 2 us;

      -- TC1 : 2500/5000=50%, 첫 이상은 경고만 발생한다.
      phase <= 1;
      ASSERT armed = '1' AND unsigned(requested_duty) = 2048 SEVERITY FAILURE;
      check_pwm(2500);
      check_pwm(2500);
      classify('1');
      phase <= 2;
      ASSERT warning = '1' AND derated = '0' AND fault = '0' SEVERITY FAILURE;
      check_pwm(2500);

      -- TC2 : 주기 50 us 유지, HIGH 시간 12.5 us로 제한한다.
      classify('1');
      phase <= 3;
      WAIT FOR 100 us;
      ASSERT derated = '1' AND unsigned(requested_duty) = 1024 SEVERITY FAILURE;
      check_pwm(1250);
      check_pwm(1250);

      -- TC3 : 세 번째 이상은 출력 차단을 래치한다.
      classify('1');
      phase <= 4;
      ASSERT fault = '1' AND armed = '0' AND pwm = '0' AND cause = "01" SEVERITY FAILURE;
      FOR sample_index IN 1 TO PWM_CLOCKS * 3 LOOP
         WAIT UNTIL falling_edge(clk);
         ASSERT pwm = '0' REPORT "Latched PWM must remain LOW" SEVERITY FAILURE;
      END LOOP;

      -- TC4 : 정상 입력에도 래치 유지, 명시적 OFF/ON 후 50% 재개.
      classify('0');
      ASSERT fault = '1' AND pwm = '0' SEVERITY FAILURE;
      switches(0) <= '0';
      WAIT FOR 2 us;
      switches(0) <= '1';
      WAIT FOR 2 us;
      phase <= 5;
      ASSERT fault = '0' AND armed = '1' SEVERITY FAILURE;
      check_pwm(2500);
      REPORT "TEST PASS tb_pwm_scope_vhdl: 20kHz, 50%, warning hold, 25%, latched LOW, explicit rearm";
      finish;
      WAIT;
   END PROCESS;

   timeout_proc : PROCESS
   BEGIN
      WAIT FOR 2 ms;
      ASSERT false REPORT "PWM scope comparison timeout" SEVERITY FAILURE;
      WAIT;
   END PROCESS;
END ARCHITECTURE;
