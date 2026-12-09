//------------------------------------------------------------
// mpu_reg_spi 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : mpu_reg_spi     (SV, fourier/rtl/io/mpu_reg_spi.sv)
//        mpu_reg_spi_ref (Verilog 참조, reference/verilog_2026-09/rtl/mpu_reg_spi.v)
//        mpu_reg_spi_vhd (VHDL, fourier/vhdl/mpu_spi_fsm.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 구성 : 분주 설정 5가지를 함께 돌린다. 반주기 10클럭(100 MHz / 5 MHz, 나누어떨어짐), 17클럭(100 MHz / 3 MHz, 올림),
//        2클럭, 1클럭(매 클럭 SCLK 반전), 63클럭(parameter 기본값 125 MHz / 1 MHz).
//        parameter를 넘기는 네 설정은 보조 모듈 mpu_reg_spi_three_way 하나씩이다.
//        기본값 설정은 세 판의 parameter 기본값이 같은지 보려고 parameter를 넘기지 않은 세 인스턴스를
//        이 TB에 직접 둔다.
// 확인 : 세 판에 같은 입력을 넣고 출력 7개(busy, done, sclk, mosi, cs_n, rdata, rdata16)를 신호마다 따로 비교한다
//        (check_signal 한 줄에 신호 하나).
//        1단계 리셋 전 → 시각 1 ns에 모든 출력을 세 판 모두 비교한다.
//        2단계 무작위 → 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 설정의 모든 출력을 비교한다(매 클럭).
//                       start는 무작위로 넣거나 여러 클럭 유지하고, rd·read_two·addr·wdata·miso는
//                       매 클럭 무작위로 바꾼다(전송 중 입력 변경과 start 무시, MISO 표본 시점 확인).
//                       리셋은 드물게 넣는다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_mpu_reg_spi_equivalence …"를 출력하고 끝낸다.
//        모두 같고 조합이 모두 나오면 "TEST PASS tb_mpu_reg_spi_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 분주 설정 하나 : 같은 입력을 받는 세 판과 출력 비교
//------------------------------------------------------------
module mpu_reg_spi_three_way
   import spi_pkg::*;
