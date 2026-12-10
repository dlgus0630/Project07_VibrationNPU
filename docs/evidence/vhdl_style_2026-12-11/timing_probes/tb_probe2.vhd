library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

entity tb_probe2 is
end entity tb_probe2;

architecture sim of tb_probe2 is

   constant CLK_PERIOD : time := 10 ns;

   signal clk          : std_logic := '0';
   signal rst          : std_logic := '1';
   signal clear        : std_logic := '0';
   signal enabled_q    : std_logic := '0';
   signal duty_q       : std_logic_vector(12 downto 0) := (others => '0');
   signal enc_a        : std_logic := '1';
   signal enc_b        : std_logic := '1';
   signal wr_en        : std_logic := '0';
   signal wr_value     : std_logic_vector(31 downto 0) := (others => '0');
   signal direction    : std_logic;
   signal position     : std_logic_vector(31 downto 0);
   signal ill_fault    : std_logic;
   signal ill_count    : std_logic_vector(15 downto 0);
   signal to_fault     : std_logic;
   signal ov_fault     : std_logic;

   signal sw           : std_logic_vector(3 downto 0) := "0000";
   signal reset_n      : std_logic := '1';
   signal stop_button  : std_logic := '0';
   signal speed_valid  : std_logic := '0';
   signal armed        : std_logic;
   signal enabled_r    : std_logic;
   signal clear_fault  : std_logic;
   signal sample_tick  : std_logic;
   signal pid_start    : std_logic;
   signal speed_ref    : std_logic_vector(12 downto 0);
   signal duty_r       : std_logic_vector(12 downto 0);

