------------------------------------------------------------
-- encoder_speed_hybrid : 엔코더 A 채널 속도 추정
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 목적 : 엔코더 A 펄스로 속도를 구한다. 저속은 펄스 주기의 역수, 고속은 샘플 창 안의 펄스 수를 쓴다.
-- 단위 : 4096 = 최대 속도 (샘플 창 하나에 COUNTS_FULL_SCALE 펄스). 출력은 0 ~ 4096.
-- 구조 : encoder_a → 2단 동기화 → pulse → 저속 경로 (펄스 주기 → 나눗셈기 → 1/4 필터 → period_speed)
--                                      → 고속 경로 (샘플 창 펄스 수 → Q12 곱)
--        sample_tick 클럭에 두 경로의 값을 저장하고(1단계), 다음 클럭에 창 펄스 수의 두 문턱으로 하나를 골라
--        speed로 낸다(2단계). 두 문턱 사이에서는 직전 선택을 유지한다.
-- 클럭 : clk 하나. encoder_a만 비동기 입력이다.
-- 지연 : encoder_a를 '1'로 표본한 에지 S → 에지 S + 1에 pulse 생성, 에지 S + 2에 다른 순차 논리가 받는다.
--        실제 입력의 관측 지연과 준안정은 encoder_sync_proc에 적었다.
--        sample_tick 에지 T → 에지 T + 1에 speed, speed_valid (speed_output_proc).
--        저속 값은 pulse를 받은 에지 E → 에지 E + 34에 period_speed로 반영된다 (예외는 period_speed_proc).
-- 알려진 동작 :
--        tick이 연속 두 클럭이면 두 번째 tick의 2단계는 없다 (speed_snapshot_proc).
--        펄스 간격이 2^32클럭 이상이면 측정 주기가 0으로 넘쳐 나눗셈 몫이 최댓값(속도 4096)이 된다.
-- 근거 : DESIGN.md의 하이브리드 속도 추정 계약
-- 기준 : SystemVerilog판 fourier/rtl/motor/encoder_speed_hybrid.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_encoder_speed_hybrid_equivalence).
-- 구성 : generic·port → 상수 → 신호 → 조합 논리(펄스, 고속 곱, 4096 제한) → 나눗셈기 → 입력 동기화
--        → 데이터 경로(저속 주기, 고속 창, 나눗셈 요청, 저속 필터) → 제어 경로(1단계) → 출력(2단계)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

------------------------------------------------------------
-- generic과 입출력 포트
------------------------------------------------------------
entity encoder_speed_hybrid is
   generic (
      CLK_HZ               : integer := 100000000;   -- 클럭 주파수 (Hz)
      SAMPLE_HZ            : integer := 100;         -- sample_tick 주파수 (Hz)
      COUNTS_FULL_SCALE    : integer := 18;          -- 이 창 펄스 수 = 4096
      HIGH_COUNT_THRESHOLD : integer := 14;          -- 창 펄스 수 이상 → 고속
      LOW_COUNT_THRESHOLD  : integer := 10;          -- 창 펄스 수 이하 → 저속
      TIMEOUT_MS           : integer := 100          -- 펄스 없음 시간 초과 (ms)
   );
   port (
      -- 입력 신호
      clk         : in  std_logic;
      rst         : in  std_logic;                       -- 동기 리셋 ('1' = 리셋)
      sample_tick : in  std_logic;                       -- 속도 갱신 tick (한 클럭 '1')
      encoder_a   : in  std_logic;                       -- 엔코더 A 채널 (비동기, 안에서 2단 동기화)

      -- 출력 신호
      speed       : out std_logic_vector(12 downto 0);   -- 속도 0 ~ 4096. speed_valid 클럭에 바뀌고 rst면 0
      pulse       : out std_logic;                       -- 동기화된 A의 상승 (한 클럭 '1')
      speed_valid : out std_logic                        -- speed를 새로 계산한 클럭 (한 클럭 '1', rst 때는 '0')
   );
end entity encoder_speed_hybrid;

