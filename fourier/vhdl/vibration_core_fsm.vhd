------------------------------------------------------------
-- vibration_core : 가속기 순서 제어 (FFT → NPU → BRAM 결과 11개 기록)
------------------------------------------------------------
-- 영역 : 가속기 (fourier/vhdl)
-- 흐름 : start → FFT (BRAM word 0 ~ 63의 하위 16비트를 표본으로 읽음) → 특징 보관 → NPU
--        → 은닉·logit·class 보관 → BRAM word 256 ~ 266에 결과 11개 기록 → done
-- BRAM : 포트 하나를 FFT 읽기와 결과 쓰기가 나눠 쓴다. 읽기 지연 1클럭 (vivado/create_fourier.tcl의 memory).
--        결과 배치 : 256 ~ 259 특징 0 ~ 3, 260 ~ 263 은닉 0 ~ 3 (0 확장), 264·265 logit 0·1 (부호 확장), 266 class
-- 지연 : start를 받은 에지 A → 에지 A에 busy = '1', cycles 0.
--        FFT는 에지 A + 1에 시작해 A + 801에 끝나고, 특징은 A + 802에 보관한다.
--        NPU는 A + 803에 시작해 A + 821에 끝나고, 은닉·logit·class는 A + 822에 보관한다.
--        결과 i (0 ~ 10)는 에지 A + 823 + i에 BRAM에 써진다.
--        마지막 쓰기와 같은 에지 A + 833에 done = '1' (한 클럭), busy = '0', cycles = 833.
--        busy 동안의 start는 무시한다. 보관한 결과는 다음 실행이 덮어쓸 때까지 유지한다.
-- 근거 : DESIGN.md 주소 (BRAM input word 0 ~ 63, result 256 ~ 266)
-- 사용 : axi_vibration_struct의 U_CORE
-- 기준 : SystemVerilog판 fourier/rtl/accel/vibration_core.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_vibration_core_equivalence). VHDL판 시험은 tb_core, tb_core_equivalence.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

entity vibration_core is
   port (
      clk        : in  std_logic;
      rst        : in  std_logic;                       -- 동기 리셋 ('1' = 리셋, 실행 중이면 중단)
      -- 실행 제어
      start      : in  std_logic;                       -- 실행 시작 (IDLE에서만 받음)
      busy       : out std_logic;
      done       : out std_logic;                       -- 완료 (한 클럭 '1')
      cycles     : out std_logic_vector(31 downto 0);   -- 이번 실행의 busy 클럭 수 (완료 때 833)
      npu_cycles : out std_logic_vector(31 downto 0);   -- NPU busy 클럭 수 (18)
      -- 결과 (보관 값)
      features   : out std_logic_vector(31 downto 0);   -- 특징 바이트 3 ~ 0
      hidden     : out std_logic_vector(31 downto 0);   -- 은닉 바이트 3 ~ 0
      logits     : out std_logic_vector(15 downto 0);   -- logit 1 & logit 0
      class_id   : out std_logic;
      -- BRAM (word 주소)
      bram_en    : out std_logic;
      bram_we    : out std_logic_vector(3 downto 0);    -- "1111" = 결과 쓰기
      bram_addr  : out std_logic_vector(9 downto 0);
      bram_wdata : out std_logic_vector(31 downto 0);
      bram_rdata : in  std_logic_vector(31 downto 0)    -- 읽기 지연 1클럭
   );
end entity vibration_core;

architecture rtl of vibration_core is

   -- 상태 : FSTART·NSTART는 한 클럭 시작 펄스, STORE는 결과 한 word 쓰기 (11클럭)
   constant IDLE   : integer := 0;
   constant FSTART : integer := 1;
   constant FWAIT  : integer := 2;
   constant NSTART : integer := 3;
   constant NWAIT  : integer := 4;
   constant STORE  : integer := 5;

   signal state        : integer range 0 to 7;
   signal next_state   : integer range 0 to 7;
   signal result_index : unsigned(3 downto 0);   -- 기록할 결과 순번 0 ~ 10

   -- U_FFT 연결
   signal fft_start          : std_logic;
   signal fft_busy           : std_logic;
   signal fft_done           : std_logic;
   signal fft_sample_enable  : std_logic;
   signal fft_sample_address : std_logic_vector(5 downto 0);
   signal fft_features       : std_logic_vector(31 downto 0);

   -- U_NPU 연결
   signal npu_start  : std_logic;
   signal npu_busy   : std_logic;
   signal npu_done   : std_logic;
   signal npu_class  : std_logic;
   signal npu_hidden : std_logic_vector(31 downto 0);
   signal npu_logits : std_logic_vector(15 downto 0);

