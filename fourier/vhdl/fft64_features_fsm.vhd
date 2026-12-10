------------------------------------------------------------
-- fft64_features : 64점 FFT와 4개 대역 특징
------------------------------------------------------------
-- 영역 : 가속기 (fourier/vhdl)
-- 흐름 : 표본 64개를 bit-reverse 주소로 적재 → radix-2 DIT butterfly 6단 → bin 1 ~ 31 대역 누적 → 양자화
-- 수치 : 표본·작업 메모리 signed INT16. twiddle W_k ≈ e^(-j2πk/64), Q1.15 (tw_re.mem·tw_im.mem, k = 0 ~ 31).
--        butterfly마다 B × W를 15비트 산술 오른쪽 이동하고, A ± BW를 1비트 산술 오른쪽 이동(내림)한 뒤 INT16 포화.
--        6단을 지난 결과는 FFT(x)/64이다 (단마다 내림).
-- 특징 : bin 크기 |Re| + |Im|을 bin 1 ~ 6 / 7 ~ 12 / 13 ~ 20 / 21 ~ 31 대역별로 32비트 누적한다.
--        특징 바이트 = 합을 5비트 오른쪽 이동한 값, 127에서 포화 (0 ~ 127). features(7:0)이 대역 0.
-- 적재 : 표본 k (0 ~ 63)마다 3클럭. 에지 A + 3k 뒤 한 클럭 sample_en = '1', sample_addr = k.
--        에지 A + 3k + 3에 sample_data를 저장한다 (sample_en을 받은 메모리 에지에서 두 클럭 뒤).
-- 지연 : start를 받은 에지 A → 에지 A에 busy = '1'.
--        적재 192클럭 + butterfly 6단 × 32개 × 3클럭 + 대역 누적 31클럭 + 마무리 1클럭
--        → 에지 A + 800에 features 갱신, done = '1' (한 클럭), busy = '0'. busy 동안의 start는 무시한다.
-- 알려진 동작 : rst는 작업 메모리를 지우지 않고 쓰기만 막는다. 매 실행이 64칸을 모두 다시 적재하므로 결과는 같다.
-- 근거 : DESIGN.md 수치 형식 (FFT, twiddle, band sum)
-- 사용 : vibration_core의 U_FFT (sample_data = BRAM 읽기 값 하위 16비트, BRAM 읽기 지연 1클럭)
-- 기준 : SystemVerilog판 fourier/rtl/accel/fft64_features.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_fft64_features_equivalence). VHDL판 시험은 tb_fft_npu_vhdl, tb_fft_npu_native_vhdl.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_types.all;

entity fft64_features is
   port (
      clk         : in  std_logic;
      rst         : in  std_logic;                       -- 동기 리셋 ('1' = 리셋, 실행 중이면 중단)
      start       : in  std_logic;                       -- 실행 시작 (IDLE에서만 받음)
      sample_en   : out std_logic;                       -- 표본 읽기 요청 (한 클럭)
      sample_addr : out std_logic_vector(5 downto 0);    -- 표본 순번 0 ~ 63
      sample_data : in  std_logic_vector(15 downto 0);   -- 표본 (signed INT16)
      busy        : out std_logic;
      done        : out std_logic;                       -- 완료 (한 클럭 '1')
      features    : out std_logic_vector(31 downto 0)    -- 대역 3 ~ 0 특징 바이트 (done 에지에 갱신)
   );
end entity fft64_features;

