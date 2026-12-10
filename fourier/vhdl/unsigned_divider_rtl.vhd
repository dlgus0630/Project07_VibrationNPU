------------------------------------------------------------
-- unsigned_divider : 부호 없는 정수 나눗셈 (한 클럭에 몫 한 비트)
------------------------------------------------------------
-- 영역 : 모터 (fourier/vhdl)
-- 목적 : 나눗셈 연산자 없이 시프트와 뺄셈으로 몫을 MSB부터 한 비트씩 구한다.
-- 동작 : start는 busy = '0'일 때만 받는다. start를 받은 에지를 A라 한다.
--          제수 ≠ 0 : 에지 A에 피제수·제수를 저장하고 busy = '1'. 에지 A + 1 ~ A + WIDTH에 몫을 한 비트씩 구하고
--                     에지 A + WIDTH에 quotient가 바뀌며 busy = '0', done = '1' (한 클럭).
--          제수 = 0 : 에지 A에 quotient = 모두 '1', done = '1' (한 클럭). busy는 '0' 그대로다.
--        quotient는 다음 done까지 유지한다. busy 동안의 start는 무시한다.
--        rst를 받으면 진행 중인 나눗셈을 버리고 quotient = 0이 된다.
-- 범위 : WIDTH 2 ~ 64 (count가 6비트). 검사하는 assert는 없다.
-- 사용 : encoder_speed_hybrid의 U_DIVIDER (WIDTH 32)
-- 기준 : SystemVerilog판 fourier/rtl/motor/unsigned_divider.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_unsigned_divider_equivalence, WIDTH 2·8·32·64).
-- 구성 : generic·port → 신호 → 조합 논리(이번 클럭의 몫 비트) → 순차 논리(나눗셈 제어)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

entity unsigned_divider is
   generic (
      WIDTH : integer := 32   -- 피제수·제수·몫 폭 (2 ~ 64)
   );
   port (
      -- 입력 신호
      clk      : in  std_logic;
      rst      : in  std_logic;                              -- 동기 리셋 ('1' = 리셋)
      start    : in  std_logic;                              -- 나눗셈 시작 (busy = '0'일 때만 받음)
      dividend : in  std_logic_vector(WIDTH - 1 downto 0);   -- 피제수 (start를 받은 에지에 저장)
      divisor  : in  std_logic_vector(WIDTH - 1 downto 0);   -- 제수 (start를 받은 에지에 저장)

      -- 출력 신호
      busy     : out std_logic;                              -- 나눗셈 중 '1'
      done     : out std_logic;                              -- quotient를 새로 낸 클럭 (한 클럭 '1')
      quotient : out std_logic_vector(WIDTH - 1 downto 0)    -- 몫. 다음 done까지 유지, rst면 0
   );
end entity unsigned_divider;

architecture rtl of unsigned_divider is

   -- 나눗셈 상태 : start를 받은 에지에 초기화하고 busy 동안 매 에지 갱신한다.
   signal dividend_shift    : unsigned(WIDTH - 1 downto 0);   -- 아직 내리지 않은 피제수 비트 (MSB부터)
   signal divisor_hold      : unsigned(WIDTH - 1 downto 0);
   signal quotient_work     : unsigned(WIDTH - 1 downto 0);   -- 지금까지 구한 몫 비트
   signal remainder_reg     : unsigned(WIDTH downto 0);       -- 부분 나머지 (< 제수)
   signal count             : unsigned(5 downto 0);           -- 이번에 구하는 몫 비트 순번 (0 ~ WIDTH - 1)

   -- 이번 클럭의 몫 비트 (조합)
   signal shifted_remainder : unsigned(WIDTH downto 0);       -- 부분 나머지 × 2 + 피제수 다음 비트
   signal subtract_bit      : std_logic;                      -- 제수를 뺄 수 있으면 '1' = 이번 몫 비트
   signal next_remainder    : unsigned(WIDTH downto 0);
   signal next_quotient     : unsigned(WIDTH - 1 downto 0);

begin

   -- 조합 논리 : 이번 클럭의 몫 비트.
   -- 부분 나머지 < 제수 < 2^WIDTH라 shifted_remainder는 WIDTH + 1비트에 들어간다.
   shifted_remainder <= remainder_reg(WIDTH - 1 downto 0) & dividend_shift(WIDTH - 1);
   subtract_bit      <= bit_if(shifted_remainder >= ('0' & divisor_hold));
   next_remainder    <= shifted_remainder - ('0' & divisor_hold) when subtract_bit = '1' else
                        shifted_remainder;
   next_quotient     <= quotient_work(WIDTH - 2 downto 0) & subtract_bit;

   -- 순차 논리 : 나눗셈 제어. 우선순위 rst → start 받음 → busy 진행
   -- done은 기본 '0'이고 끝나는 에지에만 '1'이다 (마지막 대입이 이김).
   divide_proc : process (clk) is
   begin

      if rising_edge(clk) then
         done <= '0';
         if (rst = '1') then
            busy           <= '0';
            done           <= '0';
            quotient       <= (others => '0');
            dividend_shift <= (others => '0');
            divisor_hold   <= (others => '0');
            quotient_work  <= (others => '0');
            remainder_reg  <= (others => '0');
            count          <= (others => '0');
         elsif (start = '1' and busy = '0') then
            if (unsigned(divisor) = 0) then
               quotient <= (others => '1');
               done     <= '1';
            else
               busy           <= '1';
               dividend_shift <= unsigned(dividend);
               divisor_hold   <= unsigned(divisor);
               quotient_work  <= (others => '0');
               remainder_reg  <= (others => '0');
               count          <= (others => '0');
            end if;
         elsif (busy = '1') then
            dividend_shift <= dividend_shift(WIDTH - 2 downto 0) & '0';
            remainder_reg  <= next_remainder;
            quotient_work  <= next_quotient;
            if (count = WIDTH - 1) then
               quotient <= std_logic_vector(next_quotient);
               busy     <= '0';
               done     <= '1';
            else
               count <= count + 1;
            end if;
         end if;
      end if;

   end process divide_proc;

end architecture rtl;
