------------------------------------------------------------
-- mpu_reg_spi : 센서 레지스터 SPI 마스터 (Mode 0)
------------------------------------------------------------
-- 영역 : 입출력 (fourier/vhdl)
-- 프레임 : MSB 먼저, CS 한 번에 N비트. N = 16 : rd, addr(6:0), wdata(7:0).
--          read_two = '1'이면 N = 24 : rd, addr(6:0), 0 16개 (연속 두 바이트를 CS를 유지한 채 읽는다).
-- Mode 0 : SCLK 쉬는 값 '0'. MISO는 SCLK를 '1'로 바꾸는 clk 에지에 받고, MOSI는 SCLK를 '0'으로 바꾸는 에지에 바꾼다.
-- 분주 : SCLK 반주기 HALF_DIV = max(1, ⌈CLK_HZ / (2 × SPI_HZ)⌉)클럭. SCLK = CLK_HZ / (2 × HALF_DIV) ≤ SPI_HZ.
--        기본 125 MHz / 1 MHz : HALF_DIV 63, SCLK ≈ 0.992 MHz.
-- 지연 : start를 받은 에지 A → 에지 A에 busy = '1', cs_n = '0', mosi = 첫 비트.
--        k번째 SCLK 상승은 에지 A + (2k - 1) × HALF_DIV, 하강은 A + 2k × HALF_DIV.
--        에지 A + 2 × N × HALF_DIV에 done = '1' (한 클럭), busy = '0', cs_n = '1', rdata·rdata16 갱신.
--        busy 동안의 start는 무시한다.
-- 클럭 : clk 하나. miso는 이 모듈 밖에서 clk 도메인으로 동기화해 넣는다 (axi_vibration_struct의 U_MISO_SYNC).
-- 사용 : axi_vibration_struct의 U_SPI (CLK_HZ만 넘기므로 SPI_HZ는 기본값 1 MHz. 100 MHz에서 HALF_DIV 50)
-- 기준 : SystemVerilog판 fourier/rtl/io/mpu_reg_spi.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_mpu_reg_spi_equivalence). VHDL판 시험은 tb_spi.
-- 구성 : generic·port → 함수·상수·신호 → 조합 논리(반주기 이벤트) → 분주 카운터 → 전송 제어 → 수신
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity mpu_reg_spi is
   generic (
      CLK_HZ : integer := 125000000;   -- clk 주파수 (Hz)
      SPI_HZ : integer := 1000000      -- 목표 SCLK 주파수 (Hz, 실제 값은 이하)
   );
   port (
      clk      : in  std_logic;
      rst      : in  std_logic;                       -- 동기 리셋 ('1' = 리셋, 전송 중이면 중단)
      start    : in  std_logic;                       -- 전송 시작 (busy = '0'일 때만 받음)
      rd       : in  std_logic;                       -- 첫 비트 ('1' 읽기)
      read_two : in  std_logic;                       -- '1'이면 24비트 프레임 (두 바이트 읽기)
      addr     : in  std_logic_vector(6 downto 0);    -- 레지스터 주소
      wdata    : in  std_logic_vector(7 downto 0);    -- 쓰기 데이터 (16비트 프레임)
      rdata    : out std_logic_vector(7 downto 0);    -- 마지막 8비트 수신 값 (done 에지에 갱신)
      rdata16  : out std_logic_vector(15 downto 0);   -- 마지막 16비트 수신 값 (24비트 프레임의 done 에지에 갱신)
      busy     : out std_logic;
      done     : out std_logic;                       -- 전송 끝 (한 클럭 '1')
      sclk     : out std_logic;
      mosi     : out std_logic;
      miso     : in  std_logic;                       -- clk 도메인 값
      cs_n     : out std_logic                        -- 칩 선택 ('0' = 선택)
   );
end entity mpu_reg_spi;

