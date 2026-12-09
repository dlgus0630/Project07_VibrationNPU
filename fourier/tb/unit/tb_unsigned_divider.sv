//------------------------------------------------------------
// unsigned_divider 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/motor/unsigned_divider.sv
// 구성 : 폭마다 시험대(unsigned_divider_bench) 하나 : DUT, 나눗셈 한 번을 넣고 확인하는 task, SVA를 담는다.
//        기대 몫은 TB가 나눗셈 연산자로 계산한다. 0으로 나누면 모두 1이다.
// 타이밍 : 입력은 하강 에지에서 바꾼다. start를 넣은 하강 에지부터 done이 보이는 하강 에지까지
//          제수가 0이 아니면 WIDTH + 1클럭(받는 클럭 1 + 몫 비트 WIDTH), 0이면 1클럭이다.
// 확인 : TC1 리셋 → 리셋 뒤 출력 0, parameter 기본 폭 32
//        TC2 타이밍 → 32비트에서 받은 뒤 32클럭째 done, 그동안 busy 1·몫 유지, 받은 뒤 입력을 바꿔도 결과 그대로
//        TC3 0으로 나누기 → 다음 클럭 done, busy 없음, 몫 0xFFFF_FFFF
//        TC4 경계값 → 0, 1, 최댓값, 2의 거듭제곱, 피제수 = 제수, 피제수 < 제수
//        TC5 엔코더 속도 계산 → 분자 227,555,555를 주기 1 ~ 0xFFFF_FFFF로 나눔
//        TC6 처리 중 start 무시 → 처리 첫 클럭, 가운데, 마지막 클럭
//        TC7 start를 계속 '1'로 둔 연속 나눗셈 → done 다음 클럭에 다음 피연산자를 받음, 0으로 나누기 연속
//        TC8 처리 중 리셋 (몫 비트 0, 15, 31번째 클럭) → busy 0, done 없음, 몫 0, 그 뒤 새 나눗셈
//        TC9 8비트 전수 → 256 × 256 쌍
//        TC10 2비트 전수 → 4 × 4 쌍 (가장 작은 폭)
//        TC11 64비트 → 경계값과 무작위 500개 (가장 큰 폭)
//        TC12 32비트 무작위 3,000개 (크기를 고르게)
//        A1 ~ A6 (SVA, 폭마다) done은 한 클럭 (0으로 나누기를 계속 받는 경우 제외), done이면 busy 0,
//                busy는 정확히 WIDTH클럭, busy는 done 클럭에만 내려감 (리셋 제외), 몫은 done·리셋에서만 바뀜,
//                처리 중 저장한 제수 유지
// 근거 : 나눗셈기 단독 시험은 없었다 (encoder_speed_hybrid 안에서만 쓰였다).
// 판정 : 처음 FAIL에서 "TEST FAIL tb_unsigned_divider …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS …"
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 폭 하나의 시험대 : DUT, 나눗셈 task, SVA
//------------------------------------------------------------
module unsigned_divider_bench #(
   parameter int unsigned WIDTH = 32,           // 나눗셈기 폭
   parameter string       LABEL = "width 32"    // FAIL 메시지에 붙이는 이름
) (
   input  logic clk                             // 클럭 (TB 공통)
);

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic             rst      = 1'b1;   // 동기 리셋 (active high : '1' = 리셋)
   logic             start    = 1'b0;   // 나눗셈 시작
   logic [WIDTH-1:0] dividend = '0;     // 피제수
   logic [WIDTH-1:0] divisor  = '0;     // 제수

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic             busy;              // 나눗셈 중
   logic             done;              // 나눗셈 끝 (한 클럭)
   logic [WIDTH-1:0] quotient;          // 몫

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   logic        out_of_reset   = 1'b0;      // 첫 리셋 뒤 '1' (SVA 시작)
   int unsigned divisions      = 0;         // 확인한 나눗셈 수
   int unsigned zero_divisions = 0;         // 그중 0으로 나누기 수
   int          seed           = 20261208;  // 받은 뒤 바꾸는 무작위 입력


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = unsigned_divider 포트, 오른쪽 = 시험대 신호
   //---------------------------------------------------------
   unsigned_divider #(
      .WIDTH (WIDTH)
   ) dut (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .dividend (dividend),
      .divisor  (divisor),
      .busy     (busy),
      .done     (done),
      .quotient (quotient)
   );


   //---------------------------------------------------------
   // 공통 task와 함수
   //---------------------------------------------------------
   // FAIL : 폭 이름, 메시지, 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_unsigned_divider %s %s at %0t ps", LABEL, message, $realtime);
      $finish;
   endtask

   // 기대 몫 : 나눗셈 연산자. 0으로 나누면 모두 1
   function automatic logic [WIDTH-1:0] expected_quotient(input logic [WIDTH-1:0] a,
                                                          input logic [WIDTH-1:0] b);
      return (b == '0) ? '1 : a / b;
   endfunction

   // start를 넣은 하강 에지부터 done이 보이는 하강 에지까지의 클럭 수
   function automatic int unsigned done_clock(input logic [WIDTH-1:0] b);
      return (b == '0) ? 1 : WIDTH + 1;
   endfunction

   // 리셋 : clocks클럭 동안 리셋을 넣고 풀어 출력 0을 확인한다
   task automatic apply_reset(input int unsigned clocks, input string label);
      rst   = 1'b1;
      start = 1'b0;
      repeat (clocks) @(negedge clk);
      rst = 1'b0;
      if (busy !== 1'b0 || done !== 1'b0 || quotient !== '0) begin
         fail($sformatf("%s outputs busy %b done %b quotient %h", label, busy, done, quotient));
      end
      out_of_reset = 1'b1;
   endtask

   // 나눗셈 한 번 : start 한 클럭, 받은 뒤 입력을 무작위로 바꾸고 done까지 매 클럭 확인한다.
   task automatic divide(input logic [WIDTH-1:0] a, input logic [WIDTH-1:0] b, input string label);
      logic [WIDTH-1:0] quotient_before;
      quotient_before = quotient;
      dividend        = a;
      divisor         = b;
      start           = 1'b1;
      @(negedge clk);
      start    = 1'b0;
      dividend = WIDTH'({$random(seed), $random(seed)});
      divisor  = WIDTH'({$random(seed), $random(seed)});
      for (int unsigned clock = 1; clock < done_clock(b); clock++) begin
         if (busy !== 1'b1 || done !== 1'b0 || quotient !== quotient_before) begin
            fail($sformatf("%s clock %0d busy %b done %b quotient %h (before %h)", label, clock, busy, done,
                           quotient, quotient_before));
         end
         @(negedge clk);
      end
      if (done !== 1'b1 || busy !== 1'b0) begin
         fail($sformatf("%s done not at clock %0d (busy %b done %b)", label, done_clock(b), busy, done));
      end
      if (quotient !== expected_quotient(a, b)) begin
         fail($sformatf("%s %h / %h quotient %h expected %h", label, a, b, quotient,
                        expected_quotient(a, b)));
      end
      @(negedge clk);
      if (done !== 1'b0 || quotient !== expected_quotient(a, b)) begin
         fail($sformatf("%s after done : done %b quotient %h", label, done, quotient));
      end
      divisions++;
      zero_divisions += (b == '0);
   endtask

   // 처리 중 start : busy가 보인 clock번째 하강 에지(1 ~ WIDTH)에 다른 피연산자(제수 0)와 start를 한 클럭 넣는다.
   // 무시되어야 한다. clock = WIDTH이면 그 start는 done 클럭에 걸린다.
   task automatic start_during_busy(input logic [WIDTH-1:0] a, input logic [WIDTH-1:0] b,
                                    input int unsigned clock, input string label);
      dividend = a;
      divisor  = b;
      start    = 1'b1;
      @(negedge clk);
      start = 1'b0;
      repeat (clock - 1) @(negedge clk);
      dividend = ~a;
      divisor  = '0;
      start    = 1'b1;
      @(negedge clk);
      start = 1'b0;
      if (clock < WIDTH && (busy !== 1'b1 || done !== 1'b0)) begin
         fail($sformatf("%s start during busy was taken", label));
      end
      repeat (WIDTH - clock) @(negedge clk);
      if (done !== 1'b1 || quotient !== expected_quotient(a, b)) begin
         fail($sformatf("%s quotient %h expected %h after start during busy", label, quotient,
                        expected_quotient(a, b)));
      end
      @(negedge clk);
      if (busy !== 1'b0 || done !== 1'b0) begin
         fail($sformatf("%s divider restarted after ignored start", label));
      end
      divisions++;
   endtask

   // start를 계속 '1'로 둔다 : 나눗셈 count번. 피연산자는 받는 클럭마다 바꾼다.
   task automatic back_to_back(input logic [WIDTH-1:0] first_divisor, input int unsigned count,
                               input string label);
      logic [WIDTH-1:0] a;
      logic [WIDTH-1:0] b;
      for (int unsigned run = 0; run < count; run++) begin
         a        = WIDTH'({$random(seed), $random(seed)});
         b        = (run == 0) ? first_divisor : WIDTH'({$random(seed), $random(seed)}) | WIDTH'(1);
         dividend = a;
         divisor  = b;
         start    = 1'b1;
         @(negedge clk);
         dividend = ~a;                    // 받은 뒤 바뀐 입력은 결과에 영향이 없다
         divisor  = ~b;
         repeat (done_clock(b) - 1) @(negedge clk);
         if (done !== 1'b1 || quotient !== expected_quotient(a, b)) begin
            fail($sformatf("%s run %0d done %b quotient %h expected %h", label, run, done, quotient,
                           expected_quotient(a, b)));
         end
         divisions++;
      end
      start = 1'b0;
      @(negedge clk);
   endtask

   // 0으로 나누기를 start를 계속 '1'로 두고 연속 : 매 클럭 done
   task automatic zero_divisor_held(input int unsigned clocks, input string label);
      dividend = '1;
      divisor  = '0;
      start    = 1'b1;
      for (int unsigned clock = 0; clock < clocks; clock++) begin
         @(negedge clk);
         if (done !== 1'b1 || busy !== 1'b0 || quotient !== '1) begin
            fail($sformatf("%s clock %0d done %b busy %b quotient %h", label, clock, done, busy, quotient));
         end
         zero_divisions++;
      end
      start = 1'b0;
      @(negedge clk);
      if (done !== 1'b0) begin
         fail($sformatf("%s done after start dropped", label));
      end
   endtask

   // 처리 중 리셋 : 몫 비트 bit_index(0 ~ WIDTH - 1)를 구하는 상승 에지에 리셋을 넣는다.
   // 받은 에지 다음 에지가 비트 0이므로, 받은 뒤 bit_index클럭 기다려 리셋을 올린다.
   task automatic reset_during_busy(input logic [WIDTH-1:0] a, input logic [WIDTH-1:0] b,
                                    input int unsigned bit_index, input string label);
      dividend = a;
      divisor  = b;
      start    = 1'b1;
      @(negedge clk);
      start = 1'b0;
      repeat (bit_index) @(negedge clk);
      if (dut.count !== bit_index) begin
         fail($sformatf("%s guard: count %0d expected %0d", label, dut.count, bit_index));
      end
      rst = 1'b1;
      @(negedge clk);
      rst = 1'b0;
      if (busy !== 1'b0 || done !== 1'b0 || quotient !== '0) begin
         fail($sformatf("%s after reset busy %b done %b quotient %h", label, busy, done, quotient));
      end
      repeat (WIDTH + 2) begin
         @(negedge clk);
         if (done !== 1'b0 || busy !== 1'b0) begin
            fail($sformatf("%s divider continued after reset", label));
         end
      end
   endtask


   //---------------------------------------------------------
   // 연속 감시 : SVA (첫 리셋 뒤부터)
   //---------------------------------------------------------
   // A1 done은 한 클럭이다. 0으로 나누기를 start를 계속 '1'로 두고 받으면 매 클럭 done이다.
   a1_done_one_clock : assert property (@(posedge clk) disable iff (!out_of_reset)
      done && !(start && divisor == '0) |=> !done)
      else fail("A1 done longer than one clock");

   // A2 done이면 busy 0
   a2_done_not_busy : assert property (@(posedge clk) disable iff (!out_of_reset)
      done |-> !busy)
      else fail("A2 done while busy");

   // A3 busy는 정확히 WIDTH클럭 (리셋이 끊으면 보지 않음)
   a3_busy_length : assert property (@(posedge clk) disable iff (!out_of_reset || rst)
      $rose(busy) |-> busy [*WIDTH] ##1 !busy)
      else fail("A3 busy length");

   // A4 busy는 done 클럭에만 내려간다 (리셋 제외)
   a4_busy_ends_with_done : assert property (@(posedge clk) disable iff (!out_of_reset)
      $fell(busy) && !$past(rst) |-> done)
      else fail("A4 busy fell without done");

   // A5 몫은 done 클럭이나 리셋에서만 바뀐다.
   a5_quotient_hold : assert property (@(posedge clk) disable iff (!out_of_reset)
      !done && !$past(rst) |-> $stable(quotient))
      else fail("A5 quotient changed without done");

   // A6 처리 중에는 저장한 제수가 바뀌지 않는다.
   a6_divisor_hold : assert property (@(posedge clk) disable iff (!out_of_reset)
      busy && !rst |=> $stable(dut.divisor_hold))
      else fail("A6 divisor changed during division");
endmodule : unsigned_divider_bench


//------------------------------------------------------------
// 최상위 TB : 폭 32, 8, 2, 64 시험대와 기본 폭 확인용 DUT
//------------------------------------------------------------
// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_unsigned_divider;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns)
   localparam realtime     CLK_HALF     = 5ns;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned RESET_CYCLES = 3;
   localparam int unsigned RANDOM_32    = 3000;
   localparam int unsigned RANDOM_64    = 500;
   localparam int unsigned SEED         = 20261208;
   // 엔코더 속도 계산의 분자 : (4096 × 100 MHz) / (18 × 100 Hz). TB에서 따로 계산한다.
   localparam logic [31:0] SPEED_NUMERATOR = 32'((64'd4096 * 64'd100_000_000) / (64'd18 * 64'd100));
   localparam int unsigned PERIOD_CASES = 10;
   localparam logic [31:0] PERIODS [PERIOD_CASES] = '{1, 2, 18, 1000, 55_555, 55_556, 100_000, 1_000_000,
                                                     10_000_000, 32'hFFFF_FFFF};

   //---------------------------------------------------------
   // 공통 신호와 판정용 변수
   //---------------------------------------------------------
   logic clk  = 1'b0;   // 모든 시험대의 클럭
   int   seed = SEED;   // TC11, TC12 무작위 값


   //---------------------------------------------------------
   // 시험대 인스턴스 : 폭마다 하나
   //---------------------------------------------------------
   unsigned_divider_bench #(.WIDTH (32), .LABEL ("width 32")) u_w32 (.clk (clk));
   unsigned_divider_bench #(.WIDTH (8),  .LABEL ("width 8"))  u_w8  (.clk (clk));
   unsigned_divider_bench #(.WIDTH (2),  .LABEL ("width 2"))  u_w2  (.clk (clk));
   unsigned_divider_bench #(.WIDTH (64), .LABEL ("width 64")) u_w64 (.clk (clk));

   //---------------------------------------------------------
   // DUT 인스턴스 : parameter 기본 폭 확인용 (리셋을 계속 넣어 둔다)
   //---------------------------------------------------------
   logic [31:0] default_quotient;
   unsigned_divider dut_default (
      .clk      (clk),
      .rst      (1'b1),
      .start    (1'b0),
      .dividend (32'd0),
      .divisor  (32'd0),
      .busy     (),
      .done     (),
      .quotient (default_quotient)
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
      $display("TEST FAIL tb_unsigned_divider %s at %0t ps", message, $realtime);
      $finish;
   endtask

   // 0 ~ limit - 1의 무작위 값
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction

   // 크기를 고르게 : 무작위 값을 0 ~ width - 1비트 오른쪽으로 민다.
   function automatic logic [31:0] random_32();
      return $unsigned($random(seed)) >> random_below(32);
   endfunction

   function automatic logic [63:0] random_64();
      return {$random(seed), $random(seed)} >> random_below(64);
   endfunction


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      //------------------------------------------------------
      // TC1 리셋
      //------------------------------------------------------
      u_w32.apply_reset(RESET_CYCLES, "TC1 reset");
      u_w8.apply_reset(RESET_CYCLES, "TC1 reset");
      u_w2.apply_reset(RESET_CYCLES, "TC1 reset");
      u_w64.apply_reset(RESET_CYCLES, "TC1 reset");
      if ($bits(dut_default.quotient) != 32) begin
         fail($sformatf("TC1 default width %0d", $bits(dut_default.quotient)));
      end

      //------------------------------------------------------
      // TC2 타이밍 (divide가 매 클럭 busy·done·몫을 확인한다)
      //------------------------------------------------------
      u_w32.divide(100, 7, "TC2 100 / 7");
      u_w32.divide(32'd1_000_000, 32'd3, "TC2 1000000 / 3");

      //------------------------------------------------------
      // TC3 0으로 나누기
      //------------------------------------------------------
      u_w32.divide(5, 0, "TC3 5 / 0");
      u_w32.divide(0, 0, "TC3 0 / 0");
      u_w32.divide(32'hFFFF_FFFF, 0, "TC3 max / 0");

      //------------------------------------------------------
      // TC4 경계값
      //------------------------------------------------------
      u_w32.divide(0, 1, "TC4 0 / 1");
      u_w32.divide(1, 1, "TC4 1 / 1");
      u_w32.divide(32'hFFFF_FFFF, 1, "TC4 max / 1");
      u_w32.divide(32'hFFFF_FFFF, 32'hFFFF_FFFF, "TC4 max / max");
      u_w32.divide(32'hFFFF_FFFE, 32'hFFFF_FFFF, "TC4 max-1 / max");
      u_w32.divide(32'hFFFF_FFFF, 32'hFFFF_FFFE, "TC4 max / max-1");
      u_w32.divide(32'h8000_0000, 32'hFFFF_FFFF, "TC4 2^31 / max");
      u_w32.divide(32'hFFFF_FFFF, 32'h8000_0000, "TC4 max / 2^31");
      u_w32.divide(32'h8000_0000, 1, "TC4 2^31 / 1");
      u_w32.divide(7, 8, "TC4 7 / 8");
      u_w32.divide(8, 8, "TC4 8 / 8");
      u_w32.divide(1, 32'hFFFF_FFFF, "TC4 1 / max");
      for (int unsigned k = 0; k < 32; k++) begin
         u_w32.divide(32'hFFFF_FFFF, 32'd1 << k, $sformatf("TC4 max / 2^%0d", k));
      end

      //------------------------------------------------------
      // TC5 엔코더 속도 계산의 분자
      //------------------------------------------------------
      if (SPEED_NUMERATOR != 32'd227_555_555) begin
         fail($sformatf("TC5 speed numerator %0d", SPEED_NUMERATOR));
      end
      foreach (PERIODS[k]) begin
         u_w32.divide(SPEED_NUMERATOR, PERIODS[k], $sformatf("TC5 numerator / %0d", PERIODS[k]));
      end

      //------------------------------------------------------
      // TC6 처리 중 start 무시 : 처리 첫 클럭, 가운데, 마지막 클럭
      //------------------------------------------------------
      u_w32.start_during_busy(32'd123_456_789, 32'd1000, 1,  "TC6 start in first busy clock");
      u_w32.start_during_busy(32'd123_456_789, 32'd1000, 16, "TC6 start in middle busy clock");
      u_w32.start_during_busy(32'd123_456_789, 32'd1000, 32, "TC6 start in last busy clock");

      //------------------------------------------------------
      // TC7 연속 나눗셈
      //------------------------------------------------------
      u_w32.back_to_back(32'd3, 4, "TC7 start held");
      u_w32.zero_divisor_held(5, "TC7 zero divisor with start held");

      //------------------------------------------------------
      // TC8 처리 중 리셋
      //------------------------------------------------------
      u_w32.reset_during_busy(32'd999_999, 32'd7, 0,  "TC8 reset at bit 0");
      u_w32.reset_during_busy(32'd999_999, 32'd7, 15, "TC8 reset at bit 15");
      u_w32.reset_during_busy(32'd999_999, 32'd7, 31, "TC8 reset at bit 31");
      u_w32.divide(32'd999_999, 32'd7, "TC8 division after reset");

      //------------------------------------------------------
      // TC9 8비트 전수
      //------------------------------------------------------
      for (int unsigned a = 0; a < 256; a++) begin
         for (int unsigned b = 0; b < 256; b++) begin
            u_w8.divide(8'(a), 8'(b), $sformatf("TC9 %0d / %0d", a, b));
         end
      end

      //------------------------------------------------------
      // TC10 2비트 전수
      //------------------------------------------------------
      for (int unsigned a = 0; a < 4; a++) begin
         for (int unsigned b = 0; b < 4; b++) begin
            u_w2.divide(2'(a), 2'(b), $sformatf("TC10 %0d / %0d", a, b));
         end
      end
      u_w2.back_to_back(2'd1, 3, "TC10 start held");

      //------------------------------------------------------
      // TC11 64비트
      //------------------------------------------------------
      u_w64.divide('1, 64'd1, "TC11 max / 1");
      u_w64.divide('1, '1, "TC11 max / max");
      u_w64.divide(64'h8000_0000_0000_0000, 64'd3, "TC11 2^63 / 3");
      u_w64.divide(64'd5, 64'd0, "TC11 5 / 0");
      u_w64.divide(64'd5, 64'd6, "TC11 5 / 6");
      for (int unsigned n = 0; n < RANDOM_64; n++) begin
         u_w64.divide(random_64(), random_64(), $sformatf("TC11 random %0d", n));
      end
      u_w64.back_to_back(64'd9, 3, "TC11 start held");

      //------------------------------------------------------
      // TC12 32비트 무작위
      //------------------------------------------------------
      for (int unsigned n = 0; n < RANDOM_32; n++) begin
         u_w32.divide(random_32(), random_32(), $sformatf("TC12 random %0d", n));
      end

      $display("TEST PASS tb_unsigned_divider reset, %0d-clock timing, divide by zero, boundaries, encoder numerator over %0d periods, start during busy (first, middle, last clock), start held, reset at bits 0/15/31, 8-bit and 2-bit exhaustive, 64-bit boundaries and %0d random, %0d random 32-bit; divisions width 32 %0d, width 8 %0d, width 2 %0d, width 64 %0d (divide by zero %0d / %0d / %0d / %0d)",
               32, PERIOD_CASES, RANDOM_64, RANDOM_32,
               u_w32.divisions, u_w8.divisions, u_w2.divisions, u_w64.divisions,
               u_w32.zero_divisions, u_w8.zero_divisions, u_w2.zero_divisions, u_w64.zero_divisions);
      $finish;
   end

endmodule : tb_unsigned_divider