architecture rtl of fft64_features is

   ---------------------------------------------------------
   -- 내부 상수·신호
   ---------------------------------------------------------
   -- 상태 : LREQ·LWAIT·LSTORE = 표본 하나 적재, READ·MULT·WRITE = butterfly 하나, FACC = bin 하나 누적
   constant IDLE        : integer := 0;
   constant LREQ        : integer := 1;   -- sample_en = '1'
   constant LWAIT       : integer := 2;   -- 메모리 읽기 대기
   constant LSTORE      : integer := 3;   -- 표본을 bit-reverse 주소에 저장
   constant READ_STATE  : integer := 4;   -- 위·아래 입력과 twiddle을 레지스터에 읽기
   constant MULT        : integer := 5;   -- B × W 회전 결과 저장
   constant WRITE_STATE : integer := 6;   -- A ± BW를 작업 메모리에 쓰기
   constant FACC        : integer := 7;   -- bin 하나 대역 누적
   constant FINISH      : integer := 8;   -- 특징 출력, done
   signal   state       : integer range 0 to 15;
   signal   next_state  : integer range 0 to 15;

   -- 작업 메모리 (fft_memory_proc만 쓴다)와 twiddle 표
   signal   fft_real : signed16_array(0 to 63);
   signal   fft_imag : signed16_array(0 to 63);
   constant TWRE     : signed16_array(0 to 31) := load16("tw_re.mem", 32);
   constant TWIM     : signed16_array(0 to 31) := load16("tw_im.mem", 32);

   -- 순번 : 적재 표본, butterfly 그룹 시작·그룹 안 쌍·단 (1 ~ 6), 누적 bin
   signal load_index    : unsigned(5 downto 0);
   signal group_base    : unsigned(5 downto 0);
   signal pair_index    : unsigned(5 downto 0);
   signal frequency_bin : unsigned(5 downto 0);
   signal fft_stage     : unsigned(2 downto 0);

   -- butterfly 주소 (조합) : 그룹 크기 2^단, 위·아래 입력 주소, twiddle 순번
   signal group_span    : unsigned(6 downto 0);
   signal half_span     : unsigned(5 downto 0);
   signal upper_index   : unsigned(5 downto 0);
   signal lower_index   : unsigned(5 downto 0);
   signal twiddle_index : unsigned(5 downto 0);

   -- butterfly 레지스터 : 위(A)·아래(B) 입력, twiddle(W), 15비트 이동한 B × W
   signal upper_real         : signed(15 downto 0);
   signal upper_imag         : signed(15 downto 0);
   signal lower_real         : signed(15 downto 0);
   signal lower_imag         : signed(15 downto 0);
   signal twiddle_real_value : signed(15 downto 0);
   signal twiddle_imag_value : signed(15 downto 0);
   signal real_product       : signed(32 downto 0);       -- Re(B × W), 곱 두 개의 차라 33비트 (조합)
   signal imag_product       : signed(32 downto 0);       -- Im(B × W) (조합)
   signal rotated_real       : signed(32 downto 0);
   signal rotated_imag       : signed(32 downto 0);
   signal band_sums          : unsigned32_array(0 to 3);  -- 대역 합 (bin 11개 × 최대 65,536 < 2^20)
   signal last_pair          : boolean;                   -- 그룹의 마지막 쌍 (조합)
   signal last_group         : boolean;                   -- 단의 마지막 그룹 (조합)
   signal last_stage         : boolean;                   -- 6단 (조합)
   signal next_upper_real    : signed(15 downto 0);       -- butterfly 결과 (조합)
   signal next_upper_imag    : signed(15 downto 0);
   signal next_lower_real    : signed(15 downto 0);
   signal next_lower_imag    : signed(15 downto 0);

   -- 함수 : reverse6 = 6비트 순서 뒤집기 (적재 주소), sat16_half = 1비트 산술 오른쪽 이동 뒤 INT16 포화,
   --        feature_q = 5비트 오른쪽 이동 뒤 127에서 포화

   function reverse6 (
      value : unsigned(5 downto 0)
   ) return natural is

      variable reversed_bits : unsigned(5 downto 0);

   begin

      for n in 0 to 5 loop

         reversed_bits(n) := value(5 - n);

      end loop;

      return to_integer(reversed_bits);

   end function reverse6;

   function sat16_half (
      value : signed(33 downto 0)
   ) return word16 is

      variable scaled_value : signed(33 downto 0);

   begin

      scaled_value := shift_right(value, 1);

      if (scaled_value > 32767) then
         return to_signed(32767, 16);
      elsif (scaled_value < -32768) then
         return to_signed(-32768, 16);
      else
         return scaled_value(15 downto 0);
      end if;

   end function sat16_half;

   function feature_q (
      value : unsigned(31 downto 0)
   ) return std_logic_vector is
   begin

      if (shift_right(value, 5) > 127) then
         return x"7F";
      else
         return std_logic_vector(value(12 downto 5));
      end if;

   end function feature_q;

