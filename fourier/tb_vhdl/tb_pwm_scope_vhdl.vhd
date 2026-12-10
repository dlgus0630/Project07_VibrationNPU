------------------------------------------------------------
-- 오실로스코프 PWM 사진과 비교하는 모터 단독 TB
------------------------------------------------------------
-- 목적 : 고정 요청 duty 50 %에 이상 분류를 차례로 넣어 경고 → 출력 제한(25 %) → 래치 정지 → 재arm을 확인한다.
--        같은 구간의 파형을 보드 실측 사진과 나란히 둔다 (docs/PWM_SCOPE_COMPARISON.md).
-- DUT  : fourier_motor_control (fourier/vhdl/fourier_motor_control.vhd 래퍼 → fourier_motor_struct.vhd)
-- 조건 : CLK_HZ 100 MHz, PWM 20 kHz (한 주기 5,000클럭), open loop duty 2048 / 4096 = 50 %.
--        sw = "0111"로 시작 (sw(0) 구동, sw(3) 토크 리플 꺼짐). ps_heartbeat = '1'이라 watchdog 카운터는 계속 0.
--        실제 보드 사진은 보관된 2026-09-15 계측 자료를 쓴다.
-- 실행 : tools/run_vhdl_validation.py 목록에 없다. 파형 비교용으로 따로 돌린다.
-- 확인 : TC 4개, assert 문 9개 (check_pwm 안 1개는 부를 때마다, TC3-2는 15,000클럭마다 검사)
--        TC1  50 %, 첫 이상 분류는 경고만 하고 50 % 유지        TC1-1 ~ TC1-4
--        TC2  연속 두 번째 이상 → duty 1024 / 4096 = 25 %          TC2-1 ~ TC2-2
--        TC3  연속 세 번째 이상 → 래치 정지, PWM LOW               TC3-1 ~ TC3-2
--        TC4  정상 분류로는 래치가 풀리지 않고 sw(0) OFF/ON으로 재arm  TC4-1 ~ TC4-3
--        시간 초과 2 ms (timeout_proc)
-- 판정 : 각 assert는 severity failure로 처음 실패에서 끝낸다.
--        끝까지 오면 "TEST PASS tb_pwm_scope_vhdl: …"를 출력하고 finish로 끝낸다.
-- 파형 : phase는 구간 번호 (1 ~ 5), measured_high_clocks는 마지막 check_pwm의 HIGH 클럭 수다.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

entity tb_pwm_scope_vhdl is
end entity tb_pwm_scope_vhdl;

architecture sim of tb_pwm_scope_vhdl is

   ---------------------------------------------------------
   -- 시간 상수
   ---------------------------------------------------------
   constant CLK_PERIOD : time     := 10 ns;   -- 클럭 주기 (100 MHz)
   constant PWM_CLOCKS : positive := 5000;    -- PWM 한 주기 클럭 수 (100 MHz / 20 kHz)

   ---------------------------------------------------------
   -- DUT 연결 신호
   ---------------------------------------------------------
   -- 넣는 선 (TB → DUT 입력)
   signal clk         : std_logic                    := '0';
   signal reset_n     : std_logic                    := '0';      -- '0' = 리셋
   signal switches    : std_logic_vector(3 downto 0) := "0111";   -- sw
   signal class_valid : std_logic                    := '0';
   signal class_id    : std_logic                    := '0';      -- '1' = 이상

   -- 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   signal pwm            : std_logic;
   signal armed          : std_logic;
   signal warning        : std_logic;
   signal derated        : std_logic;
   signal fault          : std_logic;                        -- 래치 정지
   signal cause          : std_logic_vector(1 downto 0);     -- 래치 원인 ("01" = 연속 이상 분류)
   signal consecutive    : std_logic_vector(7 downto 0);
   signal requested_duty : std_logic_vector(12 downto 0);    -- 출력 제한 전 duty (4096 = 100 %)

   -- 파형 표시용
   signal phase                : natural := 0;
   signal measured_high_clocks : natural := 0;

