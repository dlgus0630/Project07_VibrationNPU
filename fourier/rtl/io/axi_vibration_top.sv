//------------------------------------------------------------
// axi_vibration_top : AXI4-Lite 제어 레지스터 블록 (BD module reference)
//------------------------------------------------------------
// 영역 : 입출력 (fourier/rtl/io). 기준 구성 코드다. 명세 : docs/modules/axi_vibration_top.md
// 담는 것 : 가속기 코어(vibration_core, BRAM 포트 B), 센서 SPI(mpu_reg_spi), MISO 2단 동기화,
//           레지스터(가속기 시작·상태, SPI 명령, heartbeat, PI 이득·개루프, 엔코더 위치 preset)와
//           모터 상태 읽기
// AXI : AW와 W는 따로 받아 둘 다 모이면 처리한다 (도착 순서 상관없음).
//       B 응답을 내보내는 동안은 새 AW·W를 받지 않고, R 응답을 내보내는 동안은 새 AR을 받지 않는다.
//       표에 없는 주소, 처리 중 start, 바쁠 때 SPI 명령, 잘못된 strobe의 SPI 명령은 SLVERR.
// 기준 : reference/verilog_2026-09/rtl/axi_vibration_top.v와 포트 동작이 클럭 단위로 같다.
// 구성 : parameter·포트 → 내부 신호 → 하위 모듈 → BRAM 클럭 → port_proc → write_decode_proc
//        → write_channel_proc → control_proc → miso_sync_proc → read_decode_proc → read_channel_proc
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module axi_vibration_top
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
   import npu_pkg::*;
   import core_pkg::*;
   import spi_pkg::*;
   import axi_regs_pkg::*;
