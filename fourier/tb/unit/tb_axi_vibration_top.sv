//------------------------------------------------------------
// axi_vibration_top 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/io/axi_vibration_top.sv
// 확인 : TC1 리셋 → 리셋 중 ready 0·BRAM 리셋 1·출력 리셋 값 (이득 58982·3932, anti-windup 1, 나머지 0),
//                   리셋 뒤 ready 1
//        TC2 원래 시험(tb_axi) → WSTRB 0, 정렬 안 된 주소, 처리 중 start 거절, sticky 상태, 특징·logit, clear,
//                               SPI 상태, heartbeat, 안전 상세, PI 이득·개루프 리셋 값과 쓰기,
//                               엔코더 상태·위치·잘못된 전이 수, 위치 쓰기 펄스
//        TC3 결과 레지스터 → 특징 4개·logit 2개(부호 확장)·class·클럭 수 833·NPU 18이 Golden 창 0, BRAM 결과와 같음
//        TC4 읽기 표 → 상태 입력을 모두 다른 값으로 바꿔 비트 배치 확인, 표에 없는 주소·쓰기 전용 주소는 0과 SLVERR
//        TC5 쓰기 규칙 → 레지스터마다 필요한 strobe, 이득 필드 폭과 부호,
//                        읽기 전용·없는 주소 쓰기는 SLVERR이고 부작용 없음
//        TC6 핸드셰이크 → AW·W 동시, B를 오래 붙잡는 동안 새 AW·W를 받지 않음, R을 붙잡는 동안 rdata 유지,
//                         읽기·쓰기 동시
//        TC7 SPI → 1바이트 읽기·2바이트 읽기·쓰기의 frame 비트와 읽은 값, 전송 중 busy, 전송 중 명령 SLVERR,
//                  명령 아닌 쓰기(부분 strobe·시작 비트 없음은 SLVERR, strobe 0은 OKAY)는 전송하지 않음
//        TC8 제어 → clear+start, 처리 중 clear, error 뒤 start, done마다 class_valid 한 번
//        TC9 동작 중 리셋 → 코어·SPI 동작과 B·R 응답 대기 중 리셋 → 출력·레지스터 리셋 값, 리셋 뒤 멈춤, 다시 처리
//        TC10 한 클럭에 겹치는 사건 → start 펄스 클럭의 STATUS 읽기(busy 1),
//                                     SPI start 펄스 클럭의 SPI_STATUS 읽기(busy 1),
//                                     SPI done 클럭의 SPI 명령(쓰기가 이김 : SPI done 0, 새 전송),
//                                     코어 done 클럭의 clear(쓰기가 이김 : done 0)와 start(새 처리 시작, done 0).
//                                     DUT 내부 신호로 시각이 맞는지 확인한다
//        A1 ~ A11 (SVA) B 유지, R 유지, B 대기 중 AW·W 받지 않음, heartbeat·위치 쓰기 한 클럭, done 다음 클럭 irq,
//                       리셋 중 ready 0·BRAM 리셋, 응답 코드 OKAY·SLVERR, BRAM byte 주소, SLVERR 읽기 데이터 0,
//                       AW·W가 모두 들어온 에지 다음 에지에 bvalid, AR을 받은 에지에 rvalid, m_bram_clk = aclk
// BRAM 모델 : 4바이트 쓰기만 기록하고 그 밖은 다음 클럭에 읽기 데이터. samples.mem 창 0을 word 0 ~ 63에 둔다.
// 센서 모델 : mode 0 slave. SCLK 상승에서 MOSI를 받고, 읽기 frame이면 header 뒤 하강 에지마다 응답 비트를 MISO로 낸다.
// 근거 : 원래 위치 fourier/tb_vhdl/tb_axi.sv, reference/verilog_2026-09/tb/tb_axi.v. 대응은 docs/tb_migration_map.md
// 판정 : 처음 FAIL에서 "TEST FAIL tb_axi_vibration_top …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_axi_vibration_top;
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
   import npu_pkg::*;
   import core_pkg::*;
   import spi_pkg::*;
   import axi_regs_pkg::*;

   // AXI 쓰기에서 AW와 W를 내는 순서
   typedef enum logic [1:0] {
      AW_FIRST = 2'd0,    // AW 뒤 2클럭 쉬고 W (원래 시험)
      W_FIRST  = 2'd1,    // W 뒤 3클럭 쉬고 AW (원래 시험)
      TOGETHER = 2'd2     // 같은 클럭
   } write_order_t;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns), CLOCK_PROBE : m_bram_clk를 클럭 에지 뒤 이만큼 지나 비교
   // TIMEOUT : 이 시간 안에 끝나지 않으면 FAIL
   localparam realtime     CLK_HALF       = 5ns;
   localparam realtime     CLOCK_PROBE    = 1ns;
   localparam realtime     TIMEOUT        = 5ms;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned RESET_CYCLES   = 4;
   localparam int unsigned GOLDEN_CASES   = 20;
   localparam int unsigned BRAM_WORDS     = 2 ** BRAM_ADDR_W;
   localparam int unsigned REG_STRIDE     = AXI_DATA_W / INT8_W;
   localparam int unsigned HOLD_CLOCKS    = 3;     // 원래 시험 : B·R 응답을 3클럭 붙잡고 확인
   localparam int unsigned AW_FIRST_GAP   = 2;
   localparam int unsigned W_FIRST_GAP    = 3;
   localparam int unsigned LONG_HOLD      = 25;    // TC6 : B·R을 오래 붙잡음
   localparam int unsigned RESPONSE_LIMIT = 64;
   localparam int unsigned SPI_POLL_LIMIT = 2 * SPI_LONG_BITS * spi_half_div(CLK_HZ, SPI_DEFAULT_HZ);
   // TC10 : start 쓰기를 받은 에지 e0 → 처리 e0+1 → start 펄스(e0+1 ~ e0+2) → 코어가 e0+2에서 받음
   //        → done(e0+2+833 ~ e0+2+834). AW·W를 e0+834 뒤 하강 에지에 내면 쓰기 처리 클럭이 done 클럭과 겹친다
   //        SPI도 같다 : 1바이트 전송은 수락부터 2 × 16비트 × 반주기 클럭째 done
   localparam int unsigned PULSE_EDGE          = 1;
   localparam int unsigned DONE_WRITE_EDGE     = CORE_LATENCY + 1;
   localparam int unsigned SPI_DONE_WRITE_EDGE = 2 * SPI_SHORT_BITS * spi_half_div(CLK_HZ, SPI_DEFAULT_HZ) + 1;
   // 응답 코드, strobe, 명령 비트
   localparam logic [AXI_RESP_W-1:0] RESP_OKAY   = AXI_RESP_W'(AXI_RESP_OKAY);
   localparam logic [AXI_RESP_W-1:0] RESP_SLVERR = AXI_RESP_W'(AXI_RESP_SLVERR);
   localparam logic [AXI_STRB_W-1:0] STRB_ALL    = '1;
   localparam logic [AXI_STRB_W-1:0] STRB_NONE   = '0;
   localparam logic [AXI_STRB_W-1:0] STRB_BYTE0  = AXI_STRB_W'(1);
   localparam logic [AXI_STRB_W-1:0] STRB_BYTE1  = STRB_BYTE0 << 1;
   localparam logic [AXI_STRB_W-1:0] STRB_HIGH3  = STRB_ALL << 1;      // byte 0 없음
   localparam logic [AXI_STRB_W-1:0] STRB_HIGH2  = STRB_ALL << 2;      // byte 0·1 없음
   localparam logic [AXI_STRB_W-1:0] STRB_LOW3   = STRB_ALL >> 1;      // byte 3 없음
   localparam logic [AXI_DATA_W-1:0] CMD_START   = AXI_DATA_W'(1) << CONTROL_START_BIT;
   localparam logic [AXI_DATA_W-1:0] CMD_CLEAR   = AXI_DATA_W'(1) << CONTROL_CLEAR_BIT;
   localparam logic [AXI_DATA_W-1:0] CMD_KICK    = AXI_DATA_W'(1) << HEARTBEAT_KICK_BIT;
   // 코어 상태 {error, done, busy} (원래 시험의 value[2:0])
   localparam logic [2:0] CORE_IDLE       = 3'b000;
   localparam logic [2:0] CORE_BUSY       = 3'b001;
   localparam logic [2:0] CORE_BUSY_ERROR = 3'b101;
   localparam logic [2:0] CORE_DONE       = 3'b010;
   localparam logic [2:0] CORE_DONE_ERROR = 3'b110;
   // SPI 명령, frame 비트, 센서 응답
   localparam logic [AXI_DATA_W-1:0]  SPI_READ_ONE   = 32'h8000_00F5;   // 1바이트 읽기 0x75 (원래 시험)
   localparam logic [AXI_DATA_W-1:0]  SPI_READ_TWO   = 32'h8000_01BB;   // 2바이트 읽기 0x3B
   localparam logic [AXI_DATA_W-1:0]  SPI_WRITE      = 32'h8001_006B;   // 쓰기 0x6B = 0x01
   localparam logic [SPI_FRAME_W-1:0] FRAME_READ_ONE = 24'h00_F500;
   localparam logic [SPI_FRAME_W-1:0] FRAME_READ_TWO = 24'hBB_0000;
   localparam logic [SPI_FRAME_W-1:0] FRAME_WRITE    = 24'h00_6B01;
   localparam logic [SPI_WORD_W-1:0]  REPLY_ONE      = 16'hA55A;        // 1바이트 읽기는 앞 8비트 A5
   localparam logic [SPI_WORD_W-1:0]  REPLY_TWO      = 16'hC3E1;
   // 주소 목록 : 읽기 전용 주소, 표에 없는 주소
   localparam int unsigned READ_ONLY_COUNT = 20;
   localparam logic [AXI_ADDR_W-1:0] READ_ONLY [READ_ONLY_COUNT] = '{
      REG_STATUS, REG_CLASS, REG_TOTAL_CYCLES, REG_NPU_CYCLES, REG_FEATURE_0, REG_FEATURE_1, REG_FEATURE_2,
      REG_FEATURE_3, REG_LOGIT_0, REG_LOGIT_1, REG_SPI_STATUS, REG_SAFETY_DETAIL, REG_SPEED_REFERENCE,
      REG_SPEED_MEASURED, REG_MOTOR_DUTY, REG_PID_INTEGRAL, REG_MOTOR_ARMED, REG_WATCHDOG_COUNT, REG_QUAD_STATUS,
      REG_QUAD_ILLEGAL};
   localparam int unsigned MISSING_COUNT = 9;
   localparam logic [AXI_ADDR_W-1:0] MISSING [MISSING_COUNT] = '{'h001, 'h002, 'h014, 'h018, 'h01C, 'h038,
                                                                 'h03C, 'h084, 'hFFC};

   //---------------------------------------------------------
   // DUT 연결용 신호 (DUT 포트 순서)
   //---------------------------------------------------------
   // 클럭, 리셋과 AXI 마스터가 넣는 선 (TB → DUT)
   logic                         clk           = 1'b0;
   logic                         aresetn       = 1'b0;
   logic [AXI_ADDR_W-1:0]        s_axi_awaddr  = '0;
   logic                         s_axi_awvalid = 1'b0;
   logic [AXI_DATA_W-1:0]        s_axi_wdata   = '0;
   logic [AXI_STRB_W-1:0]        s_axi_wstrb   = '0;
   logic                         s_axi_wvalid  = 1'b0;
   logic                         s_axi_bready  = 1'b0;
   logic [AXI_ADDR_W-1:0]        s_axi_araddr  = '0;
   logic                         s_axi_arvalid = 1'b0;
   logic                         s_axi_rready  = 1'b0;
   // AXI 응답 (DUT → TB)
   logic                         s_axi_awready, s_axi_wready, s_axi_bvalid, s_axi_arready, s_axi_rvalid;
   logic [AXI_RESP_W-1:0]        s_axi_bresp, s_axi_rresp;
   logic [AXI_DATA_W-1:0]        s_axi_rdata;
   // BRAM 포트 (DUT → BRAM 모델, m_bram_rdata는 BRAM 모델 → DUT)
   logic                         m_bram_clk, m_bram_rst, m_bram_en;
   logic [BRAM_WE_W-1:0]         m_bram_we;
   logic [M_BRAM_ADDR_W-1:0]     m_bram_addr;
   logic [BRAM_DATA_W-1:0]       m_bram_wdata;
   logic [BRAM_DATA_W-1:0]       m_bram_rdata  = '0;
   // 센서 SPI (DUT → 센서 모델, mpu_miso는 센서 모델 → DUT)
   logic                         mpu_sclk, mpu_mosi, mpu_cs_n;
   logic                         mpu_miso      = 1'b0;
   // 인터럽트, 분류 결과, heartbeat (DUT → TB)
   logic                         irq, class_valid, class_id, ps_heartbeat;
   // 원래 시험의 상태 입력 값 (TB → DUT, TC4에서 바꾼다)
   logic                         motor_fault_latched   = 1'b0;
   logic                         motor_warning         = 1'b1;
   logic                         motor_derated         = 1'b1;
   logic                         motor_watchdog_fault  = 1'b1;
   logic [FAULT_CAUSE_W-1:0]     motor_fault_cause     = 2'b10;
   logic [FAULT_CONSEC_W-1:0]    motor_fault_consec    = 8'h02;
   logic [ABNORMAL_COUNT_W-1:0]  motor_abnormal_count  = 16'h1234;
   logic [SPEED_W-1:0]           motor_speed_reference = '0;
   logic [SPEED_W-1:0]           motor_measured_speed  = '0;
   logic [SPEED_W-1:0]           motor_requested_duty  = '0;
   logic signed [COUNTER_W-1:0]  motor_pid_integral    = '0;
   logic                         motor_armed_status    = 1'b0;
   logic [COUNTER_W-1:0]         motor_watchdog_count  = '0;
   logic                         quad_direction        = 1'b1;
   logic signed [COUNTER_W-1:0]  quad_position         = 12345;
   logic                         quad_illegal_fault    = 1'b1;
   logic [ILLEGAL_COUNT_W-1:0]   quad_illegal_count    = 7;
   logic                         quad_timeout_fault    = 1'b1;
   logic                         quad_overflow_fault   = 1'b1;
   // PI 이득·개루프와 위치 쓰기 (DUT → TB)
   logic                         open_loop_enable, anti_windup_enable;
   logic [SPEED_W-1:0]           open_loop_duty;
   logic signed [GAIN_W-1:0]     kp_gain, ki_gain;
   logic                         quad_position_wr_en;
   logic signed [COUNTER_W-1:0]  quad_position_wr_value;

   //---------------------------------------------------------
   // BRAM 모델 메모리와 Golden 자료
   //---------------------------------------------------------
   logic [BRAM_DATA_W-1:0] bram_memory [BRAM_WORDS];
   logic [INT16_W-1:0]     golden_samples  [GOLDEN_CASES * FFT_POINTS];
   logic [INT8_W-1:0]      golden_features [GOLDEN_CASES * FEATURE_BANDS];
   logic [INT8_W-1:0]      golden_logits   [GOLDEN_CASES * NPU_OUTPUTS];
   logic [INT8_W-1:0]      golden_class    [GOLDEN_CASES];

   //---------------------------------------------------------
   // 센서 모델 상태
   //---------------------------------------------------------
   logic [SPI_FRAME_W-1:0] captured      = '0;      // 받은 MOSI 비트
   int unsigned            captured_bits = 0;       // 이번 frame에서 받은 비트 수
   logic                   frame_read    = 1'b0;    // 이번 frame의 첫 비트 (읽기)
   logic [SPI_WORD_W-1:0]  sensor_reply  = '0;      // 읽기 응답
   int unsigned            frames        = 0;       // 시작한 frame 수

   //---------------------------------------------------------
   // 판정·감시용 변수 : 실행 횟수
   //---------------------------------------------------------
   int unsigned heartbeat_pulses = 0;
   int unsigned preset_pulses    = 0;
   int unsigned class_pulses     = 0;
   int unsigned b_stalls         = 0;
   int unsigned r_stalls         = 0;
   int unsigned slverr_reads     = 0;
   int unsigned write_completes  = 0;
   int unsigned read_accepts     = 0;
   int unsigned edges            = 0;       // 지난 상승 에지 수 (TC10 시각 맞추기)
   logic        last_class       = 1'b0;    // 마지막 class_valid 때 class_id

   // 포트에서 본 쓰기 진행 : 받았지만 아직 처리되지 않은 AW·W
   logic        aw_waiting       = 1'b0;
   logic        w_waiting        = 1'b0;
   logic        write_complete;              // 이번 에지에 AW와 W가 모두 모임 (A10)


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = axi_vibration_top 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   axi_vibration_top dut (
      .aclk                   (clk),
      .aresetn                (aresetn),
      .s_axi_awaddr           (s_axi_awaddr),
      .s_axi_awprot           ('0),
      .s_axi_awvalid          (s_axi_awvalid),
      .s_axi_awready          (s_axi_awready),
      .s_axi_wdata            (s_axi_wdata),
      .s_axi_wstrb            (s_axi_wstrb),
      .s_axi_wvalid           (s_axi_wvalid),
      .s_axi_wready           (s_axi_wready),
      .s_axi_bresp            (s_axi_bresp),
      .s_axi_bvalid           (s_axi_bvalid),
      .s_axi_bready           (s_axi_bready),
      .s_axi_araddr           (s_axi_araddr),
      .s_axi_arprot           ('0),
      .s_axi_arvalid          (s_axi_arvalid),
      .s_axi_arready          (s_axi_arready),
      .s_axi_rdata            (s_axi_rdata),
      .s_axi_rresp            (s_axi_rresp),
      .s_axi_rvalid           (s_axi_rvalid),
      .s_axi_rready           (s_axi_rready),
      .m_bram_clk             (m_bram_clk),
      .m_bram_rst             (m_bram_rst),
      .m_bram_en              (m_bram_en),
      .m_bram_we              (m_bram_we),
      .m_bram_addr            (m_bram_addr),
      .m_bram_wdata           (m_bram_wdata),
      .m_bram_rdata           (m_bram_rdata),
      .mpu_sclk               (mpu_sclk),
      .mpu_mosi               (mpu_mosi),
      .mpu_miso               (mpu_miso),
      .mpu_cs_n               (mpu_cs_n),
      .irq                    (irq),
      .class_valid            (class_valid),
      .class_id               (class_id),
      .motor_fault_latched    (motor_fault_latched),
      .motor_warning          (motor_warning),
      .motor_derated          (motor_derated),
      .motor_watchdog_fault   (motor_watchdog_fault),
      .motor_fault_cause      (motor_fault_cause),
      .motor_fault_consec     (motor_fault_consec),
      .motor_abnormal_count   (motor_abnormal_count),
      .ps_heartbeat           (ps_heartbeat),
      .motor_speed_reference  (motor_speed_reference),
      .motor_measured_speed   (motor_measured_speed),
      .motor_requested_duty   (motor_requested_duty),
      .motor_pid_integral     (motor_pid_integral),
      .motor_armed_status     (motor_armed_status),
      .motor_watchdog_count   (motor_watchdog_count),
      .open_loop_enable       (open_loop_enable),
      .anti_windup_enable     (anti_windup_enable),
      .open_loop_duty         (open_loop_duty),
      .kp_gain                (kp_gain),
      .ki_gain                (ki_gain),
      .quad_direction         (quad_direction),
      .quad_position          (quad_position),
      .quad_illegal_fault     (quad_illegal_fault),
      .quad_illegal_count     (quad_illegal_count),
      .quad_timeout_fault     (quad_timeout_fault),
      .quad_overflow_fault    (quad_overflow_fault),
      .quad_position_wr_en    (quad_position_wr_en),
      .quad_position_wr_value (quad_position_wr_value)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // FAIL : 메시지와 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_axi_vibration_top %s at %0t ps", message, $realtime);
      $finish;
   endtask


   //---------------------------------------------------------
   // BRAM 모델 (원래 시험과 같음 : 4바이트 쓰기만 기록, 그 밖은 읽기)
   //---------------------------------------------------------
   always @(posedge clk) begin : bram_model_proc
      if (m_bram_en) begin
         if (m_bram_we == '1) begin
            bram_memory[m_bram_addr[BRAM_BYTE_OFFSET_W +: BRAM_ADDR_W]] <= m_bram_wdata;
         end
         else begin
            m_bram_rdata <= bram_memory[m_bram_addr[BRAM_BYTE_OFFSET_W +: BRAM_ADDR_W]];
         end
      end
   end


   //---------------------------------------------------------
   // 센서 모델 (mode 0 slave)
   //---------------------------------------------------------
   always @(negedge mpu_cs_n) begin : sensor_select_proc
      captured      = '0;
      captured_bits = 0;
      frames++;
   end

   always @(posedge mpu_cs_n) begin : sensor_release_proc
      mpu_miso = 1'b0;
   end

   always @(posedge mpu_sclk) begin : sensor_capture_proc
      if (!mpu_cs_n) begin
         if (captured_bits == 0) begin
            frame_read = mpu_mosi;
         end
         captured = {captured[SPI_FRAME_W-2:0], mpu_mosi};
         captured_bits++;
      end
   end

   // 읽기 frame이면 header 뒤 응답 비트를 MSB부터 낸다
   always @(negedge mpu_sclk) begin : sensor_reply_proc
      if (!mpu_cs_n && frame_read && captured_bits >= SPI_HEADER_W
          && captured_bits < SPI_HEADER_W + SPI_WORD_W) begin
         mpu_miso = sensor_reply[SPI_WORD_W - 1 - (captured_bits - SPI_HEADER_W)];
      end
   end


   //---------------------------------------------------------
   // 연속 감시 : 실행 횟수, 쓰기 진행, BRAM 클럭
   //---------------------------------------------------------
   always @(posedge clk) begin : count_proc
      heartbeat_pulses += ps_heartbeat;
      preset_pulses    += quad_position_wr_en;
      class_pulses     += class_valid;
      b_stalls         += (s_axi_bvalid && !s_axi_bready);
      r_stalls         += (s_axi_rvalid && !s_axi_rready);
      slverr_reads     += (s_axi_rvalid && s_axi_rready && s_axi_rresp == RESP_SLVERR);
      if (class_valid) begin
         last_class = class_id;
      end
   end

   always @(posedge clk) begin : edge_count_proc
      edges++;
   end

   // 이번 에지에 AW와 W가 모두 모이는지 (앞에서 받아 둔 것 포함)
   always_comb begin : write_complete_proc
      write_complete = (aw_waiting || (s_axi_awvalid && s_axi_awready))
                       && (w_waiting || (s_axi_wvalid && s_axi_wready));
   end

   always @(posedge clk) begin : write_track_proc
      if (!aresetn || write_complete) begin
         aw_waiting <= 1'b0;
         w_waiting  <= 1'b0;
      end
      else begin
         aw_waiting <= aw_waiting || (s_axi_awvalid && s_axi_awready);
         w_waiting  <= w_waiting || (s_axi_wvalid && s_axi_wready);
      end
      write_completes += (aresetn && write_complete);
      read_accepts    += (aresetn && s_axi_arvalid && s_axi_arready);
   end

   // 클럭이 바뀔 때마다 CLOCK_PROBE 뒤 m_bram_clk = aclk 확인
   always @(clk) begin : bram_clock_proc
      #CLOCK_PROBE;
      if (m_bram_clk !== clk) begin
         fail("m_bram_clk is not aclk");
      end
   end


   //---------------------------------------------------------
   // 연속 감시 : SVA
   //---------------------------------------------------------
   a_b_hold : assert property (@(posedge clk) disable iff (!aresetn)
                               s_axi_bvalid && !s_axi_bready |=> s_axi_bvalid && $stable(s_axi_bresp))
      else fail("A1 B response dropped or changed before bready");
   a_r_hold : assert property (@(posedge clk) disable iff (!aresetn)
                               s_axi_rvalid && !s_axi_rready
                               |=> s_axi_rvalid && $stable(s_axi_rdata) && $stable(s_axi_rresp))
      else fail("A2 R response dropped or changed before rready");
   a_no_accept : assert property (@(posedge clk) s_axi_bvalid |-> !s_axi_awready && !s_axi_wready)
      else fail("A3 AW or W ready while B pending");
   a_heartbeat_pulse : assert property (@(posedge clk) ps_heartbeat |=> !ps_heartbeat)
      else fail("A4 heartbeat longer than one clock");
   a_preset_pulse : assert property (@(posedge clk) quad_position_wr_en |=> !quad_position_wr_en)
      else fail("A4 position write longer than one clock");
   // 같은 클럭에 CONTROL clear·start가 처리되면 쓰기가 이긴다(TC10). 그 밖에는 done 다음 클럭에 irq
   a_irq : assert property (@(posedge clk) disable iff (!aresetn)
                            class_valid && !(dut.write_fire && (dut.control_clear || dut.control_start)) |=> irq)
      else fail("A5 irq did not follow done");
   a_reset_ports : assert property (@(posedge clk)
                                    !aresetn |-> !s_axi_awready && !s_axi_wready && !s_axi_arready && m_bram_rst)
      else fail("A6 ready or BRAM reset during reset");
   a_bresp : assert property (@(posedge clk) s_axi_bvalid |-> s_axi_bresp == RESP_OKAY || s_axi_bresp == RESP_SLVERR)
      else fail("A7 bresp code");
   a_rresp : assert property (@(posedge clk) s_axi_rvalid |-> s_axi_rresp == RESP_OKAY || s_axi_rresp == RESP_SLVERR)
      else fail("A7 rresp code");
   a_bram_addr : assert property (@(posedge clk) m_bram_en |->
                                  m_bram_addr[BRAM_BYTE_OFFSET_W-1:0] == '0
                                  && (m_bram_addr >> BRAM_BYTE_OFFSET_W) < BRAM_WORDS)
      else fail("A8 BRAM byte address");
   a_slverr_zero : assert property (@(posedge clk) s_axi_rvalid && s_axi_rresp == RESP_SLVERR |-> s_axi_rdata == '0)
      else fail("A9 SLVERR read data not zero");
   a_b_latency : assert property (@(posedge clk) disable iff (!aresetn)
                                  write_complete |=> !s_axi_bvalid ##1 s_axi_bvalid)
      else fail("A10 B not on the edge after AW and W");
   a_r_latency : assert property (@(posedge clk) disable iff (!aresetn)
                                  s_axi_arvalid && s_axi_arready |=> s_axi_rvalid)
      else fail("A11 R not on the AR edge");


   //---------------------------------------------------------
   // AXI 마스터 task
   // 하강 에지에서 valid를 올리고, 받은 상승 에지 뒤 하강 에지에 내린다.
   //---------------------------------------------------------
   task automatic send_aw(input logic [AXI_ADDR_W-1:0] addr);
      @(negedge clk);
      s_axi_awaddr  = addr;
      s_axi_awvalid = 1'b1;
      @(posedge clk);
      while (!s_axi_awready) @(posedge clk);
      @(negedge clk);
      s_axi_awvalid = 1'b0;
   endtask

   task automatic send_w(input logic [AXI_DATA_W-1:0] data, input logic [AXI_STRB_W-1:0] strb);
      @(negedge clk);
      s_axi_wdata  = data;
      s_axi_wstrb  = strb;
      s_axi_wvalid = 1'b1;
      @(posedge clk);
      while (!s_axi_wready) @(posedge clk);
      @(negedge clk);
      s_axi_wvalid = 1'b0;
   endtask

   // 올려 둔 AW·W를 받을 때까지 유지하고, 받은 채널은 다음 하강 에지에 내린다
   task automatic hold_until_accepted();
      logic aw_done;
      logic w_done;
      aw_done = !s_axi_awvalid;
      w_done  = !s_axi_wvalid;
      while (!(aw_done && w_done)) begin
         @(posedge clk);
         if (s_axi_awvalid && s_axi_awready) begin
            aw_done = 1'b1;
         end
         if (s_axi_wvalid && s_axi_wready) begin
            w_done = 1'b1;
         end
         @(negedge clk);
         if (aw_done) begin
            s_axi_awvalid = 1'b0;
         end
         if (w_done) begin
            s_axi_wvalid = 1'b0;
         end
      end
   endtask

   task automatic hold_ar_until_accepted();
      @(posedge clk);
      while (!s_axi_arready) @(posedge clk);
      @(negedge clk);
      s_axi_arvalid = 1'b0;
   endtask

   task automatic wait_bvalid(input string label);
      int unsigned waited;
      waited = 0;
      while (s_axi_bvalid !== 1'b1) begin
         @(negedge clk);
         waited++;
         if (waited > RESPONSE_LIMIT) begin
            fail($sformatf("%s no B response", label));
         end
      end
   endtask

   task automatic wait_rvalid(input string label);
      int unsigned waited;
      waited = 0;
      while (s_axi_rvalid !== 1'b1) begin
         @(negedge clk);
         waited++;
         if (waited > RESPONSE_LIMIT) begin
            fail($sformatf("%s no R response", label));
         end
      end
   endtask

   // B를 hold 클럭 붙잡아 확인하고 받는다 (원래 시험 : 3클럭)
   task automatic take_b(input logic [AXI_RESP_W-1:0] expected, input int unsigned hold, input string label);
      wait_bvalid(label);
      if (s_axi_bresp !== expected) begin
         fail($sformatf("%s AXI B (bresp %0d expected %0d)", label, s_axi_bresp, expected));
      end
      repeat (hold) begin
         @(negedge clk);
         if (s_axi_bvalid !== 1'b1 || s_axi_bresp !== expected) begin
            fail($sformatf("%s AXI B", label));
         end
      end
      s_axi_bready = 1'b1;
      @(negedge clk);
      s_axi_bready = 1'b0;
      if (s_axi_bvalid !== 1'b0) begin
         fail($sformatf("%s B not cleared by bready", label));
      end
   endtask

   // 쓰기 한 번 : order 순서로 AW·W를 내고 B를 HOLD_CLOCKS 붙잡아 확인한다
   task automatic axi_write(input logic [AXI_ADDR_W-1:0] addr, input logic [AXI_DATA_W-1:0] data,
                            input logic [AXI_STRB_W-1:0] strb, input write_order_t order,
                            input logic [AXI_RESP_W-1:0] expected, input string label);
      case (order)
         W_FIRST: begin
            send_w(data, strb);
            repeat (W_FIRST_GAP) @(negedge clk);
            send_aw(addr);
         end
         TOGETHER: begin
            @(negedge clk);
            s_axi_awaddr  = addr;
            s_axi_wdata   = data;
            s_axi_wstrb   = strb;
            s_axi_awvalid = 1'b1;
            s_axi_wvalid  = 1'b1;
            hold_until_accepted();
         end
         default: begin
            send_aw(addr);
            repeat (AW_FIRST_GAP) @(negedge clk);
            send_w(data, strb);
         end
      endcase
      take_b(expected, HOLD_CLOCKS, label);
   endtask

   // 읽기 한 번 : R을 HOLD_CLOCKS 붙잡아 값과 응답 코드가 그대로인지 확인한다
   task automatic axi_read(input logic [AXI_ADDR_W-1:0] addr, input logic [AXI_RESP_W-1:0] expected,
                           output logic [AXI_DATA_W-1:0] data, input string label);
      @(negedge clk);
      s_axi_araddr  = addr;
      s_axi_arvalid = 1'b1;
      hold_ar_until_accepted();
      wait_rvalid(label);
      data = s_axi_rdata;
      repeat (HOLD_CLOCKS) begin
         @(negedge clk);
         if (s_axi_rvalid !== 1'b1 || s_axi_rdata !== data || s_axi_rresp !== expected) begin
            fail($sformatf("%s AXI R (rresp %0d expected %0d)", label, s_axi_rresp, expected));
         end
      end
      s_axi_rready = 1'b1;
      @(negedge clk);
      s_axi_rready = 1'b0;
      if (s_axi_rvalid !== 1'b0) begin
         fail($sformatf("%s R not cleared by rready", label));
      end
   endtask


   //---------------------------------------------------------
   // 공통 task : 확인
   //---------------------------------------------------------
   task automatic expect_read(input logic [AXI_ADDR_W-1:0] addr, input logic [AXI_DATA_W-1:0] expected,
                              input string label);
      logic [AXI_DATA_W-1:0] value;
      axi_read(addr, RESP_OKAY, value, label);
      if (value !== expected) begin
         fail($sformatf("%s (read %h expected %h)", label, value, expected));
      end
   endtask

   // 코어 상태 {error, done, busy} 확인
   task automatic expect_core(input logic [2:0] expected, input string label);
      logic [AXI_DATA_W-1:0] value;
      axi_read(REG_STATUS, RESP_OKAY, value, label);
      if (value[STATUS_ERROR_BIT:STATUS_BUSY_BIT] !== expected) begin
         fail($sformatf("%s (status %b expected %b)", label, value[STATUS_ERROR_BIT:STATUS_BUSY_BIT], expected));
      end
   endtask

   task automatic wait_irq(input string label);
      int unsigned waited;
      waited = 0;
      while (irq !== 1'b1) begin
         @(negedge clk);
         waited++;
         if (waited > CORE_LATENCY + RESPONSE_LIMIT) begin
            fail($sformatf("%s no irq", label));
         end
      end
   endtask

   // 전송 끝(SPI 상태 bit 17)까지 SPI 상태를 읽는다 (원래 시험)
   task automatic wait_spi(output logic [AXI_DATA_W-1:0] status, input string label);
      int unsigned polls;
      polls  = 0;
      status = '0;
      while (!status[SPI_STATUS_DONE_BIT]) begin
         axi_read(REG_SPI_STATUS, RESP_OKAY, status, label);
         polls++;
         if (polls > SPI_POLL_LIMIT) begin
            fail($sformatf("%s SPI did not finish", label));
         end
      end
   endtask

   // 결과 레지스터와 BRAM 결과를 Golden 창 0과 비교하고 입력 word 보존을 확인한다
   task automatic check_results(input string label);
      for (int unsigned k = 0; k < FEATURE_BANDS; k++) begin
         expect_read(AXI_ADDR_W'(REG_FEATURE_0 + REG_STRIDE * k), AXI_DATA_W'(golden_features[k]),
                     $sformatf("%s feature %0d", label, k));
         if (bram_memory[RESULT_BASE + RESULT_FEATURE + k] !== BRAM_DATA_W'(golden_features[k])) begin
            fail($sformatf("%s BRAM feature %0d", label, k));
         end
      end
      for (int unsigned k = 0; k < NPU_OUTPUTS; k++) begin
         expect_read(AXI_ADDR_W'(REG_LOGIT_0 + REG_STRIDE * k), AXI_DATA_W'(int8_t'(golden_logits[k])),
                     $sformatf("%s logit %0d", label, k));
         if (bram_memory[RESULT_BASE + RESULT_LOGIT + k] !== BRAM_DATA_W'(int8_t'(golden_logits[k]))) begin
            fail($sformatf("%s BRAM logit %0d", label, k));
         end
      end
      expect_read(REG_CLASS, AXI_DATA_W'(golden_class[0][0]), $sformatf("%s class", label));
      expect_read(REG_TOTAL_CYCLES, AXI_DATA_W'(CORE_LATENCY), $sformatf("%s total cycles", label));
      expect_read(REG_NPU_CYCLES, AXI_DATA_W'(NPU_LATENCY), $sformatf("%s NPU cycles", label));
      if (last_class !== golden_class[0][0]) begin
         fail($sformatf("%s class_id stream", label));
      end
      for (int unsigned k = 0; k < FFT_POINTS; k++) begin
         if (bram_memory[k] !== BRAM_DATA_W'(golden_samples[k])) begin
            fail($sformatf("%s input word %0d modified", label, k));
         end
      end
   endtask


   //---------------------------------------------------------
   // 공통 task : TC10 시각 맞추기
   //---------------------------------------------------------
   // AW·W를 같은 하강 에지에 낸다. ready가 1이라 다음 에지에서 받는다. 받은 에지 번호를 돌려준다
   task automatic write_marked(input logic [AXI_ADDR_W-1:0] addr, input logic [AXI_DATA_W-1:0] data,
                               input logic [AXI_STRB_W-1:0] strb, output int unsigned accepted_edge);
      @(negedge clk);
      if (s_axi_awready !== 1'b1 || s_axi_wready !== 1'b1) begin
         fail("write_marked AW or W not ready");
      end
      s_axi_awaddr  = addr;
      s_axi_wdata   = data;
      s_axi_wstrb   = strb;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      @(negedge clk);
      accepted_edge = edges;
      s_axi_awvalid = 1'b0;
      s_axi_wvalid  = 1'b0;
   endtask

   // 에지 n 바로 뒤 하강 에지까지 기다린다
   task automatic wait_edge(input int unsigned n, input string label);
      while (edges < n) @(negedge clk);
      if (edges != n) begin
         fail($sformatf("%s edge %0d already passed (%0d)", label, n, edges));
      end
   endtask

   // 지금 하강 에지에서 AR을 내 다음 에지에서 받게 하고, 그 클럭의 값을 읽는다
   task automatic read_now(input logic [AXI_ADDR_W-1:0] addr, output logic [AXI_DATA_W-1:0] data,
                           input string label);
      if (s_axi_arready !== 1'b1) begin
         fail($sformatf("%s AR not ready", label));
      end
      s_axi_araddr  = addr;
      s_axi_arvalid = 1'b1;
      @(negedge clk);
      s_axi_arvalid = 1'b0;
      wait_rvalid(label);
      data = s_axi_rdata;
      s_axi_rready = 1'b1;
      @(negedge clk);
      s_axi_rready = 1'b0;
   endtask

   // 센서 모델이 받은 frame 비트 확인
   task automatic check_spi_frame(input logic [SPI_FRAME_W-1:0] expected, input int unsigned bits,
                                  input string label);
      if (captured_bits != bits || captured !== expected) begin
         fail($sformatf("%s frame %0d bits %h expected %0d bits %h", label, captured_bits, captured, bits,
                        expected));
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      logic [AXI_DATA_W-1:0] value;
      int unsigned           pulses;
      int unsigned           presets;
      int unsigned           frames_before;
      int unsigned           classes_before;
      int unsigned           e0;

      // Golden 자료 읽기, 창 0을 BRAM 입력 word에 싣는다 (값이 빠지면 FAIL)
      $readmemh("samples.mem", golden_samples);
      $readmemh("features.mem", golden_features);
      $readmemh("logits.mem", golden_logits);
      $readmemh("class.mem", golden_class);
      for (int unsigned k = 0; k < FFT_POINTS; k++) begin
         if ($isunknown(golden_samples[k])) begin
            fail("missing AXI input");
         end
         bram_memory[k] = BRAM_DATA_W'(golden_samples[k]);
      end
      if ($isunknown({golden_features[0], golden_features[FEATURE_BANDS-1], golden_logits[0],
                      golden_logits[NPU_OUTPUTS-1], golden_class[0]})) begin
         fail("missing Golden result");
      end

      //------------------------------------------------------
      // TC1 리셋
      //------------------------------------------------------
      repeat (RESET_CYCLES) @(negedge clk);
      if (s_axi_awready !== 1'b0 || s_axi_wready !== 1'b0 || s_axi_arready !== 1'b0 || s_axi_bvalid !== 1'b0 ||
          s_axi_rvalid !== 1'b0 || m_bram_rst !== 1'b1 || m_bram_en !== 1'b0 || irq !== 1'b0
          || class_valid !== 1'b0 || ps_heartbeat !== 1'b0 || mpu_cs_n !== 1'b1 || mpu_sclk !== 1'b0) begin
         fail("TC1 ports during reset");
      end
      if (kp_gain !== GAIN_W'(DEFAULT_KP) || ki_gain !== GAIN_W'(DEFAULT_KI) || open_loop_enable !== 1'b0 ||
          anti_windup_enable !== 1'b1 || open_loop_duty !== '0 || quad_position_wr_en !== 1'b0
          || quad_position_wr_value !== '0) begin
         fail("TC1 register reset values");
      end
      aresetn = 1'b1;
      @(negedge clk);
      if (s_axi_awready !== 1'b1 || s_axi_wready !== 1'b1 || s_axi_arready !== 1'b1 || m_bram_rst !== 1'b0) begin
         fail("TC1 ports after reset");
      end

      //------------------------------------------------------
      // TC2 원래 시험
      //------------------------------------------------------
      axi_write(REG_CONTROL, CMD_START, STRB_NONE, AW_FIRST, RESP_OKAY, "TC2 zero WSTRB write");
      expect_core(CORE_IDLE, "TC2 zero WSTRB");
      axi_write('h003, CMD_START, STRB_ALL, W_FIRST, RESP_SLVERR, "TC2 unaligned write");
      axi_read('h002, RESP_SLVERR, value, "TC2 unaligned read");
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, W_FIRST, RESP_OKAY, "TC2 start");
      axi_write(REG_CONTROL, CMD_START, STRB_ALL, AW_FIRST, RESP_SLVERR, "TC2 start while busy");
      expect_core(CORE_BUSY_ERROR, "TC2 busy start reject");
      wait_irq("TC2");
      expect_core(CORE_DONE_ERROR, "TC2 sticky status");
      axi_read(REG_FEATURE_0, RESP_OKAY, value, "TC2 AXI feature");
      if (value !== bram_memory[RESULT_BASE + RESULT_FEATURE]) begin
         fail("TC2 AXI feature");
      end
      axi_read(REG_LOGIT_0, RESP_OKAY, value, "TC2 AXI signed logit");
      if (value !== bram_memory[RESULT_BASE + RESULT_LOGIT]) begin
         fail("TC2 AXI signed logit");
      end
      axi_write(REG_CONTROL, CMD_CLEAR, STRB_BYTE0, W_FIRST, RESP_OKAY, "TC2 clear write");
      expect_core(CORE_IDLE, "TC2 clear");
      if (irq !== 1'b0) begin
         fail("TC2 clear irq");
      end
      axi_write(REG_SPI_COMMAND, SPI_READ_ONE, STRB_ALL, AW_FIRST, RESP_OKAY, "TC2 SPI command");
      axi_write(REG_SPI_COMMAND, SPI_READ_ONE, STRB_ALL, W_FIRST, RESP_SLVERR, "TC2 SPI command while busy");
      wait_spi(value, "TC2 SPI status");
      if (value[SPI_STATUS_BUSY_BIT:0] !== '0) begin
         fail("TC2 SPI status");
      end
      pulses = heartbeat_pulses;
      axi_write(REG_HEARTBEAT, CMD_KICK, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC2 heartbeat write");
      repeat (HOLD_CLOCKS) @(negedge clk);
      if (heartbeat_pulses - pulses != 1) begin
         fail("TC2 AXI heartbeat");
      end
      expect_read(REG_SAFETY_DETAIL, 32'h1234_0B02, "TC2 AXI safety telemetry");
      expect_read(REG_KP_GAIN, 32'sd58982, "TC2 kp_gain reset default");
      expect_read(REG_KI_GAIN, 32'sd3932, "TC2 ki_gain reset default");
      expect_read(REG_CONTROL_2, 32'h2, "TC2 control2 reset default");
      axi_write(REG_KP_GAIN, 32'sd12345, STRB_ALL, AW_FIRST, RESP_OKAY, "TC2 kp_gain write B");
      expect_read(REG_KP_GAIN, 32'sd12345, "TC2 kp_gain write");
      if (kp_gain !== 18'sd12345) begin
         fail("TC2 kp_gain write port");
      end
      axi_write(REG_KI_GAIN, -32'sd500, STRB_ALL, AW_FIRST, RESP_OKAY, "TC2 ki_gain write B");
      expect_read(REG_KI_GAIN, -32'sd500, "TC2 ki_gain write");
      if (ki_gain !== -18'sd500) begin
         fail("TC2 ki_gain write port");
      end
      axi_write(REG_OPEN_LOOP_DUTY, 32'd2500, STRB_ALL, AW_FIRST, RESP_OKAY, "TC2 open_loop_duty write B");
      expect_read(REG_OPEN_LOOP_DUTY, 32'd2500, "TC2 open_loop_duty write");
      if (open_loop_duty !== 13'd2500) begin
         fail("TC2 open_loop_duty write port");
      end
      axi_write(REG_CONTROL_2, 32'h1, STRB_ALL, AW_FIRST, RESP_OKAY, "TC2 control2 write B");
      expect_read(REG_CONTROL_2, 32'h1, "TC2 control2 write");
      if (open_loop_enable !== 1'b1 || anti_windup_enable !== 1'b0) begin
         fail("TC2 control2 write (open_loop on, anti-windup off)");
      end
      expect_read(REG_QUAD_STATUS, 32'hF, "TC2 quad status");
      expect_read(REG_QUAD_POSITION, 32'sd12345, "TC2 quad position");
      expect_read(REG_QUAD_ILLEGAL, 32'd7, "TC2 quad illegal count");
      axi_write(REG_QUAD_POSITION, 32'sd2147483646, STRB_ALL, AW_FIRST, RESP_OKAY, "TC2 quad position write B");
      if (quad_position_wr_value !== 32'sd2147483646) begin
         fail("TC2 quad position write value");
      end
      if (quad_position_wr_en !== 1'b0) begin
         fail("TC2 quad position write pulse did not clear");
      end

      //------------------------------------------------------
      // TC3 결과 레지스터 (TC2의 처리 결과)
      //------------------------------------------------------
      check_results("TC3");
      if (class_pulses != 1) begin
         fail("TC3 class_valid count");
      end

      //------------------------------------------------------
      // TC4 읽기 표
      //------------------------------------------------------
      motor_fault_latched   = 1'b1;
      motor_warning         = 1'b0;
      motor_derated         = 1'b1;
      motor_watchdog_fault  = 1'b0;
      motor_fault_cause     = 2'b01;
      motor_fault_consec    = 8'hA7;
      motor_abnormal_count  = 16'hBEEF;
      motor_speed_reference = 13'h1A5C;
      motor_measured_speed  = 13'h0F0F;
      motor_requested_duty  = 13'h1FFF;
      motor_pid_integral    = -123456;
      motor_armed_status    = 1'b1;
      motor_watchdog_count  = 32'hCAFE_0042;
      quad_direction        = 1'b0;
      quad_illegal_fault    = 1'b1;
      quad_timeout_fault    = 1'b0;
      quad_overflow_fault   = 1'b1;
      quad_position         = -2;
      quad_illegal_count    = 16'hFFFF;
      expect_read(REG_CONTROL, '0, "TC4 control reads zero");
      expect_read(REG_HEARTBEAT, '0, "TC4 heartbeat reads zero");
      expect_read(REG_STATUS, 32'h0000_0028, "TC4 status latched and derated");
      expect_read(REG_SAFETY_DETAIL, 32'hBEEF_06A7, "TC4 safety detail");
      expect_read(REG_SPEED_REFERENCE, 32'h0000_1A5C, "TC4 speed reference");
      expect_read(REG_SPEED_MEASURED, 32'h0000_0F0F, "TC4 measured speed");
      expect_read(REG_MOTOR_DUTY, 32'h0000_1FFF, "TC4 requested duty");
      expect_read(REG_PID_INTEGRAL, 32'hFFFE_1DC0, "TC4 PI integral");
      expect_read(REG_MOTOR_ARMED, 32'h0000_0001, "TC4 armed");
      expect_read(REG_WATCHDOG_COUNT, 32'hCAFE_0042, "TC4 watchdog count");
      expect_read(REG_QUAD_STATUS, 32'h0000_000A, "TC4 quad status");
      expect_read(REG_QUAD_POSITION, 32'hFFFF_FFFE, "TC4 quad position");
      expect_read(REG_QUAD_ILLEGAL, 32'h0000_FFFF, "TC4 quad illegal count");
      motor_fault_latched  = 1'b0;
      motor_warning        = 1'b1;
      motor_derated        = 1'b0;
      motor_watchdog_fault = 1'b1;
      expect_read(REG_STATUS, 32'h0000_0050, "TC4 status warning and watchdog");
      for (int unsigned k = 0; k < MISSING_COUNT; k++) begin
         axi_read(MISSING[k], RESP_SLVERR, value, $sformatf("TC4 read missing %h", MISSING[k]));
         if (value !== '0) begin
            fail($sformatf("TC4 read missing %h data", MISSING[k]));
         end
      end
      axi_read(REG_SPI_COMMAND, RESP_SLVERR, value, "TC4 read write-only SPI command");
      if (value !== '0) begin
         fail("TC4 read write-only SPI command data");
      end

      //------------------------------------------------------
      // TC5 쓰기 규칙
      //------------------------------------------------------
      axi_write(REG_CONTROL, CMD_START, STRB_HIGH3, AW_FIRST, RESP_OKAY, "TC5 start without byte 0");
      expect_core(CORE_IDLE, "TC5 start without byte 0 started the core");
      pulses = heartbeat_pulses;
      axi_write(REG_HEARTBEAT, CMD_KICK, STRB_HIGH3, W_FIRST, RESP_OKAY, "TC5 heartbeat without byte 0");
      axi_write(REG_HEARTBEAT, ~CMD_KICK, STRB_ALL, AW_FIRST, RESP_OKAY, "TC5 heartbeat without kick bit");
      if (heartbeat_pulses != pulses) begin
         fail("TC5 heartbeat without kick");
      end
      axi_write(REG_HEARTBEAT, CMD_KICK, STRB_BYTE0, TOGETHER, RESP_OKAY, "TC5 heartbeat kick");
      if (heartbeat_pulses != pulses + 1) begin
         fail("TC5 heartbeat kick count");
      end
      axi_write(REG_CONTROL_2, 32'h0000_0002, STRB_HIGH3, AW_FIRST, RESP_OKAY, "TC5 control2 without byte 0");
      expect_read(REG_CONTROL_2, 32'h1, "TC5 control2 without byte 0 changed");
      axi_write(REG_CONTROL_2, 32'hFFFF_FFFE, STRB_BYTE0, W_FIRST, RESP_OKAY, "TC5 control2 byte 0");
      expect_read(REG_CONTROL_2, 32'h2, "TC5 control2 byte 0");
      if (open_loop_enable !== 1'b0 || anti_windup_enable !== 1'b1) begin
         fail("TC5 control2 ports");
      end
      axi_write(REG_OPEN_LOOP_DUTY, 32'hFFFF_1ABC, STRB_BYTE1, AW_FIRST, RESP_OKAY, "TC5 duty byte 1");
      expect_read(REG_OPEN_LOOP_DUTY, 32'h0000_1ABC, "TC5 duty byte 1 writes all 13 bits");
      axi_write(REG_OPEN_LOOP_DUTY, 32'h0000_0123, STRB_HIGH2, AW_FIRST, RESP_OKAY,
                "TC5 duty without bytes 0 and 1");
      expect_read(REG_OPEN_LOOP_DUTY, 32'h0000_1ABC, "TC5 duty without bytes 0 and 1 changed");
      axi_write(REG_OPEN_LOOP_DUTY, 32'h0000_0123, STRB_BYTE0, W_FIRST, RESP_OKAY, "TC5 duty byte 0");
      expect_read(REG_OPEN_LOOP_DUTY, 32'h0000_0123, "TC5 duty byte 0");
      if (open_loop_duty !== 13'h0123) begin
         fail("TC5 duty port");
      end
      axi_write(REG_KP_GAIN, 32'h0000_0777, STRB_LOW3, AW_FIRST, RESP_OKAY, "TC5 kp partial strobe");
      expect_read(REG_KP_GAIN, 32'sd12345, "TC5 kp partial strobe changed");
      axi_write(REG_KP_GAIN, 32'hABCD_0005, STRB_ALL, W_FIRST, RESP_OKAY, "TC5 kp field width");
      expect_read(REG_KP_GAIN, 32'h0001_0005, "TC5 kp field width");
      axi_write(REG_KP_GAIN, 32'h0002_0000, STRB_ALL, AW_FIRST, RESP_OKAY, "TC5 kp negative");
      expect_read(REG_KP_GAIN, 32'hFFFE_0000, "TC5 kp sign extension");
      if (kp_gain !== 18'sh20000) begin
         fail("TC5 kp port");
      end
      axi_write(REG_KI_GAIN, 32'h0000_0777, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC5 ki partial strobe");
      expect_read(REG_KI_GAIN, -32'sd500, "TC5 ki partial strobe changed");
      axi_write(REG_KI_GAIN, 32'h0003_FFFF, STRB_ALL, TOGETHER, RESP_OKAY, "TC5 ki minus one");
      expect_read(REG_KI_GAIN, 32'hFFFF_FFFF, "TC5 ki minus one");
      presets = preset_pulses;
      axi_write(REG_QUAD_POSITION, 32'h0000_0010, STRB_LOW3, AW_FIRST, RESP_OKAY, "TC5 position partial strobe");
      if (preset_pulses != presets || quad_position_wr_value !== 32'sd2147483646) begin
         fail("TC5 position partial strobe");
      end
      axi_write(REG_QUAD_POSITION, -32'sd5, STRB_ALL, W_FIRST, RESP_OKAY, "TC5 position write");
      if (preset_pulses != presets + 1 || quad_position_wr_value !== -32'sd5) begin
         fail("TC5 position write");
      end
      pulses  = heartbeat_pulses;
      presets = preset_pulses;
      for (int unsigned k = 0; k < READ_ONLY_COUNT; k++) begin
         axi_write(READ_ONLY[k], '1, STRB_ALL, write_order_t'(k % 3), RESP_SLVERR,
                   $sformatf("TC5 write read-only %h", READ_ONLY[k]));
      end
      axi_write(REG_STATUS, '1, STRB_NONE, AW_FIRST, RESP_SLVERR, "TC5 write read-only with zero strobe");
      for (int unsigned k = 0; k < MISSING_COUNT; k++) begin
         axi_write(MISSING[k], '1, STRB_ALL, write_order_t'(k % 3), RESP_SLVERR,
                   $sformatf("TC5 write missing %h", MISSING[k]));
      end
      expect_read(REG_KP_GAIN, 32'hFFFE_0000, "TC5 kp after rejected writes");
      expect_read(REG_KI_GAIN, 32'hFFFF_FFFF, "TC5 ki after rejected writes");
      expect_read(REG_OPEN_LOOP_DUTY, 32'h0000_0123, "TC5 duty after rejected writes");
      expect_read(REG_CONTROL_2, 32'h2, "TC5 control2 after rejected writes");
      expect_core(CORE_IDLE, "TC5 core after rejected writes");
      if (heartbeat_pulses != pulses || preset_pulses != presets || mpu_cs_n !== 1'b1) begin
         fail("TC5 side effect of rejected writes");
      end

      //------------------------------------------------------
      // TC6 핸드셰이크
      //------------------------------------------------------
      axi_write(REG_KI_GAIN, 32'h0000_1111, STRB_ALL, TOGETHER, RESP_OKAY, "TC6 AW and W together");
      expect_read(REG_KI_GAIN, 32'h0000_1111, "TC6 AW and W together");
      // B를 LONG_HOLD 붙잡는 동안 새 AW·W를 받지 않는다
      @(negedge clk);
      s_axi_awaddr  = REG_KI_GAIN;
      s_axi_wdata   = 32'h0000_2222;
      s_axi_wstrb   = STRB_ALL;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      hold_until_accepted();
      wait_bvalid("TC6 first write");
      s_axi_awaddr  = REG_KP_GAIN;
      s_axi_wdata   = 32'h0000_3333;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      repeat (LONG_HOLD) begin
         @(negedge clk);
         if (s_axi_bvalid !== 1'b1 || s_axi_bresp !== RESP_OKAY) begin
            fail("TC6 B dropped while bready low");
         end
         if (s_axi_awready !== 1'b0 || s_axi_wready !== 1'b0) begin
            fail("TC6 AW or W accepted while B pending");
         end
      end
      if (ki_gain !== 18'sh02222 || kp_gain !== 18'sh20000) begin
         fail("TC6 writes while B pending");
      end
      take_b(RESP_OKAY, 0, "TC6 first write");
      hold_until_accepted();
      take_b(RESP_OKAY, HOLD_CLOCKS, "TC6 second write");
      if (kp_gain !== 18'sh03333) begin
         fail("TC6 second write after B");
      end
      // R을 LONG_HOLD 붙잡는 동안 rdata 유지, 새 AR을 받지 않는다
      quad_position = 32'h1357_9BDF;
      @(negedge clk);
      s_axi_araddr  = REG_QUAD_POSITION;
      s_axi_arvalid = 1'b1;
      hold_ar_until_accepted();
      wait_rvalid("TC6 held read");
      quad_position = '0;
      s_axi_araddr  = REG_QUAD_ILLEGAL;
      s_axi_arvalid = 1'b1;
      repeat (LONG_HOLD) begin
         @(negedge clk);
         if (s_axi_rvalid !== 1'b1 || s_axi_rdata !== 32'h1357_9BDF || s_axi_rresp !== RESP_OKAY) begin
            fail("TC6 R changed while rready low");
         end
         if (s_axi_arready !== 1'b0) begin
            fail("TC6 AR accepted while R pending");
         end
      end
      s_axi_rready = 1'b1;
      @(negedge clk);
      s_axi_rready = 1'b0;
      hold_ar_until_accepted();
      wait_rvalid("TC6 second read");
      if (s_axi_rdata !== 32'h0000_FFFF) begin
         fail("TC6 second read after R");
      end
      s_axi_rready = 1'b1;
      @(negedge clk);
      s_axi_rready = 1'b0;
      // 같은 클럭의 읽기와 쓰기 : 읽기는 쓰기 전 값
      @(negedge clk);
      s_axi_awaddr  = REG_KP_GAIN;
      s_axi_wdata   = 32'h0000_4444;
      s_axi_araddr  = REG_KP_GAIN;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      s_axi_arvalid = 1'b1;
      @(posedge clk);
      if (!(s_axi_awready && s_axi_wready && s_axi_arready)) begin
         fail("TC6 read and write not accepted together");
      end
      @(negedge clk);
      s_axi_awvalid = 1'b0;
      s_axi_wvalid  = 1'b0;
      s_axi_arvalid = 1'b0;
      wait_rvalid("TC6 read with write");
      if (s_axi_rdata !== 32'h0000_3333) begin
         fail("TC6 read with write returned new value");
      end
      s_axi_rready = 1'b1;
      @(negedge clk);
      s_axi_rready = 1'b0;
      take_b(RESP_OKAY, 0, "TC6 write with read");
      expect_read(REG_KP_GAIN, 32'h0000_4444, "TC6 write with read");

      //------------------------------------------------------
      // TC7 SPI
      //------------------------------------------------------
      sensor_reply  = REPLY_ONE;
      frames_before = frames;
      axi_write(REG_SPI_COMMAND, SPI_READ_ONE, STRB_ALL, AW_FIRST, RESP_OKAY, "TC7 one-byte read command");
      axi_read(REG_SPI_STATUS, RESP_OKAY, value, "TC7 status during transfer");
      if (value[SPI_STATUS_BUSY_BIT] !== 1'b1 || value[SPI_STATUS_DONE_BIT] !== 1'b0) begin
         fail("TC7 busy during transfer");
      end
      axi_write(REG_SPI_COMMAND, SPI_READ_TWO, STRB_ALL, W_FIRST, RESP_SLVERR, "TC7 command during transfer");
      wait_spi(value, "TC7 one-byte read");
      if (value !== 32'h0002_00A5) begin
         fail($sformatf("TC7 one-byte read status %h", value));
      end
      if (frames != frames_before + 1) begin
         fail("TC7 command during transfer started a frame");
      end
      check_spi_frame(FRAME_READ_ONE, SPI_SHORT_BITS, "TC7 one-byte read");
      sensor_reply = REPLY_TWO;
      axi_write(REG_SPI_COMMAND, SPI_READ_TWO, STRB_ALL, TOGETHER, RESP_OKAY, "TC7 two-byte read command");
      wait_spi(value, "TC7 two-byte read");
      if (value !== 32'h0002_C3E1) begin
         fail($sformatf("TC7 two-byte read status %h", value));
      end
      check_spi_frame(FRAME_READ_TWO, SPI_LONG_BITS, "TC7 two-byte read");
      axi_write(REG_SPI_COMMAND, SPI_WRITE, STRB_ALL, W_FIRST, RESP_OKAY, "TC7 write command");
      wait_spi(value, "TC7 write");
      if (value !== 32'h0002_0000) begin
         fail($sformatf("TC7 write status %h", value));
      end
      check_spi_frame(FRAME_WRITE, SPI_SHORT_BITS, "TC7 write");
      // 명령이 아닌 쓰기 : 전송하지 않는다
      frames_before = frames;
      axi_write(REG_SPI_COMMAND, SPI_READ_TWO, STRB_LOW3, AW_FIRST, RESP_SLVERR, "TC7 partial strobe");
      axi_write(REG_SPI_COMMAND, SPI_READ_TWO & ~(AXI_DATA_W'(1) << SPI_COMMAND_START_BIT), STRB_ALL, AW_FIRST,
                RESP_SLVERR, "TC7 without start bit");
      axi_write(REG_SPI_COMMAND, SPI_READ_TWO, STRB_NONE, W_FIRST, RESP_OKAY, "TC7 zero strobe");
      repeat (RESPONSE_LIMIT) @(negedge clk);
      if (frames != frames_before || mpu_cs_n !== 1'b1) begin
         fail("TC7 transfer without command");
      end
      expect_read(REG_SPI_STATUS, 32'h0002_0000, "TC7 status kept without command");

      //------------------------------------------------------
      // TC8 제어
      //------------------------------------------------------
      classes_before = class_pulses;
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC8 start");
      wait_irq("TC8 first run");
      axi_write(REG_CONTROL, CMD_CLEAR | CMD_START, STRB_BYTE0, W_FIRST, RESP_OKAY, "TC8 clear and start write");
      expect_core(CORE_BUSY, "TC8 clear and start");
      if (irq !== 1'b0) begin
         fail("TC8 clear and start irq");
      end
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, AW_FIRST, RESP_SLVERR, "TC8 start while busy");
      expect_core(CORE_BUSY_ERROR, "TC8 error while busy");
      axi_write(REG_CONTROL, CMD_CLEAR, STRB_BYTE0, TOGETHER, RESP_OKAY, "TC8 clear while busy write");
      expect_core(CORE_BUSY, "TC8 clear while busy");
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, W_FIRST, RESP_SLVERR, "TC8 second start while busy");
      wait_irq("TC8 second run");
      expect_core(CORE_DONE_ERROR, "TC8 done with error");
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC8 start after error");
      expect_core(CORE_BUSY, "TC8 start clears done and error");
      wait_irq("TC8 third run");
      expect_core(CORE_DONE, "TC8 third run done");
      if (class_pulses != classes_before + 3) begin
         fail("TC8 class_valid count");
      end
      check_results("TC8");
      axi_write(REG_CONTROL, CMD_CLEAR, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC8 final clear");

      //------------------------------------------------------
      // TC9 동작 중 리셋
      //------------------------------------------------------
      // 코어와 SPI를 돌리고 B·R 응답을 붙잡은 채 리셋
      axi_write(REG_CONTROL_2, 32'h1, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC9 control2");
      axi_write(REG_OPEN_LOOP_DUTY, 32'd99, STRB_ALL, AW_FIRST, RESP_OKAY, "TC9 duty");
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, AW_FIRST, RESP_OKAY, "TC9 start");
      axi_write(REG_SPI_COMMAND, SPI_READ_TWO, STRB_ALL, AW_FIRST, RESP_OKAY, "TC9 SPI command");
      @(negedge clk);
      s_axi_awaddr  = REG_KI_GAIN;
      s_axi_wdata   = 32'd5;
      s_axi_wstrb   = STRB_ALL;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      hold_until_accepted();
      @(negedge clk);
      s_axi_araddr  = REG_STATUS;
      s_axi_arvalid = 1'b1;
      hold_ar_until_accepted();
      wait_bvalid("TC9 pending B");
      wait_rvalid("TC9 pending R");
      if (s_axi_rdata[STATUS_BUSY_BIT] !== 1'b1 || mpu_cs_n !== 1'b0) begin
         fail("TC9 core and SPI not running before reset");
      end
      aresetn = 1'b0;
      @(negedge clk);
      if (s_axi_bvalid !== 1'b0 || s_axi_rvalid !== 1'b0 || s_axi_bresp !== RESP_OKAY || s_axi_rresp !== RESP_OKAY
          || s_axi_rdata !== '0 || s_axi_awready !== 1'b0 || s_axi_wready !== 1'b0
          || s_axi_arready !== 1'b0) begin
         fail("TC9 AXI outputs after reset");
      end
      if (m_bram_rst !== 1'b1 || m_bram_en !== 1'b0 || m_bram_we !== '0 || irq !== 1'b0 || class_valid !== 1'b0 ||
          mpu_cs_n !== 1'b1 || mpu_sclk !== 1'b0 || mpu_mosi !== 1'b0 || ps_heartbeat !== 1'b0) begin
         fail("TC9 core, BRAM and SPI outputs after reset");
      end
      if (kp_gain !== GAIN_W'(DEFAULT_KP) || ki_gain !== GAIN_W'(DEFAULT_KI) || open_loop_enable !== 1'b0 ||
          anti_windup_enable !== 1'b1 || open_loop_duty !== '0 || quad_position_wr_en !== 1'b0
          || quad_position_wr_value !== '0) begin
         fail("TC9 registers after reset");
      end
      repeat (RESET_CYCLES - 1) @(negedge clk);
      aresetn = 1'b1;
      expect_core(CORE_IDLE, "TC9 core status after reset");
      expect_read(REG_SPI_STATUS, '0, "TC9 SPI status after reset");
      // 리셋 뒤 멈춤
      classes_before = class_pulses;
      frames_before  = frames;
      repeat (CORE_LATENCY + RESPONSE_LIMIT) begin
         @(negedge clk);
         if (irq !== 1'b0 || class_valid !== 1'b0 || m_bram_en !== 1'b0 || mpu_cs_n !== 1'b1) begin
            fail("TC9 activity after reset");
         end
      end
      if (class_pulses != classes_before || frames != frames_before) begin
         fail("TC9 activity count after reset");
      end
      // 다시 처리
      axi_write(REG_CONTROL, CMD_START, STRB_BYTE0, W_FIRST, RESP_OKAY, "TC9 start after reset");
      wait_irq("TC9 run after reset");
      expect_core(CORE_DONE, "TC9 done after reset");
      check_results("TC9");

      //------------------------------------------------------
      // TC10 한 클럭에 겹치는 사건
      //------------------------------------------------------
      // (a) start 펄스 클럭의 STATUS : 코어 busy가 아직 0이고 start 펄스만 1인 클럭에도 busy 1
      write_marked(REG_CONTROL, CMD_START, STRB_BYTE0, e0);
      wait_edge(e0 + PULSE_EDGE, "TC10 start pulse");
      if (dut.start_pulse !== 1'b1 || dut.core_busy !== 1'b0) begin
         fail("TC10 start pulse clock not reached");
      end
      read_now(REG_STATUS, value, "TC10 status in start pulse clock");
      if (value[STATUS_ERROR_BIT:STATUS_BUSY_BIT] !== CORE_BUSY) begin
         fail($sformatf("TC10 status in start pulse clock %b", value[STATUS_ERROR_BIT:STATUS_BUSY_BIT]));
      end
      take_b(RESP_OKAY, 0, "TC10 start");
      // (b) 코어 done 클럭의 clear : AXI 쓰기가 나중에 적용되므로 done 0
      wait_edge(e0 + DONE_WRITE_EDGE, "TC10 clear in done clock");
      s_axi_awaddr  = REG_CONTROL;
      s_axi_wdata   = CMD_CLEAR;
      s_axi_wstrb   = STRB_BYTE0;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      @(negedge clk);
      s_axi_awvalid = 1'b0;
      s_axi_wvalid  = 1'b0;
      if (dut.write_fire !== 1'b1 || class_valid !== 1'b1) begin
         fail("TC10 clear not in the done clock");
      end
      take_b(RESP_OKAY, 0, "TC10 clear in done clock");
      if (irq !== 1'b0) begin
         fail("TC10 clear in done clock lost to done");
      end
      expect_core(CORE_IDLE, "TC10 clear in done clock");
      // (c) 코어 done 클럭의 start : 코어 busy가 0인 클럭이라 받아들이고 done을 지운다
      write_marked(REG_CONTROL, CMD_START, STRB_BYTE0, e0);
      take_b(RESP_OKAY, 0, "TC10 second start");
      wait_edge(e0 + DONE_WRITE_EDGE, "TC10 start in done clock");
      s_axi_awaddr  = REG_CONTROL;
      s_axi_wdata   = CMD_START;
      s_axi_wstrb   = STRB_BYTE0;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      @(negedge clk);
      s_axi_awvalid = 1'b0;
      s_axi_wvalid  = 1'b0;
      if (dut.write_fire !== 1'b1 || class_valid !== 1'b1) begin
         fail("TC10 start not in the done clock");
      end
      take_b(RESP_OKAY, 0, "TC10 start in done clock");
      if (irq !== 1'b0) begin
         fail("TC10 start in done clock lost to done");
      end
      expect_core(CORE_BUSY, "TC10 start in done clock");
      wait_irq("TC10 run started in done clock");
      expect_core(CORE_DONE, "TC10 run started in done clock");
      check_results("TC10");
      // (d) SPI start 펄스 클럭의 SPI_STATUS : SPI busy가 아직 0이고 start 펄스만 1인 클럭에도 busy 1
      write_marked(REG_SPI_COMMAND, SPI_READ_ONE, STRB_ALL, e0);
      wait_edge(e0 + PULSE_EDGE, "TC10 SPI start pulse");
      if (dut.spi_start !== 1'b1 || dut.spi_busy !== 1'b0) begin
         fail("TC10 SPI start pulse clock not reached");
      end
      read_now(REG_SPI_STATUS, value, "TC10 SPI status in start pulse clock");
      if (value[SPI_STATUS_BUSY_BIT] !== 1'b1 || value[SPI_STATUS_DONE_BIT] !== 1'b0) begin
         fail($sformatf("TC10 SPI status in start pulse clock %h", value));
      end
      take_b(RESP_OKAY, 0, "TC10 SPI command");
      wait_spi(value, "TC10 SPI command");
      // (e) SPI done 클럭의 SPI 명령 : SPI busy가 0인 클럭이라 받아들이고 SPI done을 지운다
      write_marked(REG_SPI_COMMAND, SPI_READ_ONE, STRB_ALL, e0);
      take_b(RESP_OKAY, 0, "TC10 SPI command before done clock");
      wait_edge(e0 + SPI_DONE_WRITE_EDGE, "TC10 SPI command in SPI done clock");
      s_axi_awaddr  = REG_SPI_COMMAND;
      s_axi_wdata   = SPI_WRITE;
      s_axi_wstrb   = STRB_ALL;
      s_axi_awvalid = 1'b1;
      s_axi_wvalid  = 1'b1;
      @(negedge clk);
      s_axi_awvalid = 1'b0;
      s_axi_wvalid  = 1'b0;
      if (dut.write_fire !== 1'b1 || dut.spi_done !== 1'b1) begin
         fail("TC10 SPI command not in the SPI done clock");
      end
      take_b(RESP_OKAY, 0, "TC10 SPI command in SPI done clock");
      axi_read(REG_SPI_STATUS, RESP_OKAY, value, "TC10 SPI status after command in done clock");
      if (value[SPI_STATUS_BUSY_BIT] !== 1'b1 || value[SPI_STATUS_DONE_BIT] !== 1'b0) begin
         fail($sformatf("TC10 SPI command in SPI done clock lost to done (status %h)", value));
      end
      wait_spi(value, "TC10 SPI command in SPI done clock");
      check_spi_frame(FRAME_WRITE, SPI_SHORT_BITS, "TC10 SPI command in SPI done clock");

      if (b_stalls == 0 || r_stalls == 0 || slverr_reads == 0 || heartbeat_pulses == 0 || preset_pulses == 0
          || class_pulses == 0 || write_completes == 0 || read_accepts == 0) begin
         fail("SVA was not exercised");
      end
      $display("TEST PASS tb_axi_vibration_top reset, original tb_axi checks, Golden result registers (%0d cycles, NPU %0d), read map and SLVERR addresses, write strobe rules and rejected writes, AW/W order and B/R backpressure, SPI read/write frames and status, core control, reset during core/SPI/B/R, status in start pulse clocks, clear and start in the core done clock, SPI command in the SPI done clock; SVA B stalls %0d, R stalls %0d, SLVERR reads %0d, heartbeats %0d, presets %0d, done %0d, writes %0d, reads %0d",
               CORE_LATENCY, NPU_LATENCY, b_stalls, r_stalls, slverr_reads, heartbeat_pulses, preset_pulses,
               class_pulses, write_completes, read_accepts);
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : TIMEOUT 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #TIMEOUT;
      fail("timeout");
   end

endmodule : tb_axi_vibration_top
