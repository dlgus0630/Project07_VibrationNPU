------------------------------------------------------------
-- axi_vibration_impl : 진동 가속기 최상위 구조 (레지스터, FFT·NPU 코어, 센서 SPI 연결)
------------------------------------------------------------
-- 영역 : 가속기 (fourier/vhdl)
-- 목적 : 하위 모듈을 연결한다. 상태와 연산은 하위 모듈에 있고, 이 파일에는 연결, 리셋 극성 변환, BRAM 주소 변환만 있다.
--        포트와 generic은 블록 디자인이 쓰는 axi_vibration_top 계약이다. 레지스터 주소는 vibration_regs.vhd에 있다.
-- 구조 : 레지스터  S_AXI (AXI4-Lite, 주소 12비트) ↔ U_REGS. U_REGS core_start → U_CORE, U_CORE 상태·결과 → U_REGS
--        BRAM      U_CORE ↔ M_BRAM (word 주소 × 4 = byte 주소 0 ~ 4092)
--        센서 SPI  U_REGS spi_* → U_SPI → mpu_sclk·mpu_mosi·mpu_cs_n, mpu_miso → U_MISO_SYNC → U_SPI
--        모터 블록 class_valid·class_id (= U_CORE done·class_id) → 모터 블록. motor_*·quad_* 입력 → U_REGS 읽기.
--                  제어 설정 (open_loop_*, anti_windup_enable, kp·ki_gain), 위치 쓰기, ps_heartbeat는 U_REGS → 모터 블록
-- 클럭 : aclk 하나 (블록 디자인의 FCLK_CLK0, 100 MHz). 모터 블록도 같은 클럭과 리셋을 쓴다 (vivado/create_fourier.tcl).
--        aresetn은 proc_sys_reset의 peripheral_aresetn (aclk 동기)이고, rst = not aresetn을 모든 하위 모듈에 준다.
--        비동기 입력은 mpu_miso 하나이며 U_MISO_SYNC가 2단 동기화한다.
-- generic : CLK_HZ  aclk 주파수 (기본 100 MHz). U_SPI에만 넘긴다 (SPI_HZ 기본 1 MHz → SCLK 1 MHz).
-- 알려진 동작 : s_axi_awprot·s_axi_arprot는 받기만 하고 쓰지 않는다.
--              hidden은 U_CORE에서 나오지만 이 파일에서 읽는 곳이 없다 (BRAM word 260 ~ 263으로만 나간다).
-- 생성물 : tools/generate_vhdl_wrappers.py가 이 entity를 주석까지 복사해 axi_vibration_top.vhd를 만든다.
--          생성기가 주석 속 영문, ':', ';'까지 이름으로 읽으므로 entity 안 주석에는 이것들을 쓰지 않는다.
-- 기준 : SystemVerilog판 fourier/rtl/io/axi_vibration_top.sv, Verilog 참조와 출력이 클럭 단위로 같다
--        (tb_axi_vibration_top_equivalence, VHDL 쪽은 axi_vibration_top.vhd 래퍼). VHDL판 시험은 tb_axi.
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