#(
   parameter int unsigned CLK_HZ = SPI_DEFAULT_CLK_HZ,   // 시스템 클럭 주파수
   parameter int unsigned SPI_HZ = SPI_DEFAULT_HZ,       // SCLK 목표 주파수
   parameter string       LABEL  = "default"             // FAIL 메시지에 붙이는 이름
) (
   // TB 공통 입력
   input  logic                  clk,
   input  logic                  rst,
   input  logic                  start,
   input  logic                  rd,
   input  logic                  read_two,
   input  logic [SPI_ADDR_W-1:0] addr,
   input  logic [SPI_BYTE_W-1:0] wdata,
   input  logic                  miso,
   // 최상위 TB로 내보내는 값
   output logic                  busy,    // SystemVerilog판 busy (횟수 세기용)
   output logic                  done     // SystemVerilog판 done (횟수 세기용)
);

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned VALUE_W = SPI_WORD_W;  // 비교 task의 값 폭 (가장 넓은 출력 rdata16)

   //---------------------------------------------------------
   // DUT 연결용 신호 : 읽는 선
   //---------------------------------------------------------
   // SystemVerilog판 출력
   logic                  busy_sv;
   logic                  done_sv;
   logic                  sclk_sv;
   logic                  mosi_sv;
   logic                  cs_n_sv;
   logic [SPI_BYTE_W-1:0] rdata_sv;
   logic [SPI_WORD_W-1:0] rdata16_sv;

   // Verilog 참조 출력
   logic                  busy_ref;
   logic                  done_ref;
   logic                  sclk_ref;
   logic                  mosi_ref;
   logic                  cs_n_ref;
   logic [SPI_BYTE_W-1:0] rdata_ref;
   logic [SPI_WORD_W-1:0] rdata16_ref;

   // VHDL 출력
   logic                  busy_vhd;
   logic                  done_vhd;
   logic                  sclk_vhd;
   logic                  mosi_vhd;
   logic                  cs_n_vhd;
   logic [SPI_BYTE_W-1:0] rdata_vhd;
   logic [SPI_WORD_W-1:0] rdata16_vhd;


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = mpu_reg_spi 포트, 오른쪽 = 보조 모듈 신호
   //---------------------------------------------------------
   mpu_reg_spi #(
      .CLK_HZ (CLK_HZ),
      .SPI_HZ (SPI_HZ)
   ) u_sv (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata_sv),
      .rdata16  (rdata16_sv),
      .busy     (busy_sv),
      .done     (done_sv),
      .sclk     (sclk_sv),
      .mosi     (mosi_sv),
      .miso     (miso),
      .cs_n     (cs_n_sv)
   );

   mpu_reg_spi_ref #(
      .CLK_HZ (CLK_HZ),
      .SPI_HZ (SPI_HZ)
   ) u_ref (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata_ref),
      .rdata16  (rdata16_ref),
      .busy     (busy_ref),
      .done     (done_ref),
      .sclk     (sclk_ref),
      .mosi     (mosi_ref),
      .miso     (miso),
      .cs_n     (cs_n_ref)
   );

   mpu_reg_spi_vhd #(
      .CLK_HZ (CLK_HZ),
      .SPI_HZ (SPI_HZ)
   ) u_vhd (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata_vhd),
      .rdata16  (rdata16_vhd),
      .busy     (busy_vhd),
      .done     (done_vhd),
      .sclk     (sclk_vhd),
      .mosi     (mosi_vhd),
      .miso     (miso),
      .cs_n     (cs_n_vhd)
   );

   //---------------------------------------------------------
   // 출력 : SystemVerilog판 busy·done을 최상위 TB로 내보낸다
   //---------------------------------------------------------
   assign busy = busy_sv;
   assign done = done_sv;


   //---------------------------------------------------------
   // 공통 task : 비교 (최상위 TB가 계층 이름으로 부른다)
   //---------------------------------------------------------
   // 신호 하나를 세 판에서 비교한다. 다르면 설정, 신호 이름과 세 값을 보이고 멈춘다.
   task automatic check_signal(input string              name,
                               input int unsigned        cycle,
                               input logic [VALUE_W-1:0] value_sv,
                               input logic [VALUE_W-1:0] value_ref,
                               input logic [VALUE_W-1:0] value_vhd);
      if (value_sv !== value_ref || value_sv !== value_vhd) begin
         $display("TEST FAIL tb_mpu_reg_spi_equivalence %s %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                  LABEL, name, cycle, $realtime, value_sv, value_ref, value_vhd);
         $finish;
      end
   endtask

   task automatic check_outputs(input int unsigned cycle);
      check_signal("busy",    cycle, busy_sv,    busy_ref,    busy_vhd);
      check_signal("done",    cycle, done_sv,    done_ref,    done_vhd);
      check_signal("sclk",    cycle, sclk_sv,    sclk_ref,    sclk_vhd);
      check_signal("mosi",    cycle, mosi_sv,    mosi_ref,    mosi_vhd);
      check_signal("cs_n",    cycle, cs_n_sv,    cs_n_ref,    cs_n_vhd);
      check_signal("rdata",   cycle, rdata_sv,   rdata_ref,   rdata_vhd);
      check_signal("rdata16", cycle, rdata16_sv, rdata16_ref, rdata16_vhd);
   endtask

   // SystemVerilog판과 Verilog 참조가 계산한 SCLK 반주기
   task automatic check_half_period(input int unsigned expected);
      if (u_sv.HALF_DIV != expected || u_ref.HALF_DIV != expected) begin
         $display("TEST FAIL tb_mpu_reg_spi_equivalence %s half period sv %0d ref %0d expected %0d",
                  LABEL, u_sv.HALF_DIV, u_ref.HALF_DIV, expected);
         $finish;
      end
   endtask
endmodule : mpu_reg_spi_three_way


//------------------------------------------------------------
// 최상위 TB : 분주 설정 네 개의 보조 모듈과 기본값 설정 세 판
//------------------------------------------------------------
// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_mpu_reg_spi_equivalence;
   import constants_pkg::*;
   import spi_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned CYCLES       = 400_000;
   localparam int unsigned SEED         = 20261208;
   localparam int unsigned RESET_CYCLES = 2;
   localparam int unsigned RST_RANGE    = 2048;
   localparam int unsigned START_RANGE  = 8;
   localparam int unsigned HOLD_RANGE   = 8;
   localparam int unsigned HOLD_MAX     = 200;
   // 시간 상수 : CLK_HALF는 반 주기 (주기 10 ns), PRE_RESET은 첫 상승 에지 전 비교 시각
   localparam realtime     CLK_HALF     = 5ns;
   localparam realtime     PRE_RESET    = 1ns;
   localparam int unsigned VALUE_W      = SPI_WORD_W;  // 비교 task의 값 폭 (가장 넓은 출력 rdata16)

   // 설정 번호 : 횟수 배열과 결과 표의 순서
   localparam int unsigned CONFIGS     = 5;
   localparam int unsigned CFG_HALF_10 = 0;
   localparam int unsigned CFG_HALF_17 = 1;
   localparam int unsigned CFG_HALF_2  = 2;
   localparam int unsigned CFG_HALF_1  = 3;
   localparam int unsigned DEFAULT_CFG = 4;
   localparam int unsigned CFG_HALF [CONFIGS] = '{10, 17, 2, 1, 63};

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 모든 설정 공통 입력)
   logic                  clk      = 1'b0;
   logic                  rst      = 1'b1;
   logic                  start    = 1'b0;
   logic                  rd       = 1'b0;
   logic                  read_two = 1'b0;
   logic [SPI_ADDR_W-1:0] addr     = '0;
   logic [SPI_BYTE_W-1:0] wdata    = '0;
   logic                  miso     = 1'b0;

   // 읽는 선 : parameter를 넘기는 설정의 SystemVerilog판 busy·done
   logic                  busy_half_10;
   logic                  done_half_10;
   logic                  busy_half_17;
   logic                  done_half_17;
   logic                  busy_half_2;
   logic                  done_half_2;
   logic                  busy_half_1;
   logic                  done_half_1;

   // 읽는 선 : 기본값 설정의 SystemVerilog판 출력
   logic                  busy_sv;
   logic                  done_sv;
   logic                  sclk_sv;
   logic                  mosi_sv;
   logic                  cs_n_sv;
   logic [SPI_BYTE_W-1:0] rdata_sv;
   logic [SPI_WORD_W-1:0] rdata16_sv;

   // 읽는 선 : 기본값 설정의 Verilog 참조 출력
   logic                  busy_ref;
   logic                  done_ref;
   logic                  sclk_ref;
   logic                  mosi_ref;
   logic                  cs_n_ref;
   logic [SPI_BYTE_W-1:0] rdata_ref;
   logic [SPI_WORD_W-1:0] rdata16_ref;

   // 읽는 선 : 기본값 설정의 VHDL 출력
   logic                  busy_vhd;
   logic                  done_vhd;
   logic                  sclk_vhd;
   logic                  mosi_vhd;
   logic                  cs_n_vhd;
   logic [SPI_BYTE_W-1:0] rdata_vhd;
   logic [SPI_WORD_W-1:0] rdata16_vhd;

   //---------------------------------------------------------
   // 판정·감시용 변수 : 난수 시드, start 유지 길이, 설정별 실행 횟수
   //---------------------------------------------------------
   int          seed      = SEED;
   int unsigned hold_left = 0;
   int unsigned checks    = 0;
   int unsigned resets    = 0;
   int unsigned accepted_short [CONFIGS];
   int unsigned accepted_long  [CONFIGS];
   int unsigned ignored_starts [CONFIGS];
   int unsigned dones          [CONFIGS];
   int unsigned resets_busy    [CONFIGS];


   //---------------------------------------------------------
   // 재현 가능한 난수
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction


   //---------------------------------------------------------
   // parameter를 넘기는 설정 : 보조 모듈 (세 판씩)
   //---------------------------------------------------------
   // 반주기 10클럭 : 100 MHz / 5 MHz (나누어떨어짐)
   mpu_reg_spi_three_way #(
      .CLK_HZ (100_000_000),
      .SPI_HZ (5_000_000),
      .LABEL  ("half period 10")
   ) u_half_10 (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .miso     (miso),
      .busy     (busy_half_10),
      .done     (done_half_10)
   );

   // 반주기 17클럭 : 100 MHz / 3 MHz (올림)
   mpu_reg_spi_three_way #(
      .CLK_HZ (100_000_000),
      .SPI_HZ (3_000_000),
      .LABEL  ("half period 17")
   ) u_half_17 (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .miso     (miso),
      .busy     (busy_half_17),
      .done     (done_half_17)
   );

   // 반주기 2클럭 : 4 Hz / 1 Hz
   mpu_reg_spi_three_way #(
      .CLK_HZ (4),
      .SPI_HZ (1),
      .LABEL  ("half period 2")
   ) u_half_2 (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .miso     (miso),
      .busy     (busy_half_2),
      .done     (done_half_2)
   );

   // 반주기 1클럭 : 2 Hz / 1 Hz (매 클럭 SCLK 반전)
   mpu_reg_spi_three_way #(
      .CLK_HZ (2),
      .SPI_HZ (1),
      .LABEL  ("half period 1")
   ) u_half_1 (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .miso     (miso),
      .busy     (busy_half_1),
      .done     (done_half_1)
   );


   //---------------------------------------------------------
   // 기본값 설정(반주기 63클럭) : parameter를 넘기지 않는다
   // 왼쪽 = mpu_reg_spi 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   mpu_reg_spi u_default_sv (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata_sv),
      .rdata16  (rdata16_sv),
      .busy     (busy_sv),
      .done     (done_sv),
      .sclk     (sclk_sv),
      .mosi     (mosi_sv),
      .miso     (miso),
      .cs_n     (cs_n_sv)
   );

   mpu_reg_spi_ref u_default_ref (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata_ref),
      .rdata16  (rdata16_ref),
      .busy     (busy_ref),
      .done     (done_ref),
      .sclk     (sclk_ref),
      .mosi     (mosi_ref),
      .miso     (miso),
      .cs_n     (cs_n_ref)
   );

   mpu_reg_spi_vhd u_default_vhd (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (addr),
      .wdata    (wdata),
      .rdata    (rdata_vhd),
      .rdata16  (rdata16_vhd),
      .busy     (busy_vhd),
      .done     (done_vhd),
      .sclk     (sclk_vhd),
      .mosi     (mosi_vhd),
      .miso     (miso),
      .cs_n     (cs_n_vhd)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task : 비교
   //---------------------------------------------------------
   // 기본값 설정의 신호 하나를 세 판에서 비교한다.
   task automatic check_signal(input string              name,
                               input int unsigned        cycle,
                               input logic [VALUE_W-1:0] value_sv,
                               input logic [VALUE_W-1:0] value_ref,
                               input logic [VALUE_W-1:0] value_vhd);
      if (value_sv !== value_ref || value_sv !== value_vhd) begin
         $display("TEST FAIL tb_mpu_reg_spi_equivalence default (half period 63) %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                  name, cycle, $realtime, value_sv, value_ref, value_vhd);
         $finish;
      end
   endtask

   task automatic check_default_outputs(input int unsigned cycle);
      check_signal("busy",    cycle, busy_sv,    busy_ref,    busy_vhd);
      check_signal("done",    cycle, done_sv,    done_ref,    done_vhd);
      check_signal("sclk",    cycle, sclk_sv,    sclk_ref,    sclk_vhd);
      check_signal("mosi",    cycle, mosi_sv,    mosi_ref,    mosi_vhd);
      check_signal("cs_n",    cycle, cs_n_sv,    cs_n_ref,    cs_n_vhd);
      check_signal("rdata",   cycle, rdata_sv,   rdata_ref,   rdata_vhd);
      check_signal("rdata16", cycle, rdata16_sv, rdata16_ref, rdata16_vhd);
   endtask

   task automatic compare(input int unsigned cycle);
      checks++;
      u_half_10.check_outputs(cycle);
      u_half_17.check_outputs(cycle);
      u_half_2.check_outputs(cycle);
      u_half_1.check_outputs(cycle);
      check_default_outputs(cycle);
   endtask

   task automatic check_half_periods();
      u_half_10.check_half_period(CFG_HALF[CFG_HALF_10]);
      u_half_17.check_half_period(CFG_HALF[CFG_HALF_17]);
      u_half_2.check_half_period(CFG_HALF[CFG_HALF_2]);
      u_half_1.check_half_period(CFG_HALF[CFG_HALF_1]);
      if (u_default_sv.HALF_DIV != CFG_HALF[DEFAULT_CFG]
          || u_default_ref.HALF_DIV != CFG_HALF[DEFAULT_CFG]) begin
         $display("TEST FAIL tb_mpu_reg_spi_equivalence default half period sv %0d ref %0d expected %0d",
                  u_default_sv.HALF_DIV, u_default_ref.HALF_DIV, CFG_HALF[DEFAULT_CFG]);
         $finish;
      end
   endtask


   //---------------------------------------------------------
   // 설정 번호별 SystemVerilog판 busy·done (횟수 세기용)
   //---------------------------------------------------------
   function automatic logic config_busy(input int unsigned config_id);
      case (config_id)
         CFG_HALF_10: return busy_half_10;
         CFG_HALF_17: return busy_half_17;
         CFG_HALF_2:  return busy_half_2;
         CFG_HALF_1:  return busy_half_1;
         default:     return busy_sv;
      endcase
   endfunction

   function automatic logic config_done(input int unsigned config_id);
      case (config_id)
         CFG_HALF_10: return done_half_10;
         CFG_HALF_17: return done_half_17;
         CFG_HALF_2:  return done_half_2;
         CFG_HALF_1:  return done_half_1;
         default:     return done_sv;
      endcase
   endfunction


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      logic coverage_ok;

      foreach (dones[c]) begin
         accepted_short[c] = 0;
         accepted_long[c]  = 0;
         ignored_starts[c] = 0;
         dones[c]          = 0;
         resets_busy[c]    = 0;
      end

      // 1단계 : 리셋 전
      #PRE_RESET;
      compare(0);
      check_half_periods();

      repeat (RESET_CYCLES) @(negedge clk);
      compare(0);

      // 2단계 : 무작위
      for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
         rst = (random_below(RST_RANGE) == 0);
         if (hold_left > 0) begin
            start = 1'b1;
            hold_left--;
         end
         else if (random_below(START_RANGE) == 0) begin
            start = 1'b1;
            if (random_below(HOLD_RANGE) == 0) begin
               hold_left = random_below(HOLD_MAX);
            end
         end
         else begin
            start = 1'b0;
         end
         rd       = random_below(2);
         read_two = random_below(2);
         addr     = SPI_ADDR_W'($random(seed));
         wdata    = SPI_BYTE_W'($random(seed));
         miso     = random_below(2);

         // 이번 클럭에 일어날 일을 설정마다 센다 (우선순위 리셋 → start)
         resets += rst;
         for (int unsigned c = 0; c < CONFIGS; c++) begin
            if (rst && config_busy(c)) begin
               resets_busy[c]++;
            end
            if (!rst && start) begin
               if (config_busy(c)) begin
                  ignored_starts[c]++;
               end
               else if (read_two) begin
                  accepted_long[c]++;
               end
               else begin
                  accepted_short[c]++;
               end
            end
         end
         @(negedge clk);
         compare(cycle);
         for (int unsigned c = 0; c < CONFIGS; c++) begin
            dones[c] += config_done(c);
         end
      end

      coverage_ok = 1'b1;
      for (int unsigned c = 0; c < CONFIGS; c++) begin
         $display("tb_mpu_reg_spi_equivalence config %0d half period %0d: %0d short / %0d long starts, %0d done, %0d ignored starts, %0d resets during transfer",
                  c, CFG_HALF[c], accepted_short[c], accepted_long[c], dones[c], ignored_starts[c], resets_busy[c]);
         if (accepted_short[c] == 0 || accepted_long[c] == 0 || dones[c] == 0 || ignored_starts[c] == 0
             || resets_busy[c] == 0) begin
            coverage_ok = 1'b0;
         end
      end
      if (!coverage_ok) begin
         $display("TEST FAIL tb_mpu_reg_spi_equivalence coverage");
         $finish;
      end
      $display("TEST PASS tb_mpu_reg_spi_equivalence: SV, Verilog reference and VHDL equal signal by signal at %0d checks (before reset, every clock of %0d cycles) in 5 divider settings (half period 10, 17, 63, 2, 1 clocks); %0d resets; done %0d / %0d / %0d / %0d / %0d",
               checks, CYCLES, resets, dones[CFG_HALF_10], dones[CFG_HALF_17], dones[DEFAULT_CFG], dones[CFG_HALF_2],
               dones[CFG_HALF_1]);
      $finish;
   end

endmodule : tb_mpu_reg_spi_equivalence
