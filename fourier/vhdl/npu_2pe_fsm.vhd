------------------------------------------------------------
-- npu_2pe : MAC PE 두 개로 계산하는 INT8 MLP (특징 4 → 은닉 4 ReLU → logit 2)
------------------------------------------------------------
-- 영역 : 가속기 (fourier/vhdl)
-- 구성 : 두 PE가 뉴런 두 개를 함께 계산한다. 쌍 0 = 은닉 0·1, 쌍 1 = 은닉 2·3, 쌍 2 = logit 0·1 (PE0이 앞 번호).
-- 순서 : 쌍마다 INIT (누산기 ← bias) → MAC 4번 (입력 i × weight) → PACK (양자화·저장).
--        쌍 0·1의 입력은 특징 바이트, 쌍 2의 입력은 은닉 바이트.
-- 수치 : 입력·은닉 0 ~ 127, weight signed INT8, bias·누산기 signed INT32.
--        양자화 = 누산기를 shift.mem 값만큼 산술 오른쪽 이동 (첫 값 은닉층, 둘째 값 출력층) 뒤 포화.
--        은닉층은 ReLU (음수 → 0, 127 초과 → 127), 출력층은 -128 ~ 127. class_id = '1'이면 logit 1 > logit 0 (같으면 0).
-- 메모리 : w0.mem·w1.mem = PE0·PE1 weight 12개 (쌍 × 4 + 입력 순번), bias.mem 6개 (쌍 × 2 + PE 번호), shift.mem 2개
-- 지연 : start를 받은 에지 A → 에지 A에 busy = '1', 특징 보관, hidden·cycles 0.
--        hidden(15:0)은 에지 A + 6, hidden(31:16)은 A + 12, logits·class_id는 A + 18에 갱신.
--        에지 A + 18에 done = '1' (한 클럭), busy = '0', cycles = 18. busy 동안의 start는 무시한다.
-- 근거 : DESIGN.md 수치 형식 (MLP 입력/hidden, weight, accumulator/bias, logits)
-- 사용 : vibration_core의 U_NPU (features = FFT done에 보관한 특징)
-- 기준 : SystemVerilog판 fourier/rtl/accel/npu_2pe.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_npu_2pe_equivalence). VHDL판 시험은 tb_fft_npu_vhdl, tb_fft_npu_native_vhdl.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

entity npu_2pe is
   port (
      clk      : in  std_logic;
      rst      : in  std_logic;                       -- 동기 리셋 ('1' = 리셋, 실행 중이면 중단)
      start    : in  std_logic;                       -- 실행 시작 (IDLE에서만 받음)
      features : in  std_logic_vector(31 downto 0);   -- 특징 바이트 3 ~ 0 (start를 받은 에지에 보관)
      busy     : out std_logic;
      done     : out std_logic;                       -- 완료 (한 클럭 '1')
      hidden   : out std_logic_vector(31 downto 0);   -- 은닉 바이트 3 ~ 0
      logits   : out std_logic_vector(15 downto 0);   -- logit 1 & logit 0 (signed INT8)
      class_id : out std_logic;
      cycles   : out std_logic_vector(31 downto 0)    -- 이번 실행의 busy 클럭 수
   );
end entity npu_2pe;