------------------------------------------------------------
-- generic과 입출력 포트
-- 포트 순서는 기능 묶음 순서다 (입력과 출력이 묶음마다 바뀐다). 블록 디자인 계약이라 바꾸지 않는다.
-- attribute는 블록 디자인이 버스 인터페이스를 알아보는 이름표다.
------------------------------------------------------------
entity axi_vibration_impl is
   generic (
      CLK_HZ : integer := 100000000
   );
   port (
      -- 클럭과 리셋 (입력, 리셋은 0일 때)
      aclk                   : in  std_logic;
      aresetn                : in  std_logic;

      -- 처리 시스템의 레지스터 버스 (쓰기 주소, 쓰기 데이터, 쓰기 응답, 읽기 주소, 읽기 데이터)
      s_axi_awaddr           : in  std_logic_vector(11 downto 0);
      s_axi_awprot           : in  std_logic_vector(2 downto 0);
      s_axi_awvalid          : in  std_logic;
      s_axi_awready          : out std_logic;
      s_axi_wdata            : in  std_logic_vector(31 downto 0);
      s_axi_wstrb            : in  std_logic_vector(3 downto 0);
      s_axi_wvalid           : in  std_logic;
      s_axi_wready           : out std_logic;
      s_axi_bresp            : out std_logic_vector(1 downto 0);
      s_axi_bvalid           : out std_logic;
      s_axi_bready           : in  std_logic;
      s_axi_araddr           : in  std_logic_vector(11 downto 0);
      s_axi_arprot           : in  std_logic_vector(2 downto 0);
      s_axi_arvalid          : in  std_logic;
      s_axi_arready          : out std_logic;
      s_axi_rdata            : out std_logic_vector(31 downto 0);
      s_axi_rresp            : out std_logic_vector(1 downto 0);
      s_axi_rvalid           : out std_logic;
      s_axi_rready           : in  std_logic;

      -- 블록 메모리 포트 (바이트 주소, 읽기 지연 1클럭)
      m_bram_clk             : out std_logic;
      m_bram_rst             : out std_logic;
      m_bram_en              : out std_logic;
      m_bram_we              : out std_logic_vector(3 downto 0);
      m_bram_addr            : out std_logic_vector(31 downto 0);
      m_bram_wdata           : out std_logic_vector(31 downto 0);
      m_bram_rdata           : in  std_logic_vector(31 downto 0);

      -- 가속도 센서 직렬 버스 (출력 3개, 입력 1개는 비동기)
      mpu_sclk               : out std_logic;
      mpu_mosi               : out std_logic;
      mpu_miso               : in  std_logic;
      mpu_cs_n               : out std_logic;

      -- 완료 인터럽트와 분류 결과 (출력)
      irq                    : out std_logic;
      class_valid            : out std_logic;
      class_id               : out std_logic;

      -- 모터 블록의 안전 감시 상태 (입력)
      motor_fault_latched    : in  std_logic;
      motor_warning          : in  std_logic;
      motor_derated          : in  std_logic;
      motor_watchdog_fault   : in  std_logic;
      motor_fault_cause      : in  std_logic_vector(1 downto 0);
      motor_fault_consec     : in  std_logic_vector(7 downto 0);
      motor_abnormal_count   : in  std_logic_vector(15 downto 0);

      -- 처리 시스템 생존 신호 (출력)
      ps_heartbeat           : out std_logic;

      -- 모터 블록의 속도와 제어 관측값 (입력)
      motor_speed_reference  : in  std_logic_vector(12 downto 0);
      motor_measured_speed   : in  std_logic_vector(12 downto 0);
      motor_requested_duty   : in  std_logic_vector(12 downto 0);
      motor_pid_integral     : in  std_logic_vector(31 downto 0);
      motor_armed_status     : in  std_logic;
      motor_watchdog_count   : in  std_logic_vector(31 downto 0);

      -- 모터 제어 설정 레지스터 (출력)
      open_loop_enable       : out std_logic;
      anti_windup_enable     : out std_logic;
      open_loop_duty         : out std_logic_vector(12 downto 0);
      kp_gain                : out std_logic_vector(17 downto 0);
      ki_gain                : out std_logic_vector(17 downto 0);

      -- 직교 엔코더 관측값 (입력)
      quad_direction         : in  std_logic;
      quad_position          : in  std_logic_vector(31 downto 0);
      quad_illegal_fault     : in  std_logic;
      quad_illegal_count     : in  std_logic_vector(15 downto 0);
      quad_timeout_fault     : in  std_logic;
      quad_overflow_fault    : in  std_logic;

      -- 직교 위치 쓰기 (출력)
      quad_position_wr_en    : out std_logic;
      quad_position_wr_value : out std_logic_vector(31 downto 0)
   );
   attribute x_interface_info : string;
   attribute x_interface_parameter : string;
   attribute x_interface_mode : string;
   attribute x_interface_info of aclk : signal is "xilinx.com:signal:clock:1.0 ACLK CLK";
   attribute x_interface_parameter of aclk : signal is
      "ASSOCIATED_BUSIF S_AXI:M_BRAM, ASSOCIATED_RESET aresetn, FREQ_HZ 100000000";
   attribute x_interface_info of aresetn : signal is "xilinx.com:signal:reset:1.0 ARESETN RST";
   attribute x_interface_parameter of aresetn : signal is "POLARITY ACTIVE_LOW";
   attribute x_interface_info of s_axi_awaddr : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWADDR";
   attribute x_interface_parameter of s_axi_awaddr : signal is "PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 12";
   attribute x_interface_info of s_axi_awprot : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWPROT";
   attribute x_interface_info of s_axi_awvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWVALID";
   attribute x_interface_info of s_axi_awready : signal is "xilinx.com:interface:aximm:1.0 S_AXI AWREADY";
   attribute x_interface_info of s_axi_wdata : signal is "xilinx.com:interface:aximm:1.0 S_AXI WDATA";
   attribute x_interface_info of s_axi_wstrb : signal is "xilinx.com:interface:aximm:1.0 S_AXI WSTRB";
   attribute x_interface_info of s_axi_wvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI WVALID";
   attribute x_interface_info of s_axi_wready : signal is "xilinx.com:interface:aximm:1.0 S_AXI WREADY";
   attribute x_interface_info of s_axi_bresp : signal is "xilinx.com:interface:aximm:1.0 S_AXI BRESP";
   attribute x_interface_info of s_axi_bvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI BVALID";
   attribute x_interface_info of s_axi_bready : signal is "xilinx.com:interface:aximm:1.0 S_AXI BREADY";
   attribute x_interface_info of s_axi_araddr : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARADDR";
   attribute x_interface_info of s_axi_arprot : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARPROT";
   attribute x_interface_info of s_axi_arvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARVALID";
   attribute x_interface_info of s_axi_arready : signal is "xilinx.com:interface:aximm:1.0 S_AXI ARREADY";
   attribute x_interface_info of s_axi_rdata : signal is "xilinx.com:interface:aximm:1.0 S_AXI RDATA";
   attribute x_interface_info of s_axi_rresp : signal is "xilinx.com:interface:aximm:1.0 S_AXI RRESP";
   attribute x_interface_info of s_axi_rvalid : signal is "xilinx.com:interface:aximm:1.0 S_AXI RVALID";
   attribute x_interface_info of s_axi_rready : signal is "xilinx.com:interface:aximm:1.0 S_AXI RREADY";
   attribute x_interface_info of m_bram_clk : signal is "xilinx.com:interface:bram:1.0 M_BRAM CLK";
   attribute x_interface_mode of m_bram_clk : signal is "MASTER";
   attribute x_interface_parameter of m_bram_clk : signal is "MEM_SIZE 4096, MEM_WIDTH 32, MASTER_TYPE BRAM_CTRL";
   attribute x_interface_info of m_bram_rst : signal is "xilinx.com:interface:bram:1.0 M_BRAM RST";
   attribute x_interface_info of m_bram_en : signal is "xilinx.com:interface:bram:1.0 M_BRAM EN";
   attribute x_interface_info of m_bram_we : signal is "xilinx.com:interface:bram:1.0 M_BRAM WE";
   attribute x_interface_info of m_bram_addr : signal is "xilinx.com:interface:bram:1.0 M_BRAM ADDR";
   attribute x_interface_info of m_bram_wdata : signal is "xilinx.com:interface:bram:1.0 M_BRAM DIN";
   attribute x_interface_info of m_bram_rdata : signal is "xilinx.com:interface:bram:1.0 M_BRAM DOUT";