begin

   ---------------------------------------------------------
   -- 하위 모듈 : FFT, NPU
   ---------------------------------------------------------
   U_FFT : entity work.fft64_features(rtl)
      port map (
         clk         => clk,
         rst         => rst,
         start       => fft_start,
         sample_en   => fft_sample_enable,
         sample_addr => fft_sample_address,
         sample_data => bram_rdata(15 downto 0),
         busy        => fft_busy,
         done        => fft_done,
         features    => fft_features
      );

   -- NPU 입력은 이 모듈이 보관한 특징이다.
   U_NPU : entity work.npu_2pe(rtl)
      port map (
         clk      => clk,
         rst      => rst,
         start    => npu_start,
         features => features,
         busy     => npu_busy,
         done     => npu_done,
         hidden   => npu_hidden,
         logits   => npu_logits,
         class_id => npu_class,
         cycles   => npu_cycles
      );

   ---------------------------------------------------------
   -- 조합 논리 : 시작 펄스와 BRAM 포트
   ---------------------------------------------------------
   -- 시작 펄스는 FSTART·NSTART 상태의 한 클럭 동안 낸다.
   -- BRAM은 STORE에 결과 쓰기 (word 256 + 순번), 그 밖에는 FFT 표본 읽기 (word 0 ~ 63)
   fft_start <= bit_if(state = FSTART);
   npu_start <= bit_if(state = NSTART);
   bram_en   <= bit_if(state = STORE) or fft_sample_enable;
   bram_we   <= x"F" when state = STORE else
                x"0";
   bram_addr <= std_logic_vector(to_unsigned(256, 10) + resize(result_index, 10))
                when state = STORE else
                "0000" & fft_sample_address;

   ---------------------------------------------------------
   -- 제어 경로 : 상태
   ---------------------------------------------------------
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

   -- 다음 상태 (조합) : 각 WAIT는 하위 모듈의 done을 기다린다.
   nextstate_proc : process (ALL) is
   begin

      next_state <= state;

      case state is

         when IDLE =>

            if (start = '1') then
               next_state <= FSTART;
            end if;

         when FSTART =>

            next_state <= FWAIT;

         when FWAIT =>

            if (fft_done = '1') then
               next_state <= NSTART;
            end if;

         when NSTART =>

            next_state <= NWAIT;

         when NWAIT =>

            if (npu_done = '1') then
               next_state <= STORE;
            end if;

         when STORE =>

            if (result_index = 10) then
               next_state <= IDLE;
            end if;

         when others =>

            next_state <= IDLE;

      end case;

   end process nextstate_proc;

   ---------------------------------------------------------
   -- 데이터 경로 : 결과 보관과 기록 순번
   ---------------------------------------------------------
   -- 결과 보관의 유일한 쓰기 : FFT done에 특징, NPU done에 은닉·logit·class
   result_capture_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            features <= (others => '0');
            hidden   <= (others => '0');
            logits   <= (others => '0');
            class_id <= '0';
         else
            if (state = FWAIT and fft_done = '1') then
               features <= fft_features;
            end if;
            if (state = NWAIT and npu_done = '1') then
               hidden   <= npu_hidden;
               logits   <= npu_logits;
               class_id <= npu_class;
            end if;
         end if;
      end if;

   end process result_capture_proc;

   -- 기록 순번 : NPU done에 0, STORE마다 + 1 (10에서 멈춤). 특징 4 + 은닉 4 + logit 2 + class 1
   result_index_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            result_index <= (others => '0');
         elsif (state = NWAIT and npu_done = '1') then
            result_index <= (others => '0');
         elsif (state = STORE and result_index /= 10) then
            result_index <= result_index + 1;
         end if;
      end if;

   end process result_index_proc;

   ---------------------------------------------------------
   -- 출력 처리
   ---------------------------------------------------------
   -- start를 받은 에지에 busy. 마지막 결과를 쓰는 에지에 busy를 내리고 done을 한 클럭 낸다 (done 기본 '0').
   handshake_proc : process (clk) is
   begin

      if rising_edge(clk) then
         done <= '0';
         if (rst = '1') then
            busy <= '0';
         else

            case state is

               when IDLE =>

                  if (start = '1') then
                     busy <= '1';
                  end if;

               when STORE =>

                  if (result_index = 10) then
                     busy <= '0';
                     done <= '1';
                  end if;

               when FSTART | FWAIT | NSTART | NWAIT =>

                  null;

               when others =>

                  busy <= '0';

            end case;

         end if;
      end if;

   end process handshake_proc;

   -- start에 0, busy인 클럭마다 + 1
   cycle_count_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            cycles <= (others => '0');
         elsif (state = IDLE and start = '1') then
            cycles <= (others => '0');
         elsif (busy = '1') then
            cycles <= std_logic_vector(unsigned(cycles) + 1);
         end if;
      end if;

   end process cycle_count_proc;

   -- BRAM 쓰기 값 (조합) : 특징·은닉은 0 확장, logit은 부호 확장, class는 bit 0
   result_write_proc : process (ALL) is

      variable index_value : natural;

   begin

      index_value := to_integer(result_index);
      bram_wdata  <= (others => '0');

      if (index_value < 4) then
         bram_wdata <= x"000000" & features(index_value * 8 + 7 downto index_value * 8);
      elsif (index_value < 8) then
         bram_wdata <= x"000000" & hidden((index_value - 4) * 8 + 7 downto (index_value - 4) * 8);
      elsif (index_value = 8) then
         bram_wdata <= std_logic_vector(resize(signed(logits(7 downto 0)), 32));
      elsif (index_value = 9) then
         bram_wdata <= std_logic_vector(resize(signed(logits(15 downto 8)), 32));
      else
         bram_wdata <= (31 downto 1 => '0') & class_id;
      end if;

   end process result_write_proc;

end architecture rtl;
