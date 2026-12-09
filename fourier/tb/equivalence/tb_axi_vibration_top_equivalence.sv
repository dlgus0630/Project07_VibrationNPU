//------------------------------------------------------------
// axi_vibration_top 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : axi_vibration_top     (SV, fourier/rtl/io/axi_vibration_top.sv)
//        axi_vibration_top_ref (Verilog 참조, reference/verilog_2026-09/rtl/axi_vibration_top.v)
//        axi_vibration_top_vhd (VHDL, fourier/vhdl/axi_vibration_top.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 구성 : axi_vibration_top_three_way → 한 CLK_HZ 설정으로 세 판을 나란히 두고, 출력 비교 task를 가진다
//        tb_axi_vibration_top_equivalence → 무작위 AXI 마스터와 상태 입력을 만들고, 두 설정을 매 클럭 비교한다
//          u_default : CLK_HZ 100 MHz → SPI 반주기 50클럭 (보드 설정)
//          u_fast    : CLK_HZ 2 MHz → SPI 반주기 1클럭. 전송이 짧아 SPI 명령·상태 읽기·done이 자주 겹친다
// 확인 : 같은 입력을 세 판에 넣고 출력 28개를 신호마다 이름으로 비교한다.
//        리셋 전 → 1 ns에 한 번. BRAM 포트는 판마다 리셋 전 값이 달라 따로 다룬다(check_before_reset 설명)
//        무작위 구간 → 하강 에지 1 ns 뒤(delta가 모두 끝난 뒤) 비교하고 입력을 바꾼다(매 클럭).
//                      VHDL의 m_bram_clk <= aclk는 한 delta 늦게 바뀌므로 에지와 같은 시각에는 비교하지 않는다.
//                      m_bram_clk는 두 에지 1 ns 뒤마다 aclk와 같은지 따로 확인한다.
// 자극 : AW, W, AR은 각자 무작위 시점에 시작하고 ready까지 valid를 유지한다(1%는 일찍 내려 규칙 위반도 넣음).
//        쓰기 주소는 CONTROL과 SPI_COMMAND에, 읽기 주소는 STATUS와 SPI_STATUS에 무게를 두고,
//        표의 모든 주소, 표에 없는 주소, 정렬 안 된 주소를 섞는다. bready·rready는 무작위로 늦춘다.
//        모터·엔코더 상태, MISO, BRAM 읽기 데이터도 무작위로 바꾸고, 리셋은 드물게 넣는다.
//        한 클럭에 겹치는 사건(start 펄스 클럭의 상태 읽기, done 클럭의 쓰기)은 횟수를 세어 0이 아님을 확인한다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_axi_vibration_top_equivalence …"를 출력하고 끝낸다.
//        모두 같고 사건이 모두 나오면 "TEST PASS tb_axi_vibration_top_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 설정 하나 : 같은 입력을 받는 세 판과 출력 비교
//------------------------------------------------------------
module axi_vibration_top_three_way
   import constants_pkg::*;
   import axi_regs_pkg::*;
