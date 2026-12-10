------------------------------------------------------------
-- vibration_types : 공통 정수 형식과 ROM 초기값 읽기 함수
------------------------------------------------------------
-- 영역 : 공통 Package (fourier/vhdl)
-- 근거 : DESIGN.md 수치 형식 (signed INT8 가중치·logit, signed INT16 샘플·FFT, signed INT32 누산·bias)
-- 내용 : 정수 배열 형식, boolean → std_logic 변환(bit_if), data/*.mem 읽기 함수
-- 파일 : load16·load8·load32는 한 줄에 16진수 값 하나(4·2·8자리)인 파일에서 앞의 count개를 읽는다.
--        load_shifts는 8비트 값 두 개를 읽어 unsigned로 바꾼다.
--        파일 이름은 작업 폴더 기준 상대 경로다 (tools/run_vhdl_validation.py는 data/*.mem을 실행 폴더로 복사한다).
-- 사용 : fft64_features (tw_re.mem, tw_im.mem), npu_2pe (w0.mem, w1.mem, bias.mem, shift.mem),
--        tb_fft_npu_native_vhdl (samples.mem과 기대값 파일)
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.textio.all;
   use ieee.std_logic_textio.all;

package vibration_types is

   subtype word16 is signed(15 downto 0);

   subtype word8 is signed(7 downto 0);

   type signed16_array is array(natural range <>) of word16;

   type signed8_array is array(natural range <>) of word8;

   type signed32_array is array(natural range <>) of signed(31 downto 0);

   type unsigned8_array is array(natural range <>) of unsigned(7 downto 0);

   type unsigned32_array is array(natural range <>) of unsigned(31 downto 0);

   function bit_if (
      b : boolean
   ) return std_logic;

   impure function load16 (
      name : string;
      count : positive
   ) return signed16_array;

   impure function load8 (
      name : string;
      count : positive
   ) return signed8_array;

   impure function load32 (
      name : string;
      count : positive
   ) return signed32_array;

   impure function load_shifts (
      name : string
   ) return unsigned8_array;

end package vibration_types;

package body vibration_types is

   function bit_if (
      b : boolean
   ) return std_logic is
   begin

      if (b) then
         return '1';
      else
         return '0';
      end if;

   end function bit_if;

   impure function load16 (
      name : string;
      count : positive
   ) return signed16_array is

      file     f : text open read_mode is name;
      variable l : line;
      variable v : std_logic_vector(15 downto 0);
      variable a : signed16_array(0 to count - 1);

   begin

      for k in a'range loop

         readline(f, l);
         hread(l, v);
         a(k) := signed(v);

      end loop;

      return a;

   end function load16;

   impure function load8 (
      name : string;
      count : positive
   ) return signed8_array is

      file     f : text open read_mode is name;
      variable l : line;
      variable v : std_logic_vector(7 downto 0);
      variable a : signed8_array(0 to count - 1);

   begin

      for k in a'range loop

         readline(f, l);
         hread(l, v);
         a(k) := signed(v);

      end loop;

      return a;

   end function load8;

   impure function load32 (
      name : string;
      count : positive
   ) return signed32_array is

      file     f : text open read_mode is name;
      variable l : line;
      variable v : std_logic_vector(31 downto 0);
      variable a : signed32_array(0 to count - 1);

   begin

      for k in a'range loop

         readline(f, l);
         hread(l, v);
         a(k) := signed(v);

      end loop;

      return a;

   end function load32;

   impure function load_shifts (
      name : string
   ) return unsigned8_array is

      variable a : unsigned8_array(0 to 1);
      variable s : signed8_array(0 to 1) := load8(name, 2);

   begin

      for k in a'range loop

         a(k) := unsigned(s(k));

      end loop;

      return a;

   end function load_shifts;

end package body vibration_types;
