//------------------------------------------------------------
// mpu_reg_spi 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/io/mpu_reg_spi.sv
// 확인 : TC1 리셋 → 리셋 뒤 출력, 반주기 클럭 수(분주) 계산
//        TC2 원래 시험 → WHO_AM_I 읽기, 레지스터 쓰기, 2바이트 읽기 (frame 비트, 읽은 값, 전송 끝 상태)
//        TC3 처리 중 start와 입력 변경 → 무시
//        TC4 start를 계속 '1'로 둔 연속 전송 → 사이 cs_n 1클럭
//        TC5 전송 중 리셋 → 첫 반주기, SCLK high, frame 가운데, 마지막 비트. 리셋 뒤 멈춤과 다시 전송
//        TC6 무작위 전송 → 읽기·쓰기, 16·24비트, 주소·데이터·응답 무작위
//        TC7 분주 함수 spi_half_div → 나누어떨어지는 값, 올림이 필요한 값, 최소 1, 무작위 값을 TB 식과 비교
//        모든 전송 : start 수락부터 정확히 2 × frame 비트 × 반주기 클럭째 done, 1바이트 전송은 rdata16 유지
//        A1 ~ A7 (SVA) done 한 클럭, done이면 busy 0·cs_n 1·SCLK 0, cs_n = !busy, 쉬는 동안 SCLK 0,
//                      SCLK high 동안 MOSI 유지, SCLK low·high 반주기 길이, 전송 길이 (16·24비트)
// 센서 모델 : mode 0 slave. cs_n이 내려가면 새 frame, SCLK 상승에서 MOSI를 받고,
//             8비트(rd + 주소) 뒤부터 SCLK 하강에서 응답 MSB부터 MISO로 낸다.
// 근거 : 원래 위치 fourier/tb_vhdl/tb_spi.sv, reference/verilog_2026-09/tb/tb_spi.v. 대응은 docs/tb_migration_map.md
// 판정 : 처음 FAIL에서 "TEST FAIL tb_mpu_reg_spi …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_mpu_reg_spi;
   import constants_pkg::*;
   import spi_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns), TIMEOUT : 이 시간 안에 끝나지 않으면 FAIL
   localparam realtime     CLK_HALF      = 5ns;
   localparam realtime     TIMEOUT       = 20ms;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   // DUT parameter (TB 설정) : 100 MHz 클럭, SCLK 5 MHz
   localparam int unsigned TB_CLK_HZ     = 100_000_000;
   localparam int unsigned TB_SPI_HZ     = 5_000_000;
   // 반주기 클럭 수 : 설계 함수와 다른 식(올림 = (a - 1) / b + 1)으로 계산한다
   localparam int unsigned HALF_DIV      = (TB_CLK_HZ - 1) / (2 * TB_SPI_HZ) + 1;
   localparam int unsigned SHORT_CLOCKS  = 2 * SPI_SHORT_BITS * HALF_DIV;   // 16비트 전송 클럭 수
   localparam int unsigned LONG_CLOCKS   = 2 * SPI_LONG_BITS * HALF_DIV;    // 24비트 전송 클럭 수
   localparam int unsigned RESET_CYCLES  = 4;
   localparam int unsigned ABORT_HOLD    = 2;                               // TC5 : 리셋 유지 클럭 수
   localparam int unsigned IDLE_CHECK    = 100;                             // TC5 : 리셋 뒤 멈췄는지 보는 클럭 수
   localparam int unsigned RANDOM_TRANSFERS = 300;
   localparam int unsigned SEED          = 20261208;
   // TC2 센서 레지스터와 응답
   localparam logic [SPI_WORD_W-1:0] TC2_REPLY = 16'h81FE;
   localparam logic [SPI_ADDR_W-1:0] WHO_AM_I  = 7'h75;
   localparam logic [SPI_ADDR_W-1:0] POWER_1   = 7'h6B;
   localparam logic [SPI_ADDR_W-1:0] ACCEL_X   = 7'h3B;
   localparam logic [SPI_BYTE_W-1:0] WAKE      = 8'h01;
   // TC7 분주 함수 경계값 (클럭 주파수와 SCLK 주파수 쌍)
   localparam int unsigned DIV_CASES = 9;
   localparam int unsigned DIV_CLK [DIV_CASES] = '{100_000_000, 100_000_000, 125_000_000, 100_000_000,
                                                   4, 3, 2, 1, 100_000_000};
   localparam int unsigned DIV_SPI [DIV_CASES] = '{5_000_000,   3_000_000,   1_000_000,   7_000_000,
                                                   1, 1, 1, 1, 100_000_000};
   localparam int unsigned DIV_RANDOM = 10_000;
   // TC5 리셋 시점 (start 수락 뒤 클럭) : 첫 반주기, 첫 SCLK high, frame 가운데, 마지막 비트
   localparam int unsigned ABORT_POINTS [4] = '{3, HALF_DIV + 5, SHORT_CLOCKS / 2 + 3, SHORT_CLOCKS - 1};

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // DUT 포트 순서. → TB가 넣는 선 (miso는 센서 모델), ← DUT가 정하는 출력
   logic                  clk      = 1'b0;   // → 클럭
   logic                  rst      = 1'b1;   // → 동기 리셋 (active high : '1' = 리셋)
   logic                  start    = 1'b0;   // → 전송 시작
   logic                  rd       = 1'b0;   // → '1' = 읽기, '0' = 쓰기
   logic                  read_two = 1'b0;   // → 2바이트 읽기 (24비트 frame)
   logic [SPI_ADDR_W-1:0] addr     = '0;     // → 센서 레지스터 주소
   logic [SPI_BYTE_W-1:0] wdata    = '0;     // → 쓸 값
   logic [SPI_BYTE_W-1:0] rdata;             // ← 읽은 마지막 1바이트
   logic [SPI_WORD_W-1:0] rdata16;           // ← 2바이트 읽기 값
   logic                  busy;              // ← 전송 중
   logic                  done;              // ← 전송 끝 (한 클럭)
   logic                  sclk;              // ← SPI 클럭
   logic                  mosi;              // ← 센서로 보내는 데이터
   logic                  miso     = 1'b0;   // → 센서 모델이 내는 데이터
   logic                  cs_n;              // ← 칩 선택 (active low)

   //---------------------------------------------------------
   // 센서 모델
   //---------------------------------------------------------
   logic [SPI_FRAME_W-1:0] captured     = '0;         // 받은 MOSI 비트
   int unsigned            captured_bits = 0;         // 이번 frame에서 받은 비트 수
   int unsigned            frame_bits    = SPI_SHORT_BITS;   // 이번 frame 길이
   logic [SPI_WORD_W-1:0]  sensor_reply  = '0;        // 응답 (MSB부터 MISO로)

   //---------------------------------------------------------
   // 판정·감시용 변수 : SVA 보조 신호와 실행 횟수
   //---------------------------------------------------------
   logic        out_of_reset = 1'b0;      // 첫 리셋 뒤 '1' (A3, A4 시작)
   logic        long_frame   = 1'b0;      // 이번 전송이 24비트 frame (A7)
   int unsigned dones        = 0;         // done 클럭 수
   int unsigned sclk_rises   = 0;         // SCLK 상승 수
   int unsigned short_runs   = 0;         // 16비트 전송 수
   int unsigned long_runs    = 0;         // 24비트 전송 수
   int unsigned reads_done   = 0;         // 읽기 전송 수
   int unsigned writes_done  = 0;         // 쓰기 전송 수
   int          seed         = SEED;      // TC6, TC7 무작위 값


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = mpu_reg_spi 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   mpu_reg_spi #(
      .CLK_HZ (TB_CLK_HZ),
      .SPI_HZ (TB_SPI_HZ)
   ) dut (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata),
      .rdata16  (rdata16),
      .busy     (busy),
      .done     (done),
      .sclk     (sclk),
      .mosi     (mosi),
      .miso     (miso),
      .cs_n     (cs_n)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task와 함수
   //---------------------------------------------------------
   // FAIL : 메시지와 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_mpu_reg_spi %s at %0t ps", message, $realtime);
      $finish;
   endtask

   // 0 ~ limit - 1의 무작위 값
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction

   // 반주기 클럭 수 기대값 : 올림 = (a - 1) / b + 1, 최소 1
   function automatic int unsigned expected_half_div(input int unsigned clk_hz, input int unsigned spi_hz);
      int unsigned value;
      value = (clk_hz == 0) ? 0 : (clk_hz - 1) / (2 * spi_hz) + 1;
      return (value == 0) ? 1 : value;
   endfunction

   // TC7 : 설계 함수 spi_half_div와 기대값 비교
   task automatic check_half_div(input int unsigned clk_hz, input int unsigned spi_hz);
      if (spi_half_div(clk_hz, spi_hz) != expected_half_div(clk_hz, spi_hz)) begin
         fail($sformatf("TC7 spi_half_div(%0d, %0d) = %0d expected %0d", clk_hz, spi_hz,
                        spi_half_div(clk_hz, spi_hz), expected_half_div(clk_hz, spi_hz)));
      end
   endtask


   //---------------------------------------------------------
   // 센서 모델 : mode 0 slave (새 frame, MOSI 받기, MISO 내기)
   //---------------------------------------------------------
   always @(negedge cs_n) begin : sensor_select_proc
      captured      = '0;
      captured_bits = 0;
      miso          = 1'b0;
   end

   always @(posedge sclk) begin : sensor_capture_proc
      if (!cs_n) begin
         captured = {captured[SPI_FRAME_W-2:0], mosi};
         captured_bits++;
      end
   end

   // 헤더(rd + 주소) 뒤 비트부터 응답을 MSB부터 낸다
   always @(negedge sclk) begin : sensor_reply_proc
      if (!cs_n) begin
         if (captured_bits >= SPI_HEADER_W && captured_bits < frame_bits) begin
            miso = sensor_reply[frame_bits - 1 - captured_bits];
         end
         else begin
            miso = 1'b0;
         end
      end
   end


   //---------------------------------------------------------
   // 연속 감시 : SVA 보조 신호, 실행 횟수, SVA
   //---------------------------------------------------------
   // start를 받는 클럭에 frame 길이를 기억한다 (A7)
   always @(posedge clk) begin : sva_helper_proc
      if (rst) begin
         out_of_reset <= 1'b1;
      end
      if (!rst && start && !busy) begin
         long_frame <= read_two;
      end
      dones      += done;
      sclk_rises += $rose(sclk);
   end

   a_done_pulse : assert property (@(posedge clk) done |=> !done)
      else fail("A1 done longer than one clock");
   a_done_idle : assert property (@(posedge clk) done |-> !busy && cs_n && !sclk)
      else fail("A2 done while busy, selected or SCLK high");
   a_select : assert property (@(posedge clk) disable iff (!out_of_reset) cs_n == !busy)
      else fail("A3 cs_n does not follow busy");
   a_idle_sclk : assert property (@(posedge clk) disable iff (!out_of_reset) !busy |-> !sclk)
      else fail("A4 SCLK high while idle");
   a_mosi_mode0 : assert property (@(posedge clk) disable iff (rst) sclk && $past(sclk) |-> $stable(mosi))
      else fail("A5 MOSI changed while SCLK high");
   a_first_low : assert property (@(posedge clk) disable iff (rst) $rose(busy) |-> !sclk [*HALF_DIV] ##1 sclk)
      else fail("A6 first SCLK low phase length");
   a_high : assert property (@(posedge clk) disable iff (rst) $rose(sclk) |-> sclk [*HALF_DIV] ##1 !sclk)
      else fail("A6 SCLK high phase length");
   a_low : assert property (@(posedge clk) disable iff (rst) $fell(sclk) && busy |-> !sclk [*HALF_DIV] ##1 sclk)
      else fail("A6 SCLK low phase length");
   a_short_frame : assert property (@(posedge clk) disable iff (rst)
                                    $rose(busy) && !long_frame |-> busy [*SHORT_CLOCKS] ##1 !busy)
      else fail("A7 16-bit transfer length");
   a_long_frame : assert property (@(posedge clk) disable iff (rst)
                                   $rose(busy) && long_frame |-> busy [*LONG_CLOCKS] ##1 !busy)
      else fail("A7 24-bit transfer length");


   //---------------------------------------------------------
   // 공통 task : 전송 한 번과 결과 확인
   //---------------------------------------------------------
   // 기대 frame : 16비트 {rd, addr, wdata}, 24비트 {rd, addr, 0}
   function automatic logic [SPI_FRAME_W-1:0] expected_frame(input logic read_op, input logic two,
                                                             input logic [SPI_ADDR_W-1:0] address,
                                                             input logic [SPI_BYTE_W-1:0] data);
      return two ? {read_op, address, {SPI_WORD_W{1'b0}}}
                 : SPI_FRAME_W'({read_op, address, data});
   endfunction

   // start 한 클럭을 넣고 정확히 2 × frame 비트 × HALF_DIV 클럭째 done을 확인한다
   task automatic transfer(input logic read_op, input logic two, input logic [SPI_ADDR_W-1:0] address,
                           input logic [SPI_BYTE_W-1:0] data, input logic [SPI_WORD_W-1:0] reply,
                           input string label);
      int unsigned           clocks;
      logic [SPI_WORD_W-1:0] rdata16_before;
      rdata16_before = rdata16;
      @(negedge clk);
      rd           = read_op;
      read_two     = two;
      addr         = address;
      wdata        = data;
      sensor_reply = reply;
      frame_bits   = two ? SPI_LONG_BITS : SPI_SHORT_BITS;
      clocks       = two ? LONG_CLOCKS : SHORT_CLOCKS;
      start        = 1'b1;
      @(negedge clk);
      start = 1'b0;
      if (busy !== 1'b1 || cs_n !== 1'b0) begin
         fail($sformatf("%s start not accepted", label));
      end
      for (int unsigned clock = 1; clock < clocks; clock++) begin
         @(negedge clk);
         if (done !== 1'b0 || busy !== 1'b1) begin
            fail($sformatf("%s done too early at clock %0d", label, clock));
         end
      end
      @(negedge clk);
      if (done !== 1'b1) begin
         fail($sformatf("%s done not at clock %0d", label, clocks));
      end
      check_frame(read_op, two, address, data, reply, rdata16_before, label);
   endtask

   // 센서가 받은 frame 비트, 읽은 값, 전송 끝 상태를 확인하고 전송 종류를 센다
   task automatic check_frame(input logic read_op, input logic two, input logic [SPI_ADDR_W-1:0] address,
                              input logic [SPI_BYTE_W-1:0] data, input logic [SPI_WORD_W-1:0] reply,
                              input logic [SPI_WORD_W-1:0] rdata16_before, input string label);
      logic [SPI_FRAME_W-1:0] frame_mask;
      frame_mask = two ? '1 : SPI_FRAME_W'({SPI_SHORT_BITS{1'b1}});
      if (captured_bits != (two ? SPI_LONG_BITS : SPI_SHORT_BITS) || cs_n !== 1'b1 || sclk !== 1'b0
          || busy !== 1'b0) begin
         fail($sformatf("%s SPI framing (%0d bits)", label, captured_bits));
      end
      if ((captured & frame_mask) !== expected_frame(read_op, two, address, data)) begin
         fail($sformatf("%s frame bits %h expected %h", label, captured & frame_mask,
                        expected_frame(read_op, two, address, data)));
      end
      if (rdata !== reply[SPI_BYTE_W-1:0]) begin
         fail($sformatf("%s read byte %h expected %h", label, rdata, reply[SPI_BYTE_W-1:0]));
      end
      if (two && rdata16 !== reply) begin
         fail($sformatf("%s two-byte order %h expected %h", label, rdata16, reply));
      end
      if (!two && rdata16 !== rdata16_before) begin
         fail($sformatf("%s one-byte transfer changed rdata16", label));
      end
      if (two) begin
         long_runs++;
      end
      else begin
         short_runs++;
      end
      if (read_op) begin
         reads_done++;
      end
      else begin
         writes_done++;
      end
   endtask

   // 쉬는 상태 : busy·done·SCLK 0, cs_n 1
   task automatic check_idle(input string label);
      if (busy !== 1'b0 || done !== 1'b0 || sclk !== 1'b0 || cs_n !== 1'b1) begin
         fail($sformatf("%s not idle", label));
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   // 입력은 하강 에지에서 바꾸고 출력도 하강 에지에서 읽는다.
   //---------------------------------------------------------
   initial begin : stim_proc
      logic [SPI_WORD_W-1:0] rdata16_before;

      // TC1 : 리셋 뒤 출력과 반주기 클럭 수
      repeat (RESET_CYCLES) @(negedge clk);
      rst = 1'b0;
      if (dut.HALF_DIV != HALF_DIV) begin
         fail($sformatf("TC1 half period %0d expected %0d", dut.HALF_DIV, HALF_DIV));
      end
      if ({busy, done, sclk, mosi, rdata, rdata16} !== '0 || cs_n !== 1'b1) begin
         fail("TC1 outputs after reset");
      end

      // TC2 : 원래 시험의 세 전송
      transfer(1'b1, 1'b0, WHO_AM_I, '0, TC2_REPLY, "TC2 WHO_AM_I read");
      transfer(1'b0, 1'b0, POWER_1, WAKE, TC2_REPLY, "TC2 register write");
      transfer(1'b1, 1'b1, ACCEL_X, '0, TC2_REPLY, "TC2 two-byte read");

      // TC3 : 처리 중 start와 입력 변경은 무시
      rdata16_before = rdata16;
      @(negedge clk);
      rd           = 1'b1;
      read_two     = 1'b0;
      addr         = WHO_AM_I;
      wdata        = '0;
      sensor_reply = 16'h5A3C;
      frame_bits = SPI_SHORT_BITS;
      start = 1'b1;
      @(negedge clk);
      // start 유지, 입력 변경
      rd       = 1'b0;
      read_two = 1'b1;
      addr     = ~WHO_AM_I;
      wdata    = '1;
      repeat (SHORT_CLOCKS / 2) @(negedge clk);
      start = 1'b0;
      repeat (SHORT_CLOCKS / 2) @(negedge clk);
      if (done !== 1'b1) begin
         fail("TC3 start during busy changed the transfer length");
      end
      check_frame(1'b1, 1'b0, WHO_AM_I, '0, 16'h5A3C, rdata16_before, "TC3");

      // TC4 : start를 계속 '1'로 두면 done 다음 클럭에 다음 전송을 시작한다 (그 사이 cs_n 1클럭)
      rdata16_before = rdata16;
      @(negedge clk);
      rd           = 1'b1;
      read_two     = 1'b1;
      addr         = ACCEL_X;
      wdata        = '0;
      sensor_reply = 16'hC001;
      frame_bits = SPI_LONG_BITS;
      start = 1'b1;
      repeat (LONG_CLOCKS + 1) @(negedge clk);
      if (done !== 1'b1) begin
         fail("TC4 first done");
      end
      check_frame(1'b1, 1'b1, ACCEL_X, '0, 16'hC001, rdata16_before, "TC4 first");
      sensor_reply = 16'h7FFF;
      @(negedge clk);
      start = 1'b0;
      if (busy !== 1'b1 || cs_n !== 1'b0) begin
         fail("TC4 next transfer did not start after done");
      end
      repeat (LONG_CLOCKS) @(negedge clk);
      if (done !== 1'b1) begin
         fail("TC4 second done");
      end
      check_frame(1'b1, 1'b1, ACCEL_X, '0, 16'h7FFF, 16'hC001, "TC4 second");

      // TC5 : 전송 중 리셋 (ABORT_POINTS), 리셋 뒤 멈췄는지 보고 다시 전송
      foreach (ABORT_POINTS[point]) begin
         @(negedge clk);
         rd         = 1'b0;
         read_two   = 1'b0;
         addr       = POWER_1;
         wdata      = WAKE;
         frame_bits = SPI_SHORT_BITS;
         start = 1'b1;
         @(negedge clk);
         start = 1'b0;
         repeat (ABORT_POINTS[point] - 1) @(negedge clk);
         if (busy !== 1'b1) begin
            fail($sformatf("TC5 transfer ended before reset point %0d", ABORT_POINTS[point]));
         end
         rst = 1'b1;
         repeat (ABORT_HOLD) @(negedge clk);
         if (cs_n !== 1'b1 || busy !== 1'b0 || sclk !== 1'b0 || {done, mosi, rdata, rdata16} !== '0) begin
            fail($sformatf("TC5 SPI abort at clock %0d", ABORT_POINTS[point]));
         end
         rst = 1'b0;
         repeat (IDLE_CHECK) begin
            @(negedge clk);
            check_idle($sformatf("TC5 after reset at clock %0d", ABORT_POINTS[point]));
         end
         transfer(1'b1, 1'b1, ACCEL_X, '0, 16'h8000 >> point, $sformatf("TC5 restart %0d", point));
      end

      // TC6 : 무작위 전송
      for (int unsigned n = 0; n < RANDOM_TRANSFERS; n++) begin
         repeat (random_below(4)) @(negedge clk);
         transfer(random_below(2), random_below(2), SPI_ADDR_W'($random(seed)), SPI_BYTE_W'($random(seed)),
                  SPI_WORD_W'($random(seed)), $sformatf("TC6 transfer %0d", n));
      end

      // TC7 : 분주 함수
      foreach (DIV_CLK[k]) begin
         check_half_div(DIV_CLK[k], DIV_SPI[k]);
      end
      for (int unsigned n = 0; n < DIV_RANDOM; n++) begin
         check_half_div(random_below(200_000_000) + 1, random_below(20_000_000) + 1);
      end

      if (short_runs == 0 || long_runs == 0 || reads_done == 0 || writes_done == 0
          || dones < RANDOM_TRANSFERS) begin
         fail("coverage");
      end
      $display("TEST PASS tb_mpu_reg_spi reset, WHO_AM_I read, register write, two-byte read, start during busy, back-to-back, reset abort at 4 points, %0d random transfers, divider function %0d + %0d values; half period %0d clocks, %0d short / %0d long frames, %0d reads / %0d writes; SVA done %0d, SCLK rises %0d",
               RANDOM_TRANSFERS, DIV_CASES, DIV_RANDOM, HALF_DIV, short_runs, long_runs, reads_done,
               writes_done, dones, sclk_rises);
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : TIMEOUT 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #TIMEOUT;
      fail("timeout");
   end

endmodule : tb_mpu_reg_spi