architecture rtl of npu_2pe is

   -- 상태 : INIT·MAC 4번·PACK = 뉴런 쌍 하나 (6클럭)
   constant IDLE       : integer := 0;
   constant INIT       : integer := 1;
   constant MAC        : integer := 2;
   constant PACK       : integer := 3;
   signal   state      : integer range 0 to 3;
   signal   next_state : integer range 0 to 3;

   -- 순번 : 뉴런 쌍 0 ~ 2, 입력 0 ~ 3
   signal   neuron_pair    : unsigned(1 downto 0);
   signal   input_index    : unsigned(1 downto 0);
   signal   input_features : std_logic_vector(31 downto 0);
   constant WEIGHT_PE0     : signed8_array(0 to 11)  := load8("w0.mem", 12);
   constant WEIGHT_PE1     : signed8_array(0 to 11)  := load8("w1.mem", 12);
   constant BIASES         : signed32_array(0 to 5)  := load32("bias.mem", 6);
   constant LAYER_SHIFTS   : unsigned8_array(0 to 1) := load_shifts("shift.mem");

   -- PE 입력·출력 (입력은 조합 선택)
   signal input_value     : std_logic_vector(7 downto 0);
   signal pe0_weight      : std_logic_vector(7 downto 0);
   signal pe1_weight      : std_logic_vector(7 downto 0);
   signal pe0_accumulator : std_logic_vector(31 downto 0);
   signal pe1_accumulator : std_logic_vector(31 downto 0);
   signal pe0_bias        : std_logic_vector(31 downto 0);
   signal pe1_bias        : std_logic_vector(31 downto 0);
   signal quantized0      : signed(7 downto 0);              -- PE0 누산기 양자화 (조합)
   signal quantized1      : signed(7 downto 0);              -- PE1 누산기 양자화 (조합)
   signal clear_mac       : std_logic;                       -- INIT : 누산기 ← bias
   signal enable_mac      : std_logic;                       -- MAC : 누산기 += 입력 × weight

   function quantize (
      value      : std_logic_vector(31 downto 0);
      amount     : unsigned(7 downto 0);
      apply_relu : boolean
   ) return word8 is

      variable scaled_value : signed(31 downto 0);

   begin

      scaled_value := shift_right(signed(value), to_integer(amount));

      if (scaled_value > 127) then
         return to_signed(127, 8);
      elsif (apply_relu and scaled_value < 0) then
         return to_signed(0, 8);
      elsif (scaled_value < -128) then
         return to_signed(-128, 8);
      else
         return scaled_value(7 downto 0);
      end if;

   end function quantize;