architecture rtl of mpu_reg_spi is

   function maximum (
      a : integer;
      b : integer
   ) return integer is
   begin

      if (a > b) then
         return a;
      else
         return b;
      end if;

   end function maximum;

   -- SCLK 반주기 클럭 수 (올림 나눗셈, 최소 1)
   constant HALF_DIV : integer := maximum(1, (CLK_HZ + SPI_HZ * 2 - 1) / (SPI_HZ * 2));

   signal divcnt            : unsigned(31 downto 0);           -- 반주기 안 클럭 순번 (0 ~ HALF_DIV - 1)
   signal bitcnt            : unsigned(4 downto 0);            -- 남은 비트 수 - 1 (N - 1 → 0)
   signal tx                : std_logic_vector(23 downto 0);   -- 보낼 프레임 (16비트 프레임은 하위 16비트)
   signal rx                : std_logic_vector(23 downto 0);   -- 받은 비트 (먼저 받은 비트가 위로 밀린다)
   signal transaction_24    : std_logic;                       -- 이번 프레임이 24비트

   -- 반주기 이벤트 (조합)
   signal start_accepted    : std_logic;                       -- start를 받는 클럭
   signal clock_tick        : std_logic;                       -- 반주기 끝 : 이 에지에 SCLK가 바뀐다
   signal sample_edge       : std_logic;                       -- SCLK가 '1'이 되는 에지 : MISO를 받는다
   signal transfer_complete : std_logic;                       -- 마지막 하강 에지

begin

   ---------------------------------------------------------
   -- 조합 논리 : 반주기 이벤트
   ---------------------------------------------------------
   start_accepted    <= '1' when start = '1' and busy = '0' else
                        '0';
   clock_tick        <= '1' when busy = '1' and divcnt = HALF_DIV - 1 else
                        '0';
   sample_edge       <= clock_tick and not sclk;
   transfer_complete <= '1' when clock_tick = '1' and sclk = '1' and bitcnt = 0 else
                        '0';

   ---------------------------------------------------------
   -- 분주 카운터 (순차)
   ---------------------------------------------------------
   -- 우선순위 : rst·start 받음(0으로) → busy 동안 0 ~ HALF_DIV - 1 반복
   spi_divider_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or start_accepted = '1') then
            divcnt <= (others => '0');
         elsif (busy = '1') then
            if (divcnt = HALF_DIV - 1) then
               divcnt <= (others => '0');
            else
               divcnt <= divcnt + 1;
            end if;
         end if;
      end if;

   end process spi_divider_proc;

   ---------------------------------------------------------
   -- 전송 제어 (순차)
   ---------------------------------------------------------
   -- 우선순위 : rst → start 받음(CS 내림, 첫 비트) → 반주기 끝(SCLK 뒤집기)
   -- SCLK 하강 에지마다 다음 비트를 MOSI에 낸다. 마지막 비트의 하강 에지에 CS를 올리고 done.
   -- done은 기본 '0'이다 (마지막 대입이 이김).
   transaction_proc : process (clk) is
   begin

      if rising_edge(clk) then
         done <= '0';
         if (rst = '1') then
            busy           <= '0';
            sclk           <= '0';
            mosi           <= '0';
            cs_n           <= '1';
            bitcnt         <= (others => '0');
            tx             <= (others => '0');
            transaction_24 <= '0';
         elsif (start_accepted = '1') then
            busy <= '1';
            cs_n <= '0';
            sclk <= '0';
            mosi <= rd;
            if (read_two = '1') then
               transaction_24 <= '1';
               bitcnt         <= to_unsigned(23, 5);
               tx             <= rd & addr & x"0000";
            else
               transaction_24 <= '0';
               bitcnt         <= to_unsigned(15, 5);
               tx             <= x"00" & rd & addr & wdata;
            end if;
         elsif (clock_tick = '1') then
            if (sclk = '0') then
               sclk <= '1';
            else
               sclk <= '0';
               if (bitcnt = 0) then
                  busy <= '0';
                  cs_n <= '1';
                  done <= '1';
               else
                  bitcnt <= bitcnt - 1;
                  mosi   <= tx(to_integer(bitcnt) - 1);
               end if;
            end if;
         end if;
      end if;

   end process transaction_proc;

   ---------------------------------------------------------
   -- 수신 (순차)
   ---------------------------------------------------------
   -- SCLK가 '1'이 되는 에지에 MISO를 밀어 넣는다. start를 받으면 비운다.
   receive_shift_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1' or start_accepted = '1') then
            rx <= (others => '0');
         elsif (sample_edge = '1') then
            rx <= rx(22 downto 0) & miso;
         end if;
      end if;

   end process receive_shift_proc;

   -- 마지막 하강 에지에 받은 값을 출력에 둔다. rdata16은 24비트 프레임일 때만 바뀐다.
   receive_result_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            rdata   <= (others => '0');
            rdata16 <= (others => '0');
         elsif (transfer_complete = '1') then
            rdata <= rx(7 downto 0);
            if (transaction_24 = '1') then
               rdata16 <= rx(15 downto 0);
            end if;
         end if;
      end if;

   end process receive_result_proc;

end architecture rtl;
