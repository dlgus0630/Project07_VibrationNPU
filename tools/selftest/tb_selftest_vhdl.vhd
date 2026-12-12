-- sim_runner.py 자체 시험용 VHDL TB (판정 규칙 작성에 쓰지 않은 새 사례)
-- CASE_ID generic으로 경우를 고른다. 판정 문구의 이름은 tb_selftest_vhdl이다.
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;

entity tb_selftest_vhdl is
   generic (CASE_ID : integer := 1);
end entity tb_selftest_vhdl;

architecture sim of tb_selftest_vhdl is
   signal clk        : std_logic := '0';
   signal loop_start : std_logic := '0';
   signal loop_node  : std_logic := '0';
begin

   -- 10번 : 오래 걸리는 유한 시뮬레이션 (외부 시간 제한 시험용)
   clock_gen_proc : process is
   begin
      if CASE_ID = 10 then
         loop
            wait for 5 ns;
            clk <= not clk;
         end loop;
      end if;
      wait;
   end process clock_gen_proc;

   -- 2번 : 0 지연 되먹임 (델타 반복 한도)
   delta_loop_proc : process (loop_start, loop_node) is
   begin
      if loop_start = '1' then
         loop_node <= not loop_node;
      end if;
   end process delta_loop_proc;

   -- 9번 : PASS 뒤 다른 프로세스에서 나중 시각에 failure
   late_monitor_proc : process is
   begin
      if CASE_ID = 9 then
         wait for 30 ns;
         assert false
            report "TC9 FAIL : late monitor failure 20 ns after PASS"
            severity failure;
      end if;
      wait;
   end process late_monitor_proc;

   stimulus_proc : process is
      file     input_file : text;
      variable divisor    : integer := 0;
      variable quotient   : integer := 0;
   begin
      wait for 10 ns;
      case CASE_ID is
         when 1 =>
            report "TEST PASS tb_selftest_vhdl case 1 : control";
            finish;
         when 2 =>
            loop_start <= '1';
            wait for 1 ns;
            report "TEST PASS tb_selftest_vhdl case 2 : after delta loop";
            finish;
         when 3 =>
            file_open(input_file, "no_such_input.txt", read_mode);
            report "TEST PASS tb_selftest_vhdl case 3 : after missing input file";
            finish;
         when 4 =>
            report "TEST PASS tb_selftest_vhdl case 4 : first PASS line";
            report "TEST PASS tb_selftest_vhdl case 4 : second PASS line";
            finish;
         when 5 =>
            report "TEST PASS tb_selftest_vhdl_extra case 5 : other test name";
            finish;
         when 6 =>
            report "TEST PASS tb_selftest_vhdl case 6 : report severity error after PASS";
            report "TC6 FAIL : report statement with severity error" severity error;
            finish;
         when 7 =>
            divisor := (now / 1 ns) - 10;
            quotient := 10 / divisor;
            report "TEST PASS tb_selftest_vhdl case 7 : after division by zero, quotient "
                   & integer'image(quotient);
            finish;
         when 8 =>
            finish;
            report "TEST PASS tb_selftest_vhdl case 8 : after finish";
         when 9 =>
            report "TEST PASS tb_selftest_vhdl case 9 : PASS before late monitor";
            wait for 40 ns;
            finish;
         when 10 =>
            wait for 2000 ms;
            report "TEST PASS tb_selftest_vhdl case 10 : after 2000 ms of clock";
            finish;
         when others =>
            report "unknown case" severity failure;
      end case;
      wait;
   end process stimulus_proc;

end architecture sim;


-- run_tests 시험용 : PASS 문구 뒤 severity error (FAIL이어야 함)
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity tb_selftest_fail_vhdl is
end entity tb_selftest_fail_vhdl;

architecture sim of tb_selftest_fail_vhdl is
begin
   stimulus_proc : process is
   begin
      wait for 10 ns;
      report "TEST PASS tb_selftest_fail_vhdl : printed before the failure";
      assert false report "TC1 FAIL : expected 1 actual 0" severity error;
      finish;
      wait;
   end process stimulus_proc;
end architecture sim;


-- run_tests 시험용 : 끝나지 않는 클럭 (TIMEOUT이어야 함)
library ieee;
use ieee.std_logic_1164.all;

entity tb_selftest_hang_vhdl is
end entity tb_selftest_hang_vhdl;

architecture sim of tb_selftest_hang_vhdl is
   signal clk : std_logic := '0';
begin
   clock_gen_proc : process is
   begin
      wait for 5 ns;
      clk <= not clk;
   end process clock_gen_proc;
end architecture sim;