begin

   ---------------------------------------------------------
   -- 하위 모듈 : MAC PE 두 개
   ---------------------------------------------------------
   clear_mac  <= bit_if(state = INIT);
   enable_mac <= bit_if(state = MAC);

   U_PE0 : entity work.mac_pe(rtl)
      port map (
         clk    => clk,
         rst    => rst,
         clear  => clear_mac,
         enable => enable_mac,
         x      => input_value,
         weight => pe0_weight,
         bias   => pe0_bias,
         acc    => pe0_accumulator
      );

   U_PE1 : entity work.mac_pe(rtl)
      port map (
         clk    => clk,
         rst    => rst,
         clear  => clear_mac,
         enable => enable_mac,
         x      => input_value,
         weight => pe1_weight,
         bias   => pe1_bias,
         acc    => pe1_accumulator
      );

   ---------------------------------------------------------
   -- 조합 논리 : 입력·weight 선택과 양자화
   ---------------------------------------------------------
   -- 입력 바이트 : 쌍 2는 은닉 바이트, 나머지는 보관한 특징 바이트
   input_select_comb_proc : process (ALL) is

      variable selected_input : natural;

   begin

      selected_input := to_integer(input_index);

      if (neuron_pair = 2) then
         input_value <= hidden(selected_input * 8 + 7 downto selected_input * 8);
      else
         input_value <= input_features(selected_input * 8 + 7 downto selected_input * 8);
      end if;

   end process input_select_comb_proc;

   -- weight 주소 = 쌍 × 4 + 입력 순번, bias 주소 = 쌍 × 2 (PE1은 + 1). 쌍 3은 없어 'X'.
   weight_select_comb_proc : process (ALL) is

      variable selected_pair  : natural;
      variable selected_input : natural;
      variable weight_address : natural;
      variable bias_address   : natural;

   begin

      selected_pair  := to_integer(neuron_pair);
      selected_input := to_integer(input_index);
      weight_address := selected_pair * 4 + selected_input;
      bias_address   := selected_pair * 2;

      pe0_weight <= (others => 'X');
      pe1_weight <= (others => 'X');
      pe0_bias   <= (others => 'X');
      pe1_bias   <= (others => 'X');

      if (selected_pair < 3) then
         pe0_weight <= std_logic_vector(weight_pe0(weight_address));
         pe1_weight <= std_logic_vector(weight_pe1(weight_address));
         pe0_bias   <= std_logic_vector(biases(bias_address));
         pe1_bias   <= std_logic_vector(biases(bias_address + 1));
      end if;

   end process weight_select_comb_proc;

   -- 은닉층(쌍 0·1)은 ReLU, 출력층(쌍 2)은 signed INT8
   quantize_comb_proc : process (ALL) is
   begin

      if (neuron_pair = 2) then
         quantized0 <= quantize(pe0_accumulator, layer_shifts(1), false);
         quantized1 <= quantize(pe1_accumulator, layer_shifts(1), false);
      else
         quantized0 <= quantize(pe0_accumulator, layer_shifts(0), true);
         quantized1 <= quantize(pe1_accumulator, layer_shifts(0), true);
      end if;

   end process quantize_comb_proc;

   ---------------------------------------------------------
   -- 제어 경로 : 상태, 특징 보관, 순번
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

   -- 다음 상태 (조합) : MAC 네 번, 쌍 세 개
   nextstate_proc : process (ALL) is
   begin

      next_state <= state;

      case state is

         when IDLE =>

            if (start = '1') then
               next_state <= INIT;
            end if;

         when INIT =>

            next_state <= MAC;

         when MAC =>

            if (input_index = 3) then
               next_state <= PACK;
            end if;

         when PACK =>

            if (neuron_pair = 2) then
               next_state <= IDLE;
            else
               next_state <= INIT;
            end if;

         when others =>

            next_state <= IDLE;

      end case;

   end process nextstate_proc;

   -- start를 받은 에지에만 특징을 보관한다 (실행 중 features가 바뀌어도 쓰지 않는다).
   input_latch_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            input_features <= (others => '0');
         elsif (state = IDLE and start = '1') then
            input_features <= features;
         end if;
      end if;

   end process input_latch_proc;

   -- 순번 : start에 쌍 0, INIT에 입력 0, MAC마다 입력 + 1 (3에서 멈춤), PACK마다 쌍 + 1 (2에서 멈춤)
   mac_index_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            neuron_pair <= (others => '0');
            input_index <= (others => '0');
         else

            case state is

               when IDLE =>

                  if (start = '1') then
                     neuron_pair <= (others => '0');
                  end if;

               when INIT =>

                  input_index <= (others => '0');

               when MAC =>

                  if (input_index /= 3) then
                     input_index <= input_index + 1;
                  end if;

               when PACK =>

                  if (neuron_pair /= 2) then
                     neuron_pair <= neuron_pair + 1;
                  end if;

               when others =>

                  null;

            end case;

         end if;
      end if;

   end process mac_index_proc;

   ---------------------------------------------------------
   -- 결과 저장
   ---------------------------------------------------------
   -- 은닉 쌍의 PACK에 두 바이트 저장 (쌍 0 → hidden(15:0), 쌍 1 → hidden(31:16)). start에 0으로.
   hidden_result_proc : process (clk) is

      variable output_offset : natural;

   begin

      if rising_edge(clk) then
         if (rst = '1') then
            hidden <= (others => '0');
         elsif (state = IDLE and start = '1') then
            hidden <= (others => '0');
         elsif (state = PACK and neuron_pair /= 2) then
            output_offset                                   := to_integer(neuron_pair) * 16;
            hidden(output_offset + 15 downto output_offset) <= std_logic_vector(quantized1) &
                                                               std_logic_vector(quantized0);
         end if;
      end if;

   end process hidden_result_proc;

   -- 출력 쌍의 PACK에 logit 두 개와 class 저장 (같으면 class 0)
   logit_result_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            logits   <= (others => '0');
            class_id <= '0';
         elsif (state = PACK and neuron_pair = 2) then
            logits   <= std_logic_vector(quantized1) & std_logic_vector(quantized0);
            class_id <= bit_if(quantized1 > quantized0);
         end if;
      end if;

   end process logit_result_proc;

   ---------------------------------------------------------
   -- 출력 처리
   ---------------------------------------------------------
   -- start를 받은 에지에 busy. 출력 쌍의 PACK에 busy를 내리고 done을 한 클럭 낸다 (done 기본 '0').
   handshake_proc : process (clk) is
   begin

      if rising_edge(clk) then
         done <= '0';
         if (rst = '1') then
            busy <= '0';
         elsif (state = IDLE and start = '1') then
            busy <= '1';
         elsif (state = PACK and neuron_pair = 2) then
            busy <= '0';
            done <= '1';
         end if;
      end if;

   end process handshake_proc;

   -- start에 0, busy인 클럭마다 + 1 → 완료 때 18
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

end architecture rtl;