architecture rtl of encoder_speed_hybrid is

   ---------------------------------------------------------
   -- 내부 상수
   ---------------------------------------------------------
   -- RECIP_Q12      : 고속 경로 역수 2^24 / COUNTS_FULL_SCALE (반올림한 정수)
   --                  (N × RECIP_Q12) >> 12 ≈ (N × 4096) / COUNTS_FULL_SCALE
   -- SPEED_PRODUCT  : 4096 × CLK_HZ (64비트)
   -- SPEED_NUM_64   : 저속 경로 분자 SPEED_PRODUCT / (COUNTS_FULL_SCALE × SAMPLE_HZ) (기본값 227,555,555)
   --                  나눗셈기에는 아래 32비트만 넘긴다.
   -- TIMEOUT_CLOCKS : 시간 초과 클럭 수 (CLK_HZ / 1000) × TIMEOUT_MS (기본값 10,000,000 = 100 ms)
   -- generic 조건 : 어기면 값이 잘리며 이를 검사하는 assert는 없다.
   --   COUNTS_FULL_SCALE 1 ~ 8191                      : 창 펄스 수와 곱셈 입력이 13비트다.
   --   CLK_HZ / (COUNTS_FULL_SCALE × SAMPLE_HZ) < 2^20 : SPEED_NUM_64 < 2^32 (기본값 약 55,556)
   constant RECIP_Q12            : integer               :=
      (16777216 + COUNTS_FULL_SCALE / 2) / COUNTS_FULL_SCALE;
   constant SPEED_PRODUCT        : unsigned(63 downto 0) :=
      to_unsigned(4096, 32) * to_unsigned(CLK_HZ, 32);
   constant SPEED_NUM_64         : unsigned(63 downto 0) :=
      SPEED_PRODUCT / to_unsigned(COUNTS_FULL_SCALE * SAMPLE_HZ, 64);
   constant TIMEOUT_CLOCKS       : integer               :=
      (CLK_HZ / 1000) * TIMEOUT_MS;

   ---------------------------------------------------------
   -- 내부 신호
   ---------------------------------------------------------
   -- 입력 동기화 : async_reg로 동기화 플립플롭임을 표시한다.
   signal sync_reg               : std_logic_vector(1 downto 0);    -- encoder_a 동기화 2단
   attribute async_reg           : string;
   attribute async_reg of sync_reg : signal is "TRUE";

   -- 펄스와 저속 경로
   signal previous               : std_logic;                       -- 지난 클럭의 sync_reg(1)
   signal have_edge              : std_logic;                       -- 리셋 뒤 펄스를 하나 이상 받음
   signal period_count           : unsigned(31 downto 0);           -- 마지막 펄스 뒤 클럭 수 (최댓값에서 멈춤)
   signal period_divisor         : unsigned(31 downto 0);           -- 나눗셈기에 넘긴 측정 주기 P
   signal divider_start          : std_logic;                       -- 한 클럭 '1'
   signal divider_busy           : std_logic;
   signal divider_done           : std_logic;                       -- 몫이 바뀐 클럭 (한 클럭 '1')
   signal divider_quotient       : std_logic_vector(31 downto 0);   -- 다음 done까지 유지
   signal reciprocal_speed       : unsigned(12 downto 0);           -- 몫을 4096에서 자른 값 (필터 목표)
   signal period_valid           : std_logic;                       -- 저속 값이 있음 (첫 몫에 '1', 시간 초과면 '0')
   signal period_speed           : unsigned(12 downto 0);           -- 1/4 필터를 거친 저속 값 0 ~ 4096

   -- 고속 경로
   signal window_count           : unsigned(31 downto 0);           -- 이번 창 펄스 수 (이번 클럭 펄스 제외)
   signal window_total           : unsigned(32 downto 0);           -- 이번 클럭 펄스까지 더한 창 펄스 수
   signal bounded_count          : unsigned(12 downto 0);           -- 읽는 곳 없음 (docs/VHDL_FOLLOWUPS.md)
   signal window_product         : unsigned(33 downto 0);           -- min(window_total, COUNTS_FULL_SCALE) × RECIP_Q12
   signal high_speed_mode        : std_logic;                       -- 지난 2단계 선택이 고속

   -- 1단계 저장 값 : sample_tick 클럭에 이름에서 _snap, _reg를 뺀 신호를 저장한다.
   signal window_total_snap      : unsigned(32 downto 0);
   signal window_product_reg     : unsigned(33 downto 0);
   signal period_valid_snap      : std_logic;
   signal period_timeout_snap    : std_logic;                       -- period_count ≥ TIMEOUT_CLOCKS − 1을 저장
   signal high_speed_mode_snap   : std_logic;
   signal period_speed_snap      : unsigned(12 downto 0);
   signal speed_calc_pending     : std_logic;                       -- '1'이면 다음 에지에 2단계 (한 클럭)
   signal window_speed_pipelined : unsigned(12 downto 0);           -- 저장 값으로 계산한 고속 값 0 ~ 4096 (조합)

