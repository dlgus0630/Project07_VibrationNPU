------------------------------------------------------------
-- encoder_quadrature : A/B 직교 엔코더의 방향, 위치, 오류 감시
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 구조 : encoder_a·b → 2단 동기화 → 위상 변화 판정(이전 위상 state와 비교) → 방향, 위치 ±1 → 오류 기록
-- 위상 : 표기는 A·B 순서. 정방향 00 → 10 → 11 → 01 → 00, 역방향은 그 반대다.
--        두 비트가 함께 바뀌면 불법 전이다.
-- 클럭 : clk 하나. encoder_a·b는 비동기 입력이다.
-- 지연 : sync 첫 단이 새 위상을 표본한 에지 S → 에지 S + 2에 state, direction, position, 오류가 바뀐다.
--        실제 입력의 관측 지연과 준안정은 encoder_sync_proc에 적었다.
--        구동 중(enabled = '1', duty ≠ 0) 이동이 없으면 구동을 받은 첫 에지 D부터 세어
--        에지 D + TIMEOUT_CLOCKS - 1에 timeout_fault = '1'이다.
-- 알려진 동작 : rst 뒤 이전 위상은 00이다. 그래서 rst 해제 때 실제 위상이 11이면 첫 판정이 불법 전이
--        (illegal_transition_count + 1)가 되고, 01·10이면 ±1 이동으로 센다.
-- 사용 : fourier_motor_struct의 U_QUADRATURE (CLK_HZ만 넘기므로 TIMEOUT_MS는 기본값 200)
-- 기준 : SystemVerilog판 fourier/rtl/motor/encoder_quadrature.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_encoder_quadrature_equivalence).
-- 구성 : generic·port → 상수·신호 → 조합 논리(위상 판정, 위치 ±1) → 입력 동기화
--        → 제어 경로(이전 위상, 시간 초과 카운터) → 출력(방향, 위치, 오류)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

entity encoder_quadrature is
   generic (
      CLK_HZ     : integer := 100000000;   -- 클럭 주파수 (Hz)
      TIMEOUT_MS : integer := 200          -- 구동 중 무이동 시간 초과 (ms)
   );
   port (
      -- 입력 신호
      clk                      : in  std_logic;
      rst                      : in  std_logic;                       -- 동기 리셋 ('1' = 리셋)
      clear                    : in  std_logic;                       -- '1'이면 오류 상태를 지운다 (횟수는 유지)
      enabled                  : in  std_logic;                       -- 구동 허가 (시간 초과 감시 조건)
      duty                     : in  std_logic_vector(12 downto 0);   -- 구동 duty (0이면 시간 초과 감시 안 함)
      encoder_a                : in  std_logic;                       -- A 채널 (비동기)
      encoder_b                : in  std_logic;                       -- B 채널 (비동기)
      position_wr_en           : in  std_logic;                       -- '1'이면 position에 position_wr_value를 쓴다
      position_wr_value        : in  std_logic_vector(31 downto 0);

      -- 출력 신호
      direction                : out std_logic;                       -- 마지막 유효 이동 ('0' 정방향, '1' 역방향)
      position                 : out std_logic_vector(31 downto 0);   -- signed 위치 (넘치면 wrap)
      illegal_transition_fault : out std_logic;                       -- 불법 전이 있음 (clear·rst로 '0')
      illegal_transition_count : out std_logic_vector(15 downto 0);   -- 불법 전이 횟수 (65535에서 멈춤, rst로만 0)
      timeout_fault            : out std_logic;                       -- 구동 중 무이동 시간 초과 (clear·rst로 '0')
      overflow_fault           : out std_logic                        -- 위치 wrap 있음 (clear·rst로 '0')
   );
end entity encoder_quadrature;

architecture rtl of encoder_quadrature is

   ---------------------------------------------------------
   -- 내부 상수
   ---------------------------------------------------------
   -- 기본값 100,000 × 200 = 20,000,000클럭 (0.2초). integer 범위(< 2^31) 안이어야 하며 검사하는 assert는 없다.
   constant TIMEOUT_CLOCKS : integer := (CLK_HZ / 1000) * TIMEOUT_MS;

   ---------------------------------------------------------
   -- 내부 신호
   ---------------------------------------------------------
   -- 입력 동기화 ((0) 첫 단, (1) 둘째 단)
   signal a_sync         : std_logic_vector(1 downto 0);
   signal b_sync         : std_logic_vector(1 downto 0);
   attribute async_reg : string;
   attribute async_reg of a_sync, b_sync : signal is "TRUE";

   -- 위상 판정
   signal state          : std_logic_vector(1 downto 0);   -- 마지막으로 바뀐 위상 (A·B)
   signal state_now      : std_logic_vector(1 downto 0);   -- 동기화된 지금 위상
   signal moved          : std_logic;                      -- state_now ≠ state
   signal valid_forward  : std_logic;
   signal valid_backward : std_logic;

   -- 위치 ±1과 wrap 검출
   signal position_fwd   : signed(31 downto 0);
   signal position_bwd   : signed(31 downto 0);
   signal overflow_fwd   : std_logic;                      -- position = 2^31 - 1에서 +1
   signal overflow_bwd   : std_logic;                      -- position = -2^31에서 -1

   -- 시간 초과
   signal timeout_count  : unsigned(31 downto 0);          -- 구동 중 무이동 클럭 수 (TIMEOUT_CLOCKS - 1에서 멈춤)

