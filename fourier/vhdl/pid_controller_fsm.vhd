------------------------------------------------------------
-- pid_fixed : 고정소수점 PI 제어기 (entity 이름은 기존 pid_fixed 인터페이스를 따른다)
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 목적 : 목표 속도와 측정 속도의 오차로 PI duty를 계산한다. D항은 0이고 derivative는 진단 출력이다.
-- 단위 : 속도·duty 4096 = 100 %. 게인은 signed 18비트 Q16 (65536 = 1.0)이고 ki_gain에는 샘플 주기가 들어 있다.
--        적분은 ±4096, duty는 0 ~ 4096으로 자른다.
-- 구조 : start를 받으면 IDLE 밖 상태 10개를 한 클럭씩 지나며 계산한다 (상태 표는 nextstate_proc 앞).
--        조합 계산(*_comb_proc)은 레지스터 값으로 계산하고, 순차 process는 해당 상태의 끝 에지에 저장한다.
-- 지연 : start를 받은 에지 A → 에지 A에 busy = '1', A + 1 derivative, A + 6 integral, A + 9 duty,
--        A + 10에 done = '1' (한 클럭), busy = '0'. 계산 중의 start는 무시한다.
-- 알려진 동작 : kp_gain·ki_gain은 저장하지 않고 에지 A + 2(kp, ki)와 A + 3(ki 상위 워드)에 읽는다.
-- 사용 : fourier_motor_struct의 U_PID (rst = controller_reset : 구동 허가가 없으면 리셋)
-- 기준 : tb_pid_equivalence (Verilog 참조와 매 클럭 비교)
-- 구성 : port → 상수·신호 → 조합 계산 1 ~ 5 → 상태 레지스터·다음 상태 → 단계별 저장(입력, 필터, 곱, 적분 후보,
--        제안 출력, 적분 선택, 출력 합) → 출력(duty, busy, done)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity pid_fixed is
   port (
      -- 입력 신호
      clk                : in  std_logic;
      rst                : in  std_logic;                       -- 동기 리셋 ('1' = 리셋)
      start              : in  std_logic;                       -- 계산 시작 (IDLE일 때만 받음)
      reference          : in  std_logic_vector(12 downto 0);   -- 목표 속도 (unsigned, start를 받은 에지에 저장)
      measured           : in  std_logic_vector(12 downto 0);   -- 측정 속도 (unsigned, start를 받은 에지에 저장)
      kp_gain            : in  std_logic_vector(17 downto 0);   -- 비례 이득 (signed Q16)
      ki_gain            : in  std_logic_vector(17 downto 0);   -- 적분 이득 × 샘플 주기 (signed Q16)
      anti_windup_enable : in  std_logic;                       -- '1'이면 포화를 키우는 적분 갱신을 거절

      -- 출력 신호
      busy               : out std_logic;                       -- 계산 중 (에지 A ~ A + 10)
      done               : out std_logic;                       -- 계산 끝 (한 클럭 '1')
      duty               : out std_logic_vector(12 downto 0);   -- PI 출력 (0 ~ 4096, 다음 계산까지 유지)
      integral           : out std_logic_vector(31 downto 0);   -- 적분 상태 (signed, -4096 ~ 4096)
      derivative         : out std_logic_vector(17 downto 0)    -- 측정값 변화의 1/4 필터 (signed, 진단용)
   );
end entity pid_fixed;