end entity axi_vibration_impl;

architecture structural of axi_vibration_impl is

   signal rst : std_logic;   -- 동기 리셋 ('1' = 리셋) = not aresetn

   -- U_REGS ↔ U_CORE
   signal core_start        : std_logic;                       -- 시작 펄스 (U_REGS → U_CORE)
   signal core_busy         : std_logic;
   signal core_done         : std_logic;                       -- 완료 (한 클럭)
   signal core_class        : std_logic;
   signal total_cycles      : std_logic_vector(31 downto 0);   -- start부터 done까지 클럭 수
   signal npu_cycles        : std_logic_vector(31 downto 0);
   signal features          : std_logic_vector(31 downto 0);
   signal hidden            : std_logic_vector(31 downto 0);   -- 읽는 곳 없음 (BRAM으로만 나간다)
   signal logits            : std_logic_vector(15 downto 0);
   signal bram_word_address : std_logic_vector(9 downto 0);    -- U_CORE의 BRAM word 주소

   -- U_REGS ↔ U_SPI
   signal spi_start         : std_logic;
   signal spi_read          : std_logic;
   signal spi_read_two      : std_logic;
   signal spi_address       : std_logic_vector(6 downto 0);
   signal spi_write_data    : std_logic_vector(7 downto 0);
   signal spi_read_data     : std_logic_vector(7 downto 0);
   signal spi_read_data16   : std_logic_vector(15 downto 0);
   signal spi_busy          : std_logic;
   signal spi_done          : std_logic;
   signal miso_synchronized : std_logic;                       -- U_MISO_SYNC 출력 (aclk 도메인)

