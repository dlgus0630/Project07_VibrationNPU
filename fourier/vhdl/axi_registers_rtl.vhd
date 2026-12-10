------------------------------------------------------------
-- axi_registers : AXI4-Lite 레지스터 블록
------------------------------------------------------------
-- 영역 : 입출력 (fourier/vhdl)
-- 근거 : DESIGN.md 주소·핸드셰이크 계약. 주소 상수는 vibration_regs, 주소와 필드 표는 config/constants.json.
-- 클럭 : aclk 하나, aresetn은 동기 리셋 ('0' = 리셋). 입력은 모두 aclk 도메인이어야 한다.
-- 쓰기 : AW와 W를 따로 받아 보관하고, 둘 다 모이면 write_commit = '1'이다. write_commit인 에지에
--        레지스터를 쓰고 명령 펄스를 내며 BVALID = '1'이 된다. BVALID 동안은 AW·W를 받지 않는다.
-- 읽기 : AR을 받은 에지에 그 주소의 값을 RDATA에 저장하고 RREADY까지 RVALID를 유지한다.
--        RVALID 동안은 AR을 받지 않는다.
-- SLVERR : 쓰기는 표에 없거나 읽기 전용인 주소, 바쁠 때 시작, SPI 명령의 부분 쓰기. 읽기는 표에 없는 주소.
-- 명령 펄스 : core_start, spi_start, ps_heartbeat, quad_position_wr_en은 write_commit인 에지에 '1'이 되어 한 클럭 유지.
-- 규칙 : 각 레지스터는 한 process에서만 갱신한다.
-- 사용 : axi_vibration_struct의 U_REGS
-- 기준 : tb_axi (axi_vibration_top VHDL 시험), tb_axi_vibration_top_equivalence (SV, Verilog 참조와 클럭 단위 비교)
-- 구성 : port → 신호 → 조합 출력(ready, write_commit) → 쓰기 주소·데이터 보관 → 쓰기 응답 → 레지스터 쓰기
--        → 완료·오류 상태 → 읽기
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use work.vibration_regs.all;

entity axi_registers is
   port (
      -- AXI4-Lite 슬레이브 (입력과 응답)
      aclk          : in  std_logic;
      aresetn       : in  std_logic;                       -- 동기 리셋 ('0' = 리셋)
      s_axi_awaddr  : in  std_logic_vector(11 downto 0);   -- byte 주소
      s_axi_awvalid : in  std_logic;
      s_axi_awready : out std_logic;
      s_axi_wdata   : in  std_logic_vector(31 downto 0);
      s_axi_wstrb   : in  std_logic_vector(3 downto 0);    -- byte lane 쓰기 허가
      s_axi_wvalid  : in  std_logic;
      s_axi_wready  : out std_logic;
      s_axi_bresp   : out std_logic_vector(1 downto 0);
      s_axi_bvalid  : out std_logic;
      s_axi_bready  : in  std_logic;
      s_axi_araddr  : in  std_logic_vector(11 downto 0);   -- byte 주소
      s_axi_arvalid : in  std_logic;
      s_axi_arready : out std_logic;
      s_axi_rdata   : out std_logic_vector(31 downto 0);
      s_axi_rresp   : out std_logic_vector(1 downto 0);
      s_axi_rvalid  : out std_logic;
      s_axi_rready  : in  std_logic;

      -- FFT/NPU 코어 상태 (입력)와 시작 명령 (출력)
      core_busy   : in  std_logic;
      core_done   : in  std_logic;                       -- 한 클럭 '1'
      core_class  : in  std_logic;
      core_cycles : in  std_logic_vector(31 downto 0);
      npu_cycles  : in  std_logic_vector(31 downto 0);
      features    : in  std_logic_vector(31 downto 0);   -- 특징 4개 (8비트씩, 0번이 하위 바이트)
      logits      : in  std_logic_vector(15 downto 0);   -- logit 2개 (signed 8비트씩)
      core_start  : out std_logic;                       -- 한 클럭 '1'
      irq         : out std_logic;                       -- 완료 sticky (레벨)

      -- SPI 엔진 결과 (입력)와 명령 (출력)
      spi_busy     : in  std_logic;
      spi_done     : in  std_logic;                       -- 한 클럭 '1'
      spi_rdata    : in  std_logic_vector(7 downto 0);
      spi_rdata16  : in  std_logic_vector(15 downto 0);
      spi_start    : out std_logic;                       -- 한 클럭 '1'
      spi_read     : out std_logic;                       -- '1' 읽기, '0' 쓰기
      spi_read_two : out std_logic;                       -- '1'이면 두 바이트 읽기
      spi_address  : out std_logic_vector(6 downto 0);
      spi_wdata    : out std_logic_vector(7 downto 0);

      -- 모터·안전 관측값 (입력), 제어 레지스터 (출력), 직교 엔코더 (입력·출력)
      motor_fault_latched    : in  std_logic;
      motor_warning          : in  std_logic;
      motor_derated          : in  std_logic;
      motor_watchdog_fault   : in  std_logic;
      motor_fault_cause      : in  std_logic_vector(1 downto 0);
      motor_fault_consec     : in  std_logic_vector(7 downto 0);
      motor_abnormal_count   : in  std_logic_vector(15 downto 0);
      motor_speed_reference  : in  std_logic_vector(12 downto 0);
      motor_measured_speed   : in  std_logic_vector(12 downto 0);
      motor_requested_duty   : in  std_logic_vector(12 downto 0);
      motor_pid_integral     : in  std_logic_vector(31 downto 0);
      motor_armed_status     : in  std_logic;
      motor_watchdog_count   : in  std_logic_vector(31 downto 0);
      ps_heartbeat           : out std_logic;                       -- 한 클럭 '1'
      open_loop_enable       : out std_logic;                       -- 리셋 '0'
      anti_windup_enable     : out std_logic;                       -- 리셋 '1'
      open_loop_duty         : out std_logic_vector(12 downto 0);   -- 리셋 0
      kp_gain                : out std_logic_vector(17 downto 0);   -- 리셋 DEFAULT_KP
      ki_gain                : out std_logic_vector(17 downto 0);   -- 리셋 DEFAULT_KI
      quad_direction         : in  std_logic;
      quad_position          : in  std_logic_vector(31 downto 0);
      quad_illegal_fault     : in  std_logic;
      quad_illegal_count     : in  std_logic_vector(15 downto 0);
      quad_timeout_fault     : in  std_logic;
      quad_overflow_fault    : in  std_logic;
      quad_position_wr_en    : out std_logic;                       -- 한 클럭 '1'
      quad_position_wr_value : out std_logic_vector(31 downto 0)
   );