architecture rtl of pid_fixed is

   ---------------------------------------------------------
   -- 내부 상수
   ---------------------------------------------------------
   -- 상태 번호 (상태 표는 nextstate_proc 앞)
   constant IDLE               : integer := 0;
   constant FILTER             : integer := 1;
   constant PRODUCTS           : integer := 2;
   constant PRODUCTS_HI        : integer := 3;
   constant PROPOSE_ADD        : integer := 4;
   constant PROPOSE_SUB        : integer := 5;
   constant SELECT_STATE       : integer := 6;
   constant OUTPUT_ADD         : integer := 7;
   constant OUTPUT_SUB         : integer := 8;
   constant CLAMP              : integer := 9;
   constant FINISH             : integer := 10;
   constant GAIN_FRACTION_BITS : natural := 16;   -- 게인 소수부 비트 수 (Q16)

   ---------------------------------------------------------
   -- 내부 신호
   ---------------------------------------------------------
   -- 상태와 이번 계산의 입력 (start를 받은 에지에 저장)
   signal state      : integer range 0 to 15;
   signal next_state : integer range 0 to 15;
   signal error_reg  : signed(17 downto 0);     -- reference - measured (-8191 ~ 8191)
   signal y_hold     : unsigned(12 downto 0);   -- 이번 측정값
   signal y_previous : unsigned(12 downto 0);   -- 지난 계산의 측정값 (FILTER 에지에 저장)

   -- 조합 계산 결과 (아래 *_comb_proc)
   signal proportional_scaled     : signed(35 downto 0);   -- Kp × 오차 / 2^16
   signal integral_step           : signed(35 downto 0);   -- Ki × 오차 / 2^16
   signal integral_low_sum        : unsigned(32 downto 0);
   signal integral_candidate_full : signed(63 downto 0);   -- 이전 적분 + 증가량 (64비트)
   signal filter_value            : signed(63 downto 0);
   signal chosen_integral         : signed(31 downto 0);   -- anti-windup으로 고른 적분

   -- 계산 단계별 저장 값 (저장하는 상태는 상태 표 참조)
   signal p_term             : signed(31 downto 0);
   signal d_term             : signed(31 downto 0);     -- 항상 0
   signal integral_low_reg   : unsigned(32 downto 0);   -- 적분 하위 합. bit 32는 다음 단계 carry
   signal integral_candidate : signed(31 downto 0);     -- ±4096으로 자른 적분 후보
   signal proposed_sum       : signed(31 downto 0);
   signal proposed_value     : signed(31 downto 0);     -- 적분 후보를 쓴 출력 (anti-windup 판단용)
   signal selected_i         : signed(31 downto 0);
   signal output_sum         : signed(31 downto 0);
   signal output_value       : signed(31 downto 0);     -- 자르기 전 출력

