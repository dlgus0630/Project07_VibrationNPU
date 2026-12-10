library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;

entity tb_probe4 is
end entity tb_probe4;

architecture sim of tb_probe4 is

   constant CLK_PERIOD : time := 10 ns;

   signal clk      : std_logic := '0';
   signal rst      : std_logic := '1';
   signal start    : std_logic := '0';
   signal rd       : std_logic := '1';
   signal read_two : std_logic := '0';
   signal rdata    : std_logic_vector(7 downto 0);
   signal rdata16  : std_logic_vector(15 downto 0);
   signal busy     : std_logic;
   signal done     : std_logic;
   signal sclk     : std_logic;
   signal mosi     : std_logic;
   signal cs_n     : std_logic;
   signal miso     : std_logic := '0';

begin

   clk <= not clk after CLK_PERIOD / 2;

   -- HALF_DIV = max(1, (8 + 2 - 1) / 2) = 4
   U_SPI : entity work.mpu_reg_spi(rtl)
      generic map (CLK_HZ => 8, SPI_HZ => 1)
      port map (clk => clk, rst => rst, start => start, rd => rd, read_two => read_two,
                addr => "0111011", wdata => x"A5", rdata => rdata, rdata16 => rdata16, busy => busy,
                done => done, sclk => sclk, mosi => mosi, miso => miso, cs_n => cs_n);

   -- MISO toggles at every falling SCLK, starting at '1' after CS falls
   miso_proc : process (sclk, cs_n) is
   begin
      if falling_edge(cs_n) then
         miso <= '1';
      elsif falling_edge(sclk) and cs_n = '0' then
         miso <= not miso;
      end if;
   end process miso_proc;

   -- "edge n X = v" : value sampled at rising edge n (set after edge n - 1).
   monitor_proc : process (clk) is
      variable n     : natural := 0;
      variable p_st  : std_logic := 'X';
      variable p_b   : std_logic := 'X';
      variable p_cs  : std_logic := 'X';
      variable p_d   : std_logic := 'X';
      variable p_sc  : std_logic := 'X';
      variable rises : natural := 0;
      variable bits  : string(1 to 24) := (others => ' ');
      procedure say (s : string) is
      begin
         report "edge " & integer'image(n) & " " & s;
      end procedure say;
   begin
      if rising_edge(clk) then
         n := n + 1;
         if start /= p_st then p_st := start; say("start in = " & std_logic'image(start)); end if;
         if busy /= p_b then p_b := busy; say("busy = " & std_logic'image(busy)); end if;
         if cs_n /= p_cs then p_cs := cs_n; say("cs_n = " & std_logic'image(cs_n)); rises := 0; end if;
         if sclk /= p_sc then
            p_sc := sclk;
            if sclk = '1' then
               rises := rises + 1;
               bits(rises) := std_logic'image(mosi)(2);
               if rises = 1 then say("first sclk rise"); end if;
            else
               say("sclk fall after rise " & integer'image(rises));
            end if;
         end if;
         if done /= p_d then
            p_d := done;
            say("done = " & std_logic'image(done) & " rises " & integer'image(rises) & " mosi bits " & bits &
                " rdata " & integer'image(to_integer(unsigned(rdata))) & " rdata16 " &
                integer'image(to_integer(unsigned(rdata16))));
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
   begin
      edges(3);
      wait for 1 ns;
      rst <= '0';
      edges(2);
      report "PHASE 1 : 16-bit frame (rd = 1)";
      wait for 1 ns;
      start <= '1';
      edges(1);
      wait for 1 ns;
      start <= '0';
      edges(140);
      report "PHASE 2 : 24-bit frame";
      wait for 1 ns;
      read_two <= '1';
      start <= '1';
      edges(1);
      wait for 1 ns;
      start <= '0';
      edges(205);
      report "END";
      stop;
      wait;
   end process stim_proc;

end architecture sim;