begin

   clk <= not clk after CLK_PERIOD / 2;

   -- TIMEOUT_CLOCKS = 100 * 1 = 100
   U_Q : entity work.encoder_quadrature(rtl)
      generic map (CLK_HZ => 100000, TIMEOUT_MS => 1)
      port map (clk => clk, rst => rst, clear => clear, enabled => enabled_q, duty => duty_q,
                encoder_a => enc_a, encoder_b => enc_b, position_wr_en => wr_en, position_wr_value => wr_value,
                direction => direction, position => position, illegal_transition_fault => ill_fault,
                illegal_transition_count => ill_count, timeout_fault => to_fault, overflow_fault => ov_fault);

   -- sample_tick every CLK_HZ / 100 = 10 clocks
   U_R : entity work.motor_run_control(rtl)
      generic map (CLK_HZ => 1000, FAULT_HZ => 50)
      port map (clk => clk, rst => rst, reset_n => reset_n, stop_button => stop_button, sw => sw,
                fault_latched => '0', derated => '0', speed_valid => speed_valid, pid_busy => '0',
                pid_duty => std_logic_vector(to_unsigned(2000, 13)), open_loop_enable => '0',
                open_loop_duty => (others => '0'), armed => armed, enabled => enabled_r,
                clear_fault => clear_fault, sample_tick => sample_tick, pid_start => pid_start,
                speed_reference => speed_ref, duty => duty_r);

   -- "edge n X = v" : value sampled at rising edge n (set after edge n - 1; inputs as seen at edge n).
   monitor_proc : process (clk) is
      alias q_state   is << signal .tb_probe2.U_Q.state : std_logic_vector(1 downto 0) >>;
      alias q_now     is << signal .tb_probe2.U_Q.state_now : std_logic_vector(1 downto 0) >>;
      alias q_tcount  is << signal .tb_probe2.U_Q.timeout_count : unsigned(31 downto 0) >>;
      variable n      : natural := 0;
      variable p_ab   : std_logic_vector(1 downto 0) := "XX";
      variable p_now  : std_logic_vector(1 downto 0) := "XX";
      variable p_st   : std_logic_vector(1 downto 0) := "XX";
      variable p_pos  : integer := -999;
      variable p_dir  : std_logic := 'X';
      variable p_ill  : std_logic := 'X';
      variable p_ic   : integer := -1;
      variable p_to   : std_logic := 'X';
      variable p_ov   : std_logic := 'X';
      variable p_arm  : std_logic := 'X';
      variable p_en   : std_logic := 'X';
      variable p_tick : std_logic := 'X';
      variable p_ps   : std_logic := 'X';
      variable p_sw0  : std_logic := 'X';
      variable p_rst  : std_logic := 'X';
      variable p_tc0  : boolean := false;
      procedure say (s : string) is
      begin
         report "edge " & integer'image(n) & " " & s;
      end procedure say;
   begin
      if rising_edge(clk) then
         n := n + 1;
         if rst /= p_rst then p_rst := rst; say("rst = " & std_logic'image(rst)); end if;
         if (enc_a & enc_b) /= p_ab then p_ab := enc_a & enc_b; say("AB in = " & std_logic'image(enc_a) & std_logic'image(enc_b)); end if;
         if q_now /= p_now then p_now := q_now; say("state_now = " & std_logic'image(q_now(1)) & std_logic'image(q_now(0))); end if;
         if q_state /= p_st then p_st := q_state; say("state = " & std_logic'image(q_state(1)) & std_logic'image(q_state(0))); end if;
         if to_integer(signed(position)) /= p_pos then p_pos := to_integer(signed(position)); say("position = " & integer'image(p_pos)); end if;
         if direction /= p_dir then p_dir := direction; say("direction = " & std_logic'image(direction)); end if;
         if ill_fault /= p_ill then p_ill := ill_fault; say("illegal_fault = " & std_logic'image(ill_fault)); end if;
         if to_integer(unsigned(ill_count)) /= p_ic then p_ic := to_integer(unsigned(ill_count)); say("illegal_count = " & integer'image(p_ic)); end if;
         if to_fault /= p_to then p_to := to_fault; say("timeout_fault = " & std_logic'image(to_fault)); end if;
         if ov_fault /= p_ov then p_ov := ov_fault; say("overflow_fault = " & std_logic'image(ov_fault)); end if;
         if (q_tcount = 0) /= p_tc0 then p_tc0 := (q_tcount = 0); say("timeout_count = 0 : " & boolean'image(p_tc0)); end if;
         if sw(0) /= p_sw0 then p_sw0 := sw(0); say("sw0 in = " & std_logic'image(sw(0))); end if;
         if armed /= p_arm then p_arm := armed; say("armed = " & std_logic'image(armed)); end if;
         if enabled_r /= p_en then p_en := enabled_r; say("enabled = " & std_logic'image(enabled_r)); end if;
         if sample_tick /= p_tick then p_tick := sample_tick; say("sample_tick = " & std_logic'image(sample_tick)); end if;
         if pid_start /= p_ps then p_ps := pid_start; say("pid_start = " & std_logic'image(pid_start)); end if;
      end if;
   end process monitor_proc;

   stim_proc : process is
      procedure edges (k : natural) is
      begin
         for i in 1 to k loop
            wait until rising_edge(clk);
         end loop;
      end procedure edges;
      procedure set_ab (a, b : std_logic) is
      begin
         wait for 3 ns;
         enc_a <= a;
         enc_b <= b;
      end procedure set_ab;
   begin
      edges(3);
      wait for 1 ns;
      rst <= '0';
      report "PHASE 1 : AB = 11 at reset release";
      edges(8);
      report "PHASE 2 : clear, then forward 11 -> 01 -> 00 -> 10 -> 11, then backward 11 -> 10";
      wait for 1 ns;
      clear <= '1';
      edges(1);
      wait for 1 ns;
      clear <= '0';
      edges(3);
      set_ab('0', '1');
      edges(6);
      set_ab('0', '0');
      edges(6);
      set_ab('1', '0');
      edges(6);
      set_ab('1', '1');
      edges(6);
      set_ab('1', '0');
      edges(6);
      report "PHASE 3 : position write 0x7FFFFFFF, forward 10 -> 11 -> overflow";
      wait for 1 ns;
      wr_en <= '1';
      wr_value <= x"7FFFFFFF";
      edges(1);
      wait for 1 ns;
      wr_en <= '0';
      edges(2);
      set_ab('1', '1');
      edges(6);
      report "PHASE 4 : write at the same edge as a move (11 -> 01)";
      set_ab('0', '1');
      edges(1);
      wait for 1 ns;
      wr_en <= '1';
      wr_value <= std_logic_vector(to_signed(500, 32));
      edges(1);
      wait for 1 ns;
      wr_en <= '0';
      edges(4);
      report "PHASE 5 : driving without movement (TIMEOUT_CLOCKS 100)";
      wait for 1 ns;
      enabled_q <= '1';
      duty_q <= std_logic_vector(to_unsigned(100, 13));
      edges(110);
      report "PHASE 6 : run control, sw0 on";
      wait for 3 ns;
      sw(0) <= '1';
      edges(6);
      report "PHASE 7 : speed_valid one clock";
      wait for 1 ns;
      speed_valid <= '1';
      edges(1);
      wait for 1 ns;
      speed_valid <= '0';
      edges(4);
      report "PHASE 8 : sw0 off";
      wait for 3 ns;
      sw(0) <= '0';
      edges(6);
      report "END";
      stop;
      wait;
   end process stim_proc;

end architecture sim;