end entity axi_registers;

architecture rtl of axi_registers is

   -- 쓰기 보관 : AW와 W가 다른 클럭에 와도 각각 보관한다.
   signal address_pending : std_logic;
   signal data_pending    : std_logic;
   signal write_address   : register_address;
   signal write_data      : std_logic_vector(31 downto 0);
   signal write_strobes   : std_logic_vector(3 downto 0);
   signal write_commit    : std_logic;                       -- 주소와 데이터가 모였고 BVALID가 없음

   -- 상태
   signal visible_busy    : std_logic;                       -- 코어 바쁨 또는 시작 펄스 클럭
   signal sticky_done     : std_logic;                       -- 코어 완료 (CONTROL bit1이나 새 시작으로 지움)
   signal sticky_error    : std_logic;                       -- 바쁠 때 시작 요청
   signal spi_done_sticky : std_logic;                       -- SPI 완료 (새 SPI 시작으로 지움)

begin

   ---------------------------------------------------------
   -- 조합 출력 : ready, write_commit, 상태
   ---------------------------------------------------------
   s_axi_awready <= aresetn and not address_pending and not s_axi_bvalid;
   s_axi_wready  <= aresetn and not data_pending and not s_axi_bvalid;
   s_axi_arready <= aresetn and not s_axi_rvalid;
   write_commit  <= address_pending and data_pending and not s_axi_bvalid;
   visible_busy  <= core_busy or core_start;
   irq           <= sticky_done;

   ---------------------------------------------------------
   -- 쓰기 주소·데이터 보관 (순차)
   ---------------------------------------------------------
   -- AW를 받은 에지에 주소를 보관하고 write_commit 에지에 비운다.
   write_address_proc : process (aclk) is
   begin

      if rising_edge(aclk) then
         if (aresetn = '0') then
            address_pending <= '0';
            write_address   <= (others => '0');
         else
            if (s_axi_awready = '1' and s_axi_awvalid = '1') then
               address_pending <= '1';
               write_address   <= s_axi_awaddr;
            end if;
            if (write_commit = '1') then
               address_pending <= '0';
            end if;
         end if;
      end if;

   end process write_address_proc;

   -- W를 받은 에지에 데이터와 byte strobe를 보관하고 write_commit 에지에 비운다.
   write_data_proc : process (aclk) is
   begin

      if rising_edge(aclk) then
         if (aresetn = '0') then
            data_pending  <= '0';
            write_data    <= (others => '0');
            write_strobes <= (others => '0');
         else
            if (s_axi_wready = '1' and s_axi_wvalid = '1') then
               data_pending  <= '1';
               write_data    <= s_axi_wdata;
               write_strobes <= s_axi_wstrb;
            end if;
            if (write_commit = '1') then
               data_pending <= '0';
            end if;
         end if;
      end if;

   end process write_data_proc;

   ---------------------------------------------------------
   -- 쓰기 응답 (순차)
   ---------------------------------------------------------
   -- write_commit 에지에 BVALID = '1'과 BRESP. BREADY를 받은 에지에 BVALID = '0'.
   -- SLVERR : CONTROL 시작(bit0)을 바쁠 때 요청, SPI 명령을 바쁠 때 요청하거나 4바이트가 아닌 쓰기,
   --          쓰기 주소 표(CONTROL, SPI_COMMAND, HEARTBEAT, CONTROL_2, OPEN_LOOP_DUTY, KP·KI_GAIN,
   --          QUAD_POSITION)에 없는 주소
   write_response_proc : process (aclk) is
   begin

      if rising_edge(aclk) then
         if (aresetn = '0') then
            s_axi_bvalid <= '0';
            s_axi_bresp  <= AXI_OKAY;
         else
            if (s_axi_bvalid = '1' and s_axi_bready = '1') then
               s_axi_bvalid <= '0';
            end if;
            if (write_commit = '1') then
               s_axi_bvalid <= '1';
               s_axi_bresp  <= AXI_OKAY;

               case write_address is

                  when ADDR_CONTROL =>

                     if (write_strobes(0) = '1' and write_data(0) = '1' and visible_busy = '1') then
                        s_axi_bresp <= AXI_SLVERR;
                     end if;

                  when ADDR_SPI_COMMAND =>

                     if (write_strobes = x"F" and write_data(31) = '1') then
                        if (spi_busy = '1' or spi_start = '1') then
                           s_axi_bresp <= AXI_SLVERR;
                        end if;
                     elsif (write_strobes /= x"0") then
                        s_axi_bresp <= AXI_SLVERR;
                     end if;

                  when ADDR_HEARTBEAT | ADDR_CONTROL_2 | ADDR_OPEN_LOOP_DUTY |
                       ADDR_KP_GAIN | ADDR_KI_GAIN | ADDR_QUAD_POSITION =>

                     null;

                  when others =>

                     s_axi_bresp <= AXI_SLVERR;

               end case;

            end if;
         end if;
      end if;

   end process write_response_proc;

   ---------------------------------------------------------
   -- 레지스터 쓰기와 명령 펄스 (순차)
   ---------------------------------------------------------
   -- 명령 펄스 네 개는 기본 '0'이다 (마지막 대입이 이김). write_commit 에지에 주소별로 쓴다.
   --   CONTROL        bit0 = 1 (strobe 0) : 바쁘지 않으면 core_start
   --   SPI_COMMAND    4바이트 쓰기, bit31 = 1, SPI 쉬는 중 : bit7 읽기, bit8 두 바이트, bit6:0 주소,
   --                  bit23:16 쓰기 데이터를 저장하고 spi_start
   --   HEARTBEAT      bit0 = 1 (strobe 0) : ps_heartbeat
   --   CONTROL_2      strobe 0 : bit0 open_loop_enable, bit1 anti_windup_enable
   --   OPEN_LOOP_DUTY strobe 0이나 1 : 13비트 전체를 쓴다 (strobe 하나만 있어도 두 바이트 모두 바뀐다)
   --   KP·KI_GAIN     4바이트 쓰기만 : 18비트. 부분 쓰기는 OKAY 응답에 값은 그대로다
   --   QUAD_POSITION  4바이트 쓰기만 : quad_position_wr_value와 quad_position_wr_en
   register_write_proc : process (aclk) is
   begin

      if rising_edge(aclk) then
         core_start          <= '0';
         spi_start           <= '0';
         ps_heartbeat        <= '0';
         quad_position_wr_en <= '0';

         if (aresetn = '0') then
            spi_read               <= '0';
            spi_read_two           <= '0';
            spi_address            <= (others => '0');
            spi_wdata              <= (others => '0');
            open_loop_enable       <= '0';
            anti_windup_enable     <= '1';
            open_loop_duty         <= (others => '0');
            kp_gain                <= DEFAULT_KP;
            ki_gain                <= DEFAULT_KI;
            quad_position_wr_value <= (others => '0');
         elsif (write_commit = '1') then

            case write_address is

               when ADDR_CONTROL =>

                  if (write_strobes(0) = '1' and write_data(0) = '1' and visible_busy = '0') then
                     core_start <= '1';
                  end if;

               when ADDR_SPI_COMMAND =>

                  if (write_strobes = x"F" and write_data(31) = '1' and
                      spi_busy = '0' and spi_start = '0') then
                     spi_read     <= write_data(7);
                     spi_read_two <= write_data(8);
                     spi_address  <= write_data(6 downto 0);
                     spi_wdata    <= write_data(23 downto 16);
                     spi_start    <= '1';
                  end if;

               when ADDR_HEARTBEAT =>

                  if (write_strobes(0) = '1' and write_data(0) = '1') then
                     ps_heartbeat <= '1';
                  end if;

               when ADDR_CONTROL_2 =>

                  if (write_strobes(0) = '1') then
                     open_loop_enable   <= write_data(0);
                     anti_windup_enable <= write_data(1);
                  end if;

               when ADDR_OPEN_LOOP_DUTY =>

                  if (write_strobes(0) = '1' or write_strobes(1) = '1') then
                     open_loop_duty <= write_data(12 downto 0);
                  end if;

               when ADDR_KP_GAIN =>

                  if (write_strobes = x"F") then
                     kp_gain <= write_data(17 downto 0);
                  end if;

               when ADDR_KI_GAIN =>

                  if (write_strobes = x"F") then
                     ki_gain <= write_data(17 downto 0);
                  end if;

               when ADDR_QUAD_POSITION =>

                  if (write_strobes = x"F") then
                     quad_position_wr_en    <= '1';
                     quad_position_wr_value <= write_data;
                  end if;

               when others =>

                  null;

            end case;

         end if;
      end if;

   end process register_write_proc;

   ---------------------------------------------------------
   -- 완료·오류 상태 (순차)
   ---------------------------------------------------------
   -- core_done과 spi_done을 sticky로 보관한다. 같은 에지의 SW 쓰기가 완료보다 뒤에 있어 이긴다 (마지막 대입).
   --   CONTROL bit1 = 1 : sticky_done, sticky_error를 지운다
   --   CONTROL bit0 = 1 : 바쁘면 sticky_error = '1', 아니면 두 상태를 지운다 (새 시작)
   --   SPI 시작이 받아들여지면 spi_done_sticky를 지운다
   status_latch_proc : process (aclk) is
   begin

      if rising_edge(aclk) then
         if (aresetn = '0') then
            sticky_done     <= '0';
            sticky_error    <= '0';
            spi_done_sticky <= '0';
         else
            if (core_done = '1') then
               sticky_done <= '1';
            end if;
            if (spi_done = '1') then
               spi_done_sticky <= '1';
            end if;
            if (write_commit = '1') then
               if (write_address = ADDR_CONTROL and write_strobes(0) = '1') then
                  if (write_data(1) = '1') then
                     sticky_done  <= '0';
                     sticky_error <= '0';
                  end if;
                  if (write_data(0) = '1') then
                     if (visible_busy = '1') then
                        sticky_error <= '1';
                     else
                        sticky_done  <= '0';
                        sticky_error <= '0';
                     end if;
                  end if;
               elsif (write_address = ADDR_SPI_COMMAND and write_strobes = x"F" and
                      write_data(31) = '1' and spi_busy = '0' and spi_start = '0') then
                  spi_done_sticky <= '0';
               end if;
            end if;
         end if;
      end if;

   end process status_latch_proc;

   ---------------------------------------------------------
   -- 읽기 (순차)
   ---------------------------------------------------------
   -- AR을 받은 에지의 값을 RREADY까지 유지한다. 표에 없는 주소는 RDATA 0과 SLVERR이다.
   -- 비트 배치 (높은 비트부터) :
   --   STATUS      watchdog_fault, derated, warning, fault_latched, sticky_error, sticky_done, visible_busy (bit6:0)
   --   SPI_STATUS  done sticky (bit17), 바쁨 (bit16), 두 바이트 읽기면 rdata16, 아니면 rdata (bit7:0)
   --   SAFETY      abnormal_count (31:16), 0 (15:12), fault_cause (11:10), derated, warning, consec (7:0)
   --   QUAD_STATUS overflow, timeout, illegal, direction (bit3:0)
   --   LOGIT·GAIN  signed 값을 32비트로 부호 확장
   register_read_proc : process (aclk) is
   begin

      if rising_edge(aclk) then
         if (aresetn = '0') then
            s_axi_rvalid <= '0';
            s_axi_rresp  <= AXI_OKAY;
            s_axi_rdata  <= (others => '0');
         else
            if (s_axi_rvalid = '1' and s_axi_rready = '1') then
               s_axi_rvalid <= '0';
            end if;
            if (s_axi_arready = '1' and s_axi_arvalid = '1') then
               s_axi_rvalid <= '1';
               s_axi_rresp  <= AXI_OKAY;

               case s_axi_araddr is

                  when ADDR_CONTROL | ADDR_HEARTBEAT =>

                     s_axi_rdata <= (others => '0');

                  when ADDR_STATUS =>

                     s_axi_rdata <=
                     (
                        31 downto 7 => '0'
                     ) & motor_watchdog_fault &
                        motor_derated & motor_warning & motor_fault_latched & sticky_error & sticky_done & visible_busy;

                  when ADDR_CLASS =>

                     s_axi_rdata <= (31 downto 1 => '0') & core_class;

                  when ADDR_TOTAL_CYCLES =>

                     s_axi_rdata <= core_cycles;

                  when ADDR_NPU_CYCLES =>

                     s_axi_rdata <= npu_cycles;

                  when ADDR_FEATURE_0 =>

                     s_axi_rdata <= x"000000" & features(7 downto 0);

                  when ADDR_FEATURE_1 =>

                     s_axi_rdata <= x"000000" & features(15 downto 8);

                  when ADDR_FEATURE_2 =>

                     s_axi_rdata <= x"000000" & features(23 downto 16);

                  when ADDR_FEATURE_3 =>

                     s_axi_rdata <= x"000000" & features(31 downto 24);

                  when ADDR_LOGIT_0 =>

                     s_axi_rdata <= std_logic_vector(resize(signed(logits(7 downto 0)), 32));

                  when ADDR_LOGIT_1 =>

                     s_axi_rdata <= std_logic_vector(resize(signed(logits(15 downto 8)), 32));

                  when ADDR_SPI_STATUS =>

                     if (spi_read_two = '1') then
                        s_axi_rdata <= (31 downto 18 => '0') & spi_done_sticky & (spi_busy or spi_start) & spi_rdata16;
                     else
                        s_axi_rdata <=
                        (
                           31 downto 18 => '0'
                        ) & spi_done_sticky &
                           (spi_busy or spi_start
                           ) & x"00" & spi_rdata;
                     end if;

                  when ADDR_SAFETY =>

                     s_axi_rdata <= motor_abnormal_count & x"0" & motor_fault_cause &
                                    motor_derated & motor_warning & motor_fault_consec;

                  when ADDR_SPEED_TARGET =>

                     s_axi_rdata <= (31 downto 13 => '0') & motor_speed_reference;

                  when ADDR_SPEED_MEASURED =>

                     s_axi_rdata <= (31 downto 13 => '0') & motor_measured_speed;

                  when ADDR_MOTOR_DUTY =>

                     s_axi_rdata <= (31 downto 13 => '0') & motor_requested_duty;

                  when ADDR_PID_INTEGRAL =>

                     s_axi_rdata <= motor_pid_integral;

                  when ADDR_MOTOR_ARMED =>

                     s_axi_rdata <= (31 downto 1 => '0') & motor_armed_status;

                  when ADDR_WATCHDOG_COUNT =>

                     s_axi_rdata <= motor_watchdog_count;

                  when ADDR_CONTROL_2 =>

                     s_axi_rdata <= (31 downto 2 => '0') & anti_windup_enable & open_loop_enable;

                  when ADDR_OPEN_LOOP_DUTY =>

                     s_axi_rdata <= (31 downto 13 => '0') & open_loop_duty;

                  when ADDR_KP_GAIN =>

                     s_axi_rdata <= std_logic_vector(resize(signed(kp_gain), 32));

                  when ADDR_KI_GAIN =>

                     s_axi_rdata <= std_logic_vector(resize(signed(ki_gain), 32));

                  when ADDR_QUAD_STATUS =>

                     s_axi_rdata <=
                     (
                        31 downto 4 => '0'
                     ) & quad_overflow_fault & quad_timeout_fault & quad_illegal_fault & quad_direction;

                  when ADDR_QUAD_POSITION =>

                     s_axi_rdata <= quad_position;

                  when ADDR_QUAD_ILLEGAL =>

                     s_axi_rdata <= x"0000" & quad_illegal_count;

                  when others =>

                     s_axi_rdata <= (others => '0');
                     s_axi_rresp <= AXI_SLVERR;

               end case;

            end if;
         end if;
      end if;

   end process register_read_proc;

end architecture rtl;