begin

   -- 리셋 극성, BRAM 클럭·리셋·byte 주소, 분류 결과 출력만 만든다.
   rst         <= not aresetn;
   m_bram_clk  <= aclk;
   m_bram_rst  <= rst;
   m_bram_addr <= x"00000" & bram_word_address & "00";
   class_valid <= core_done;
   class_id    <= core_class;

   ---------------------------------------------------------
   -- U_REGS : AXI 레지스터 (명령, 상태 읽기, SPI 명령, 모터 설정)
   ---------------------------------------------------------
   U_REGS : entity work.axi_registers(rtl)
      port map (
         aclk          => aclk,
         aresetn       => aresetn,
         s_axi_awaddr  => s_axi_awaddr,
         s_axi_awvalid => s_axi_awvalid,
         s_axi_awready => s_axi_awready,
         s_axi_wdata   => s_axi_wdata,
         s_axi_wstrb   => s_axi_wstrb,
         s_axi_wvalid  => s_axi_wvalid,
         s_axi_wready  => s_axi_wready,
         s_axi_bresp   => s_axi_bresp,
         s_axi_bvalid  => s_axi_bvalid,
         s_axi_bready  => s_axi_bready,
         s_axi_araddr  => s_axi_araddr,
         s_axi_arvalid => s_axi_arvalid,
         s_axi_arready => s_axi_arready,
         s_axi_rdata   => s_axi_rdata,
         s_axi_rresp   => s_axi_rresp,
         s_axi_rvalid  => s_axi_rvalid,
         s_axi_rready  => s_axi_rready,

         core_busy   => core_busy,
         core_done   => core_done,
         core_class  => core_class,
         core_cycles => total_cycles,
         npu_cycles  => npu_cycles,
         features    => features,
         logits      => logits,
         core_start  => core_start,
         irq         => irq,

         spi_busy     => spi_busy,
         spi_done     => spi_done,
         spi_rdata    => spi_read_data,
         spi_rdata16  => spi_read_data16,
         spi_start    => spi_start,
         spi_read     => spi_read,
         spi_read_two => spi_read_two,
         spi_address  => spi_address,
         spi_wdata    => spi_write_data,

         motor_fault_latched    => motor_fault_latched,
         motor_warning          => motor_warning,
         motor_derated          => motor_derated,
         motor_watchdog_fault   => motor_watchdog_fault,
         motor_fault_cause      => motor_fault_cause,
         motor_fault_consec     => motor_fault_consec,
         motor_abnormal_count   => motor_abnormal_count,
         motor_speed_reference  => motor_speed_reference,
         motor_measured_speed   => motor_measured_speed,
         motor_requested_duty   => motor_requested_duty,
         motor_pid_integral     => motor_pid_integral,
         motor_armed_status     => motor_armed_status,
         motor_watchdog_count   => motor_watchdog_count,
         ps_heartbeat           => ps_heartbeat,
         open_loop_enable       => open_loop_enable,
         anti_windup_enable     => anti_windup_enable,
         open_loop_duty         => open_loop_duty,
         kp_gain                => kp_gain,
         ki_gain                => ki_gain,
         quad_direction         => quad_direction,
         quad_position          => quad_position,
         quad_illegal_fault     => quad_illegal_fault,
         quad_illegal_count     => quad_illegal_count,
         quad_timeout_fault     => quad_timeout_fault,
         quad_overflow_fault    => quad_overflow_fault,
         quad_position_wr_en    => quad_position_wr_en,
         quad_position_wr_value => quad_position_wr_value
      );

   ---------------------------------------------------------
   -- U_CORE : FFT → NPU → BRAM 결과 저장
   ---------------------------------------------------------
   U_CORE : entity work.vibration_core(rtl)
      port map (
         clk        => aclk,
         rst        => rst,
         start      => core_start,
         busy       => core_busy,
         done       => core_done,
         cycles     => total_cycles,
         npu_cycles => npu_cycles,
         features   => features,
         hidden     => hidden,
         logits     => logits,
         class_id   => core_class,
         bram_en    => m_bram_en,
         bram_we    => m_bram_we,
         bram_addr  => bram_word_address,
         bram_wdata => m_bram_wdata,
         bram_rdata => m_bram_rdata
      );

   ---------------------------------------------------------
   -- U_MISO_SYNC : 센서 MISO를 aclk에 2단 동기화
   ---------------------------------------------------------
   U_MISO_SYNC : entity work.input_sync(rtl)
      port map (
         clk      => aclk,
         rst      => rst,
         async_in => mpu_miso,
         sync_out => miso_synchronized
      );

   ---------------------------------------------------------
   -- U_SPI : 센서 레지스터 SPI 마스터 (Mode 0)
   ---------------------------------------------------------
   U_SPI : entity work.mpu_reg_spi(rtl)
      generic map (
         CLK_HZ => CLK_HZ
      )
      port map (
         clk      => aclk,
         rst      => rst,
         start    => spi_start,
         rd       => spi_read,
         read_two => spi_read_two,
         addr     => spi_address,
         wdata    => spi_write_data,
         rdata    => spi_read_data,
         rdata16  => spi_read_data16,
         busy     => spi_busy,
         done     => spi_done,
         sclk     => mpu_sclk,
         mosi     => mpu_mosi,
         miso     => miso_synchronized,
         cs_n     => mpu_cs_n
      );

end architecture structural;
