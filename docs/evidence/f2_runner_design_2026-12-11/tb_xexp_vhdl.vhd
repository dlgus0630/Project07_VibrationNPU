-- XSim 종료·판정 동작 실험용 VHDL TB (프로젝트 코드 아님, 스크래치 전용)
-- CASE_ID generic으로 한 경우만 실행한다. 판정 문구의 이름은 tb_xexp_vhdl이다.
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity tb_xexp_vhdl is
   generic (CASE_ID : integer := 1);
end entity tb_xexp_vhdl;

architecture sim of tb_xexp_vhdl is
   type int_array is array (0 to 3) of integer;
   signal clk   : std_logic := '0';
   signal table : int_array := (others => 0);
begin

   -- 14·15번만 클럭이 계속 돈다. 나머지는 이벤트가 없으면 자연 종료할 수 있다.
   clock_gen_proc : process is
   begin
      if CASE_ID = 14 or CASE_ID = 15 then
         loop
            wait for 5 ns;
            clk <= not clk;
         end loop;
      end if;
      wait;
   end process clock_gen_proc;

   -- 15번 : TB 내부 시간 초과 (시뮬레이션 시간 1 us)
   timeout_proc : process is
   begin
      if CASE_ID = 15 then
         wait for 1 us;
         assert false
            report "TEST FAIL tb_xexp_vhdl case 15 : TB timeout 1 us"
            severity failure;
      end if;
      wait;
   end process timeout_proc;

   stimulus_proc : process is
      variable index : integer := 0;
   begin
      wait for 10 ns;
      case CASE_ID is
         when 1 =>
            report "TEST PASS tb_xexp_vhdl case 1 : stop";
            stop;
         when 2 =>
            report "TEST PASS tb_xexp_vhdl case 2 : finish";
            finish;
         when 3 =>
            report "TEST PASS tb_xexp_vhdl case 3 : finish(1)";
            finish(1);
         when 4 =>
            report "TEST PASS tb_xexp_vhdl case 4 : stop(1)";
            stop(1);
         when 5 =>
            report "TEST PASS tb_xexp_vhdl case 5 : natural end";
         when 6 =>
            assert false report "case 6 : assert severity note" severity note;
            report "TEST PASS tb_xexp_vhdl case 6 : after note";
            stop;
         when 7 =>
            assert false report "case 7 : assert severity warning" severity warning;
            report "TEST PASS tb_xexp_vhdl case 7 : after warning";
            stop;
         when 8 =>
            assert false report "TC8 FAIL : expected 1 actual 0 (severity error)" severity error;
            report "TEST PASS tb_xexp_vhdl case 8 : after error";
            stop;
         when 9 =>
            assert false report "TC9 FAIL : expected 1 actual 0 (severity failure)" severity failure;
            report "TEST PASS tb_xexp_vhdl case 9 : after failure";
            stop;
         when 10 =>
            report "TEST PASS tb_xexp_vhdl case 10 : error after PASS";
            assert false report "TC10 FAIL : error after PASS (severity error)" severity error;
            stop;
         when 11 =>
            report "TEST PASS tb_xexp_vhdl case 11 : failure after PASS";
            assert false report "TC11 FAIL : failure after PASS (severity failure)" severity failure;
            stop;
         when 12 =>
            report "case 12 : no verdict text";
            stop;
         when 13 =>
            report "TEST FAIL tb_xexp_vhdl case 13 : FAIL then PASS";
            report "TEST PASS tb_xexp_vhdl case 13 : FAIL then PASS";
            stop;
         when 14 =>
            null;
         when 15 =>
            null;
         when 16 =>
            index := 4 * (now / 10 ns);
            table(index) <= 1;
            wait for 10 ns;
            report "TEST PASS tb_xexp_vhdl case 16 : after index out of range";
            stop;
         when 17 =>
            assert false severity error;
            report "TEST PASS tb_xexp_vhdl case 17 : after error without message";
            stop;
         when 18 =>
            assert false severity failure;
            report "TEST PASS tb_xexp_vhdl case 18 : after failure without message";
            stop;
         when others =>
            report "unknown case" severity failure;
      end case;
      wait;
   end process stimulus_proc;

end architecture sim;


-- 엘라보레이션 오류 실험 : 기본값 없는 generic을 가진 최상위
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity tb_xexp_elab_vhdl is
   generic (W : integer);
end entity tb_xexp_elab_vhdl;

architecture sim of tb_xexp_elab_vhdl is
   signal data : std_logic_vector(W - 1 downto 0) := (others => '0');
begin
   stimulus_proc : process is
   begin
      report "TEST PASS tb_xexp_elab_vhdl";
      stop;
      wait;
   end process stimulus_proc;
end architecture sim;
