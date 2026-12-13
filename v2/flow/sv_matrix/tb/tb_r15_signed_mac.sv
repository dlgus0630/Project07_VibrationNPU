//------------------------------------------------------------
// r15_signed_mac 모듈 단독 TB (SV 도구 호환 매트릭스 R15)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r15_signed_mac.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        TB 신호도 signed로 선언하고 기대값은 크기를 붙인 signed 10진 정수로 적는다.
// 확인 : TC1 리셋 2클럭 → acc_out 0, acc_shift 0
//        TC2 clear, a 3 · b -5 → acc_out -15
//        TC3 en, a -128 · b -128 → -15 + 16384 = 16369
//        TC4 en, a -128 · b 127 → 16369 - 16256 = 113
//        TC5 clear, a 127 · b 127 → 16129, 그다음 clear·en '0' 2클럭 → 16129 유지
//        TC6 clear, a -1 · b 1 → acc_out -1, acc_shift -1 (>>>가 부호 비트로 채움)
//        TC7 clear, a -128 · b 127 → acc_out -16256, acc_shift -1016
//        TC8 clear·en '1', a 3 · b -5인 채로 rst '1' 한 클럭 → acc_out 0, acc_shift 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R15
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r15_signed_mac;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 기다린 뒤 리셋 2클럭을 준다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 다음 하강 에지에서 읽는다.
   //          그 사이 상승 에지 하나에 DUT가 acc_out을 바꾸고, acc_shift는 acc_out을 따라 바로 바뀐다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic               clk   = 1'b0;       // 클럭
   logic               rst   = 1'b1;       // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic               clear = 1'b0;       // '1' = 누산을 버리고 이번 곱으로 새로 시작
   logic               en    = 1'b0;       // '1' = 이번 곱을 누산에 더함
   logic signed [7:0]  a_in  = 8'sd0;      // 곱할 값 A
   logic signed [7:0]  b_in  = 8'sd0;      // 곱할 값 B

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic signed [25:0] acc_out;            // 누산 값
   logic signed [25:0] acc_shift;          // acc_out >>> 4

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;           // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r15_signed_mac 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r15_signed_mac dut (
      .clk       (clk),
      .rst       (rst),
      .clear     (clear),
      .en        (en),
      .a_in      (a_in),
      .b_in      (b_in),
      .acc_out   (acc_out),
      .acc_shift (acc_shift)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 지금 '0', 반 주기 뒤 '1', 반 주기 대기 후 반복
   //---------------------------------------------------------
   always begin : clock_gen_proc
      clk = 1'b0;
      #(CLK_P/2);
      clk = 1'b1;
      #(CLK_P/2);
   end


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글. %0d는 signed 신호를 부호 있는 10진수로 찍는다.
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 : 리셋 값 확인
      //------------------------------------------------------
      // TC1 : 리셋 2클럭 → acc_out 0, acc_shift 0
      // rst는 0 ns부터 '1', clear·en은 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (acc_out == 26'sd0)
      else begin
         $error("TC1 FAIL : acc_out %0d after reset, expected 0", acc_out);
         error_count++;
      end
      assert (acc_shift == 26'sd0)
      else begin
         $error("TC1 FAIL : acc_shift %0d after reset, expected 0", acc_shift);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 음수 곱으로 새로 시작
      //------------------------------------------------------
      // TC2 : clear '1', a 3 · b -5 → acc_out -15
      // product -15를 0 확장하면 26비트 양수 65521이 된다.
      clear = 1'b1;
      a_in  = 8'sd3;
      b_in  = -8'sd5;
      @(negedge clk);
      assert (acc_out == -26'sd15)
      else begin
         $error("TC2 FAIL : acc_out %0d for clear 3 x -5, expected -15", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 음수 × 음수 누산
      //------------------------------------------------------
      // TC3 : en '1', a -128 · b -128 → -15 + 16384 = 16369
      // -128 × -128 = 16384는 16비트 signed 곱의 가장 큰 값이다.
      clear = 1'b0;
      en    = 1'b1;
      a_in  = -8'sd128;
      b_in  = -8'sd128;
      @(negedge clk);
      assert (acc_out == 26'sd16369)
      else begin
         $error("TC3 FAIL : acc_out %0d after adding -128 x -128, expected 16369", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 음수 곱 누산
      //------------------------------------------------------
      // TC4 : en '1', a -128 · b 127 → 16369 - 16256 = 113
      // product -16256을 0 확장해 더하면 113이 아니라 큰 양수가 된다.
      a_in = -8'sd128;
      b_in = 8'sd127;
      @(negedge clk);
      assert (acc_out == 26'sd113)
      else begin
         $error("TC4 FAIL : acc_out %0d after adding -128 x 127, expected 113", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 양수 곱으로 새로 시작하고 유지
      //------------------------------------------------------
      // TC5 : clear '1', a 127 · b 127 → 16129, 그다음 clear·en '0' 2클럭 → 16129 유지
      clear = 1'b1;
      en    = 1'b0;
      a_in  = 8'sd127;
      b_in  = 8'sd127;
      @(negedge clk);
      assert (acc_out == 26'sd16129)
      else begin
         $error("TC5 FAIL : acc_out %0d for clear 127 x 127, expected 16129", acc_out);
         error_count++;
      end
      clear = 1'b0;
      en    = 1'b0;
      repeat (2) @(negedge clk);
      assert (acc_out == 26'sd16129)
      else begin
         $error("TC5 FAIL : acc_out %0d with clear 0 and en 0, expected 16129 (hold)", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 산술 시프트의 부호 채움
      //------------------------------------------------------
      // TC6 : clear '1', a -1 · b 1 → acc_out -1, acc_shift -1
      // >>>가 0으로 채우면 acc_shift는 26비트 양수 4194303이 된다.
      clear = 1'b1;
      a_in  = -8'sd1;
      b_in  = 8'sd1;
      @(negedge clk);
      assert (acc_out == -26'sd1)
      else begin
         $error("TC6 FAIL : acc_out %0d for clear -1 x 1, expected -1", acc_out);
         error_count++;
      end
      assert (acc_shift == -26'sd1)
      else begin
         $error("TC6 FAIL : acc_shift %0d for acc_out -1, expected -1 (sign fill)", acc_shift);
         error_count++;
      end

      //------------------------------------------------------
      // TC7 : 가장 작은 곱과 시프트
      //------------------------------------------------------
      // TC7 : clear '1', a -128 · b 127 → acc_out -16256, acc_shift -16256 / 16 = -1016
      a_in = -8'sd128;
      b_in = 8'sd127;
      @(negedge clk);
      assert (acc_out == -26'sd16256)
      else begin
         $error("TC7 FAIL : acc_out %0d for clear -128 x 127, expected -16256", acc_out);
         error_count++;
      end
      assert (acc_shift == -26'sd1016)
      else begin
         $error("TC7 FAIL : acc_shift %0d for acc_out -16256, expected -1016", acc_shift);
         error_count++;
      end

      //------------------------------------------------------
      // TC8 : 리셋 우선 확인
      //------------------------------------------------------
      // TC8 : clear·en '1', a 3 · b -5인 채로 rst '1' 한 클럭 → acc_out 0, acc_shift 0
      // 리셋 전 acc_out은 TC7의 -16256이다. 리셋이 clear보다 늦게 처리되면 -15가 나온다.
      clear = 1'b1;
      en    = 1'b1;
      a_in  = 8'sd3;
      b_in  = -8'sd5;
      rst   = 1'b1;
      @(negedge clk);
      assert (acc_out == 26'sd0)
      else begin
         $error("TC8 FAIL : acc_out %0d during reset, expected 0", acc_out);
         error_count++;
      end
      assert (acc_shift == 26'sd0)
      else begin
         $error("TC8 FAIL : acc_shift %0d during reset, expected 0", acc_shift);
         error_count++;
      end
      rst   = 1'b0;
      clear = 1'b0;
      en    = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r15_signed_mac TC1-TC8 (reset, clear, add, subtract, hold, shift sign, min product, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r15_signed_mac errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r15_signed_mac
