library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

entity tb_probe3 is
end entity tb_probe3;

architecture sim of tb_probe3 is

   constant CLK_PERIOD : time := 10 ns;

   signal clk         : std_logic := '0';
   signal rst         : std_logic := '1';
   signal start       : std_logic := '0';
   signal busy        : std_logic;
   signal done        : std_logic;
   signal duty        : std_logic_vector(12 downto 0);
   signal integral    : std_logic_vector(31 downto 0);
   signal derivative  : std_logic_vector(17 downto 0);

   signal clear       : std_logic := '0';
   signal armed       : std_logic := '0';
   signal class_valid : std_logic := '0';
   signal class_id    : std_logic := '0';
   signal heartbeat   : std_logic := '0';
   signal warning     : std_logic;
   signal derated     : std_logic;
   signal latched     : std_logic;
   signal wd_fault    : std_logic;
   signal cause       : std_logic_vector(1 downto 0);
   signal consec      : std_logic_vector(7 downto 0);
   signal abnormal    : std_logic_vector(15 downto 0);
   signal wd_count    : std_logic_vector(31 downto 0);

begin

   clk <= not clk after CLK_PERIOD / 2;

   U_P : entity work.pid_fixed(rtl)
      port map (clk => clk, rst => rst, start => start,
                reference => std_logic_vector(to_unsigned(2048, 13)),
                measured => std_logic_vector(to_unsigned(1000, 13)),
                kp_gain => std_logic_vector(to_signed(58982, 18)), ki_gain => std_logic_vector(to_signed(3932, 18)),
                anti_windup_enable => '1', busy => busy, done => done, duty => duty, integral => integral,
                derivative => derivative);

   U_S : entity work.safety_supervisor(rtl)
      generic map (TRIP_CONSEC => 3, DERATE_CONSEC => 2, WATCHDOG_CYCLES => 20)
      port map (clk => clk, rst => rst, clear => clear, armed => armed, class_valid => class_valid,
                class_id => class_id, heartbeat => heartbeat, warning => warning, derated => derated,
                latched => latched, watchdog_fault => wd_fault, fault_cause => cause, consec_count => consec,
                abnormal_count => abnormal, watchdog_count_out => wd_count);

   -- "edge n X = v" : value sampled at rising edge n (set after edge n - 1; inputs as seen at edge n).
   monitor_proc : process (clk) is
      alias p_state is << signal .tb_probe3.U_P.state : integer >>;
      variable n    : natural := 0;
      variable v_st : integer := -1;
      variable v_b  : std_logic := 'X';
      variable v_d  : std_logic := 'X';
      variable v_du : integer := -1;
      variable v_in : integer := -99999;
      variable v_de : integer := -99999;
      variable v_s  : std_logic := 'X';
      variable v_cv : std_logic := 'X';
      variable v_w  : std_logic := 'X';
      variable v_dr : std_logic := 'X';
      variable v_l  : std_logic := 'X';
      variable v_c  : integer := -1;
      variable v_co : integer := -1;
      variable v_ab : integer := -1;
      variable v_cl : std_logic := 'X';
      variable v_wc : integer := -1;
      procedure say (s : string) is
      begin
         report "edge " & integer'image(n) & " " & s;
      end procedure say;
   begin
      if rising_edge(clk) then
         n := n + 1;
         if start /= v_s then v_s := start; say("start in = " & std_logic'image(start)); end if;
         if p_state /= v_st then v_st := p_state; say("pid state = " & integer'image(p_state)); end if;
         if busy /= v_b then v_b := busy; say("busy = " & std_logic'image(busy)); end if;
         if done /= v_d then v_d := done; say("done = " & std_logic'image(done)); end if;
         if to_integer(unsigned(duty)) /= v_du then v_du := to_integer(unsigned(duty)); say("duty = " & integer'image(v_du)); end if;
         if to_integer(signed(integral)) /= v_in then v_in := to_integer(signed(integral)); say("integral = " & integer'image(v_in)); end if;
         if to_integer(signed(derivative)) /= v_de then v_de := to_integer(signed(derivative)); say("derivative = " & integer'image(v_de)); end if;
         if (class_valid and class_id) /= v_cv then v_cv := class_valid and class_id; say("class 1 valid in = " & std_logic'image(v_cv)); end if;
         if clear /= v_cl then v_cl := clear; say("clear in = " & std_logic'image(clear)); end if;
         if warning /= v_w then v_w := warning; say("warning = " & std_logic'image(warning)); end if;
         if derated /= v_dr then v_dr := derated; say("derated = " & std_logic'image(derated)); end if;
         if latched /= v_l then v_l := latched; say("latched = " & std_logic'image(latched)); end if;
         if to_integer(unsigned(cause)) /= v_c then v_c := to_integer(unsigned(cause)); say("cause = " & integer'image(v_c)); end if;
         if to_integer(unsigned(consec)) /= v_co then v_co := to_integer(unsigned(consec)); say("consec = " & integer'image(v_co)); end if;
         if to_integer(unsigned(abnormal)) /= v_ab then v_ab := to_integer(unsigned(abnormal)); say("abnormal = " & integer'image(v_ab)); end if;
         if (to_integer(unsigned(wd_count)) = 0) /= (v_wc = 0) then v_wc := to_integer(unsigned(wd_count)); say("wd_count = " & integer'image(v_wc)); end if;
      end if;
   end process monitor_proc;

   stim_proc : process is
      procedure edges (k : natural) is
      begin
         for i in 1 to k loop
            wait until rising_edge(clk);
         end loop;
      end procedure edges;
      procedure pulse_class (id : std_logic) is
      begin
         wait for 1 ns;
         class_valid <= '1';
         class_id    <= id;
         edges(1);
         wait for 1 ns;
         class_valid <= '0';
         class_id    <= '0';
      end procedure pulse_class;
   begin
      edges(3);
      wait for 1 ns;
      rst <= '0';
      edges(2);
      report "PHASE 1 : pid start one clock";
      wait for 1 ns;
      start <= '1';
      edges(1);
      wait for 1 ns;
      start <= '0';
      edges(14);
      report "PHASE 2 : class 1, 1, 1 with 3 clocks between";
      pulse_class('1');
      edges(3);
      pulse_class('1');
      edges(3);
      pulse_class('1');
      edges(3);
      report "PHASE 3 : clear one clock, then class 1 x3 where the third is at the same edge as clear";
      wait for 1 ns;
      clear <= '1';
      edges(1);
      wait for 1 ns;
      clear <= '0';
      edges(2);
      pulse_class('1');
      edges(2);
      pulse_class('1');
      edges(2);
      wait for 1 ns;
      clear       <= '1';
      class_valid <= '1';
      class_id    <= '1';
      edges(1);
      wait for 1 ns;
      clear       <= '0';
      class_valid <= '0';
      class_id    <= '0';
      edges(3);
      report "PHASE 4 : armed, no heartbeat (WATCHDOG_CYCLES 20)";
      wait for 1 ns;
      armed <= '1';
      edges(26);
      report "END";
      stop;
      wait;
   end process stim_proc;

end architecture sim;