begin

   ---------------------------------------------------------
   -- DUT 인스턴스 (왼쪽 = 포트, 오른쪽 = TB 신호)
   -- 엔코더와 직교 위치 쓰기는 쓰지 않아 '0'으로 둔다. PI 이득은 레지스터 리셋 값 (vibration_regs.vhd)과 같다.
   ---------------------------------------------------------
   U_MOTOR : entity work.fourier_motor_control(rtl)
      generic map (
         CLK_HZ => 100000000
      )
      port map (
         clk                    => clk,
         reset_n                => reset_n,
         stop_button            => '0',
         sw                     => switches,
         motor_pwm              => pwm,
         motor_in1              => open,
         motor_in2              => open,
         motor_armed            => armed,
         class_valid            => class_valid,
         class_id               => class_id,
         ps_heartbeat           => '1',
         motor_fault            => fault,
         motor_warning          => warning,
         motor_derated          => derated,
         motor_watchdog_fault   => open,
         motor_fault_cause      => cause,
         motor_fault_consec     => consecutive,
         motor_abnormal_count   => open,
         encoder_a              => '0',
         encoder_b              => '0',
         quad_position_wr_en    => '0',
         quad_position_wr_value => (others => '0'),
         quad_direction         => open,
         quad_position          => open,
         quad_illegal_fault     => open,
         quad_illegal_count     => open,
         quad_timeout_fault     => open,
         quad_overflow_fault    => open,
         motor_speed_reference  => open,
         motor_measured_speed   => open,
         motor_requested_duty   => requested_duty,
         motor_pid_integral     => open,
         motor_watchdog_count   => open,
         kp_gain                => std_logic_vector(to_signed(58982, 18)),
         ki_gain                => std_logic_vector(to_signed(3932, 18)),
         anti_windup_enable     => '1',
         open_loop_enable       => '1',
         open_loop_duty         => std_logic_vector(to_unsigned(2048, 13))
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
   ---------------------------------------------------------
   stim_proc : process is

      -- classify  : 분류 결과 하나를 한 클럭 동안 넣고 (하강 에지 → 다음 하강 에지), 1 us 기다린다.
      -- check_pwm : 다음 PWM 상승 에지부터 정확히 한 주기 (PWM_CLOCKS클럭)의 하강 에지마다 pwm을 읽어
      --             HIGH 클럭 수를 센다.

      procedure classify (
         constant value : std_logic
      ) is
      begin

         wait until falling_edge(clk);
         class_id    <= value;
         class_valid <= '1';
         wait until falling_edge(clk);
         class_valid <= '0';
         class_id    <= '0';
         wait for 1 us;

      end procedure classify;

      procedure check_pwm (
         constant expected_high : natural
      ) is

         variable high_clocks : natural := 0;

      begin

         wait until rising_edge(pwm);

         for sample_index in 1 to PWM_CLOCKS loop

            wait until falling_edge(clk);

            if (pwm = '1') then
               high_clocks := high_clocks + 1;
            end if;

         end loop;

         measured_high_clocks <= high_clocks;
         assert high_clocks = expected_high
            report "PWM HIGH clock count mismatch"
            severity failure;

      end procedure check_pwm;

   begin

      -- 1 us에 리셋 해제, 2 us에 sw(0) OFF, 3 us에 ON (구동 시작), 5 us에 TC1
      wait for 1 us;
      reset_n     <= '1';
      wait for 1 us;
      switches(0) <= '0';
      wait for 1 us;
      switches(0) <= '1';
      wait for 2 us;

      ------------------------------------------------------
      -- TC1 : 50 %, 첫 이상 분류는 경고만
      ------------------------------------------------------
      -- TC1-1 : armed = '1', requested_duty = 2048 [5 us]
      -- TC1-2 : PWM 두 주기 HIGH 2,500클럭 (2048 × 5000 / 4096)
      -- TC1-3 : 이상 분류 1번 → warning = '1', derated = '0', fault = '0'
      -- TC1-4 : PWM HIGH 2,500클럭 유지
      phase <= 1;
      assert armed = '1' and unsigned(requested_duty) = 2048
         severity failure;
      check_pwm(2500);
      check_pwm(2500);
      classify('1');
      phase <= 2;
      assert warning = '1' and derated = '0' and fault = '0'
         severity failure;
      check_pwm(2500);

      ------------------------------------------------------
      -- TC2 : 연속 두 번째 이상 → 25 %
      ------------------------------------------------------
      -- TC2-1 : 이상 분류 2번째, 100 us 뒤 → derated = '1', requested_duty = 1024
      -- TC2-2 : PWM 두 주기 HIGH 1,250클럭 (주기 50 us 유지, HIGH 12.5 us)
      classify('1');
      phase <= 3;
      wait for 100 us;
      assert derated = '1' and unsigned(requested_duty) = 1024
         severity failure;
      check_pwm(1250);
      check_pwm(1250);

      ------------------------------------------------------
      -- TC3 : 연속 세 번째 이상 → 래치 정지
      ------------------------------------------------------
      -- TC3-1 : 이상 분류 3번째 → fault = '1', armed = '0', pwm = '0', cause = "01"
      -- TC3-2 : 그 뒤 3주기 (15,000클럭) 하강 에지마다 pwm = '0'
      classify('1');
      phase <= 4;
      assert fault = '1' and armed = '0' and pwm = '0' and cause = "01"
         severity failure;

      for sample_index in 1 to PWM_CLOCKS * 3 loop

         wait until falling_edge(clk);
         assert pwm = '0'
            report "Latched PWM must remain LOW"
            severity failure;

      end loop;

      ------------------------------------------------------
      -- TC4 : 래치 유지와 명시적 재arm
      ------------------------------------------------------
      -- TC4-1 : 정상 분류 → fault = '1', pwm = '0' 유지
      -- TC4-2 : sw(0) OFF 2 us, ON 2 us 뒤 → fault = '0', armed = '1'
      -- TC4-3 : PWM HIGH 2,500클럭 (50 %) 재개
      classify('0');
      assert fault = '1' and pwm = '0'
         severity failure;
      switches(0) <= '0';
      wait for 2 us;
      switches(0) <= '1';
      wait for 2 us;
      phase       <= 5;
      assert fault = '0' and armed = '1'
         severity failure;
      check_pwm(2500);

      ------------------------------------------------------
      -- 시험 종료
      ------------------------------------------------------
      report "TEST PASS tb_pwm_scope_vhdl: 20kHz, 50%, warning hold, 25%, latched LOW, explicit rearm";
      finish;
      wait;

   end process stim_proc;

   ---------------------------------------------------------
   -- 시간 초과 : 2 ms 안에 끝나지 않으면 실패
   ---------------------------------------------------------
   timeout_proc : process is
   begin

      wait for 2 ms;
      assert false
         report "PWM scope comparison timeout"
         severity failure;
      wait;

   end process timeout_proc;

end architecture sim;