#(
   parameter int unsigned CLK_HZ = constants_pkg::CLK_HZ   // 클럭 주파수 (Hz, SPI 분주 계산)
) (
   // X_INTERFACE 속성 : Vivado BD 인터페이스 표시다. 문자열 속성이라 숫자를 그대로 적는다
   //                    (100 MHz, 주소 12비트, 데이터 32비트, BRAM 4 KiB).

   // 클럭과 리셋
   (* X_INTERFACE_INFO      = "xilinx.com:signal:clock:1.0 ACLK CLK",
      X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI:M_BRAM, ASSOCIATED_RESET aresetn, FREQ_HZ 100000000" *)
   input  logic                         aclk,                     // 클럭
   (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 ARESETN RST", X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
   input  logic                         aresetn,                  // 동기 리셋 (active low : '0' = 리셋)

   // AXI4-Lite 슬레이브 : 쓰기 주소 (AW)
   (* X_INTERFACE_INFO      = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR",
      X_INTERFACE_PARAMETER = "PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 12" *)
   input  logic [AXI_ADDR_W-1:0]        s_axi_awaddr,             // 레지스터 byte 주소
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWPROT" *)
   input  logic [AXI_PROT_W-1:0]        s_axi_awprot,             // 사용하지 않음
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *)
   input  logic                         s_axi_awvalid,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *)
   output logic                         s_axi_awready,

   // AXI4-Lite 슬레이브 : 쓰기 데이터 (W)
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)
   input  logic [AXI_DATA_W-1:0]        s_axi_wdata,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)
   input  logic [AXI_STRB_W-1:0]        s_axi_wstrb,              // byte lane별 쓰기
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)
   input  logic                         s_axi_wvalid,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)
   output logic                         s_axi_wready,

   // AXI4-Lite 슬레이브 : 쓰기 응답 (B)
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)
   output logic [AXI_RESP_W-1:0]        s_axi_bresp,              // OKAY 또는 SLVERR
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
   output logic                         s_axi_bvalid,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)
   input  logic                         s_axi_bready,

   // AXI4-Lite 슬레이브 : 읽기 주소 (AR)
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)
   input  logic [AXI_ADDR_W-1:0]        s_axi_araddr,             // 레지스터 byte 주소
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARPROT" *)
   input  logic [AXI_PROT_W-1:0]        s_axi_arprot,             // 사용하지 않음
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *)
   input  logic                         s_axi_arvalid,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *)
   output logic                         s_axi_arready,

   // AXI4-Lite 슬레이브 : 읽기 데이터 (R)
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)
   output logic [AXI_DATA_W-1:0]        s_axi_rdata,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
   output logic [AXI_RESP_W-1:0]        s_axi_rresp,              // OKAY 또는 SLVERR
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
   output logic                         s_axi_rvalid,
   (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
   input  logic                         s_axi_rready,

   // BRAM 포트 (M_BRAM, 가속기 코어의 BRAM 포트 B)
   (* X_INTERFACE_INFO      = "xilinx.com:interface:bram:1.0 M_BRAM CLK",
      X_INTERFACE_MODE      = "MASTER",
      X_INTERFACE_PARAMETER = "MEM_SIZE 4096, MEM_WIDTH 32, MASTER_TYPE BRAM_CTRL" *)
   output logic                         m_bram_clk,               // BRAM 클럭 (aclk 그대로)
   (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 M_BRAM RST" *)
   output logic                         m_bram_rst,               // BRAM 리셋 (active high)
   (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 M_BRAM EN" *)
   output logic                         m_bram_en,
   (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 M_BRAM WE" *)
   output logic [BRAM_WE_W-1:0]         m_bram_we,
   (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 M_BRAM ADDR" *)
   output logic [M_BRAM_ADDR_W-1:0]     m_bram_addr,              // byte 주소 (코어 word 주소 × 4)
   (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 M_BRAM DIN" *)
   output logic [BRAM_DATA_W-1:0]       m_bram_wdata,
   (* X_INTERFACE_INFO = "xilinx.com:interface:bram:1.0 M_BRAM DOUT" *)
   input  logic [BRAM_DATA_W-1:0]       m_bram_rdata,

   // 센서 SPI 핀
   output logic                         mpu_sclk,                 // SPI 클럭
   output logic                         mpu_mosi,                 // 센서로 보내는 데이터
   input  logic                         mpu_miso,                 // 센서에서 받는 데이터 (비동기, 안에서 2단 동기화)
   output logic                         mpu_cs_n,                 // 칩 선택 (active low)

   // 인터럽트
   output logic                         irq,                      // 가속기 완료 (sticky done, CONTROL clear로 지움)

   // 분류 결과를 모터 보호로 보내고, 보호 상태를 받아 읽기 레지스터로 낸다
   output logic                         class_valid,              // 분류 결과 유효 (코어 done, 한 클럭 '1')
   output logic                         class_id,                 // 분류 결과
   input  logic                         motor_fault_latched,      // 고장 래치 (STATUS)
   input  logic                         motor_warning,            // 경고 (STATUS, SAFETY_DETAIL)
   input  logic                         motor_derated,            // 출력 제한 (STATUS, SAFETY_DETAIL)
   input  logic                         motor_watchdog_fault,     // watchdog 고장 (STATUS)
   input  logic [FAULT_CAUSE_W-1:0]     motor_fault_cause,        // 고장 원인 (SAFETY_DETAIL)
   input  logic [FAULT_CONSEC_W-1:0]    motor_fault_consec,       // 연속 이상 횟수 (SAFETY_DETAIL)
   input  logic [ABNORMAL_COUNT_W-1:0]  motor_abnormal_count,     // 이상 판정 횟수 (SAFETY_DETAIL)
   output logic                         ps_heartbeat,             // HEARTBEAT kick 쓰기마다 한 클럭 '1'

   // 속도 제어 텔레메트리
   input  logic [SPEED_W-1:0]           motor_speed_reference,    // 속도 기준 (SPEED_REFERENCE)
   input  logic [SPEED_W-1:0]           motor_measured_speed,     // 측정 속도 (SPEED_MEASURED)
   input  logic [SPEED_W-1:0]           motor_requested_duty,     // 요청 듀티 (MOTOR_DUTY)
   input  logic signed [COUNTER_W-1:0]  motor_pid_integral,       // PI 적분값 (PID_INTEGRAL)
   input  logic                         motor_armed_status,       // 모터 동작 허가 (MOTOR_ARMED)
   input  logic [COUNTER_W-1:0]         motor_watchdog_count,     // watchdog 카운터 (WATCHDOG_COUNT)

   // PI 이득과 개루프 (리셋 값은 원래 고정 이득과 같다)
   output logic                         open_loop_enable,         // 개루프 사용 (CONTROL_2, 리셋 '0')
   output logic                         anti_windup_enable,       // anti-windup 사용 (CONTROL_2, 리셋 '1')
   output logic [SPEED_W-1:0]           open_loop_duty,           // 개루프 듀티 (OPEN_LOOP_DUTY)
   output logic signed [GAIN_W-1:0]     kp_gain,                  // 비례 이득 (KP_GAIN, 리셋 DEFAULT_KP)
   output logic signed [GAIN_W-1:0]     ki_gain,                  // 적분 이득 (KI_GAIN, 리셋 DEFAULT_KI)

   // 엔코더 상태 읽기와 위치 preset (REG_QUAD_POSITION 4바이트 쓰기마다 한 클럭)
   input  logic                         quad_direction,           // 회전 방향 (QUAD_STATUS)
   input  logic signed [COUNTER_W-1:0]  quad_position,            // 위치 (QUAD_POSITION)
   input  logic                         quad_illegal_fault,       // 잘못된 A/B 전이 고장 (QUAD_STATUS)
   input  logic [ILLEGAL_COUNT_W-1:0]   quad_illegal_count,       // 잘못된 전이 횟수 (QUAD_ILLEGAL)
   input  logic                         quad_timeout_fault,       // 시간 초과 고장 (QUAD_STATUS)
   input  logic                         quad_overflow_fault,      // 위치 넘침 고장 (QUAD_STATUS)
   output logic                         quad_position_wr_en,      // 위치 preset 쓰기 (한 클럭 '1')
   output logic signed [COUNTER_W-1:0]  quad_position_wr_value    // preset 값
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   // AXI 쓰기 : AW·W 보관
   logic                     aw_hold;           // AW 보관됨
   logic                     w_hold;            // W 보관됨
   logic [AXI_ADDR_W-1:0]    addr_hold;         // 보관한 쓰기 주소
   logic [AXI_DATA_W-1:0]    data_hold;         // 보관한 쓰기 데이터
   logic [AXI_STRB_W-1:0]    strb_hold;         // 보관한 strobe
   logic                     write_fire;        // 보관한 AW·W를 이번 클럭에 처리
   logic                     write_error;       // 이번 쓰기의 응답이 SLVERR

   // 쓰기 해석 결과 (write_fire일 때만 쓴다)
   logic                     control_clear;     // CONTROL : done·error 지움
   logic                     control_start;     // CONTROL : 가속기 시작
   logic                     spi_command;       // SPI_COMMAND : 명령 받음
   logic                     heartbeat_kick;    // HEARTBEAT : kick
   logic                     control_2_write;   // CONTROL_2 : 개루프·anti-windup 갱신
   logic                     duty_write;        // OPEN_LOOP_DUTY 갱신
   logic                     kp_write;          // KP_GAIN 갱신
   logic                     ki_write;          // KI_GAIN 갱신
   logic                     quad_write;        // QUAD_POSITION preset

   // AXI 읽기
   logic [AXI_DATA_W-1:0]    read_word;         // AR 주소의 읽기 값
   logic                     read_error;        // 표에 없는 읽기 주소

   // 가속기 코어
   logic                     core_rst;          // 코어와 SPI 리셋 (aresetn 반전)
   logic                     start_pulse;       // 코어 시작 (한 클럭 '1')
   logic                     sticky_done;       // 코어 done 기억 (STATUS, irq)
   logic                     sticky_error;      // 바쁠 때 start 기억 (STATUS)
   logic                     visible_busy;      // 코어 busy 또는 이번 클럭에 낸 start
   logic                     core_busy;         // 코어 처리 중
   logic                     core_done;         // 코어 처리 끝 (한 클럭 '1')
   logic                     core_class;        // 분류 결과
   logic [CORE_CYCLES_W-1:0] core_cycles;       // 전체 처리 클럭 수 (TOTAL_CYCLES)
   logic [NPU_CYCLES_W-1:0]  npu_cycles;        // NPU 처리 클럭 수 (NPU_CYCLES)
   logic [FEATURE_W-1:0]     core_features;     // 대역 특징 4바이트 (FEATURE_0 ~ 3)
   logic [NPU_HIDDEN_W-1:0]  core_hidden;       // NPU 은닉층 값
   logic [NPU_LOGITS_W-1:0]  core_logits;       // NPU 로짓 2바이트 (LOGIT_0, 1)
   logic [BRAM_ADDR_W-1:0]   word_addr;         // 코어의 BRAM word 주소

   // 센서 SPI
   logic                     spi_start;         // SPI 시작 (한 클럭 '1')
   logic                     spi_rd;            // 명령의 읽기 비트
   logic                     spi_two;           // 명령의 2바이트 읽기 비트
   logic                     spi_done_sticky;   // SPI done 기억 (SPI_STATUS)
   logic [SPI_ADDR_W-1:0]    spi_addr;          // 명령의 센서 레지스터 주소
   logic [SPI_BYTE_W-1:0]    spi_wdata;         // 명령의 쓸 값
   logic                     spi_busy;          // SPI 전송 중
   logic                     spi_done;          // SPI 전송 끝 (한 클럭 '1')
   logic [SPI_BYTE_W-1:0]    spi_r8;            // 읽은 1바이트
   logic [SPI_WORD_W-1:0]    spi_r16;           // 읽은 2바이트
   (* ASYNC_REG = "TRUE" *) logic [MISO_SYNC_STAGES-1:0] miso_sync;   // MISO 동기화 단

   //---------------------------------------------------------
   // 하위 모듈 : 가속기 코어 (FFT 특징 → NPU 분류)
   // start_pulse 한 클럭으로 시작한다. BRAM 포트 B는 M_BRAM으로 내보낸다 (주소는 word 단위).
   //---------------------------------------------------------
   vibration_core u_core (
      .clk        (aclk),
      .rst        (core_rst),
      .start      (start_pulse),
      .busy       (core_busy),
      .done       (core_done),
      .cycles     (core_cycles),
      .npu_cycles (npu_cycles),
      .features   (core_features),
      .hidden     (core_hidden),
      .logits     (core_logits),
      .class_id   (core_class),
      .bram_en    (m_bram_en),
      .bram_we    (m_bram_we),
      .bram_addr  (word_addr),
      .bram_wdata (m_bram_wdata),
      .bram_rdata (m_bram_rdata)
   );

   //---------------------------------------------------------
   // 하위 모듈 : 센서 SPI 엔진
   // SPI_COMMAND 쓰기로 spi_start 한 클럭. MISO는 동기화한 마지막 단을 넣는다.
   //---------------------------------------------------------
   mpu_reg_spi #(
      .CLK_HZ (CLK_HZ)
   ) u_spi (
      .clk      (aclk),
      .rst      (core_rst),
      .start    (spi_start),
      .rd       (spi_rd),
      .read_two (spi_two),
      .addr     (spi_addr),
      .wdata    (spi_wdata),
      .rdata    (spi_r8),
      .rdata16  (spi_r16),
      .busy     (spi_busy),
      .done     (spi_done),
      .sclk     (mpu_sclk),
      .mosi     (mpu_mosi),
      .miso     (miso_sync[MISO_SYNC_STAGES-1]),
      .cs_n     (mpu_cs_n)
   );

   //---------------------------------------------------------
   // 출력 : BRAM 클럭
   // aclk를 그대로 내보낸다 (클럭 경로에 process를 두지 않는다).
   //---------------------------------------------------------
   assign m_bram_clk = aclk;

   //---------------------------------------------------------
   // 조합 논리 : 리셋, AXI ready, 쓰기 처리 시점과 출력
   // AW·W ready : 리셋이 아니고, 그 채널을 아직 보관하지 않았고, B 응답 중이 아닐 때
   // AR ready   : 리셋이 아니고 R 응답 중이 아닐 때
   // write_fire : AW와 W가 모두 보관되고 B 응답 중이 아닐 때
   // BRAM 주소  : BRAM controller는 byte 주소라 코어의 word 주소 뒤에 0을 BRAM_BYTE_OFFSET_W비트 붙인다.
   //---------------------------------------------------------
   always_comb begin : port_proc
      core_rst      = !aresetn;
      visible_busy  = core_busy || start_pulse;
      s_axi_awready = aresetn && !aw_hold && !s_axi_bvalid;
      s_axi_wready  = aresetn && !w_hold && !s_axi_bvalid;
      s_axi_arready = aresetn && !s_axi_rvalid;
      write_fire    = aw_hold && w_hold && !s_axi_bvalid;
      m_bram_rst    = !aresetn;
      m_bram_addr   = M_BRAM_ADDR_W'({word_addr, {BRAM_BYTE_OFFSET_W{1'b0}}});
      irq           = sticky_done;
      class_valid   = core_done;
      class_id      = core_class;
   end

   //---------------------------------------------------------
   // 조합 논리 : 보관한 쓰기의 주소·strobe·데이터 해석
   // 결과는 write_fire일 때만 쓴다. 표에 없는 주소는 SLVERR.
   // CONTROL은 start 비트의 byte lane을 쓸 때만 해석하고, 코어가 바쁠 때 start면 SLVERR이다.
   // OPEN_LOOP_DUTY는 듀티 값이 걸친 byte lane 중 하나라도 쓰면, KP·KI 이득과 엔코더 preset은
   // 4바이트를 모두 쓸 때만 갱신한다.
   //---------------------------------------------------------
   always_comb begin : write_decode_proc
      control_clear   = 1'b0;
      control_start   = 1'b0;
      spi_command     = 1'b0;
      heartbeat_kick  = 1'b0;
      control_2_write = 1'b0;
      duty_write      = 1'b0;
      kp_write        = 1'b0;
      ki_write        = 1'b0;
      quad_write      = 1'b0;
      write_error     = 1'b0;
      case (addr_hold)
         REG_CONTROL: begin
            if (strb_hold[byte_lane(CONTROL_START_BIT)]) begin
               control_clear = data_hold[CONTROL_CLEAR_BIT];
               control_start = data_hold[CONTROL_START_BIT];
               write_error   = data_hold[CONTROL_START_BIT] && visible_busy;
            end
         end
         REG_SPI_COMMAND: begin
            // 4바이트 쓰기이고 시작 비트가 있어야 명령이다. 그 밖의 쓰기(strobe 0은 제외)는 SLVERR
            if (strb_hold == '1 && data_hold[SPI_COMMAND_START_BIT]) begin
               if (spi_busy || spi_start) begin
                  write_error = 1'b1;
               end
               else begin
                  spi_command = 1'b1;
               end
            end
            else if (strb_hold != '0) begin
               write_error = 1'b1;
            end
         end
         REG_HEARTBEAT: begin
            heartbeat_kick = strb_hold[byte_lane(HEARTBEAT_KICK_BIT)] && data_hold[HEARTBEAT_KICK_BIT];
         end
         REG_CONTROL_2: begin
            control_2_write = strb_hold[byte_lane(CONTROL_2_OPEN_LOOP_BIT)];
         end
         REG_OPEN_LOOP_DUTY: begin
            duty_write = |strb_hold[byte_lane(DUTY_VALUE_W - 1):0];
         end
         REG_KP_GAIN: begin
            kp_write = (strb_hold == '1);
         end
         REG_KI_GAIN: begin
            ki_write = (strb_hold == '1);
         end
         REG_QUAD_POSITION: begin
            quad_write = (strb_hold == '1);
         end
         default: begin
            write_error = 1'b1;
         end
      endcase
   end

   //---------------------------------------------------------
   // 제어 경로 : AW·W 보관과 B 응답
   // AW와 W는 각 채널의 ready·valid가 맞은 클럭에 따로 보관한다.
   // write_fire 클럭 : 해석 결과(write_error)로 bresp를 정하고 보관을 비운다.
   //                   그 에지에 bvalid '1'과 control_proc의 레지스터 쓰기가 함께 반영된다.
   // bvalid는 bready를 받은 클럭의 에지에 '0'이 된다.
   //---------------------------------------------------------
   always_ff @(posedge aclk) begin : write_channel_proc
      if (!aresetn) begin
         aw_hold      <= 1'b0;
         w_hold       <= 1'b0;
         addr_hold    <= '0;
         data_hold    <= '0;
         strb_hold    <= '0;
         s_axi_bvalid <= 1'b0;
         s_axi_bresp  <= AXI_RESP_W'(AXI_RESP_OKAY);
      end
      else begin
         if (s_axi_bvalid && s_axi_bready) begin
            s_axi_bvalid <= 1'b0;
         end
         if (s_axi_awready && s_axi_awvalid) begin
            aw_hold   <= 1'b1;
            addr_hold <= s_axi_awaddr;
         end
         if (s_axi_wready && s_axi_wvalid) begin
            w_hold    <= 1'b1;
            data_hold <= s_axi_wdata;
            strb_hold <= s_axi_wstrb;
         end
         if (write_fire) begin
            aw_hold      <= 1'b0;
            w_hold       <= 1'b0;
            s_axi_bvalid <= 1'b1;
            s_axi_bresp  <= write_error ? AXI_RESP_W'(AXI_RESP_SLVERR) : AXI_RESP_W'(AXI_RESP_OKAY);
         end
      end
   end

   //---------------------------------------------------------
   // 제어 경로 : 레지스터와 한 클럭 펄스
   // 한 클럭 펄스(start_pulse, spi_start, ps_heartbeat, quad_position_wr_en)는 매 클럭 '0'이 기본이다.
   // 우선순위 : 리셋 → AXI 쓰기 → 같은 클럭의 사건 (코어 done, SPI done)
   //            AXI 쓰기 문장이 뒤에 있어 같은 클럭이면 쓰기가 나중에 적용된다.
   //            (예 : 코어 done과 CONTROL clear가 같은 클럭이면 sticky_done은 '0')
   // start : visible_busy면 sticky_error만 '1', 아니면 start_pulse 한 클럭과 done·error 지움
   // 리셋 값 : anti_windup_enable '1', kp_gain과 ki_gain은 기본 이득 (DEFAULT_KP, DEFAULT_KI)
   //---------------------------------------------------------
   always_ff @(posedge aclk) begin : control_proc
      start_pulse         <= 1'b0;
      spi_start           <= 1'b0;
      ps_heartbeat        <= 1'b0;
      quad_position_wr_en <= 1'b0;
      if (!aresetn) begin
         sticky_done            <= 1'b0;
         sticky_error           <= 1'b0;
         spi_rd                 <= 1'b0;
         spi_two                <= 1'b0;
         spi_addr               <= '0;
         spi_wdata              <= '0;
         spi_done_sticky        <= 1'b0;
         open_loop_enable       <= 1'b0;
         anti_windup_enable     <= 1'b1;
         open_loop_duty         <= '0;
         kp_gain                <= GAIN_W'(DEFAULT_KP);
         ki_gain                <= GAIN_W'(DEFAULT_KI);
         quad_position_wr_value <= '0;
      end
      else begin
         if (core_done) begin
            sticky_done <= 1'b1;
         end
         if (spi_done) begin
            spi_done_sticky <= 1'b1;
         end
         if (write_fire) begin
            if (control_clear) begin
               sticky_done  <= 1'b0;
               sticky_error <= 1'b0;
            end
            if (control_start) begin
               if (visible_busy) begin
                  sticky_error <= 1'b1;
               end
               else begin
                  start_pulse  <= 1'b1;
                  sticky_done  <= 1'b0;
                  sticky_error <= 1'b0;
               end
            end
            if (spi_command) begin
               spi_rd          <= data_hold[SPI_COMMAND_READ_BIT];
               spi_two         <= data_hold[SPI_COMMAND_TWO_BYTES_BIT];
               spi_addr        <= data_hold[SPI_COMMAND_ADDR_LSB +: SPI_COMMAND_ADDR_W];
               spi_wdata       <= data_hold[SPI_COMMAND_DATA_LSB +: SPI_COMMAND_DATA_W];
               spi_start       <= 1'b1;
               spi_done_sticky <= 1'b0;
            end
            if (heartbeat_kick) begin
               ps_heartbeat <= 1'b1;
            end
            if (control_2_write) begin
               open_loop_enable   <= data_hold[CONTROL_2_OPEN_LOOP_BIT];
               anti_windup_enable <= data_hold[CONTROL_2_ANTI_WINDUP_BIT];
            end
            if (duty_write) begin
               open_loop_duty <= data_hold[DUTY_VALUE_LSB +: DUTY_VALUE_W];
            end
            if (kp_write) begin
               kp_gain <= data_hold[GAIN_LSB +: GAIN_W];
            end
            if (ki_write) begin
               ki_gain <= data_hold[GAIN_LSB +: GAIN_W];
            end
            if (quad_write) begin
               quad_position_wr_en    <= 1'b1;
               quad_position_wr_value <= data_hold;
            end
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : MISO 동기화
   // 센서 MISO는 aclk와 비동기라 MISO_SYNC_STAGES단을 거쳐 SPI 엔진에 넣는다 (ASYNC_REG).
   //---------------------------------------------------------
   always_ff @(posedge aclk) begin : miso_sync_proc
      if (!aresetn) begin
         miso_sync <= '0;
      end
      else begin
         miso_sync <= {miso_sync[MISO_SYNC_STAGES-2:0], mpu_miso};
      end
   end

   //---------------------------------------------------------
   // 조합 논리 : 읽기 주소 해석
   // AR 주소를 바로 해석하고, read_channel_proc가 AR을 받는 클럭에 저장한다.
   // 표에 없는 주소는 0과 SLVERR. CONTROL과 HEARTBEAT는 0을 읽는다.
   // 로짓과 KP·KI 이득은 부호 확장한다.
   //---------------------------------------------------------
   always_comb begin : read_decode_proc
      read_word  = '0;
      read_error = 1'b0;
      case (s_axi_araddr)
         REG_CONTROL: begin
            read_word = '0;
         end
         REG_STATUS: begin
            read_word[STATUS_BUSY_BIT]     = visible_busy;
            read_word[STATUS_DONE_BIT]     = sticky_done;
            read_word[STATUS_ERROR_BIT]    = sticky_error;
            read_word[STATUS_LATCHED_BIT]  = motor_fault_latched;
            read_word[STATUS_WARNING_BIT]  = motor_warning;
            read_word[STATUS_DERATED_BIT]  = motor_derated;
            read_word[STATUS_WATCHDOG_BIT] = motor_watchdog_fault;
         end
         REG_CLASS:        read_word = AXI_DATA_W'(core_class);
         REG_TOTAL_CYCLES: read_word = core_cycles;
         REG_NPU_CYCLES:   read_word = npu_cycles;
         REG_FEATURE_0:    read_word = AXI_DATA_W'(core_features[0 * INT8_W +: INT8_W]);
         REG_FEATURE_1:    read_word = AXI_DATA_W'(core_features[1 * INT8_W +: INT8_W]);
         REG_FEATURE_2:    read_word = AXI_DATA_W'(core_features[2 * INT8_W +: INT8_W]);
         REG_FEATURE_3:    read_word = AXI_DATA_W'(core_features[3 * INT8_W +: INT8_W]);
         REG_LOGIT_0:      read_word = AXI_DATA_W'(int8_t'(core_logits[0 * INT8_W +: INT8_W]));
         REG_LOGIT_1:      read_word = AXI_DATA_W'(int8_t'(core_logits[1 * INT8_W +: INT8_W]));
         REG_SPI_STATUS: begin
            read_word[SPI_STATUS_DATA_LSB +: SPI_STATUS_DATA_W] = spi_two ? spi_r16 : SPI_WORD_W'(spi_r8);
            read_word[SPI_STATUS_BUSY_BIT] = spi_busy || spi_start;
            read_word[SPI_STATUS_DONE_BIT] = spi_done_sticky;
         end
         REG_HEARTBEAT: begin
            read_word = '0;
         end
         REG_SAFETY_DETAIL: begin
            read_word[SAFETY_CONSEC_LSB +: SAFETY_CONSEC_W]                 = motor_fault_consec;
            read_word[SAFETY_WARNING_BIT]                                   = motor_warning;
            read_word[SAFETY_DERATED_BIT]                                   = motor_derated;
            read_word[SAFETY_CAUSE_LSB +: SAFETY_CAUSE_W]                   = motor_fault_cause;
            read_word[SAFETY_ABNORMAL_COUNT_LSB +: SAFETY_ABNORMAL_COUNT_W] = motor_abnormal_count;
         end
         REG_SPEED_REFERENCE: read_word = AXI_DATA_W'(motor_speed_reference);
         REG_SPEED_MEASURED:  read_word = AXI_DATA_W'(motor_measured_speed);
         REG_MOTOR_DUTY:      read_word = AXI_DATA_W'(motor_requested_duty);
         REG_PID_INTEGRAL:    read_word = motor_pid_integral;
         REG_MOTOR_ARMED:     read_word = AXI_DATA_W'(motor_armed_status);
         REG_WATCHDOG_COUNT:  read_word = motor_watchdog_count;
         REG_CONTROL_2: begin
            read_word[CONTROL_2_OPEN_LOOP_BIT]   = open_loop_enable;
            read_word[CONTROL_2_ANTI_WINDUP_BIT] = anti_windup_enable;
         end
         REG_OPEN_LOOP_DUTY:  read_word = AXI_DATA_W'(open_loop_duty);
         REG_KP_GAIN:         read_word = AXI_DATA_W'(kp_gain);
         REG_KI_GAIN:         read_word = AXI_DATA_W'(ki_gain);
         REG_QUAD_STATUS: begin
            read_word[QUAD_DIRECTION_BIT]      = quad_direction;
            read_word[QUAD_ILLEGAL_FAULT_BIT]  = quad_illegal_fault;
            read_word[QUAD_TIMEOUT_FAULT_BIT]  = quad_timeout_fault;
            read_word[QUAD_OVERFLOW_FAULT_BIT] = quad_overflow_fault;
         end
         REG_QUAD_POSITION:   read_word = quad_position;
         REG_QUAD_ILLEGAL:    read_word = AXI_DATA_W'(quad_illegal_count);
         default: begin
            read_word  = '0;
            read_error = 1'b1;
         end
      endcase
   end

   //---------------------------------------------------------
   // 제어 경로 : AR 받기와 R 응답
   // AR을 받은 클럭의 해석 값(read_word, read_error)을 저장해 R 응답이 끝날 때까지 유지한다.
   // rvalid는 rready를 받은 클럭의 에지에 '0'이 된다.
   //---------------------------------------------------------
   always_ff @(posedge aclk) begin : read_channel_proc
      if (!aresetn) begin
         s_axi_rvalid <= 1'b0;
         s_axi_rresp  <= AXI_RESP_W'(AXI_RESP_OKAY);
         s_axi_rdata  <= '0;
      end
      else begin
         if (s_axi_rvalid && s_axi_rready) begin
            s_axi_rvalid <= 1'b0;
         end
         if (s_axi_arready && s_axi_arvalid) begin
            s_axi_rvalid <= 1'b1;
            s_axi_rresp  <= read_error ? AXI_RESP_W'(AXI_RESP_SLVERR) : AXI_RESP_W'(AXI_RESP_OKAY);
            s_axi_rdata  <= read_word;
         end
      end
   end

endmodule : axi_vibration_top