begin

   ---------------------------------------------------------
   -- 조합 논리 : 펄스 검출
   -- pulse : sync_reg(1)이 '1'이고 previous가 '0' (상승 에지, 한 클럭)
   ---------------------------------------------------------
   pulse <= sync_reg(1) and not previous;

   ---------------------------------------------------------
   -- 조합 논리 : 창 펄스 수와 고속 곱 (고속 경로)
   -- window_total   : window_count + 이번 클럭 펄스 (tick과 같은 클럭의 펄스도 그 창에 넣음)
   -- window_product : 1단계에서 window_product_reg로 저장한다.
   --                  13 × 32 = 45비트 곱을 34비트로 줄인다. COUNTS_FULL_SCALE이 1 ~ 8191이면
   --                  곱 ≤ 2^24 + COUNTS_FULL_SCALE / 2 < 2^25라 잃는 비트가 없다.
   ---------------------------------------------------------
   window_speed_comb_proc : process (all) is

      variable total_count   : unsigned(32 downto 0);
      variable limited_count : unsigned(12 downto 0);
      variable count_product : unsigned(44 downto 0);

   begin

      total_count := '0' & window_count;

      if (pulse = '1') then
         total_count := total_count + 1;
      end if;

      if (total_count >= COUNTS_FULL_SCALE) then
         limited_count := to_unsigned(COUNTS_FULL_SCALE, 13);
      else
         limited_count := total_count(12 downto 0);
      end if;

      count_product  := limited_count * to_unsigned(RECIP_Q12, 32);
      window_total   <= total_count;
      bounded_count  <= limited_count;
      window_product <= resize(count_product, 34);

   end process window_speed_comb_proc;

   ---------------------------------------------------------
   -- 조합 논리 : 4096 제한 (고속 경로 2단계 값, 저속 경로 필터 목표)
   -- window_speed_pipelined : 저장한 창 펄스 수 ≥ COUNTS_FULL_SCALE면 4096,
   --                          아니면 저장한 곱 >> 12 (window_product_reg(24 downto 12))
   -- reciprocal_speed       : 나눗셈 몫 ≥ 4096이면 4096, 아니면 몫의 아래 13비트
   ---------------------------------------------------------
   speed_limit_comb_proc : process (all) is

      variable quotient_value : unsigned(31 downto 0);

   begin

      if (window_total_snap >= COUNTS_FULL_SCALE) then
         window_speed_pipelined <= to_unsigned(4096, 13);
      else
         window_speed_pipelined <= window_product_reg(24 downto 12);
      end if;

      quotient_value := unsigned(divider_quotient);

      if (quotient_value >= 4096) then
         reciprocal_speed <= to_unsigned(4096, 13);
      else
         reciprocal_speed <= quotient_value(12 downto 0);
      end if;

   end process speed_limit_comb_proc;

   ---------------------------------------------------------
   -- 하위 모듈 : 나눗셈기 (SPEED_NUM_64(31 downto 0) / period_divisor, WIDTH 기본값 32)
   -- start를 받은 에지에 busy '1', 그 뒤 32번째 에지에 몫이 바뀌고 done이 한 클럭 '1'이다. busy 중 start는 무시한다.
   -- 나누는 수가 0이면 start를 받은 에지에 몫을 모두 '1'로 하고 done을 낸다. rst면 진행 중인 나눗셈을 버린다.
   ---------------------------------------------------------
   U_DIVIDER : entity work.unsigned_divider(rtl)
      port map (
         -- 입력 신호
         clk      => clk,
         rst      => rst,
         start    => divider_start,
         dividend => std_logic_vector(SPEED_NUM_64(31 downto 0)),
         divisor  => std_logic_vector(period_divisor),

         -- 출력 신호
         busy     => divider_busy,
         done     => divider_done,
         quotient => divider_quotient
      );

   ---------------------------------------------------------
   -- 순차 논리 : A 입력 동기화
   -- 동기 리셋 우선. encoder_a → sync_reg(0) → sync_reg(1) → previous
   -- 클럭별 동작 (sync_reg(0)이 encoder_a를 '1'로 표본한 에지를 S라 한다) :
   --   에지 S     : sync_reg(0) = '1'
   --   에지 S + 1 : sync_reg(1) = '1' → pulse = '1' (조합, 한 클럭 동안)
   --   에지 S + 2 : 다른 순차 논리가 pulse를 받는다. previous = '1'이 되어 pulse = '0'
   -- 실제 비동기 입력 : 셋업·홀드를 지키면 S는 A 상승 뒤 첫 에지이고 A 상승 → pulse '1'은 1클럭 초과 2클럭 이하다.
   -- 상승이 에지 가까이 오면 sync_reg(0)이 준안정이 될 수 있고, 이때 S와 관측 지연은 정해지지 않는다.
   -- 2단 동기화는 준안정이 sync_reg(1) 뒤로 퍼질 확률을 낮추는 구조이며, 준안정이 풀리는 시간의 상한은 보장하지 않는다.
   ---------------------------------------------------------
   encoder_sync_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            sync_reg <= (others => '0');
            previous <= '0';
         else
            sync_reg <= sync_reg(0) & encoder_a;
            previous <= sync_reg(1);
         end if;
      end if;

   end process encoder_sync_proc;

   ---------------------------------------------------------
   -- 데이터 경로 (저속) : 마지막 펄스 뒤 클럭 수
   -- 우선순위 : rst → pulse(0으로, have_edge '1') → 증가 (have_edge = '1'이고 최댓값이 아닐 때)
   ---------------------------------------------------------
   period_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            period_count <= (others => '0');
            have_edge    <= '0';
         else
            if (have_edge = '1' and period_count /= x"FFFFFFFF") then
               period_count <= period_count + 1;
            end if;
            if (pulse = '1') then
               period_count <= (others => '0');
               have_edge    <= '1';
            end if;
         end if;
      end if;

   end process period_count_proc;

   ---------------------------------------------------------
   -- 데이터 경로 (고속) : 창 펄스 수
   -- 우선순위 : rst → sample_tick(0으로) → 증가 (pulse = '1'이고 최댓값이 아닐 때)
   -- tick 클럭의 펄스는 여기서 지워지지만 window_total로 그 창에 들어간다.
   ---------------------------------------------------------
   window_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            window_count <= (others => '0');
         else
            if (pulse = '1' and window_count /= x"FFFFFFFF") then
               window_count <= window_count + 1;
            end if;
            if (sample_tick = '1') then
               window_count <= (others => '0');
            end if;
         end if;
      end if;

   end process window_count_proc;

   ---------------------------------------------------------
   -- 데이터 경로 (저속) : 나눗셈 요청
   -- 둘째 펄스부터, 나눗셈기가 쉬고 있으면 측정 주기 P = period_count + 1로 나눗셈을 요청한다.
   -- 나눗셈 중에 온 펄스는 건너뛴다. divider_start는 요청한 에지 뒤 한 클럭만 '1'이다.
   -- P는 32비트라 period_count가 최댓값이면 0이 된다 (머리말의 알려진 동작).
   ---------------------------------------------------------
   divider_request_proc : process (clk) is
   begin

      if rising_edge(clk) then
         divider_start <= '0';
         if (rst = '1') then
            period_divisor <= to_unsigned(1, 32);
         elsif (pulse = '1' and have_edge = '1' and divider_busy = '0') then
            period_divisor <= period_count + 1;
            divider_start  <= '1';
         end if;
      end if;

   end process divider_request_proc;

   ---------------------------------------------------------
   -- 데이터 경로 (저속) : 저속 값과 1/4 필터
   -- divider_done 클럭 : 첫 값(period_valid '0')은 reciprocal_speed 그대로,
   --                     이후는 앞 값 ± ((|목표 − 앞 값| + 2) >> 2) (32비트로 계산, 증분 ≤ 1024)
   -- 시간 초과 : have_edge = '1'이고 period_count ≥ TIMEOUT_CLOCKS − 1이면 0, period_valid '0'
   --             (pulse를 받은 에지 E 뒤 에지 E + TIMEOUT_CLOCKS부터)
   -- 우선순위 : rst → 시간 초과 → divider_done (같은 클럭이면 뒤에 쓴 시간 초과가 이긴다)
   -- 시점표 : 요청이 받아들여진 경우 (둘째 펄스부터, 나눗셈기가 쉬고 있음, P ≠ 0)
   --          에지 E      : pulse를 받아 나눗셈 요청 (divider_start '1')
   --          에지 E + 1  : 나눗셈기가 start를 받음 (divider_busy '1')
   --          에지 E + 33 : 몫 생성 (divider_quotient 바뀜, divider_done '1')
   --          에지 E + 34 : period_speed에 반영
   -- 예외 : 에지 E ~ E + 34에 rst가 있으면 반영 없이 리셋 값(0)이 된다 (나눗셈기도 리셋).
   --        반영 에지에 시간 초과 조건이 참이면 0이 이긴다. 그사이 펄스가 없으면 그 에지의 period_count는 33이라
   --        TIMEOUT_CLOCKS ≤ 34일 때만 일어난다.
   --        P = 0이면 에지 E + 1에 몫(모두 '1')과 done, E + 2에 반영한다 (RTL에서 유도, 2^32클럭 간격이라 시뮬레이션 안 함).
   ---------------------------------------------------------
   period_speed_proc : process (clk) is

      variable delta          : unsigned(31 downto 0);
      variable previous_speed : unsigned(31 downto 0);
      variable new_speed      : unsigned(31 downto 0);
      variable difference     : unsigned(31 downto 0);

   begin

      if rising_edge(clk) then
         if (rst = '1') then
            period_valid <= '0';
            period_speed <= (others => '0');
         else
            if (divider_done = '1') then
               if (period_valid = '0') then
                  period_speed <= reciprocal_speed;
               elsif (reciprocal_speed >= period_speed) then
                  previous_speed := resize(period_speed, 32);
                  new_speed      := resize(reciprocal_speed, 32);
                  difference     := new_speed - previous_speed + 2;
                  delta          := shift_right(difference, 2);
                  period_speed   <= period_speed + resize(delta, 13);
               else
                  previous_speed := resize(period_speed, 32);
                  new_speed      := resize(reciprocal_speed, 32);
                  difference     := previous_speed - new_speed + 2;
                  delta          := shift_right(difference, 2);
                  period_speed   <= period_speed - resize(delta, 13);
               end if;
               period_valid <= '1';
            end if;
            if (have_edge = '1' and period_count >= TIMEOUT_CLOCKS - 1) then
               period_valid <= '0';
               period_speed <= (others => '0');
            end if;
         end if;
      end if;

   end process period_speed_proc;

   ---------------------------------------------------------
   -- 제어 경로 : 1단계 저장
   -- sample_tick 클럭에 2단계 판단에 쓸 값을 모두 저장하고 speed_calc_pending을 '1'로 한다.
   -- 우선순위 : rst → pending 해제 → tick. pending은 한 클럭만 '1'이다.
   -- tick이 연속 두 클럭이면 둘째 tick 클럭에 뒤에 쓴 '0'이 이겨 둘째 tick의 2단계는 없다.
   ---------------------------------------------------------
   speed_snapshot_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            window_product_reg   <= (others => '0');
            window_total_snap    <= (others => '0');
            period_valid_snap    <= '0';
            period_timeout_snap  <= '0';
            high_speed_mode_snap <= '0';
            period_speed_snap    <= (others => '0');
            speed_calc_pending   <= '0';
         else
            if (sample_tick = '1') then
               window_total_snap    <= window_total;
               period_valid_snap    <= period_valid;
               period_timeout_snap  <= bit_if(period_count >= TIMEOUT_CLOCKS - 1);
               high_speed_mode_snap <= high_speed_mode;
               period_speed_snap    <= period_speed;
               window_product_reg   <= window_product;
               speed_calc_pending   <= '1';
            end if;
            if (speed_calc_pending = '1') then
               speed_calc_pending <= '0';
            end if;
         end if;
      end if;

   end process speed_snapshot_proc;

   ---------------------------------------------------------
   -- 출력 처리 : 2단계 속도 선택
   -- pending 클럭에 저장 값으로 속도를 고르고 speed_valid를 한 클럭 '1'로 한다 (tick 에지 T → 에지 T + 1).
   -- rst면 speed 0, high_speed_mode '0'이고 speed_valid는 '0'이다.
   -- 선택 순서 : 저속 값 없음 또는 시간 초과        → 0
   --             창 펄스 수 ≥ HIGH_COUNT_THRESHOLD → 고속 (high_speed_mode '1')
   --             창 펄스 수 ≤ LOW_COUNT_THRESHOLD  → 저속 (high_speed_mode '0')
   --             그 사이                           → 직전 선택 유지
   ---------------------------------------------------------
   speed_output_proc : process (clk) is
   begin

      if rising_edge(clk) then
         speed_valid <= '0';
         if (rst = '1') then
            speed           <= (others => '0');
            high_speed_mode <= '0';
         elsif (speed_calc_pending = '1') then
            if (period_valid_snap = '0' or period_timeout_snap = '1') then
               speed           <= (others => '0');
               high_speed_mode <= '0';
            elsif (window_total_snap >= HIGH_COUNT_THRESHOLD) then
               speed           <= std_logic_vector(window_speed_pipelined);
               high_speed_mode <= '1';
            elsif (window_total_snap <= LOW_COUNT_THRESHOLD) then
               speed           <= std_logic_vector(period_speed_snap);
               high_speed_mode <= '0';
            elsif (high_speed_mode_snap = '1') then
               speed <= std_logic_vector(window_speed_pipelined);
            else
               speed <= std_logic_vector(period_speed_snap);
            end if;
            speed_valid <= '1';
         end if;
      end if;

   end process speed_output_proc;

end architecture rtl;
