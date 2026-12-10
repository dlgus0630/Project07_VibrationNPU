------------------------------------------------------------
-- FFT·NPU 연결 TB (VHDL)
------------------------------------------------------------
-- 목적 : 표본 20개를 FFT에 넣어 특징을 확인하고, 그 특징을 NPU에 넣어 은닉·logit·class·처리 시간을 확인한다.
-- DUT  : fourier/vhdl/fft64_features_fsm.vhd + fourier/vhdl/npu_2pe_fsm.vhd (FFT features → NPU features)
-- 근거 : DESIGN.md 수치 형식, 특징 대역, 동점이면 class 0
-- 입력 : data/samples.mem 20개 × 64표본. 표본 메모리는 읽기 지연 1클럭 (BRAM과 같다).
-- 기대값 : data/features.mem, hidden.mem, logits.mem, class.mem (Golden 20개)
-- 관련 : tb_fft_npu_vhdl (같은 두 DUT를 SV TB로 시험). 대응표 docs/tb_migration_map.md
-- 확인 : TC 3개, assert 문 7개. 입력마다 14번 검사해 모두 280번
--        TC1  FFT 시간 초과 없음, 특징 4바이트 일치               TC1-1 ~ TC1-2
--        TC2  NPU 시간 초과 없음, 은닉 4·logit 2·class 일치        TC2-1 ~ TC2-4
--        TC3  NPU 처리 시간 18클럭, 완료 때 busy 해제              TC3-1
-- 판정 : 각 assert는 severity failure로 처음 실패에서 끝낸다.
--        끝까지 오면 "TEST PASS tb_fft_npu_native_vhdl: …"를 출력하고 stop으로 끝낸다.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

library xil_defaultlib;
   use xil_defaultlib.vibration_types.all;

entity tb_fft_npu_native_vhdl is
end entity tb_fft_npu_native_vhdl;

architecture sim of tb_fft_npu_native_vhdl is

   ---------------------------------------------------------
   -- 시간 상수와 시험 데이터
   ---------------------------------------------------------
   constant CLK_PERIOD        : time                                     := 10 ns;   -- 클럭 주기 (100 MHz)
   constant CASE_COUNT        : positive                                 := 20;      -- 입력 수
   constant SAMPLES           : signed16_array(0 to CASE_COUNT * 64 - 1) := load16("samples.mem", CASE_COUNT * 64);
   constant EXPECTED_FEATURES : signed8_array(0 to CASE_COUNT * 4 - 1)   := load8("features.mem", CASE_COUNT * 4);
   constant EXPECTED_HIDDEN   : signed8_array(0 to CASE_COUNT * 4 - 1)   := load8("hidden.mem", CASE_COUNT * 4);
   constant EXPECTED_LOGITS   : signed8_array(0 to CASE_COUNT * 2 - 1)   := load8("logits.mem", CASE_COUNT * 2);
   constant EXPECTED_CLASS    : signed8_array(0 to CASE_COUNT - 1)       := load8("class.mem", CASE_COUNT);

   ---------------------------------------------------------
   -- DUT 연결 신호
   ---------------------------------------------------------
   -- 넣는 선 (TB → DUT 입력)
   signal clk          : std_logic                         := '0';
   signal rst          : std_logic                         := '1';               -- 동기 리셋 ('1' = 리셋)
   signal fft_start    : std_logic                         := '0';
   signal npu_start    : std_logic                         := '0';
   signal sample_data  : std_logic_vector(15 downto 0)     := (others => '0');   -- 표본 메모리 읽기 값
   signal current_case : natural range 0 to CASE_COUNT - 1 := 0;                 -- 표본 메모리가 읽는 입력 번호

   -- 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   signal fft_busy       : std_logic;
   signal fft_done       : std_logic;
   signal sample_enable  : std_logic;
   signal npu_busy       : std_logic;
   signal npu_done       : std_logic;
   signal class_id       : std_logic;
   signal sample_address : std_logic_vector(5 downto 0);
   signal features       : std_logic_vector(31 downto 0);   -- FFT 출력이자 NPU 입력
   signal hidden         : std_logic_vector(31 downto 0);
   signal cycles         : std_logic_vector(31 downto 0);
   signal logits         : std_logic_vector(15 downto 0);

   ---------------------------------------------------------
   -- DUT 선언 : xil_defaultlib.fft64_features(rtl), xil_defaultlib.npu_2pe(rtl)에 연결한다.
   ---------------------------------------------------------
   component fft64_features is
      port (
         clk         : in  std_logic;
         rst         : in  std_logic;
         start       : in  std_logic;
         sample_en   : out std_logic;
         sample_addr : out std_logic_vector(5 downto 0);
         sample_data : in  std_logic_vector(15 downto 0);
         busy        : out std_logic;
         done        : out std_logic;
         features    : out std_logic_vector(31 downto 0)
      );
   end component fft64_features;

   component npu_2pe is
      port (
         clk      : in  std_logic;
         rst      : in  std_logic;
         start    : in  std_logic;
         features : in  std_logic_vector(31 downto 0);
         busy     : out std_logic;
         done     : out std_logic;
         hidden   : out std_logic_vector(31 downto 0);
         logits   : out std_logic_vector(15 downto 0);
         class_id : out std_logic;
         cycles   : out std_logic_vector(31 downto 0)
      );
   end component npu_2pe;

   for all : fft64_features use entity xil_defaultlib.fft64_features(rtl);
   for all : npu_2pe use entity xil_defaultlib.npu_2pe(rtl);

