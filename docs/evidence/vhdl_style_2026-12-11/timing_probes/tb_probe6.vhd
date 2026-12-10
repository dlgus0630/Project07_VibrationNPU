library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.env.all;
   use work.vibration_types.all;

entity tb_probe6 is
end entity tb_probe6;

architecture sim of tb_probe6 is

   constant SAMPLES : signed16_array(0 to 63) := load16("samples.mem", 64);

   signal clk  : std_logic := '0';
   signal rst  : std_logic := '1';
   signal edge : natural   := 0;

   signal f_start  : std_logic := '0';
   signal f_en     : std_logic;
   signal f_addr   : std_logic_vector(5 downto 0);
   signal f_data   : std_logic_vector(15 downto 0) := (others => '0');
   signal f_busy   : std_logic;
   signal f_done   : std_logic;
   signal f_feat   : std_logic_vector(31 downto 0);

   signal n_start  : std_logic := '0';
   signal n_feat   : std_logic_vector(31 downto 0) := x"03020101";
   signal n_busy   : std_logic;
   signal n_done   : std_logic;
   signal n_hidden : std_logic_vector(31 downto 0);
   signal n_logits : std_logic_vector(15 downto 0);
   signal n_class  : std_logic;
   signal n_cycles : std_logic_vector(31 downto 0);

   signal c_start  : std_logic := '0';
   signal c_busy   : std_logic;
   signal c_done   : std_logic;
   signal c_cycles : std_logic_vector(31 downto 0);
   signal c_ncyc   : std_logic_vector(31 downto 0);
   signal c_feat   : std_logic_vector(31 downto 0);
   signal c_hidden : std_logic_vector(31 downto 0);
   signal c_logits : std_logic_vector(15 downto 0);
   signal c_class  : std_logic;
   signal b_en     : std_logic;
   signal b_we     : std_logic_vector(3 downto 0);
   signal b_addr   : std_logic_vector(9 downto 0);
   signal b_wdata  : std_logic_vector(31 downto 0);
   signal b_rdata  : std_logic_vector(31 downto 0) := (others => '0');

   type word_array is array (0 to 1023) of std_logic_vector(31 downto 0);