begin

   ---------------------------------------------------------
   -- 조합 논리 : butterfly 주소·연산과 표본 읽기 요청
   ---------------------------------------------------------
   -- 단 s에서 그룹 크기 2^s, 쌍 j의 위 입력 base + j, 아래 입력 base + j + 2^(s-1), twiddle 순번 j × 2^(6-s)
   address_select_comb_proc : process (ALL) is

      variable span_value    : unsigned(6 downto 0);
      variable half_value    : unsigned(5 downto 0);
      variable group_end     : unsigned(6 downto 0);
      variable twiddle_shift : natural;

   begin

      span_value    := shift_left(to_unsigned(1, 7), to_integer(fft_stage));
      half_value    := span_value(6 downto 1);
      group_end     := resize(group_base, 7) + span_value;
      twiddle_shift := (6 - to_integer(fft_stage)) mod 8;

      group_span    <= span_value;
      half_span     <= half_value;
      upper_index   <= group_base + pair_index;
      lower_index   <= group_base + pair_index + half_value;
      twiddle_index <= shift_left(pair_index, twiddle_shift);
      last_pair     <= pair_index = half_value - 1;
      last_group    <= group_end >= 64;
      last_stage    <= fft_stage = 6;

   end process address_select_comb_proc;

   sample_en   <= bit_if(state = LREQ);
   sample_addr <= std_logic_vector(load_index);

   -- B × W : 16 × 16비트 곱 네 개 (각 32비트)
   butterfly_math_proc : process (ALL) is

      variable real_times_real : signed(31 downto 0);
      variable imag_times_imag : signed(31 downto 0);
      variable real_times_imag : signed(31 downto 0);
      variable imag_times_real : signed(31 downto 0);

   begin

      real_times_real := lower_real * twiddle_real_value;
      imag_times_imag := lower_imag * twiddle_imag_value;
      real_times_imag := lower_real * twiddle_imag_value;
      imag_times_real := lower_imag * twiddle_real_value;
      real_product    <= resize(real_times_real, 33) - resize(imag_times_imag, 33);
      imag_product    <= resize(real_times_imag, 33) + resize(imag_times_real, 33);

   end process butterfly_math_proc;

   -- A ± BW를 34비트로 계산한 뒤 1비트 산술 오른쪽 이동·INT16 포화
   butterfly_output_comb_proc : process (ALL) is

      variable upper_real_full   : signed(33 downto 0);
      variable upper_imag_full   : signed(33 downto 0);
      variable rotated_real_full : signed(33 downto 0);
      variable rotated_imag_full : signed(33 downto 0);
      variable sum_real          : signed(33 downto 0);
      variable sum_imag          : signed(33 downto 0);
      variable difference_real   : signed(33 downto 0);
      variable difference_imag   : signed(33 downto 0);

   begin

      upper_real_full   := resize(upper_real, 34);
      upper_imag_full   := resize(upper_imag, 34);
      rotated_real_full := resize(rotated_real, 34);
      rotated_imag_full := resize(rotated_imag, 34);
      sum_real          := upper_real_full + rotated_real_full;
      sum_imag          := upper_imag_full + rotated_imag_full;
      difference_real   := upper_real_full - rotated_real_full;
      difference_imag   := upper_imag_full - rotated_imag_full;

      next_upper_real <= sat16_half(sum_real);
      next_upper_imag <= sat16_half(sum_imag);
      next_lower_real <= sat16_half(difference_real);
      next_lower_imag <= sat16_half(difference_imag);

   end process butterfly_output_comb_proc;

   ---------------------------------------------------------
   -- 제어 경로 : 상태와 순번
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

   -- 다음 상태 (조합). 데이터 레지스터는 여기서 쓰지 않는다.
   nextstate_proc : process (ALL) is
   begin

      next_state <= state;

      case state is

         when IDLE =>

            if (start = '1') then
               next_state <= LREQ;
            end if;

         when LREQ =>

            next_state <= LWAIT;

         when LWAIT =>

            next_state <= LSTORE;

         when LSTORE =>

            if (load_index = 63) then
               next_state <= READ_STATE;
            else
               next_state <= LREQ;
            end if;

         when READ_STATE =>

            next_state <= MULT;

         when MULT =>

            next_state <= WRITE_STATE;

         when WRITE_STATE =>

            if (last_pair and last_group and last_stage) then
               next_state <= FACC;
            else
               next_state <= READ_STATE;
            end if;

         when FACC =>

            if (frequency_bin = 31) then
               next_state <= FINISH;
            end if;

         when FINISH =>

            next_state <= IDLE;

         when others =>

            next_state <= IDLE;

      end case;

   end process nextstate_proc;

   -- 적재 순번 : start를 받으면 0, LSTORE마다 1 증가 (63에서 멈춤)
   load_index_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            load_index <= (others => '0');
         elsif (state = IDLE and start = '1') then
            load_index <= (others => '0');
         elsif (state = LSTORE and load_index /= 63) then
            load_index <= load_index + 1;
         end if;
      end if;

   end process load_index_proc;

   -- butterfly 순번 : 적재가 끝나면 1단 처음으로. WRITE마다 쌍 → 그룹 → 단 순서로 넘긴다.
   butterfly_index_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            fft_stage  <= to_unsigned(1, 3);
            group_base <= (others => '0');
            pair_index <= (others => '0');
         elsif (state = LSTORE and load_index = 63) then
            fft_stage  <= to_unsigned(1, 3);
            group_base <= (others => '0');
            pair_index <= (others => '0');
         elsif (state = WRITE_STATE) then
            if (last_pair) then
               pair_index <= (others => '0');
               if (last_group) then
                  group_base <= (others => '0');
                  if (not last_stage) then
                     fft_stage <= fft_stage + 1;
                  end if;
               else
                  group_base <= group_base + resize(group_span, 6);
               end if;
            else
               pair_index <= pair_index + 1;
            end if;
         end if;
      end if;

   end process butterfly_index_proc;

   ---------------------------------------------------------
   -- 데이터 경로 : 작업 메모리, butterfly 레지스터, 대역 누적
   ---------------------------------------------------------
   -- 작업 메모리의 유일한 쓰기 : LSTORE에 표본 (허수 0), WRITE에 butterfly 결과 두 칸
   fft_memory_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '0') then
            if (state = LSTORE) then
               fft_real(reverse6(load_index)) <= signed(sample_data);
               fft_imag(reverse6(load_index)) <= (others => '0');
            elsif (state = WRITE_STATE) then
               fft_real(to_integer(upper_index)) <= next_upper_real;
               fft_imag(to_integer(upper_index)) <= next_upper_imag;
               fft_real(to_integer(lower_index)) <= next_lower_real;
               fft_imag(to_integer(lower_index)) <= next_lower_imag;
            end if;
         end if;
      end if;

   end process fft_memory_proc;

   -- READ에 A·B·W를 읽고, MULT에 B × W를 15비트 산술 오른쪽 이동해 둔다.
   butterfly_reg_proc : process (clk) is
   begin

      if rising_edge(clk) then
         if (rst = '1') then
            upper_real         <= (others => '0');
            upper_imag         <= (others => '0');
            lower_real         <= (others => '0');
            lower_imag         <= (others => '0');
            twiddle_real_value <= (others => '0');
            twiddle_imag_value <= (others => '0');
            rotated_real       <= (others => '0');
            rotated_imag       <= (others => '0');
         elsif (state = READ_STATE) then
            upper_real         <= fft_real(to_integer(upper_index));
            upper_imag         <= fft_imag(to_integer(upper_index));
            lower_real         <= fft_real(to_integer(lower_index));
            lower_imag         <= fft_imag(to_integer(lower_index));
            twiddle_real_value <= twre(to_integer(twiddle_index));
            twiddle_imag_value <= twim(to_integer(twiddle_index));
         elsif (state = MULT) then
            rotated_real <= shift_right(real_product, 15);
            rotated_imag <= shift_right(imag_product, 15);
         end if;
      end if;

   end process butterfly_reg_proc;

   -- 대역 누적 : 마지막 butterfly에 합을 비우고, FACC마다 bin 하나의 |Re| + |Im| (18비트)를 더한다.
   band_sum_proc : process (clk) is

      variable real_value : signed(16 downto 0);
      variable imag_value : signed(16 downto 0);
      variable magnitude  : unsigned(17 downto 0);
      variable band       : natural range 0 to 3;

   begin

      if rising_edge(clk) then
         if (rst = '1') then
            frequency_bin <= to_unsigned(1, 6);
            band_sums     <= (others => (others => '0'));
         elsif (state = WRITE_STATE and last_pair and last_group and last_stage) then
            frequency_bin <= to_unsigned(1, 6);
            band_sums     <= (others => (others => '0'));
         elsif (state = FACC) then
            real_value := resize(fft_real(to_integer(frequency_bin)), 17);
            imag_value := resize(fft_imag(to_integer(frequency_bin)), 17);
            magnitude  := resize(unsigned(abs(real_value)), 18) + resize(unsigned(abs(imag_value)), 18);
            if (frequency_bin <= 6) then
               band := 0;
            elsif (frequency_bin <= 12) then
               band := 1;
            elsif (frequency_bin <= 20) then
               band := 2;
            else
               band := 3;
            end if;
            band_sums(band) <= band_sums(band) + resize(magnitude, 32);
            if (frequency_bin /= 31) then
               frequency_bin <= frequency_bin + 1;
            end if;
         end if;
      end if;

   end process band_sum_proc;

   ---------------------------------------------------------
   -- 출력 처리
   ---------------------------------------------------------
   -- start를 받은 에지에 busy. FINISH에 특징 네 바이트를 내고 done을 한 클럭 낸다 (done 기본 '0').
   feature_out_proc : process (clk) is
   begin

      if rising_edge(clk) then
         done <= '0';
         if (rst = '1') then
            busy     <= '0';
            features <= (others => '0');
         else

            case state is

               when IDLE =>

                  if (start = '1') then
                     busy <= '1';
                  end if;

               when FINISH =>

                  features(7 downto 0)   <= feature_q(band_sums(0));
                  features(15 downto 8)  <= feature_q(band_sums(1));
                  features(23 downto 16) <= feature_q(band_sums(2));
                  features(31 downto 24) <= feature_q(band_sums(3));
                  busy                   <= '0';
                  done                   <= '1';

               when LREQ | LWAIT | LSTORE | READ_STATE | MULT | WRITE_STATE | FACC =>

                  null;

               when others =>

                  busy <= '0';

            end case;

         end if;
      end if;

   end process feature_out_proc;

end architecture rtl;