begin

   ---------------------------------------------------------
   -- 조합 계산 1 : P항 = Kp × 오차 / 2^16
   -- 18비트 × 18비트 = 36비트 곱. |Kp × 오차| < 2^30이라 2^16으로 나눈 값의 하위 32비트(p_term)에서 잃는 비트가 없다.
   -- shift_right는 산술 이동이라 음수는 -∞ 쪽으로 내림한다 (Verilog 참조와 같다).
   ---------------------------------------------------------
   proportional_term_comb_proc : process (ALL) is

      variable gain_value : signed(17 downto 0);
      variable product    : signed(35 downto 0);

   begin

      gain_value := signed(kp_gain);
      product    := gain_value * error_reg;

      proportional_scaled <= shift_right(product, GAIN_FRACTION_BITS);

   end process proportional_term_comb_proc;

   ---------------------------------------------------------
   -- 조합 계산 2 : 이번 계산의 적분 증가량 = (Ki × Ts) × 오차 / 2^16
   -- ki_gain에는 샘플 주기 Ts가 이미 들어 있다.
   ---------------------------------------------------------
   integral_step_comb_proc : process (ALL) is

      variable gain_value : signed(17 downto 0);
      variable product    : signed(35 downto 0);

   begin

      gain_value := signed(ki_gain);
      product    := gain_value * error_reg;

      integral_step <= shift_right(product, GAIN_FRACTION_BITS);

   end process integral_step_comb_proc;

   ---------------------------------------------------------
   -- 조합 계산 3 : 이전 적분 + 이번 증가량 (64비트, 두 클럭)
   -- PRODUCTS 에지 : 하위 32비트 합과 carry를 integral_low_reg에 저장한다.
   -- PRODUCTS_HI 에지 : 그 carry를 상위 32비트 합에 더해 64비트 후보를 만든다.
   ---------------------------------------------------------
   integral_sum_comb_proc : process (ALL) is

      variable previous_integral : signed(63 downto 0);
      variable increment         : signed(63 downto 0);
      variable previous_low      : unsigned(32 downto 0);
      variable increment_low     : unsigned(32 downto 0);
      variable previous_high     : unsigned(31 downto 0);
      variable increment_high    : unsigned(31 downto 0);
      variable carry_from_low    : unsigned(31 downto 0);
      variable high_word_sum     : unsigned(31 downto 0);

   begin

      -- signed 확장 : 음수의 부호를 유지하며 64비트로 넓힌다.
      previous_integral := resize(signed(integral), 64);
      increment         := resize(integral_step, 64);

      -- 하위 워드는 unsigned로 더해야 bit 32의 carry를 얻을 수 있다.
      previous_low     := '0' & unsigned(previous_integral(31 downto 0));
      increment_low    := '0' & unsigned(increment(31 downto 0));
      integral_low_sum <= previous_low + increment_low;

      -- 이전 클럭에 저장한 하위 합의 carry를 상위 워드에 더한다.
      previous_high     := unsigned(previous_integral(63 downto 32));
      increment_high    := unsigned(increment(63 downto 32));
      carry_from_low    := (others => '0');
      carry_from_low(0) := integral_low_reg(32);

      high_word_sum := previous_high + increment_high;
      high_word_sum := high_word_sum + carry_from_low;

      integral_candidate_full <= signed(high_word_sum & integral_low_reg(31 downto 0));

   end process integral_sum_comb_proc;

   ---------------------------------------------------------
   -- 조합 계산 4 : 측정값 변화의 저역 통과 필터
   -- 새 필터값 = ⌊(3 × 이전 필터값 + 이번 측정값 - 지난 측정값) / 4⌋
   -- 측정값 변화가 ±8191 안이라 |필터값| ≤ 8191이고 derivative 18비트에서 잃는 비트가 없다.
   -- derivative는 진단 출력이며 제어 계산의 d_term은 0이다.
   ---------------------------------------------------------
   measurement_filter_comb_proc : process (ALL) is

      variable previous_filter      : signed(17 downto 0);
      variable weighted_history     : signed(20 downto 0);
      variable current_measurement  : signed(13 downto 0);
      variable previous_measurement : signed(13 downto 0);
      variable measurement_change   : signed(63 downto 0);
      variable filter_sum           : signed(63 downto 0);

   begin

      previous_filter  := signed(derivative);
      weighted_history := previous_filter * to_signed(3, 3);

      -- 측정값은 unsigned이므로 앞에 0을 붙인 뒤 signed로 해석한다.
      current_measurement  := signed('0' & y_hold);
      previous_measurement := signed('0' & y_previous);
      measurement_change   := resize(current_measurement, 64) - resize(previous_measurement, 64);

      filter_sum   := resize(weighted_history, 64) + measurement_change;
      filter_value <= shift_right(filter_sum, 2);

   end process measurement_filter_comb_proc;

   ---------------------------------------------------------
   -- 조합 계산 5 : anti-windup 적분 선택
   -- 출력이 범위(0 ~ 4096) 밖인데 오차가 같은 쪽으로 더 밀면 적분 갱신을 거절하고 이전 적분을 고른다.
   ---------------------------------------------------------
   anti_windup_select_comb_proc : process (ALL) is
   begin

      chosen_integral <= integral_candidate;

      if (anti_windup_enable = '1') then
         if (proposed_value > 4096) then
            -- 최대 출력 초과 + 양의 오차 : 더 증가시키지 않는다.
            if (error_reg > 0) then
               chosen_integral <= signed(integral);
            end if;
         elsif (proposed_value < 0) then
            -- 최소 출력 미만 + 음의 오차 : 더 감소시키지 않는다.
            if (error_reg < 0) then
               chosen_integral <= signed(integral);
            end if;
         end if;
      end if;

   end process anti_windup_select_comb_proc;

   ---------------------------------------------------------
   -- 제어 경로 : 상태 레지스터와 다음 상태
   ---------------------------------------------------------
   -- 상태 표 (한 상태 = 한 클럭, start를 받은 에지 = A, 저장은 그 상태의 끝 에지)
   --   상태           다음 상태          그 에지에 저장하는 것
   --   IDLE           start면 FILTER     error_reg, y_hold, busy = '1'                      (A)
   --   FILTER         PRODUCTS           derivative, y_previous                             (A + 1)
   --   PRODUCTS       PRODUCTS_HI        p_term, d_term = 0, 적분 하위 합과 carry           (A + 2)
   --   PRODUCTS_HI    PROPOSE_ADD        적분 후보 (±4096으로 자름)                         (A + 3)
   --   PROPOSE_ADD    PROPOSE_SUB        proposed_sum = p_term + 적분 후보                  (A + 4)
   --   PROPOSE_SUB    SELECT_STATE       proposed_value = proposed_sum - d_term             (A + 5)
   --   SELECT_STATE   OUTPUT_ADD         integral, selected_i (anti-windup 선택)            (A + 6)
   --   OUTPUT_ADD     OUTPUT_SUB         output_sum = p_term + selected_i                   (A + 7)
   --   OUTPUT_SUB     CLAMP              output_value = output_sum - d_term                 (A + 8)
   --   CLAMP          FINISH             duty (0 ~ 4096으로 자름)                           (A + 9)
   --   FINISH         IDLE               busy = '0', done = '1'                             (A + 10)
   --   그 밖          IDLE               busy = '0', duty = 0
   clocked_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            state <= IDLE;
         else
            state <= next_state;
         end if;
      end if;

   end process clocked_proc;

   nextstate_proc : process (ALL) is
   begin

      next_state <= state;

      case state is

         when IDLE =>

            if (start = '1') then
               next_state <= FILTER;
            end if;

         when FILTER =>

            next_state <= PRODUCTS;

         when PRODUCTS =>

            next_state <= PRODUCTS_HI;

         when PRODUCTS_HI =>

            next_state <= PROPOSE_ADD;

         when PROPOSE_ADD =>

            next_state <= PROPOSE_SUB;

         when PROPOSE_SUB =>

            next_state <= SELECT_STATE;

         when SELECT_STATE =>

            next_state <= OUTPUT_ADD;

         when OUTPUT_ADD =>

            next_state <= OUTPUT_SUB;

         when OUTPUT_SUB =>

            next_state <= CLAMP;

         when CLAMP =>

            next_state <= FINISH;

         when FINISH =>

            next_state <= IDLE;

         when others =>

            next_state <= IDLE;

      end case;

   end process nextstate_proc;

   ---------------------------------------------------------
   -- 데이터 경로 : 단계별 저장 (순차, 모두 rst 우선)
   ---------------------------------------------------------
   -- IDLE에서 start를 받은 에지에 오차와 측정값을 저장한다.
   sample_input_proc : process (clk) is

      variable reference_value : signed(13 downto 0);
      variable measured_value  : signed(13 downto 0);

   begin

      if rising_edge(clk) then
         if (rst = '1') then
            error_reg <= (others => '0');
            y_hold    <= (others => '0');
         elsif (state = IDLE and start = '1') then
            -- reference/measured의 최상위 비트가 부호로 해석되지 않게 0을 붙인다.
            reference_value := signed('0' & reference);
            measured_value  := signed('0' & measured);
            error_reg       <= resize(reference_value, 18) - resize(measured_value, 18);
            y_hold          <= unsigned(measured);
         end if;
      end if;

   end process sample_input_proc;

   -- FILTER 에지 : 측정값 변화의 1/4 필터를 derivative에 저장하고 이번 측정값을 다음 계산용으로 남긴다.
   derivative_filter_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            derivative <= (others => '0');
            y_previous <= (others => '0');
         elsif (state = FILTER) then
            derivative <= std_logic_vector(filter_value(17 downto 0));
            y_previous <= y_hold;
         end if;
      end if;

   end process derivative_filter_proc;

   -- PRODUCTS 에지 : P항, D항(0), 적분 하위 합과 carry
   multiply_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            p_term           <= (others => '0');
            d_term           <= (others => '0');
            integral_low_reg <= (others => '0');
         elsif (state = PRODUCTS) then
            p_term           <= proportional_scaled(31 downto 0);
            d_term           <= (others => '0');
            integral_low_reg <= integral_low_sum;
         end if;
      end if;

   end process multiply_proc;

   -- PRODUCTS_HI 에지 : 64비트 적분 후보를 ±4096으로 잘라 저장한다.
   integral_candidate_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            integral_candidate <= (others => '0');
         elsif (state = PRODUCTS_HI) then
            if (integral_candidate_full > 4096) then
               integral_candidate <= to_signed(4096, 32);
            elsif (integral_candidate_full < -4096) then
               integral_candidate <= to_signed(-4096, 32);
            else
               integral_candidate <= integral_candidate_full(31 downto 0);
            end if;
         end if;
      end if;

   end process integral_candidate_proc;

   -- PROPOSE_ADD·PROPOSE_SUB 에지 : 적분 후보를 쓴 출력 (anti-windup 판단용)
   proposed_output_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            proposed_sum   <= (others => '0');
            proposed_value <= (others => '0');
         elsif (state = PROPOSE_ADD) then
            proposed_sum <= p_term + integral_candidate;
         elsif (state = PROPOSE_SUB) then
            proposed_value <= proposed_sum - d_term;
         end if;
      end if;

   end process proposed_output_proc;

   -- SELECT_STATE 에지 : anti-windup으로 고른 적분을 integral에 반영한다.
   integral_update_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            integral   <= (others => '0');
            selected_i <= (others => '0');
         elsif (state = SELECT_STATE) then
            integral   <= std_logic_vector(chosen_integral);
            selected_i <= chosen_integral;
         end if;
      end if;

   end process integral_update_proc;

   -- OUTPUT_ADD·OUTPUT_SUB 에지 : 고른 적분으로 P + I - D
   output_pipeline_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            output_sum   <= (others => '0');
            output_value <= (others => '0');
         elsif (state = OUTPUT_ADD) then
            output_sum <= p_term + selected_i;
         elsif (state = OUTPUT_SUB) then
            output_value <= output_sum - d_term;
         end if;
      end if;

   end process output_pipeline_proc;

   ---------------------------------------------------------
   -- 출력 처리 : duty, busy, done (순차)
   ---------------------------------------------------------
   -- IDLE에서 start를 받은 에지에 busy = '1', CLAMP 에지에 duty, FINISH 에지에 busy = '0'과 done = '1'.
   -- done은 기본 '0'이다 (마지막 대입이 이김).
   duty_output_proc : process (clk) is
   begin

      if rising_edge(clk) then
         done <= '0';
         if (rst = '1') then
            busy <= '0';
            duty <= (others => '0');
         else

            case state is

               when IDLE =>

                  if (start = '1') then
                     busy <= '1';
                  end if;

               when CLAMP =>

                  if (output_value > 4096) then
                     duty <= std_logic_vector(to_unsigned(4096, 13));
                  elsif (output_value < 0) then
                     duty <= (others => '0');
                  else
                     duty <= std_logic_vector(output_value(12 downto 0));
                  end if;

               when FINISH =>

                  busy <= '0';
                  done <= '1';

               when FILTER | PRODUCTS | PRODUCTS_HI | PROPOSE_ADD | PROPOSE_SUB |
                    SELECT_STATE | OUTPUT_ADD | OUTPUT_SUB =>

                  null;

               when others =>

                  busy <= '0';
                  duty <= (others => '0');

            end case;

         end if;
      end if;

   end process duty_output_proc;

end architecture rtl;