#(
   parameter int unsigned CLK_HZ = constants_pkg::CLK_HZ,   // 시스템 클럭 주파수 (SPI 분주 결정)
   parameter string       LABEL  = "default"                // FAIL 메시지에 붙이는 이름
) (
   // TB 공통 입력 : 클럭·리셋, AXI 마스터
   input  logic                        aclk,
   input  logic                        aresetn,
   input  logic [AXI_ADDR_W-1:0]       s_axi_awaddr,
   input  logic [AXI_PROT_W-1:0]       s_axi_awprot,
   input  logic                        s_axi_awvalid,
   input  logic [AXI_DATA_W-1:0]       s_axi_wdata,
   input  logic [AXI_STRB_W-1:0]       s_axi_wstrb,
   input  logic                        s_axi_wvalid,
   input  logic                        s_axi_bready,
   input  logic [AXI_ADDR_W-1:0]       s_axi_araddr,
   input  logic [AXI_PROT_W-1:0]       s_axi_arprot,
   input  logic                        s_axi_arvalid,
   input  logic                        s_axi_rready,
   // TB 공통 입력 : BRAM 읽기 데이터, 센서 MISO, 모터·엔코더 상태
   input  logic [BRAM_DATA_W-1:0]      m_bram_rdata,
   input  logic                        mpu_miso,
   input  logic                        motor_fault_latched,
   input  logic                        motor_warning,
   input  logic                        motor_derated,
   input  logic                        motor_watchdog_fault,
   input  logic [FAULT_CAUSE_W-1:0]    motor_fault_cause,
   input  logic [FAULT_CONSEC_W-1:0]   motor_fault_consec,
   input  logic [ABNORMAL_COUNT_W-1:0] motor_abnormal_count,
   input  logic [SPEED_W-1:0]          motor_speed_reference,
   input  logic [SPEED_W-1:0]          motor_measured_speed,
   input  logic [SPEED_W-1:0]          motor_requested_duty,
   input  logic [COUNTER_W-1:0]        motor_pid_integral,
   input  logic                        motor_armed_status,
   input  logic [COUNTER_W-1:0]        motor_watchdog_count,
   input  logic                        quad_direction,
   input  logic [COUNTER_W-1:0]        quad_position,
   input  logic                        quad_illegal_fault,
   input  logic [ILLEGAL_COUNT_W-1:0]  quad_illegal_count,
   input  logic                        quad_timeout_fault,
   input  logic                        quad_overflow_fault,
   // SystemVerilog판의 AXI 핸드셰이크 출력 (TB 마스터가 쓴다)
   output logic                        awready,
   output logic                        wready,
   output logic                        arready,
   output logic                        bvalid,
   output logic [AXI_RESP_W-1:0]       bresp,
   output logic                        rvalid,
   output logic [AXI_RESP_W-1:0]       rresp
);

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // SETTLE : 클럭 에지 뒤 m_bram_clk를 비교하기까지 기다리는 시간
   localparam realtime SETTLE = 1ns;

   //---------------------------------------------------------
   // DUT 연결용 신호 : 읽는 선
   //---------------------------------------------------------
   // SystemVerilog판 출력
   logic                        awready_sv;
   logic                        wready_sv;
   logic [AXI_RESP_W-1:0]       bresp_sv;
   logic                        bvalid_sv;
   logic                        arready_sv;
   logic [AXI_DATA_W-1:0]       rdata_sv;
   logic [AXI_RESP_W-1:0]       rresp_sv;
   logic                        rvalid_sv;
   logic                        bram_clk_sv;
   logic                        bram_rst_sv;
   logic                        bram_en_sv;
   logic [BRAM_WE_W-1:0]        bram_we_sv;
   logic [M_BRAM_ADDR_W-1:0]    bram_addr_sv;
   logic [BRAM_DATA_W-1:0]      bram_wdata_sv;
   logic                        sclk_sv;
   logic                        mosi_sv;
   logic                        cs_n_sv;
   logic                        irq_sv;
   logic                        class_valid_sv;
   logic                        class_id_sv;
   logic                        heartbeat_sv;
   logic                        open_loop_sv;
   logic                        anti_windup_sv;
   logic [SPEED_W-1:0]          duty_sv;
   logic [GAIN_W-1:0]           kp_sv;
   logic [GAIN_W-1:0]           ki_sv;
   logic                        quad_wr_en_sv;
   logic [COUNTER_W-1:0]        quad_wr_value_sv;

   // Verilog 참조 출력
   logic                        awready_ref;
   logic                        wready_ref;
   logic [AXI_RESP_W-1:0]       bresp_ref;
   logic                        bvalid_ref;
   logic                        arready_ref;
   logic [AXI_DATA_W-1:0]       rdata_ref;
   logic [AXI_RESP_W-1:0]       rresp_ref;
   logic                        rvalid_ref;
   logic                        bram_clk_ref;
   logic                        bram_rst_ref;
   logic                        bram_en_ref;
   logic [BRAM_WE_W-1:0]        bram_we_ref;
   logic [M_BRAM_ADDR_W-1:0]    bram_addr_ref;
   logic [BRAM_DATA_W-1:0]      bram_wdata_ref;
   logic                        sclk_ref;
   logic                        mosi_ref;
   logic                        cs_n_ref;
   logic                        irq_ref;
   logic                        class_valid_ref;
   logic                        class_id_ref;
   logic                        heartbeat_ref;
   logic                        open_loop_ref;
   logic                        anti_windup_ref;
   logic [SPEED_W-1:0]          duty_ref;
   logic [GAIN_W-1:0]           kp_ref;
   logic [GAIN_W-1:0]           ki_ref;
   logic                        quad_wr_en_ref;
   logic [COUNTER_W-1:0]        quad_wr_value_ref;

   // VHDL판 출력
   logic                        awready_vhd;
   logic                        wready_vhd;
   logic [AXI_RESP_W-1:0]       bresp_vhd;
   logic                        bvalid_vhd;
   logic                        arready_vhd;
   logic [AXI_DATA_W-1:0]       rdata_vhd;
   logic [AXI_RESP_W-1:0]       rresp_vhd;
   logic                        rvalid_vhd;
   logic                        bram_clk_vhd;
   logic                        bram_rst_vhd;
   logic                        bram_en_vhd;
   logic [BRAM_WE_W-1:0]        bram_we_vhd;
   logic [M_BRAM_ADDR_W-1:0]    bram_addr_vhd;
   logic [BRAM_DATA_W-1:0]      bram_wdata_vhd;
   logic                        sclk_vhd;
   logic                        mosi_vhd;
   logic                        cs_n_vhd;
   logic                        irq_vhd;
   logic                        class_valid_vhd;
   logic                        class_id_vhd;
   logic                        heartbeat_vhd;
   logic                        open_loop_vhd;
   logic                        anti_windup_vhd;
   logic [SPEED_W-1:0]          duty_vhd;
   logic [GAIN_W-1:0]           kp_vhd;
   logic [GAIN_W-1:0]           ki_vhd;
   logic                        quad_wr_en_vhd;
   logic [COUNTER_W-1:0]        quad_wr_value_vhd;


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = axi_vibration_top 포트, 오른쪽 = 보조 모듈 신호
   //---------------------------------------------------------
   axi_vibration_top #(
      .CLK_HZ (CLK_HZ)
   ) u_sv (
      .aclk                   (aclk),
      .aresetn                (aresetn),
      .s_axi_awaddr           (s_axi_awaddr),
      .s_axi_awprot           (s_axi_awprot),
      .s_axi_awvalid          (s_axi_awvalid),
      .s_axi_awready          (awready_sv),
      .s_axi_wdata            (s_axi_wdata),
      .s_axi_wstrb            (s_axi_wstrb),
      .s_axi_wvalid           (s_axi_wvalid),
      .s_axi_wready           (wready_sv),
      .s_axi_bresp            (bresp_sv),
      .s_axi_bvalid           (bvalid_sv),
      .s_axi_bready           (s_axi_bready),
      .s_axi_araddr           (s_axi_araddr),
      .s_axi_arprot           (s_axi_arprot),
      .s_axi_arvalid          (s_axi_arvalid),
      .s_axi_arready          (arready_sv),
      .s_axi_rdata            (rdata_sv),
      .s_axi_rresp            (rresp_sv),
      .s_axi_rvalid           (rvalid_sv),
      .s_axi_rready           (s_axi_rready),
      .m_bram_clk             (bram_clk_sv),
      .m_bram_rst             (bram_rst_sv),
      .m_bram_en              (bram_en_sv),
      .m_bram_we              (bram_we_sv),
      .m_bram_addr            (bram_addr_sv),
      .m_bram_wdata           (bram_wdata_sv),
      .m_bram_rdata           (m_bram_rdata),
      .mpu_sclk               (sclk_sv),
      .mpu_mosi               (mosi_sv),
      .mpu_miso               (mpu_miso),
      .mpu_cs_n               (cs_n_sv),
      .irq                    (irq_sv),
      .class_valid            (class_valid_sv),
      .class_id               (class_id_sv),
      .motor_fault_latched    (motor_fault_latched),
      .motor_warning          (motor_warning),
      .motor_derated          (motor_derated),
      .motor_watchdog_fault   (motor_watchdog_fault),
      .motor_fault_cause      (motor_fault_cause),
      .motor_fault_consec     (motor_fault_consec),
      .motor_abnormal_count   (motor_abnormal_count),
      .ps_heartbeat           (heartbeat_sv),
      .motor_speed_reference  (motor_speed_reference),
      .motor_measured_speed   (motor_measured_speed),
      .motor_requested_duty   (motor_requested_duty),
      .motor_pid_integral     (motor_pid_integral),
      .motor_armed_status     (motor_armed_status),
      .motor_watchdog_count   (motor_watchdog_count),
      .open_loop_enable       (open_loop_sv),
      .anti_windup_enable     (anti_windup_sv),
      .open_loop_duty         (duty_sv),
      .kp_gain                (kp_sv),
      .ki_gain                (ki_sv),
      .quad_direction         (quad_direction),
      .quad_position          (quad_position),
      .quad_illegal_fault     (quad_illegal_fault),
      .quad_illegal_count     (quad_illegal_count),
      .quad_timeout_fault     (quad_timeout_fault),
      .quad_overflow_fault    (quad_overflow_fault),
      .quad_position_wr_en    (quad_wr_en_sv),
      .quad_position_wr_value (quad_wr_value_sv)
   );

   axi_vibration_top_ref #(
      .CLK_HZ (CLK_HZ)
   ) u_ref (
      .aclk                   (aclk),
      .aresetn                (aresetn),
      .s_axi_awaddr           (s_axi_awaddr),
      .s_axi_awprot           (s_axi_awprot),
      .s_axi_awvalid          (s_axi_awvalid),
      .s_axi_awready          (awready_ref),
      .s_axi_wdata            (s_axi_wdata),
      .s_axi_wstrb            (s_axi_wstrb),
      .s_axi_wvalid           (s_axi_wvalid),
      .s_axi_wready           (wready_ref),
      .s_axi_bresp            (bresp_ref),
      .s_axi_bvalid           (bvalid_ref),
      .s_axi_bready           (s_axi_bready),
      .s_axi_araddr           (s_axi_araddr),
      .s_axi_arprot           (s_axi_arprot),
      .s_axi_arvalid          (s_axi_arvalid),
      .s_axi_arready          (arready_ref),
      .s_axi_rdata            (rdata_ref),
      .s_axi_rresp            (rresp_ref),
      .s_axi_rvalid           (rvalid_ref),
      .s_axi_rready           (s_axi_rready),
      .m_bram_clk             (bram_clk_ref),
      .m_bram_rst             (bram_rst_ref),
      .m_bram_en              (bram_en_ref),
      .m_bram_we              (bram_we_ref),
      .m_bram_addr            (bram_addr_ref),
      .m_bram_wdata           (bram_wdata_ref),
      .m_bram_rdata           (m_bram_rdata),
      .mpu_sclk               (sclk_ref),
      .mpu_mosi               (mosi_ref),
      .mpu_miso               (mpu_miso),
      .mpu_cs_n               (cs_n_ref),
      .irq                    (irq_ref),
      .class_valid            (class_valid_ref),
      .class_id               (class_id_ref),
      .motor_fault_latched    (motor_fault_latched),
      .motor_warning          (motor_warning),
      .motor_derated          (motor_derated),
      .motor_watchdog_fault   (motor_watchdog_fault),
      .motor_fault_cause      (motor_fault_cause),
      .motor_fault_consec     (motor_fault_consec),
      .motor_abnormal_count   (motor_abnormal_count),
      .ps_heartbeat           (heartbeat_ref),
      .motor_speed_reference  (motor_speed_reference),
      .motor_measured_speed   (motor_measured_speed),
      .motor_requested_duty   (motor_requested_duty),
      .motor_pid_integral     (motor_pid_integral),
      .motor_armed_status     (motor_armed_status),
      .motor_watchdog_count   (motor_watchdog_count),
      .open_loop_enable       (open_loop_ref),
      .anti_windup_enable     (anti_windup_ref),
      .open_loop_duty         (duty_ref),
      .kp_gain                (kp_ref),
      .ki_gain                (ki_ref),
      .quad_direction         (quad_direction),
      .quad_position          (quad_position),
      .quad_illegal_fault     (quad_illegal_fault),
      .quad_illegal_count     (quad_illegal_count),
      .quad_timeout_fault     (quad_timeout_fault),
      .quad_overflow_fault    (quad_overflow_fault),
      .quad_position_wr_en    (quad_wr_en_ref),
      .quad_position_wr_value (quad_wr_value_ref)
   );

   axi_vibration_top_vhd #(
      .CLK_HZ (CLK_HZ)
   ) u_vhd (
      .aclk                   (aclk),
      .aresetn                (aresetn),
      .s_axi_awaddr           (s_axi_awaddr),
      .s_axi_awprot           (s_axi_awprot),
      .s_axi_awvalid          (s_axi_awvalid),
      .s_axi_awready          (awready_vhd),
      .s_axi_wdata            (s_axi_wdata),
      .s_axi_wstrb            (s_axi_wstrb),
      .s_axi_wvalid           (s_axi_wvalid),
      .s_axi_wready           (wready_vhd),
      .s_axi_bresp            (bresp_vhd),
      .s_axi_bvalid           (bvalid_vhd),
      .s_axi_bready           (s_axi_bready),
      .s_axi_araddr           (s_axi_araddr),
      .s_axi_arprot           (s_axi_arprot),
      .s_axi_arvalid          (s_axi_arvalid),
      .s_axi_arready          (arready_vhd),
      .s_axi_rdata            (rdata_vhd),
      .s_axi_rresp            (rresp_vhd),
      .s_axi_rvalid           (rvalid_vhd),
      .s_axi_rready           (s_axi_rready),
      .m_bram_clk             (bram_clk_vhd),
      .m_bram_rst             (bram_rst_vhd),
      .m_bram_en              (bram_en_vhd),
      .m_bram_we              (bram_we_vhd),
      .m_bram_addr            (bram_addr_vhd),
      .m_bram_wdata           (bram_wdata_vhd),
      .m_bram_rdata           (m_bram_rdata),
      .mpu_sclk               (sclk_vhd),
      .mpu_mosi               (mosi_vhd),
      .mpu_miso               (mpu_miso),
      .mpu_cs_n               (cs_n_vhd),
      .irq                    (irq_vhd),
      .class_valid            (class_valid_vhd),
      .class_id               (class_id_vhd),
      .motor_fault_latched    (motor_fault_latched),
      .motor_warning          (motor_warning),
      .motor_derated          (motor_derated),
      .motor_watchdog_fault   (motor_watchdog_fault),
      .motor_fault_cause      (motor_fault_cause),
      .motor_fault_consec     (motor_fault_consec),
      .motor_abnormal_count   (motor_abnormal_count),
      .ps_heartbeat           (heartbeat_vhd),
      .motor_speed_reference  (motor_speed_reference),
      .motor_measured_speed   (motor_measured_speed),
      .motor_requested_duty   (motor_requested_duty),
      .motor_pid_integral     (motor_pid_integral),
      .motor_armed_status     (motor_armed_status),
      .motor_watchdog_count   (motor_watchdog_count),
      .open_loop_enable       (open_loop_vhd),
      .anti_windup_enable     (anti_windup_vhd),
      .open_loop_duty         (duty_vhd),
      .kp_gain                (kp_vhd),
      .ki_gain                (ki_vhd),
      .quad_direction         (quad_direction),
      .quad_position          (quad_position),
      .quad_illegal_fault     (quad_illegal_fault),
      .quad_illegal_count     (quad_illegal_count),
      .quad_timeout_fault     (quad_timeout_fault),
      .quad_overflow_fault    (quad_overflow_fault),
      .quad_position_wr_en    (quad_wr_en_vhd),
      .quad_position_wr_value (quad_wr_value_vhd)
   );

   //---------------------------------------------------------
   // 출력 : SystemVerilog판 AXI 핸드셰이크를 최상위 TB로 내보낸다
   //---------------------------------------------------------
   assign awready = awready_sv;
   assign wready  = wready_sv;
   assign arready = arready_sv;
   assign bvalid  = bvalid_sv;
   assign bresp   = bresp_sv;
   assign rvalid  = rvalid_sv;
   assign rresp   = rresp_sv;


   //---------------------------------------------------------
   // 공통 task : 비교 (최상위 TB가 계층 이름으로 부른다)
   //---------------------------------------------------------
   // 한 신호를 세 판에서 비교한다. 다르면 이름과 세 값을 출력하고 멈춘다
   task automatic check_signal(input string name, input int unsigned cycle,
                               input logic [AXI_DATA_W-1:0] value_sv,
                               input logic [AXI_DATA_W-1:0] value_ref,
                               input logic [AXI_DATA_W-1:0] value_vhd);
      if (value_sv !== value_ref || value_sv !== value_vhd) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence %s %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                  LABEL, name, cycle, $realtime, value_sv, value_ref, value_vhd);
         $finish;
      end
   endtask

   // 두 판만 비교한다 (리셋 전 BRAM 포트)
   task automatic check_pair(input string name, input logic [AXI_DATA_W-1:0] value_sv,
                             input logic [AXI_DATA_W-1:0] value_ref);
      if (value_sv !== value_ref) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence %s %s before reset: sv=%h ref=%h", LABEL, name,
                  value_sv, value_ref);
         $finish;
      end
   endtask

   // 출력 28개를 모두 비교한다
   task automatic check_outputs(input int unsigned cycle);
      check_signal("s_axi_awready",          cycle, awready_sv,       awready_ref,       awready_vhd);
      check_signal("s_axi_wready",           cycle, wready_sv,        wready_ref,        wready_vhd);
      check_signal("s_axi_bresp",            cycle, bresp_sv,         bresp_ref,         bresp_vhd);
      check_signal("s_axi_bvalid",           cycle, bvalid_sv,        bvalid_ref,        bvalid_vhd);
      check_signal("s_axi_arready",          cycle, arready_sv,       arready_ref,       arready_vhd);
      check_signal("s_axi_rdata",            cycle, rdata_sv,         rdata_ref,         rdata_vhd);
      check_signal("s_axi_rresp",            cycle, rresp_sv,         rresp_ref,         rresp_vhd);
      check_signal("s_axi_rvalid",           cycle, rvalid_sv,        rvalid_ref,        rvalid_vhd);
      check_signal("m_bram_clk",             cycle, bram_clk_sv,      bram_clk_ref,      bram_clk_vhd);
      check_signal("m_bram_rst",             cycle, bram_rst_sv,      bram_rst_ref,      bram_rst_vhd);
      check_signal("m_bram_en",              cycle, bram_en_sv,       bram_en_ref,       bram_en_vhd);
      check_signal("m_bram_we",              cycle, bram_we_sv,       bram_we_ref,       bram_we_vhd);
      check_signal("m_bram_addr",            cycle, bram_addr_sv,     bram_addr_ref,     bram_addr_vhd);
      check_signal("m_bram_wdata",           cycle, bram_wdata_sv,    bram_wdata_ref,    bram_wdata_vhd);
      check_signal("mpu_sclk",               cycle, sclk_sv,          sclk_ref,          sclk_vhd);
      check_signal("mpu_mosi",               cycle, mosi_sv,          mosi_ref,          mosi_vhd);
      check_signal("mpu_cs_n",               cycle, cs_n_sv,          cs_n_ref,          cs_n_vhd);
      check_signal("irq",                    cycle, irq_sv,           irq_ref,           irq_vhd);
      check_signal("class_valid",            cycle, class_valid_sv,   class_valid_ref,   class_valid_vhd);
      check_signal("class_id",               cycle, class_id_sv,      class_id_ref,      class_id_vhd);
      check_signal("ps_heartbeat",           cycle, heartbeat_sv,     heartbeat_ref,     heartbeat_vhd);
      check_signal("open_loop_enable",       cycle, open_loop_sv,     open_loop_ref,     open_loop_vhd);
      check_signal("anti_windup_enable",     cycle, anti_windup_sv,   anti_windup_ref,   anti_windup_vhd);
      check_signal("open_loop_duty",         cycle, duty_sv,          duty_ref,          duty_vhd);
      check_signal("kp_gain",                cycle, kp_sv,            kp_ref,            kp_vhd);
      check_signal("ki_gain",                cycle, ki_sv,            ki_ref,            ki_vhd);
      check_signal("quad_position_wr_en",    cycle, quad_wr_en_sv,    quad_wr_en_ref,    quad_wr_en_vhd);
      check_signal("quad_position_wr_value", cycle, quad_wr_value_sv, quad_wr_value_ref, quad_wr_value_vhd);
   endtask

   // 첫 리셋 전 : 레지스터 출력은 세 판 모두 X로 같아야 한다. BRAM 포트만 판마다 다르다.
   //   m_bram_wdata : SystemVerilog의 always_comb는 0 시각에 한 번 계산되어 상수 비트가 0이고,
   //                  Verilog 참조의 always @(*)는 계산되지 않아 모두 X다 → 비교하지 않고 값만 기록한다
   //   VHDL판 BRAM 포트 넷 : 코어 상태가 integer라 리셋 전에도 값이 정해져 있다
   //                         → VHDL은 BRAM 포트를 빼고 비교한다
   task automatic check_before_reset();
      check_signal("s_axi_awready",          0, awready_sv,       awready_ref,       awready_vhd);
      check_signal("s_axi_wready",           0, wready_sv,        wready_ref,        wready_vhd);
      check_signal("s_axi_bresp",            0, bresp_sv,         bresp_ref,         bresp_vhd);
      check_signal("s_axi_bvalid",           0, bvalid_sv,        bvalid_ref,        bvalid_vhd);
      check_signal("s_axi_arready",          0, arready_sv,       arready_ref,       arready_vhd);
      check_signal("s_axi_rdata",            0, rdata_sv,         rdata_ref,         rdata_vhd);
      check_signal("s_axi_rresp",            0, rresp_sv,         rresp_ref,         rresp_vhd);
      check_signal("s_axi_rvalid",           0, rvalid_sv,        rvalid_ref,        rvalid_vhd);
      check_signal("m_bram_clk",             0, bram_clk_sv,      bram_clk_ref,      bram_clk_vhd);
      check_signal("m_bram_rst",             0, bram_rst_sv,      bram_rst_ref,      bram_rst_vhd);
      check_pair("m_bram_en",                   bram_en_sv,       bram_en_ref);
      check_pair("m_bram_we",                   bram_we_sv,       bram_we_ref);
      check_pair("m_bram_addr",                 bram_addr_sv,     bram_addr_ref);
      check_signal("mpu_sclk",               0, sclk_sv,          sclk_ref,          sclk_vhd);
      check_signal("mpu_mosi",               0, mosi_sv,          mosi_ref,          mosi_vhd);
      check_signal("mpu_cs_n",               0, cs_n_sv,          cs_n_ref,          cs_n_vhd);
      check_signal("irq",                    0, irq_sv,           irq_ref,           irq_vhd);
      check_signal("class_valid",            0, class_valid_sv,   class_valid_ref,   class_valid_vhd);
      check_signal("class_id",               0, class_id_sv,      class_id_ref,      class_id_vhd);
      check_signal("ps_heartbeat",           0, heartbeat_sv,     heartbeat_ref,     heartbeat_vhd);
      check_signal("open_loop_enable",       0, open_loop_sv,     open_loop_ref,     open_loop_vhd);
      check_signal("anti_windup_enable",     0, anti_windup_sv,   anti_windup_ref,   anti_windup_vhd);
      check_signal("open_loop_duty",         0, duty_sv,          duty_ref,          duty_vhd);
      check_signal("kp_gain",                0, kp_sv,            kp_ref,            kp_vhd);
      check_signal("ki_gain",                0, ki_sv,            ki_ref,            ki_vhd);
      check_signal("quad_position_wr_en",    0, quad_wr_en_sv,    quad_wr_en_ref,    quad_wr_en_vhd);
      check_signal("quad_position_wr_value", 0, quad_wr_value_sv, quad_wr_value_ref, quad_wr_value_vhd);
      $display("tb_axi_vibration_top_equivalence %s before first reset: m_bram_wdata sv=%h ref=%h vhd=%h; VHDL BRAM port en=%b we=%h addr=%h; other outputs equal",
               LABEL, bram_wdata_sv, bram_wdata_ref, bram_wdata_vhd, bram_en_vhd, bram_we_vhd, bram_addr_vhd);
   endtask


   //---------------------------------------------------------
   // 연속 감시 : m_bram_clk는 aclk 그대로. 두 에지 1 ns 뒤마다 확인한다
   //---------------------------------------------------------
   always @(aclk) begin : bram_clock_proc
      #SETTLE;
      if (bram_clk_sv !== aclk || bram_clk_ref !== aclk || bram_clk_vhd !== aclk) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence %s m_bram_clk is not aclk at %0t ps: sv=%b ref=%b vhd=%b aclk=%b",
                  LABEL, $realtime, bram_clk_sv, bram_clk_ref, bram_clk_vhd, aclk);
         $finish;
      end
   end