begin

   clk <= not clk after 5 ns;

   U_F : entity work.fft64_features(rtl)
      port map (
         clk         => clk,
         rst         => rst,
         start       => f_start,
         sample_en   => f_en,
         sample_addr => f_addr,
         sample_data => f_data,
         busy        => f_busy,
         done        => f_done,
         features    => f_feat
      );

   U_N : entity work.npu_2pe(rtl)
      port map (
         clk      => clk,
         rst      => rst,
         start    => n_start,
         features => n_feat,
         busy     => n_busy,
         done     => n_done,
         hidden   => n_hidden,
         logits   => n_logits,
         class_id => n_class,
         cycles   => n_cycles
      );

   U_C : entity work.vibration_core(rtl)
      port map (
         clk        => clk,
         rst        => rst,
         start      => c_start,
         busy       => c_busy,
         done       => c_done,
         cycles     => c_cycles,
         npu_cycles => c_ncyc,
         features   => c_feat,
         hidden     => c_hidden,
         logits     => c_logits,
         class_id   => c_class,
         bram_en    => b_en,
         bram_we    => b_we,
         bram_addr  => b_addr,
         bram_wdata => b_wdata,
         bram_rdata => b_rdata
      );

   -- 읽기 지연 1클럭 메모리 (TB와 같은 모양)
   f_mem : process (clk) is
   begin
      if rising_edge(clk) then
         if (f_en = '1') then
            f_data <= std_logic_vector(SAMPLES(to_integer(unsigned(f_addr))));
         end if;
      end if;
   end process f_mem;

   b_mem : process (clk) is
      variable mem : word_array := (others => (others => '0'));
      variable init : boolean := false;
   begin
      if rising_edge(clk) then
         if (not init) then
            for i in 0 to 63 loop
               mem(i) := std_logic_vector(resize(SAMPLES(i), 32));
            end loop;
            init := true;
         end if;
         if (b_en = '1') then
            if (b_we = x"F") then
               mem(to_integer(unsigned(b_addr))) := b_wdata;
            end if;
            b_rdata <= mem(to_integer(unsigned(b_addr)));
         end if;
      end if;
   end process b_mem;

   edge_count : process (clk) is
   begin
      if rising_edge(clk) then
         edge <= edge + 1;
      end if;
   end process edge_count;

   -- 에지 n 직후 1 ns에 값을 본다 : "after n" = 에지 n에 정해진 값
   monitor : process is
      variable p_fen, p_fbusy, p_fdone, p_nbusy, p_ndone, p_cbusy, p_cdone : std_logic := '0';
      variable n : natural := 0;
      variable p_hid : std_logic_vector(31 downto 0) := (others => '0');
      variable p_log : std_logic_vector(15 downto 0) := (others => '0');
      variable sample_count : natural := 0;
   begin
      wait until rising_edge(clk);
      n := n + 1;
      wait for 1 ns;
      if (f_en /= p_fen) then
         report "after " & integer'image(n) & " f_en = " & std_logic'image(f_en) & " addr " & integer'image(to_integer(unsigned(f_addr)));
      end if;
      if (f_busy /= p_fbusy) then
         report "after " & integer'image(n) & " f_busy = " & std_logic'image(f_busy);
      end if;
      if (f_done /= p_fdone) then
         report "after " & integer'image(n) & " f_done = " & std_logic'image(f_done) & " feat " & to_hstring(f_feat);
      end if;
      if (n_hidden /= p_hid) then
         report "after " & integer'image(n) & " n_hidden = " & to_hstring(n_hidden);
      end if;
      if (n_logits /= p_log) then
         report "after " & integer'image(n) & " n_logits = " & to_hstring(n_logits);
      end if;
      p_hid := n_hidden; p_log := n_logits;
      if (n_busy /= p_nbusy) then
         report "after " & integer'image(n) & " n_busy = " & std_logic'image(n_busy);
      end if;
      if (n_done /= p_ndone) then
         report "after " & integer'image(n) & " n_done = " & std_logic'image(n_done) & " cycles " & integer'image(to_integer(unsigned(n_cycles))) & " hidden " & to_hstring(n_hidden) & " logits " & to_hstring(n_logits) & " class " & std_logic'image(n_class);
      end if;
      if (c_busy /= p_cbusy) then
         report "after " & integer'image(n) & " c_busy = " & std_logic'image(c_busy);
      end if;
      if (c_done /= p_cdone) then
         report "after " & integer'image(n) & " c_done = " & std_logic'image(c_done) & " cycles " & integer'image(to_integer(unsigned(c_cycles))) & " npu_cycles " & integer'image(to_integer(unsigned(c_ncyc)));
      end if;
      -- 조합 출력 (현재 상태 기준) : 에지 n 뒤 클럭 동안의 값
      if (b_en = '1' and b_we = x"F") then
         report "after " & integer'image(n) & " bram write addr " & integer'image(to_integer(unsigned(b_addr))) & " data " & to_hstring(b_wdata);
      end if;
      if (b_en = '1' and b_we = x"0") then
         sample_count := sample_count + 1;
         if (sample_count = 1 or sample_count = 64) then
            report "after " & integer'image(n) & " bram read #" & integer'image(sample_count) & " addr " & integer'image(to_integer(unsigned(b_addr)));
         end if;
      end if;
      p_fen := f_en; p_fbusy := f_busy; p_fdone := f_done;
      p_nbusy := n_busy; p_ndone := n_done; p_cbusy := c_busy; p_cdone := c_done;
   end process monitor;

   stim : process is
   begin
      rst <= '1';
      for i in 1 to 5 loop
         wait until rising_edge(clk);
      end loop;
      rst <= '0';
      -- start를 에지 10에 받게 한다 (에지 9 뒤 '1', 에지 10 뒤 '0')
      while edge < 9 loop
         wait until rising_edge(clk);
      end loop;
      wait for 1 ns;
      report "start high after edge " & integer'image(edge) & " (sampled at next edge)";
      f_start <= '1';
      n_start <= '1';
      c_start <= '1';
      wait until rising_edge(clk);
      wait for 1 ns;
      f_start <= '0';
      n_start <= '0';
      c_start <= '0';
      -- busy 동안 start는 무시되는지 : NPU에 에지 15에 다시 start
      while edge < 14 loop
         wait until rising_edge(clk);
      end loop;
      wait for 1 ns;
      n_start <= '1';
      wait until rising_edge(clk);
      wait for 1 ns;
      n_start <= '0';
      for i in 1 to 900 loop
         wait until rising_edge(clk);
      end loop;
      report "end";
      finish;
   end process stim;

end architecture sim;
