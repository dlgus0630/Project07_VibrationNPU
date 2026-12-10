//------------------------------------------------------------
// axi_vibration_top VHDL판 단독 TB
//------------------------------------------------------------
// DUT  : axi_vibration_top (VHDL, fourier/vhdl/axi_vibration_top.vhd)
//        tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 구성 : TB가 AXI-Lite 마스터와 BRAM 모델을 맡는다. 모터·직교 인코더 상태 입력은 고정값으로 묶는다.
// 확인 : TC1 → AW/W 순서, strobe와 backpressure
//        TC2 → busy 거절, sticky 상태, SPI
//        TC3 → 게인·모터·직교 인코더 레지스터
//        TC4 → CLASS 레지스터(0x008)와 class_valid·class_id : 처리 결과, 쓰기 거절, 주변 빈 주소,
//              처리 중 값 유지, 연속 처리 갱신, 리셋값
// 근거 : TC4 기대값은 docs/modules/axi_vibration_top.md 3절 레지스터 표, 5절 A5, 7절 4·5와
//        data/class.mem(tools/train_export.py의 정수 모델이 window별로 계산한 class)이다.
//        DUT가 BRAM에 쓴 결과(word 266)는 기대값으로 쓰지 않는다.
// 판정 : 처음 FAIL에서 "TEST FAIL …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_axi …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_axi;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT AXI 입력)
   reg clk = 0;
   reg resetn = 0;
   reg [11:0] awaddr = 0;
   reg [11:0] araddr = 0;
   reg awvalid = 0;
   reg wvalid = 0;
   reg bready = 0;
   reg arvalid = 0;
   reg rready = 0;
   reg [31:0] wdata = 0;
   reg [3:0] strb = 0;

   // 읽는 선 (DUT AXI 출력 → TB)
   wire awready;
   wire wready;
   wire bvalid;
   wire arready;
   wire rvalid;
   wire [1:0] bresp;
   wire [1:0] rresp;
   wire [31:0] rdata;

   // BRAM 포트 (DUT → BRAM 모델, 읽기 데이터 brd만 BRAM 모델 → DUT)
   wire bc;
   wire br;
   wire be;
   wire [3:0] bwe;
   wire [31:0] ba;
   wire [31:0] bwd;
   reg [31:0] brd = 0;

   // SPI·인터럽트·분류·heartbeat 출력 (DUT → TB)
   wire sclk;
   wire mosi;
   wire cs;
   wire irq;
   wire cv;
   wire ci;
   wire heartbeat;

   //---------------------------------------------------------
   // BRAM 모델과 시험 데이터
   //---------------------------------------------------------
   reg [31:0] mem[0:1023];
   reg [15:0] samples[0:1279];
   reg [7:0] classes[0:19];

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   // heartbeat_seen    : heartbeat 출력이 1이었던 클럭 수
   // class_valid_count : class_valid가 1이었던 클럭 수
   // class_id_at_valid : 마지막으로 class_valid가 1이었던 클럭의 class_id
   // class_valid_prev  : 바로 앞 클럭에 class_valid가 1이었는지
   integer element_index;
   integer heartbeat_seen = 0;
   integer class_valid_count = 0;
   reg class_id_at_valid = 0;
   reg class_valid_prev = 0;
   reg [31:0] readback_value;
   reg [1:0] response;

   //---------------------------------------------------------
   // 모터 제어 설정 출력 감시선 (DUT → TB)
   //---------------------------------------------------------
   wire open_loop_enable_probe;
   wire anti_windup_enable_probe;
   wire [12:0] open_loop_duty_probe;
   wire signed [17:0] kp_gain_probe;
   wire signed [17:0] ki_gain_probe;
   wire quad_position_wr_en_probe;
   wire signed [31:0] quad_position_wr_value_probe;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = axi_vibration_top 포트, 오른쪽 = TB 신호 또는 고정값
   //---------------------------------------------------------
   axi_vibration_top dut (
      .aclk                   (clk),
      .aresetn                (resetn),
      .s_axi_awaddr           (awaddr),
      .s_axi_awprot           (3'd0),
      .s_axi_awvalid          (awvalid),
      .s_axi_awready          (awready),
      .s_axi_wdata            (wdata),
      .s_axi_wstrb            (strb),
      .s_axi_wvalid           (wvalid),
      .s_axi_wready           (wready),
      .s_axi_bresp            (bresp),
      .s_axi_bvalid           (bvalid),
      .s_axi_bready           (bready),
      .s_axi_araddr           (araddr),
      .s_axi_arprot           (3'd0),
      .s_axi_arvalid          (arvalid),
      .s_axi_arready          (arready),
      .s_axi_rdata            (rdata),
      .s_axi_rresp            (rresp),
      .s_axi_rvalid           (rvalid),
      .s_axi_rready           (rready),
      .m_bram_clk             (bc),
      .m_bram_rst             (br),
      .m_bram_en              (be),
      .m_bram_we              (bwe),
      .m_bram_addr            (ba),
      .m_bram_wdata           (bwd),
      .m_bram_rdata           (brd),
      .mpu_sclk               (sclk),
      .mpu_mosi               (mosi),
      .mpu_miso               (1'b0),
      .mpu_cs_n               (cs),
      .irq                    (irq),
      .class_valid            (cv),
      .class_id               (ci),
      .motor_fault_latched    (1'b0),
      .motor_warning          (1'b1),
      .motor_derated          (1'b1),
      .motor_watchdog_fault   (1'b1),
      .motor_fault_cause      (2'b10),
      .motor_fault_consec     (8'h02),
      .motor_abnormal_count   (16'h1234),
      .ps_heartbeat           (heartbeat),
      .motor_speed_reference  (13'd0),
      .motor_measured_speed   (13'd0),
      .motor_requested_duty   (13'd0),
      .motor_pid_integral     (32'sd0),
      .motor_armed_status     (1'b0),
      .motor_watchdog_count   (32'd0),
      .open_loop_enable       (open_loop_enable_probe),
      .anti_windup_enable     (anti_windup_enable_probe),
      .open_loop_duty         (open_loop_duty_probe),
      .kp_gain                (kp_gain_probe),
      .ki_gain                (ki_gain_probe),
      .quad_direction         (1'b1),
      .quad_position          (32'sd12345),
      .quad_illegal_fault     (1'b1),
      .quad_illegal_count     (16'd7),
      .quad_timeout_fault     (1'b1),
      .quad_overflow_fault    (1'b1),
      .quad_position_wr_en    (quad_position_wr_en_probe),
      .quad_position_wr_value (quad_position_wr_value_probe)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 연속 감시
   //---------------------------------------------------------
   // BRAM 모델 : we = 4'hf면 쓰고, 그 밖에는 읽는다 (워드 주소 = ba[11:2])
   always begin : bram_model_proc
      @(posedge clk) if (be) begin
         if (bwe == 4'hf) begin
            mem[ba[11:2]] <= bwd;
         end
         else begin
            brd <= mem[ba[11:2]];
         end
      end
   end

   // heartbeat 출력이 1인 클럭 수를 센다
   always begin : heartbeat_check_proc
      @(posedge clk) if (heartbeat) begin
         heartbeat_seen <= heartbeat_seen + 1;
      end
   end

   // class_valid가 1인 클럭을 세고 그 클럭의 class_id를 기록한다.
   // 그다음 클럭에는 irq가 1이어야 한다 (done sticky, 모듈 문서 5절 A5).
   always begin : class_valid_check_proc
      @(posedge clk);
      if (class_valid_prev && irq !== 1'b1) begin
         $display("TEST FAIL TC4 class_valid monitor : irq is not 1 one clock after class_valid");
         $finish;
      end
      class_valid_prev = (cv === 1'b1);
      if (cv === 1'b1) begin
         class_valid_count = class_valid_count + 1;
         class_id_at_valid = ci;
      end
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // AW 채널 : 주소를 내고 awready를 받을 때까지 유지
   task send_write_address;
      input [11:0] a;
      begin
         @(negedge clk);
         awaddr = a;
         awvalid = 1;
         @(posedge clk);
         while (!awready) begin
            @(posedge clk);
         end
         @(negedge clk);
         awvalid = 0;
      end
   endtask

   // W 채널 : 데이터·strobe를 내고 wready를 받을 때까지 유지
   task send_write_data;
      input [31:0] d;
      input [3:0] st;
      begin
         @(negedge clk);
         wdata = d;
         strb = st;
         wvalid = 1;
         @(posedge clk);
         while (!wready) begin
            @(posedge clk);
         end
         @(negedge clk);
         wvalid = 0;
      end
   endtask

   // 쓰기 한 번 : reversed = 1이면 W를 먼저 보낸다
   // B 응답은 bready 0으로 3클럭 붙잡아 bvalid·bresp 유지를 확인한 뒤 받는다
   task axi_write_and_check;
      input [11:0] a;
      input [31:0] d;
      input [3:0] st;
      input reversed;
      input [1:0] expected;
      begin
         if (reversed) begin
            send_write_data(d, st);
            repeat (3) begin
               @(negedge clk);
            end
            send_write_address(a);
         end
         else begin
            send_write_address(a);
            repeat (2) begin
               @(negedge clk);
            end
            send_write_data(d, st);
         end
         wait (bvalid);
         repeat (3) begin
            @(negedge clk);
            if (!bvalid || bresp !== expected) begin
               $display("TEST FAIL AXI B");
               $finish;
            end
         end
         bready = 1;
         @(negedge clk);
         bready = 0;
      end
   endtask

   // 읽기 한 번 : R 응답을 rready 0으로 3클럭 붙잡아 rvalid·rdata·rresp 유지를 확인한 뒤 받는다
   task axi_read_and_check;
      input [11:0] a;
      input [1:0] expected;
      output [31:0] result;
      begin
         @(negedge clk);
         araddr = a;
         arvalid = 1;
         @(posedge clk);
         while (!arready) begin
            @(posedge clk);
         end
         @(negedge clk);
         arvalid = 0;
         wait (rvalid);
         result = rdata;
         repeat (3) begin
            @(negedge clk);
            if (!rvalid || rdata !== result || rresp !== expected) begin
               $display("TEST FAIL AXI R");
               $finish;
            end
         end
         rready = 1;
         @(negedge clk);
         rready = 0;
      end
   endtask

   // TC4용 쓰기 한 번 : AW 다음 W를 보내고 bresp를 돌려준다. 판정은 TC 본문에서 한다.
   task axi_write;
      input [11:0] a;
      input [31:0] d;
      input [3:0] st;
      output [1:0] resp;
      begin
         send_write_address(a);
         send_write_data(d, st);
         wait (bvalid);
         resp = bresp;
         @(negedge clk);
         bready = 1;
         @(negedge clk);
         bready = 0;
      end
   endtask

   // TC4용 읽기 한 번 : rdata·rresp를 돌려준다. 판정은 TC 본문에서 한다.
   task axi_read;
      input [11:0] a;
      output [31:0] data;
      output [1:0] resp;
      begin
         @(negedge clk);
         araddr = a;
         arvalid = 1;
         @(posedge clk);
         while (!arready) begin
            @(posedge clk);
         end
         @(negedge clk);
         arvalid = 0;
         wait (rvalid);
         data = rdata;
         resp = rresp;
         rready = 1;
         @(negedge clk);
         rready = 0;
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // BRAM에 첫 입력 64샘플을 넣고 X가 남은 값이 있으면 FAIL
      $readmemh("samples.mem", samples);
      for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
         mem[element_index] = {16'd0, samples[element_index]};
      end
      for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
         if ((^samples[element_index]) === 1'bx) begin
            $display("TEST FAIL missing AXI input");
            $finish;
         end
      end
      repeat (4) begin
         @(negedge clk);
      end
      resetn = 1;

      // TC1 : strobe 0 쓰기는 무시, 정렬 안 된 주소는 SLVERR(2), W 먼저 보낸 start 수락
      axi_write_and_check(0, 1, 0, 0, 0);
      axi_read_and_check(4, 0, readback_value);
      if (readback_value[2:0] !== 0) begin
         $display("TEST FAIL zero WSTRB");
         $finish;
      end
      axi_write_and_check(12'h003, 1, 15, 1, 2);
      axi_read_and_check(12'h002, 2, readback_value);
      axi_write_and_check(0, 1, 1, 1, 0);

      // TC2 : 연산 중 start는 SLVERR, 완료 상태 sticky와 irq, 결과 읽기, clear, SPI 명령과 상태
      axi_write_and_check(0, 1, 15, 0, 2);
      axi_read_and_check(4, 0, readback_value);
      if (readback_value[2:0] !== 3'b101) begin
         $display("TEST FAIL busy start reject");
         $finish;
      end
      wait (irq);
      axi_read_and_check(4, 0, readback_value);
      if (readback_value[2:0] !== 3'b110) begin
         $display("TEST FAIL sticky status");
         $finish;
      end
      axi_read_and_check(12'h020, 0, readback_value);
      if (readback_value !== mem[256]) begin
         $display("TEST FAIL AXI feature");
         $finish;
      end
      axi_read_and_check(12'h030, 0, readback_value);
      if (readback_value !== mem[264]) begin
         $display("TEST FAIL AXI signed logit");
         $finish;
      end
      axi_write_and_check(0, 2, 1, 1, 0);
      axi_read_and_check(4, 0, readback_value);
      if (readback_value[2:0] !== 0 || irq !== 0) begin
         $display("TEST FAIL clear");
         $finish;
      end
      axi_write_and_check(12'h040, 32'h800000f5, 15, 0, 0);
      axi_write_and_check(12'h040, 32'h800000f5, 15, 1, 2);
      readback_value = 0;
      while (!readback_value[17]) begin
         axi_read_and_check(12'h044, 0, readback_value);
      end
      if (readback_value[16:0] !== 0) begin
         $display("TEST FAIL SPI status");
         $finish;
      end

      // TC3 : heartbeat 펄스, 안전 telemetry, PI 게인·개루프 레지스터, 직교 인코더 상태·위치 쓰기
      axi_write_and_check(12'h048, 1, 1, 0, 0);
      repeat (3) begin
         @(negedge clk);
      end
      if (heartbeat_seen != 1) begin
         $display("TEST FAIL AXI heartbeat");
         $finish;
      end
      axi_read_and_check(12'h04c, 0, readback_value);
      if (readback_value !== 32'h12340b02) begin
         $display("TEST FAIL AXI safety telemetry");
         $finish;
      end
      // PI 조정·개루프 레지스터 : reset 기본값이 원래의 고정 게인과 같은지 본 뒤,
      // 쓴 값이 반영되고 그대로 읽히는지 확인한다.
      axi_read_and_check(12'h070, 0, readback_value);
      if (readback_value !== 32'sd58982) begin
         $display("TEST FAIL kp_gain reset default");
         $finish;
      end
      axi_read_and_check(12'h074, 0, readback_value);
      if (readback_value !== 32'sd3932) begin
         $display("TEST FAIL ki_gain reset default");
         $finish;
      end
      axi_read_and_check(12'h068, 0, readback_value);
      if (readback_value !== 32'h2) begin
         $display("TEST FAIL control2 reset default");
         $finish;
      end
      axi_write_and_check(12'h070, 32'sd12345, 15, 0, 0);
      axi_read_and_check(12'h070, 0, readback_value);
      if (readback_value !== 32'sd12345 || kp_gain_probe !== 18'sd12345) begin
         $display("TEST FAIL kp_gain write");
         $finish;
      end
      axi_write_and_check(12'h074, -32'sd500, 15, 0, 0);
      axi_read_and_check(12'h074, 0, readback_value);
      if (readback_value !== -32'sd500 || ki_gain_probe !== -18'sd500) begin
         $display("TEST FAIL ki_gain write");
         $finish;
      end
      axi_write_and_check(12'h06c, 13'd2500, 15, 0, 0);
      axi_read_and_check(12'h06c, 0, readback_value);
      if (readback_value !== 32'd2500 || open_loop_duty_probe !== 13'd2500) begin
         $display("TEST FAIL open_loop_duty write");
         $finish;
      end
      axi_write_and_check(12'h068, 32'h1, 15, 0, 0);
      axi_read_and_check(12'h068, 0, readback_value);
      if (readback_value !== 32'h1 || open_loop_enable_probe !== 1 || anti_windup_enable_probe !== 0) begin
         $display("TEST FAIL control2 write (open_loop on, anti-windup off)");
         $finish;
      end
      // 인코더 B상 방향·고장 상태는 읽기 전용이며 위 인스턴스의 고정 입력값에 묶여 있다.
      // 레지스터 맵이 그 값을 그대로 돌려주는지만 확인한다.
      axi_read_and_check(12'h078, 0, readback_value);
      if (readback_value !== 32'hf) begin
         $display("TEST FAIL quad status");
         $finish;
      end
      axi_read_and_check(12'h07c, 0, readback_value);
      if (readback_value !== 32'sd12345) begin
         $display("TEST FAIL quad position");
         $finish;
      end
      axi_read_and_check(12'h080, 0, readback_value);
      if (readback_value !== 32'd7) begin
         $display("TEST FAIL quad illegal count");
         $finish;
      end
      // 0x07c는 읽기·쓰기 레지스터 : 쓰면 quad_position_wr_en이 한 클럭 펄스로 나가고
      // (encoder_quadrature.v의 원점·overflow 시험용 preset) 값은 유지된다.
      // B 응답이 안정될 때에는 펄스가 이미 0이어야 한다.
      axi_write_and_check(12'h07c, 32'sd2147483646, 15, 0, 0);
      if (quad_position_wr_value_probe !== 32'sd2147483646) begin
         $display("TEST FAIL quad position write value");
         $finish;
      end
      if (quad_position_wr_en_probe !== 0) begin
         $display("TEST FAIL quad position write pulse did not clear");
         $finish;
      end

      // TC4 : CLASS 레지스터 (0x008, 읽기 전용, bit 0 = 마지막 class, 리셋 0)와 class_valid·class_id
      //       기대 class는 window 0 = 1, window 2 = 0, window 19 = 1이다. 본문에는 이 값을 리터럴로 쓰고,
      //       먼저 class.mem과 samples.mem이 이 전제와 맞는지 확인한다.
      $readmemh("class.mem", classes);
      if (classes[0] !== 8'h01 || classes[2] !== 8'h00 || classes[19] !== 8'h01) begin
         $display("TEST FAIL TC4 class.mem does not match the windows chosen by this TB");
         $finish;
      end
      for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
         if ((^samples[2 * 64 + element_index]) === 1'bx || (^samples[19 * 64 + element_index]) === 1'bx) begin
            $display("TEST FAIL TC4 missing samples for window 2 or 19");
            $finish;
         end
      end

      // TC4-1 : TC1에서 시작한 window 0 처리 뒤 → CLASS 읽기 OKAY, 값 1, class_valid 1번, 그 클럭의 class_id 1
      //         결과 레지스터는 done 뒤에 읽는다 (모듈 문서 7절 4). TC2에서 irq를 이미 기다렸다.
      axi_read(12'h008, readback_value, response);
      if (response !== 2'b00 || readback_value !== 32'h1) begin
         $display("TEST FAIL TC4-1 : CLASS after window 0 read %h resp %0d, expected 00000001 resp 0",
                  readback_value, response);
         $finish;
      end
      if (class_valid_count != 1 || class_id_at_valid !== 1'b1) begin
         $display("TEST FAIL TC4-1 : class_valid count %0d class_id %b, expected 1 and 1",
                  class_valid_count, class_id_at_valid);
         $finish;
      end

      // TC4-2 : CLASS에 쓰기 (strobe 1111, strobe 0000) → 두 번 모두 SLVERR, 그 뒤 읽은 값은 그대로 1
      //         읽기 전용 주소에 쓰면 strobe와 관계없이 SLVERR이다 (모듈 문서 3절).
      axi_write(12'h008, 32'h0, 4'hf, response);
      if (response !== 2'b10) begin
         $display("TEST FAIL TC4-2 : CLASS write with strobe 1111 resp %0d, expected 2", response);
         $finish;
      end
      axi_write(12'h008, 32'h0, 4'h0, response);
      if (response !== 2'b10) begin
         $display("TEST FAIL TC4-2 : CLASS write with strobe 0000 resp %0d, expected 2", response);
         $finish;
      end
      axi_read(12'h008, readback_value, response);
      if (response !== 2'b00 || readback_value !== 32'h1) begin
         $display("TEST FAIL TC4-2 : CLASS after write read %h resp %0d, expected 00000001 resp 0",
                  readback_value, response);
         $finish;
      end

      // TC4-3 : CLASS 주변의 정렬 안 된 주소 0x009, 빈 주소 0x014·0x018·0x01C 읽기 → SLVERR, 데이터 0
      //         표에 없는 주소와 정렬되지 않은 주소는 SLVERR, 읽기 데이터 0이다 (모듈 문서 3절).
      axi_read(12'h009, readback_value, response);
      if (response !== 2'b10 || readback_value !== 32'h0) begin
         $display("TEST FAIL TC4-3 : read 0x009 data %h resp %0d, expected 00000000 resp 2", readback_value, response);
         $finish;
      end
      axi_read(12'h014, readback_value, response);
      if (response !== 2'b10 || readback_value !== 32'h0) begin
         $display("TEST FAIL TC4-3 : read 0x014 data %h resp %0d, expected 00000000 resp 2", readback_value, response);
         $finish;
      end
      axi_read(12'h018, readback_value, response);
      if (response !== 2'b10 || readback_value !== 32'h0) begin
         $display("TEST FAIL TC4-3 : read 0x018 data %h resp %0d, expected 00000000 resp 2", readback_value, response);
         $finish;
      end
      axi_read(12'h01c, readback_value, response);
      if (response !== 2'b10 || readback_value !== 32'h0) begin
         $display("TEST FAIL TC4-3 : read 0x01C data %h resp %0d, expected 00000000 resp 2", readback_value, response);
         $finish;
      end

      // TC4-4 : window 2를 넣고 start → 처리 중 CLASS는 지난 값 1, done 뒤 CLASS 0, class_valid 2번, class_id 0
      //         처리 중에는 지난 처리의 값이다 (모듈 문서 7절 4). FFT만 800클럭이라 읽기 한 번은 그 안에 끝난다.
      //         1에서 0으로 바뀌어야 하므로 갱신 누락과 1 고정을 잡는다.
      for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
         mem[element_index] = {16'd0, samples[2 * 64 + element_index]};
      end
      axi_write(12'h000, 32'h1, 4'h1, response);
      if (response !== 2'b00) begin
         $display("TEST FAIL TC4-4 : start for window 2 resp %0d, expected 0", response);
         $finish;
      end
      axi_read(12'h008, readback_value, response);
      if (response !== 2'b00 || readback_value !== 32'h1 || class_valid_count != 1) begin
         $display("TEST FAIL TC4-4 : CLASS during window 2 read %h resp %0d count %0d,",
                  readback_value, response, class_valid_count, " expected 00000001 resp 0 count 1");
         $finish;
      end
      wait (irq);
      axi_read(12'h008, readback_value, response);
      if (response !== 2'b00 || readback_value !== 32'h0) begin
         $display("TEST FAIL TC4-4 : CLASS after window 2 read %h resp %0d, expected 00000000 resp 0",
                  readback_value, response);
         $finish;
      end
      if (class_valid_count != 2 || class_id_at_valid !== 1'b0) begin
         $display("TEST FAIL TC4-4 : class_valid count %0d class_id %b, expected 2 and 0",
                  class_valid_count, class_id_at_valid);
         $finish;
      end

      // TC4-5 : window 19를 넣고 start → done 뒤 CLASS 1, class_valid 3번, 그 클럭의 class_id 1 (0에서 1로 갱신)
      //         start가 done을 지우므로 (모듈 문서 8절) irq는 다음 done에서 다시 1이 된다.
      for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
         mem[element_index] = {16'd0, samples[19 * 64 + element_index]};
      end
      axi_write(12'h000, 32'h1, 4'h1, response);
      if (response !== 2'b00) begin
         $display("TEST FAIL TC4-5 : start for window 19 resp %0d, expected 0", response);
         $finish;
      end
      wait (irq);
      axi_read(12'h008, readback_value, response);
      if (response !== 2'b00 || readback_value !== 32'h1) begin
         $display("TEST FAIL TC4-5 : CLASS after window 19 read %h resp %0d, expected 00000001 resp 0",
                  readback_value, response);
         $finish;
      end
      if (class_valid_count != 3 || class_id_at_valid !== 1'b1) begin
         $display("TEST FAIL TC4-5 : class_valid count %0d class_id %b, expected 3 and 1",
                  class_valid_count, class_id_at_valid);
         $finish;
      end

      // TC4-6 : aresetn을 4클럭 동안 0으로 둔 뒤 1 → CLASS 읽기 OKAY, 값 0 (리셋값, 직전 값 1)
      @(negedge clk);
      resetn = 0;
      repeat (4) begin
         @(negedge clk);
      end
      resetn = 1;
      axi_read(12'h008, readback_value, response);
      if (response !== 2'b00 || readback_value !== 32'h0) begin
         $display("TEST FAIL TC4-6 : CLASS after reset read %h resp %0d, expected 00000000 resp 0",
                  readback_value, response);
         $finish;
      end

      $display("TEST PASS tb_axi AW/W skew, backpressure, byte strobes, busy reject, SPI status, PI tuning regs,",
               " quad status, CLASS");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 2 ms 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #2000000;
      $display("TEST FAIL timeout tb_axi");
      $finish;
   end
endmodule