begin

   ---------------------------------------------------------
   -- 조합 논리 : 위상 판정과 위치 ±1
   ---------------------------------------------------------
   state_now <= a_sync(1) & b_sync(1);
   moved     <= bit_if(state_now /= state);
   -- 이전 위상 두 비트와 지금 위상 두 비트로 방향을 판정한다. 두 비트가 함께 바뀐 전이는 둘 다 '0'이다.
   phase_decode_comb_proc : process (ALL) is

      variable transition : std_logic_vector(3 downto 0);

   begin

      transition     := state & state_now;
      valid_forward  <= '0';
      valid_backward <= '0';

      case transition is

         when "0010" | "1011" | "1101" | "0100" =>

            valid_forward <= '1';

         when "0001" | "0111" | "1110" | "1000" =>

            valid_backward <= '1';

         when others =>

            null;

      end case;

   end process phase_decode_comb_proc;

   position_fwd <= signed(position) + 1;
   position_bwd <= signed(position) - 1;
   overflow_fwd <= not position(31) and position_fwd(31);
   overflow_bwd <= position(31) and not position_bwd(31);

   ---------------------------------------------------------
   -- 입력 동기화 (순차)
   ---------------------------------------------------------
   -- encoder_a → a_sync(0) → a_sync(1), encoder_b도 같다. 동기 리셋 우선.
   -- 실제 입력은 셋업·홀드를 지키면 변화 → state_now 변화가 1클럭 초과 2클럭 이하다.
   -- 변화가 에지 가까이 오면 첫 단이 준안정이 될 수 있고, 이때 관측 지연은 정해지지 않는다.
   -- A와 B가 거의 같은 때 바뀌면 두 비트가 다른 에지에 잡혀 중간 위상을 거칠 수 있다.
   -- 2단 동기화는 준안정이 퍼질 확률을 낮출 뿐 풀리는 시간의 상한은 보장하지 않는다.
   encoder_sync_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            a_sync <= (others => '0');
            b_sync <= (others => '0');
         else
            a_sync <= a_sync(0) & encoder_a;
            b_sync <= b_sync(0) & encoder_b;
         end if;
      end if;

   end process encoder_sync_proc;

   ---------------------------------------------------------
   -- 제어 경로 : 이전 위상과 시간 초과 카운터 (순차)
   ---------------------------------------------------------
   -- 위상이 바뀐 에지에 state를 지금 위상으로 바꾼다 (불법 전이도 같다).
   phase_tracking_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            state <= (others => '0');
         elsif (moved = '1') then
            state <= state_now;
         end if;
      end if;

   end process phase_tracking_proc;

   -- 우선순위 : rst·이동(0으로) → 구동 중이면 증가 (TIMEOUT_CLOCKS - 1에서 멈춤) → 구동이 아니면 0
   timeout_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or moved = '1') then
            timeout_count <= (others => '0');
         elsif (enabled = '1' and unsigned(duty) /= 0) then
            if (timeout_count < TIMEOUT_CLOCKS - 1) then
               timeout_count <= timeout_count + 1;
            end if;
         else
            timeout_count <= (others => '0');
         end if;
      end if;

   end process timeout_count_proc;

   ---------------------------------------------------------
   -- 출력 처리 : 방향, 위치, 오류 (순차)
   ---------------------------------------------------------
   -- 유효한 정방향·역방향 전이에서만 방향을 바꾼다.
   direction_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            direction <= '0';
         elsif (moved = '1') then
            if (valid_forward = '1') then
               direction <= '0';
            elsif (valid_backward = '1') then
               direction <= '1';
            end if;
         end if;
      end if;

   end process direction_proc;

   -- position을 쓰는 유일한 process. 우선순위 : rst → 위치 쓰기 → 정방향 +1 → 역방향 -1
   -- 위치 쓰기와 이동이 같은 에지면 쓰기가 이기고 그 이동은 위치에 반영되지 않는다.
   position_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            position <= (others => '0');
         elsif (position_wr_en = '1') then
            position <= position_wr_value;
         elsif (moved = '1' and valid_forward = '1') then
            position <= std_logic_vector(position_fwd);
         elsif (moved = '1' and valid_backward = '1') then
            position <= std_logic_vector(position_bwd);
         end if;
      end if;

   end process position_proc;

   -- 오류 기록 : 불법 전이(상태와 횟수), 구동 중 시간 초과, 위치 wrap.
   -- clear는 오류 상태만 지우고 횟수는 그대로 둔다. clear와 새 오류가 같은 에지면 새 오류가 이긴다 (마지막 대입).
   -- 위치 wrap은 위치 쓰기와 같은 에지여도 이동 기준으로 기록한다.
   fault_status_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            illegal_transition_fault <= '0';
            illegal_transition_count <= (others => '0');
            timeout_fault            <= '0';
            overflow_fault           <= '0';
         else
            if (clear = '1') then
               illegal_transition_fault <= '0';
               timeout_fault            <= '0';
               overflow_fault           <= '0';
            end if;
            if (moved = '1') then
               if (valid_forward = '1') then
                  if (overflow_fwd = '1') then
                     overflow_fault <= '1';
                  end if;
               elsif (valid_backward = '1') then
                  if (overflow_bwd = '1') then
                     overflow_fault <= '1';
                  end if;
               else
                  illegal_transition_fault <= '1';
                  if (unsigned(illegal_transition_count) /= 65535) then
                     illegal_transition_count <= std_logic_vector(unsigned(illegal_transition_count) + 1);
                  end if;
               end if;
            elsif (enabled = '1' and unsigned(duty) /= 0 and timeout_count >= TIMEOUT_CLOCKS - 1) then
               timeout_fault <= '1';
            end if;
         end if;
      end if;

   end process fault_status_proc;

end architecture rtl;