begin

   ---------------------------------------------------------
   -- DUT 인스턴스 (왼쪽 = 포트, 오른쪽 = TB 신호)
   ---------------------------------------------------------
   U_FFT : component fft64_features
      port map (
         clk         => clk,
         rst         => rst,
         start       => fft_start,
         sample_en   => sample_enable,
         sample_addr => sample_address,
         sample_data => sample_data,
         busy        => fft_busy,
         done        => fft_done,
         features    => features
      );

   U_NPU : component npu_2pe
      port map (
         clk      => clk,
         rst      => rst,
         start    => npu_start,
         features => features,
         busy     => npu_busy,
         done     => npu_done,
         hidden   => hidden,
         logits   => logits,
         class_id => class_id,
         cycles   => cycles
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
   -- 표본 메모리 : sample_enable을 받은 상승 에지에 표본을 낸다 (외부 BRAM과 같은 읽기 지연 1클럭).
   ---------------------------------------------------------
   sample_source_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (sample_enable = '1') then
            sample_data <= std_logic_vector(samples(current_case * 64 + to_integer(unsigned(sample_address))));
         end if;
      end if;

   end process sample_source_proc;

   ---------------------------------------------------------
   -- 시험 순서
   -- 입력은 하강 에지에서 바꾼다. 결과는 done을 본 뒤 다음 하강 에지에서 읽는다.
   ---------------------------------------------------------
   stim_proc : process is
   begin

      -- 하강 에지 4번 동안 리셋
      for n in 1 to 4 loop

         wait until falling_edge(clk);

      end loop;

      rst <= '0';

      for case_index in 0 to CASE_COUNT - 1 loop

         ------------------------------------------------------
         -- TC1 : FFT 특징
         ------------------------------------------------------
         -- TC1-1 : fft_start를 한 클럭 넣고 20 us 안에 fft_done = '1' (FFT는 800클럭 = 8 us)
         -- TC1-2 : 특징 바이트 4개 = features.mem [done 뒤 하강 에지]
         current_case <= case_index;
         wait until falling_edge(clk);
         fft_start    <= '1';
         wait until falling_edge(clk);
         fft_start    <= '0';
         wait until fft_done = '1' for 20 us;
         assert fft_done = '1'
            report "TC1 FAIL: FFT timeout"
            severity failure;
         wait until falling_edge(clk);

         for channel in 0 to 3 loop

            assert features(channel * 8 + 7 downto channel * 8) =
                   std_logic_vector(expected_features(case_index * 4 + channel))
               report "TC1 FAIL: features case " & integer'image(case_index) & " channel " & integer'image(channel)
               severity failure;

         end loop;

         ------------------------------------------------------
         -- TC2 : NPU 결과
         ------------------------------------------------------
         -- TC2-1 : npu_start를 한 클럭 넣고 1 us 안에 npu_done = '1' (NPU는 18클럭)
         -- TC2-2 : 은닉 바이트 4개 = hidden.mem [done 뒤 하강 에지]
         -- TC2-3 : logit 2개 = logits.mem
         -- TC2-4 : class_id = class.mem
         npu_start <= '1';
         wait until falling_edge(clk);
         npu_start <= '0';
         wait until npu_done = '1' for 1 us;
         assert npu_done = '1'
            report "TC2 FAIL: NPU timeout"
            severity failure;
         wait until falling_edge(clk);

         for channel in 0 to 3 loop

            assert hidden(channel * 8 + 7 downto channel * 8) =
                   std_logic_vector(expected_hidden(case_index * 4 + channel))
               report "TC2 FAIL: hidden case " & integer'image(case_index)
               severity failure;

         end loop;

         for channel in 0 to 1 loop

            assert logits(channel * 8 + 7 downto channel * 8) =
                   std_logic_vector(expected_logits(case_index * 2 + channel))
               report "TC2 FAIL: logits case " & integer'image(case_index)
               severity failure;

         end loop;

         assert class_id = expected_class(case_index)(0)
            report "TC2 FAIL: class case " & integer'image(case_index)
            severity failure;

         ------------------------------------------------------
         -- TC3 : NPU 처리 시간
         ------------------------------------------------------
         -- TC3-1 : cycles = 18, npu_busy = '0' [done 뒤 하강 에지]
         assert unsigned(cycles) = 18 and npu_busy = '0'
            report "TC3 FAIL: NPU cycle/busy contract"
            severity failure;

      end loop;

      ------------------------------------------------------
      -- 시험 종료
      ------------------------------------------------------
      report "TEST PASS tb_fft_npu_native_vhdl: 20 Golden cases and NPU 18 cycles"
         severity note;
      stop;
      wait;

   end process stim_proc;

end architecture sim;
