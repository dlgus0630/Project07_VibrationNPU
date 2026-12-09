library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

entity tb_enc_timing is
end entity tb_enc_timing;

architecture sim of tb_enc_timing is

   constant CLK_PERIOD : time := 10 ns;

   signal clk         : std_logic := '0';
   signal rst         : std_logic := '1';
   signal sample_tick : std_logic := '0';
   signal encoder_a   : std_logic := '0';

   signal speed_a : std_logic_vector(12 downto 0);
   signal pulse_a : std_logic;
   signal valid_a : std_logic;
   signal speed_b : std_logic_vector(12 downto 0);
   signal pulse_b : std_logic;
   signal valid_b : std_logic;
   signal speed_c : std_logic_vector(12 downto 0);
   signal pulse_c : std_logic;
   signal valid_c : std_logic;

begin

   clk <= not clk after CLK_PERIOD / 2;

   -- U_A : TIMEOUT_CLOCKS = 100 * 5 = 500
   U_A : entity work.encoder_speed_hybrid(rtl)
      generic map (CLK_HZ => 100000, TIMEOUT_MS => 5)
      port map (clk => clk, rst => rst, sample_tick => sample_tick, encoder_a => encoder_a,
                speed => speed_a, pulse => pulse_a, speed_valid => valid_a);

   -- U_B : TIMEOUT_CLOCKS = 34
   U_B : entity work.encoder_speed_hybrid(rtl)
      generic map (CLK_HZ => 34000, TIMEOUT_MS => 1)
      port map (clk => clk, rst => rst, sample_tick => sample_tick, encoder_a => encoder_a,
                speed => speed_b, pulse => pulse_b, speed_valid => valid_b);

   -- U_C : TIMEOUT_CLOCKS = 35
   U_C : entity work.encoder_speed_hybrid(rtl)
      generic map (CLK_HZ => 35000, TIMEOUT_MS => 1)
      port map (clk => clk, rst => rst, sample_tick => sample_tick, encoder_a => encoder_a,
                speed => speed_c, pulse => pulse_c, speed_valid => valid_c);

   -- Each line "edge n NAME = v" : value sampled at rising edge n (set after edge n - 1,
   -- or for enc_a the asynchronous input first captured by sync_reg(0) at edge n).
   monitor_proc : process (clk) is
      alias a_start  is << signal .tb_enc_timing.U_A.divider_start : std_logic >>;
      alias a_busy   is << signal .tb_enc_timing.U_A.divider_busy : std_logic >>;
      alias a_done   is << signal .tb_enc_timing.U_A.divider_done : std_logic >>;
      alias a_pvalid is << signal .tb_enc_timing.U_A.period_valid : std_logic >>;
      alias a_pspeed is << signal .tb_enc_timing.U_A.period_speed : unsigned(12 downto 0) >>;
      alias b_done   is << signal .tb_enc_timing.U_B.divider_done : std_logic >>;
      alias b_pvalid is << signal .tb_enc_timing.U_B.period_valid : std_logic >>;
      alias b_pspeed is << signal .tb_enc_timing.U_B.period_speed : unsigned(12 downto 0) >>;
      alias c_done   is << signal .tb_enc_timing.U_C.divider_done : std_logic >>;
      alias c_pvalid is << signal .tb_enc_timing.U_C.period_valid : std_logic >>;
      alias c_pspeed is << signal .tb_enc_timing.U_C.period_speed : unsigned(12 downto 0) >>;
      type name_array is array (0 to 12) of string(1 to 8);
      constant NAMES : name_array := ("enc_a   ", "pulse   ", "start   ", "busy    ", "done    ",
                                      "pvalid  ", "valid   ", "tick    ", "rst     ", "b_done  ",
                                      "b_pvalid", "c_done  ", "c_pvalid");
      variable n       : natural := 0;
      variable cur     : std_logic_vector(0 to 12);
      variable prv     : std_logic_vector(0 to 12) := (others => 'X');
      variable a_ps    : integer := -1;
      variable a_sp    : integer := -1;
      variable b_ps    : integer := -1;
      variable c_ps    : integer := -1;
   begin
      if rising_edge(clk) then
         n   := n + 1;
         cur := (encoder_a, pulse_a, a_start, a_busy, a_done, a_pvalid, valid_a, sample_tick, rst,
                 b_done, b_pvalid, c_done, c_pvalid);
         for i in cur'range loop
            if cur(i) /= prv(i) then
               report "edge " & integer'image(n) & " " & NAMES(i) & " = " & std_logic'image(cur(i));
            end if;
         end loop;
         prv := cur;
         if to_integer(a_pspeed) /= a_ps then
            a_ps := to_integer(a_pspeed);
            report "edge " & integer'image(n) & " pspeed   = " & integer'image(a_ps);
         end if;
         if to_integer(unsigned(speed_a)) /= a_sp then
            a_sp := to_integer(unsigned(speed_a));
            report "edge " & integer'image(n) & " speed    = " & integer'image(a_sp);
         end if;
         if to_integer(b_pspeed) /= b_ps then
            b_ps := to_integer(b_pspeed);
            report "edge " & integer'image(n) & " b_pspeed = " & integer'image(b_ps);
         end if;
         if to_integer(c_pspeed) /= c_ps then
            c_ps := to_integer(c_pspeed);
            report "edge " & integer'image(n) & " c_pspeed = " & integer'image(c_ps);
         end if;
      end if;
   end process monitor_proc;

   stim_proc : process is
      procedure edges (k : natural) is
      begin
         for i in 1 to k loop
            wait until rising_edge(clk);
         end loop;
      end procedure edges;
      procedure a_pulse is
      begin
         wait for 3 ns;
         encoder_a <= '1';
         edges(4);
         wait for 3 ns;
         encoder_a <= '0';
      end procedure a_pulse;
   begin
      edges(3);
      wait for 1 ns;
      rst <= '0';
      -- phase 1 : pulse 1 (no request), pulse 2 (request), pulse 3 during division (skipped)
      report "PHASE 1";
      edges(7);
      a_pulse;
      edges(16);
      a_pulse;
      edges(6);
      a_pulse;
      edges(40);
      -- phase 2 : sample_tick one clock
      report "PHASE 2 tick";
      wait for 1 ns;
      sample_tick <= '1';
      edges(1);
      wait for 1 ns;
      sample_tick <= '0';
      edges(5);
      -- phase 3 : rst one clock
      report "PHASE 3 rst";
      wait for 1 ns;
      rst <= '1';
      edges(1);
      wait for 1 ns;
      rst <= '0';
      edges(5);
      -- phase 4 : division cancelled by rst 10 clocks after the request pulse
      report "PHASE 4 cancel";
      a_pulse;
      edges(16);
      a_pulse;
      edges(5);
      wait for 1 ns;
      rst <= '1';
      edges(1);
      wait for 1 ns;
      rst <= '0';
      edges(45);
      -- phase 5 : done edge versus timeout (U_B 34, U_C 35)
      report "PHASE 5 timeout";
      a_pulse;
      edges(16);
      a_pulse;
      edges(50);
      report "END";
      stop;
      wait;
   end process stim_proc;

end architecture sim;