endmodule : axi_vibration_top_three_way


//------------------------------------------------------------
// 최상위 TB : 무작위 AXI 마스터와 상태 입력, 두 설정(기본, 빠른 SPI)
//------------------------------------------------------------
// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_axi_vibration_top_equivalence;
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import axi_regs_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned CYCLES        = 400_000;
   localparam int unsigned SEED          = 20261208;
   localparam int unsigned FAST_CLK_HZ   = 2_000_000;  // SPI 1 MHz와 함께 반주기 1클럭
   localparam int unsigned RESET_CYCLES  = 2;
   localparam int unsigned RST_RANGE     = 20_000;     // 리셋을 넣을 확률 1/20,000
   localparam int unsigned RST_HOLD_MAX  = 3;
   localparam int unsigned VALID_RANGE   = 4;          // 쉬는 채널이 새로 시작할 확률 1/4
   localparam int unsigned VIOLATION     = 100;        // valid를 일찍 내릴 확률 1/100
   localparam int unsigned STALL_RANGE   = 64;         // bready·rready를 오래 멈출 확률 1/64
   localparam int unsigned STALL_MAX     = 40;
   localparam int unsigned INPUT_RANGE   = 32;         // 상태 입력 묶음을 바꿀 확률 1/32
   // 시간 상수 : CLK_HALF는 반 주기 (주기 10 ns), PRE_RESET은 첫 비교 시각, SETTLE은 하강 에지 뒤 비교까지
   localparam realtime     CLK_HALF      = 5ns;
   localparam realtime     PRE_RESET     = 1ns;
   localparam realtime     SETTLE        = 1ns;
   // 표에 없는 주소와 쓰기 데이터 패턴
   localparam int unsigned INVALID_ADDRESSES = 5;
   localparam logic [AXI_ADDR_W-1:0] INVALID [INVALID_ADDRESSES] = '{'h002, 'h003, 'h018, 'h084, 'hFFC};
   localparam int unsigned DATA_PATTERNS = 8;
   localparam logic [AXI_DATA_W-1:0] PATTERN [DATA_PATTERNS] = '{
      32'h0000_0001,   // start
      32'h0000_0002,   // clear
      32'h0000_0003,   // clear + start
      32'h8000_00F5,   // SPI 1바이트 읽기 0x75
      32'h8000_01BB,   // SPI 2바이트 읽기 0x3B
      32'h8001_006B,   // SPI 쓰기 0x6B = 0x01
      32'hFFFF_FE0C,   // 음수 이득 -500
      32'h0000_09C4    // duty 2500
   };

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (두 설정, 여섯 인스턴스가 같은 입력을 받는다)
   logic                        clk                   = 1'b0;
   logic                        aresetn               = 1'b0;
   logic [AXI_ADDR_W-1:0]       s_axi_awaddr          = '0;
   logic [AXI_PROT_W-1:0]       s_axi_awprot          = '0;
   logic                        s_axi_awvalid         = 1'b0;
   logic [AXI_DATA_W-1:0]       s_axi_wdata           = '0;
   logic [AXI_STRB_W-1:0]       s_axi_wstrb           = '0;
   logic                        s_axi_wvalid          = 1'b0;
   logic                        s_axi_bready          = 1'b0;
   logic [AXI_ADDR_W-1:0]       s_axi_araddr          = '0;
   logic [AXI_PROT_W-1:0]       s_axi_arprot          = '0;
   logic                        s_axi_arvalid         = 1'b0;
   logic                        s_axi_rready          = 1'b0;
   logic [BRAM_DATA_W-1:0]      m_bram_rdata          = '0;
   logic                        mpu_miso              = 1'b0;
   logic                        motor_fault_latched   = 1'b0;
   logic                        motor_warning         = 1'b0;
   logic                        motor_derated         = 1'b0;
   logic                        motor_watchdog_fault  = 1'b0;
   logic [FAULT_CAUSE_W-1:0]    motor_fault_cause     = '0;
   logic [FAULT_CONSEC_W-1:0]   motor_fault_consec    = '0;
   logic [ABNORMAL_COUNT_W-1:0] motor_abnormal_count  = '0;
   logic [SPEED_W-1:0]          motor_speed_reference = '0;
   logic [SPEED_W-1:0]          motor_measured_speed  = '0;
   logic [SPEED_W-1:0]          motor_requested_duty  = '0;
   logic [COUNTER_W-1:0]        motor_pid_integral    = '0;
   logic                        motor_armed_status    = 1'b0;
   logic [COUNTER_W-1:0]        motor_watchdog_count  = '0;
   logic                        quad_direction        = 1'b0;
   logic [COUNTER_W-1:0]        quad_position         = '0;
   logic                        quad_illegal_fault    = 1'b0;
   logic [ILLEGAL_COUNT_W-1:0]  quad_illegal_count    = '0;
   logic                        quad_timeout_fault    = 1'b0;
   logic                        quad_overflow_fault   = 1'b0;

   // 읽는 선 : 기본 설정 SystemVerilog판의 AXI 핸드셰이크 (마스터가 valid를 유지할지 정할 때 쓴다)
   logic                        s_axi_awready;
   logic                        s_axi_wready;
   logic                        s_axi_arready;
   logic                        s_axi_bvalid;
   logic [AXI_RESP_W-1:0]       s_axi_bresp;
   logic                        s_axi_rvalid;
   logic [AXI_RESP_W-1:0]       s_axi_rresp;

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   // 상승 에지에서 일어난 핸드셰이크
   logic                        aw_accepted = 1'b0;
   logic                        w_accepted  = 1'b0;
   logic                        ar_accepted = 1'b0;

   // 난수 시드, 리셋·응답 멈춤 남은 클럭, 실행 횟수
   int          seed              = SEED;
   int unsigned checks            = 0;
   int unsigned resets            = 0;
   int unsigned rst_left          = 0;
   int unsigned b_stall           = 0;
   int unsigned r_stall           = 0;
   int unsigned writes_ok         = 0;
   int unsigned writes_err        = 0;
   int unsigned reads_ok          = 0;
   int unsigned reads_err         = 0;
   int unsigned aw_first          = 0;
   int unsigned w_first           = 0;
   int unsigned b_waits           = 0;
   int unsigned violations        = 0;
   int unsigned core_starts       = 0;
   int unsigned busy_rejects      = 0;
   int unsigned core_dones        = 0;
   int unsigned spi_starts        = 0;
   int unsigned spi_dones         = 0;
   int unsigned fast_spi_dones    = 0;
   int unsigned heartbeats        = 0;
   int unsigned quad_presets      = 0;
   int unsigned gain_writes       = 0;
   int unsigned status_pulse      = 0;   // start 펄스 클럭에 STATUS 읽기
   int unsigned spi_pulse         = 0;   // SPI start 펄스 클럭에 SPI_STATUS 읽기 (기본)
   int unsigned fast_spi_pulse    = 0;   // 같음 (빠른 SPI)
   int unsigned done_writes       = 0;   // 코어 done 클럭에 CONTROL clear·start 처리
   int unsigned fast_spi_done_cmd = 0;   // SPI done 클럭에 SPI 명령 처리 (빠른 SPI)


   //---------------------------------------------------------
   // 두 설정 : 보조 모듈 (세 판씩)
   //---------------------------------------------------------
   // 기본 설정 : 핸드셰이크 출력을 TB 마스터가 쓴다
   axi_vibration_top_three_way #(
      .CLK_HZ (CLK_HZ),
      .LABEL  ("default")
   ) u_default (
      .aclk                  (clk),
      .aresetn               (aresetn),
      .s_axi_awaddr          (s_axi_awaddr),
      .s_axi_awprot          (s_axi_awprot),
      .s_axi_awvalid         (s_axi_awvalid),
      .s_axi_wdata           (s_axi_wdata),
      .s_axi_wstrb           (s_axi_wstrb),
      .s_axi_wvalid          (s_axi_wvalid),
      .s_axi_bready          (s_axi_bready),
      .s_axi_araddr          (s_axi_araddr),
      .s_axi_arprot          (s_axi_arprot),
      .s_axi_arvalid         (s_axi_arvalid),
      .s_axi_rready          (s_axi_rready),
      .m_bram_rdata          (m_bram_rdata),
      .mpu_miso              (mpu_miso),
      .motor_fault_latched   (motor_fault_latched),
      .motor_warning         (motor_warning),
      .motor_derated         (motor_derated),
      .motor_watchdog_fault  (motor_watchdog_fault),
      .motor_fault_cause     (motor_fault_cause),
      .motor_fault_consec    (motor_fault_consec),
      .motor_abnormal_count  (motor_abnormal_count),
      .motor_speed_reference (motor_speed_reference),
      .motor_measured_speed  (motor_measured_speed),
      .motor_requested_duty  (motor_requested_duty),
      .motor_pid_integral    (motor_pid_integral),
      .motor_armed_status    (motor_armed_status),
      .motor_watchdog_count  (motor_watchdog_count),
      .quad_direction        (quad_direction),
      .quad_position         (quad_position),
      .quad_illegal_fault    (quad_illegal_fault),
      .quad_illegal_count    (quad_illegal_count),
      .quad_timeout_fault    (quad_timeout_fault),
      .quad_overflow_fault   (quad_overflow_fault),
      .awready               (s_axi_awready),
      .wready                (s_axi_wready),
      .arready               (s_axi_arready),
      .bvalid                (s_axi_bvalid),
      .bresp                 (s_axi_bresp),
      .rvalid                (s_axi_rvalid),
      .rresp                 (s_axi_rresp)
   );

   // 빠른 SPI 설정 : 입력은 같고, 핸드셰이크 출력은 쓰지 않는다
   // (ready·valid 시각은 SPI 설정과 관계없고 출력 비교로 확인된다)
   axi_vibration_top_three_way #(
      .CLK_HZ (FAST_CLK_HZ),
      .LABEL  ("fast SPI")
   ) u_fast (
      .aclk                  (clk),
      .aresetn               (aresetn),
      .s_axi_awaddr          (s_axi_awaddr),
      .s_axi_awprot          (s_axi_awprot),
      .s_axi_awvalid         (s_axi_awvalid),
      .s_axi_wdata           (s_axi_wdata),
      .s_axi_wstrb           (s_axi_wstrb),
      .s_axi_wvalid          (s_axi_wvalid),
      .s_axi_bready          (s_axi_bready),
      .s_axi_araddr          (s_axi_araddr),
      .s_axi_arprot          (s_axi_arprot),
      .s_axi_arvalid         (s_axi_arvalid),
      .s_axi_rready          (s_axi_rready),
      .m_bram_rdata          (m_bram_rdata),
      .mpu_miso              (mpu_miso),
      .motor_fault_latched   (motor_fault_latched),
      .motor_warning         (motor_warning),
      .motor_derated         (motor_derated),
      .motor_watchdog_fault  (motor_watchdog_fault),
      .motor_fault_cause     (motor_fault_cause),
      .motor_fault_consec    (motor_fault_consec),
      .motor_abnormal_count  (motor_abnormal_count),
      .motor_speed_reference (motor_speed_reference),
      .motor_measured_speed  (motor_measured_speed),
      .motor_requested_duty  (motor_requested_duty),
      .motor_pid_integral    (motor_pid_integral),
      .motor_armed_status    (motor_armed_status),
      .motor_watchdog_count  (motor_watchdog_count),
      .quad_direction        (quad_direction),
      .quad_position         (quad_position),
      .quad_illegal_fault    (quad_illegal_fault),
      .quad_illegal_count    (quad_illegal_count),
      .quad_timeout_fault    (quad_timeout_fault),
      .quad_overflow_fault   (quad_overflow_fault),
      .awready               (),
      .wready                (),
      .arready               (),
      .bvalid                (),
      .bresp                 (),
      .rvalid                (),
      .rresp                 ()
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 연속 감시 : 상승 에지에서 일어난 핸드셰이크
   //---------------------------------------------------------
   always @(posedge clk) begin : handshake_proc
      aw_accepted <= s_axi_awvalid && s_axi_awready;
      w_accepted  <= s_axi_wvalid && s_axi_wready;
      ar_accepted <= s_axi_arvalid && s_axi_arready;
   end


   //---------------------------------------------------------
   // 재현 가능한 난수와 주소·데이터·strobe 고르기
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction

   // 쓰기 주소 : CONTROL 20%, SPI_COMMAND 10%, 표에 없는 주소 6%, 아무 주소 2%,
   //             나머지는 0x000 ~ 0x080의 word 주소
   function automatic logic [AXI_ADDR_W-1:0] pick_address();
      int unsigned choice;
      choice = random_below(100);
      if (choice < 20) begin
         return REG_CONTROL;
      end
      if (choice < 30) begin
         return REG_SPI_COMMAND;
      end
      if (choice < 36) begin
         return INVALID[random_below(INVALID_ADDRESSES)];
      end
      if (choice < 38) begin
         return AXI_ADDR_W'($random(seed));
      end
      return AXI_ADDR_W'(random_below(REG_QUAD_ILLEGAL / 4 + 1) * 4);
   endfunction

   // 읽기 주소 : STATUS 20%, SPI_STATUS 20%, 나머지는 쓰기 주소와 같은 방식
   function automatic logic [AXI_ADDR_W-1:0] pick_read_address();
      int unsigned choice;
      choice = random_below(100);
      if (choice < 20) begin
         return REG_STATUS;
      end
      if (choice < 40) begin
         return REG_SPI_STATUS;
      end
      return pick_address();
   endfunction

   // 쓰기 데이터 : 반은 명령 패턴, 반은 무작위
   function automatic logic [AXI_DATA_W-1:0] pick_data();
      if (random_below(2) == 0) begin
         return PATTERN[random_below(DATA_PATTERNS)];
      end
      return $random(seed);
   endfunction

   // strobe : 4바이트 5/8, byte 0만 1/8, 0 1/8, 무작위 1/8
   function automatic logic [AXI_STRB_W-1:0] pick_strobe();
      int unsigned choice;
      choice = random_below(8);
      if (choice < 5) begin
         return '1;
      end
      if (choice == 5) begin
         return AXI_STRB_W'(1);
      end
      if (choice == 6) begin
         return '0;
      end
      return AXI_STRB_W'($random(seed));
   endfunction


   //---------------------------------------------------------
   // 공통 task : 이번 클럭 입력
   //---------------------------------------------------------
   // valid 유지 : 받기 전에는 유지(가끔 규칙 위반으로 내림), 받았으면 내리거나 새로 시작
   task automatic drive_channels();
      if (s_axi_awvalid && !aw_accepted) begin
         if (random_below(VIOLATION) == 0) begin
            s_axi_awvalid = 1'b0;
            violations++;
         end
      end
      else if (random_below(VALID_RANGE) == 0) begin
         s_axi_awvalid = 1'b1;
         s_axi_awaddr  = pick_address();
         s_axi_awprot  = AXI_PROT_W'($random(seed));
      end
      else begin
         s_axi_awvalid = 1'b0;
      end

      if (s_axi_wvalid && !w_accepted) begin
         if (random_below(VIOLATION) == 0) begin
            s_axi_wvalid = 1'b0;
            violations++;
         end
      end
      else if (random_below(VALID_RANGE) == 0) begin
         s_axi_wvalid = 1'b1;
         s_axi_wdata  = pick_data();
         s_axi_wstrb  = pick_strobe();
      end
      else begin
         s_axi_wvalid = 1'b0;
      end

      if (s_axi_arvalid && !ar_accepted) begin
         if (random_below(VIOLATION) == 0) begin
            s_axi_arvalid = 1'b0;
            violations++;
         end
      end
      else if (random_below(VALID_RANGE) == 0) begin
         s_axi_arvalid = 1'b1;
         s_axi_araddr  = pick_read_address();
         s_axi_arprot  = AXI_PROT_W'($random(seed));
      end
      else begin
         s_axi_arvalid = 1'b0;
      end

      // 응답 받기 : 대개 무작위, 가끔 오래 멈춤
      if (b_stall > 0) begin
         s_axi_bready = 1'b0;
         b_stall--;
      end
      else if (random_below(STALL_RANGE) == 0) begin
         s_axi_bready = 1'b0;
         b_stall      = random_below(STALL_MAX);
      end
      else begin
         s_axi_bready = random_below(2);
      end

      if (r_stall > 0) begin
         s_axi_rready = 1'b0;
         r_stall--;
      end
      else if (random_below(STALL_RANGE) == 0) begin
         s_axi_rready = 1'b0;
         r_stall      = random_below(STALL_MAX);
      end
      else begin
         s_axi_rready = random_below(2);
      end
   endtask

   task automatic drive_status();
      mpu_miso     = random_below(2);
      m_bram_rdata = $random(seed);
      if (random_below(INPUT_RANGE) == 0) begin
         {motor_fault_latched, motor_warning, motor_derated, motor_watchdog_fault} = 4'($random(seed));
         motor_fault_cause    = FAULT_CAUSE_W'($random(seed));
         motor_fault_consec   = FAULT_CONSEC_W'($random(seed));
         motor_abnormal_count = ABNORMAL_COUNT_W'($random(seed));
      end
      if (random_below(INPUT_RANGE) == 0) begin
         motor_speed_reference = SPEED_W'($random(seed));
         motor_measured_speed  = SPEED_W'($random(seed));
         motor_requested_duty  = SPEED_W'($random(seed));
         motor_pid_integral    = $random(seed);
         motor_armed_status    = random_below(2);
         motor_watchdog_count  = $random(seed);
      end
      if (random_below(INPUT_RANGE) == 0) begin
         {quad_direction, quad_illegal_fault, quad_timeout_fault, quad_overflow_fault} = 4'($random(seed));
         quad_position      = $random(seed);
         quad_illegal_count = ILLEGAL_COUNT_W'($random(seed));
      end
   endtask


   //---------------------------------------------------------
   // 연속 감시 : 실행 횟수
   // SystemVerilog판의 내부 신호로 센다 (세 판은 매 클럭 같음을 확인한다)
   //---------------------------------------------------------
   always @(posedge clk) begin : coverage_proc
      logic read_accept;
      read_accept = s_axi_arvalid && s_axi_arready;
      if (aresetn) begin
         if (s_axi_bvalid && s_axi_bready) begin
            if (s_axi_bresp == AXI_RESP_OKAY) begin
               writes_ok++;
            end
            else begin
               writes_err++;
            end
         end
         if (s_axi_rvalid && s_axi_rready) begin
            if (s_axi_rresp == AXI_RESP_OKAY) begin
               reads_ok++;
            end
            else begin
               reads_err++;
            end
         end
         aw_first          += (u_default.u_sv.aw_hold && !u_default.u_sv.w_hold);
         w_first           += (u_default.u_sv.w_hold && !u_default.u_sv.aw_hold);
         b_waits           += (s_axi_bvalid && !s_axi_bready);
         core_starts       += u_default.u_sv.start_pulse;
         busy_rejects      += (u_default.u_sv.write_fire && u_default.u_sv.control_start
                               && u_default.u_sv.visible_busy);
         core_dones        += u_default.u_sv.core_done;
         spi_starts        += u_default.u_sv.spi_start;
         spi_dones         += u_default.u_sv.spi_done;
         fast_spi_dones    += u_fast.u_sv.spi_done;
         heartbeats        += u_default.u_sv.ps_heartbeat;
         quad_presets      += u_default.u_sv.quad_position_wr_en;
         gain_writes       += (u_default.u_sv.write_fire
                               && (u_default.u_sv.kp_write || u_default.u_sv.ki_write));
         status_pulse      += (read_accept && s_axi_araddr == REG_STATUS
                               && u_default.u_sv.start_pulse && !u_default.u_sv.core_busy);
         spi_pulse         += (read_accept && s_axi_araddr == REG_SPI_STATUS
                               && u_default.u_sv.spi_start && !u_default.u_sv.spi_busy);
         fast_spi_pulse    += (read_accept && s_axi_araddr == REG_SPI_STATUS
                               && u_fast.u_sv.spi_start && !u_fast.u_sv.spi_busy);
         done_writes       += (u_default.u_sv.core_done && u_default.u_sv.write_fire
                               && (u_default.u_sv.control_clear || u_default.u_sv.control_start));
         fast_spi_done_cmd += (u_fast.u_sv.spi_done && u_fast.u_sv.write_fire
                               && u_fast.u_sv.spi_command);
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // 1단계 : 리셋 전
      #PRE_RESET;
      u_default.check_before_reset();
      u_fast.check_before_reset();
      checks++;

      // 리셋 중 한 번 비교하고 리셋을 푼다
      repeat (RESET_CYCLES) @(negedge clk);
      #SETTLE;
      u_default.check_outputs(0);
      u_fast.check_outputs(0);
      checks++;
      aresetn = 1'b1;

      // 2단계 : 무작위. 비교한 뒤 입력을 바꾼다
      for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
         if (rst_left > 0) begin
            aresetn = 1'b0;
            rst_left--;
         end
         else if (random_below(RST_RANGE) == 0) begin
            aresetn  = 1'b0;
            rst_left = random_below(RST_HOLD_MAX);
            resets++;
         end
         else begin
            aresetn = 1'b1;
         end
         drive_channels();
         drive_status();
         @(negedge clk);
         #SETTLE;
         u_default.check_outputs(cycle);
         u_fast.check_outputs(cycle);
         checks++;
      end

      // 실행 횟수 확인 : 하나라도 0이면 그 경우를 시험하지 못한 것이다
      if (writes_ok == 0 || writes_err == 0 || reads_ok == 0 || reads_err == 0) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence coverage: writes %0d/%0d reads %0d/%0d",
                  writes_ok, writes_err, reads_ok, reads_err);
         $finish;
      end
      if (aw_first == 0 || w_first == 0 || b_waits == 0 || resets == 0) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence coverage: AW first %0d W first %0d B waits %0d resets %0d",
                  aw_first, w_first, b_waits, resets);
         $finish;
      end
      if (core_starts == 0 || busy_rejects == 0 || core_dones == 0 || spi_starts == 0 || spi_dones == 0 ||
          fast_spi_dones == 0 || heartbeats == 0 || quad_presets == 0 || gain_writes == 0) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence coverage: core %0d/%0d/%0d SPI %0d/%0d fast SPI done %0d heartbeat %0d preset %0d gains %0d",
                  core_starts, busy_rejects, core_dones, spi_starts, spi_dones, fast_spi_dones, heartbeats,
                  quad_presets, gain_writes);
         $finish;
      end
      if (status_pulse == 0 || spi_pulse == 0 || fast_spi_pulse == 0 || done_writes == 0
          || fast_spi_done_cmd == 0) begin
         $display("TEST FAIL tb_axi_vibration_top_equivalence coverage: status in start pulse %0d SPI status in start pulse %0d/%0d CONTROL in done clock %0d fast SPI command in done clock %0d",
                  status_pulse, spi_pulse, fast_spi_pulse, done_writes, fast_spi_done_cmd);
         $finish;
      end

      $display("TEST PASS tb_axi_vibration_top_equivalence: SV, Verilog reference and VHDL equal signal by signal in both settings (default and %0d Hz) at %0d checks (before reset, every clock of %0d cycles); writes %0d OKAY / %0d SLVERR, reads %0d OKAY / %0d SLVERR, AW-first clocks %0d, W-first clocks %0d, B backpressure clocks %0d, valid violations %0d; core starts %0d, busy rejects %0d, core done %0d, SPI starts %0d, SPI done %0d (fast %0d), heartbeats %0d, position presets %0d, gain writes %0d, resets %0d; same-clock events: STATUS read in start pulse %0d, SPI_STATUS read in SPI start pulse %0d (fast %0d), CONTROL write in done clock %0d, fast SPI command in SPI done clock %0d",
               FAST_CLK_HZ, checks, CYCLES, writes_ok, writes_err, reads_ok, reads_err, aw_first, w_first, b_waits,
               violations,
               core_starts, busy_rejects, core_dones, spi_starts, spi_dones, fast_spi_dones, heartbeats, quad_presets,
               gain_writes, resets, status_pulse, spi_pulse, fast_spi_pulse, done_writes, fast_spi_done_cmd);
      $finish;
   end

endmodule : tb_axi_vibration_top_equivalence
