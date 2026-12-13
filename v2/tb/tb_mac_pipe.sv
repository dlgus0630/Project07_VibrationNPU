//------------------------------------------------------------
// mac_pipe 모듈 단독 TB (v2 0-2 흐름 시험)
//------------------------------------------------------------
// DUT  : v2/rtl/core/mac_pipe.sv (작업자 RTL)
//        parameter MUL_STAGES는 이 TB의 parameter로 받아 DUT에 넘긴다 (기본 1). 1, 2, 3을 따로 돌린다.
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        TB 신호도 signed로 선언하고 기대값은 크기를 붙인 signed 10진 정수로 적는다.
// 지연 : 입력에서 acc_out·acc_valid까지 LATENCY = MUL_STAGES + 2 클럭
//        (입력 레지스터 1 + 곱 레지스터 MUL_STAGES + 누산 레지스터 1, 설계 문서 3.3)
// 리셋 : 리셋 직후 acc_out 값은 확인하지 않는다 (D6 : 데이터 경로는 리셋하지 않을 수 있다).
//        리셋 뒤 첫 입력은 clear와 함께 보낸다. acc_valid는 리셋 직후부터 확인한다.
// 확인 : TC1 rst '1' 동안 in_valid·clear '1', a 3 · b 3 → 리셋을 푼 뒤 LATENCY + 3클럭 동안 acc_valid '0'
//        TC2 clear, a 3 · b 5 → LATENCY 뒤 acc_valid '1', acc_out 15. 다음 클럭 acc_valid '0', acc_out 15 유지
//        TC3 a -4 · b 6 → 15 - 24 = -9
//        TC4 in_valid '0', clear '1', a 100 · b 100을 3클럭 → acc_out -9 그대로, acc_valid '0'
//        TC5 연속 3클럭 : clear, -128 · -128 → 16384, -128 · 127 → 128, 127 · 127 → 16257 (acc_valid 3클럭 연속 '1')
//        TC6 연속 3클럭 : clear, -1 · 1 → -1, -128 · 127 → -16257, 127 · -128 → -32513 (곱 하나의 범위를 넘는 음수 합)
//        TC7 in_valid 1, 0, 1 : clear, 2 · 3 → 6, 빈 클럭, 4 · 5 → 26 (acc_valid 1, 0, 1)
//        TC8 clear, -128 · -128 뒤 같은 곱 2046번 더 → 2047항 33538048, 한 번 더 → 2048항 -33554432 (26비트 되돌아감)
//        TC9 clear, 3 · 3을 넣은 다음 클럭에 rst '1' → 리셋을 푼 뒤 LATENCY + 3클럭 동안 acc_valid '0' (리셋 우선)
//        TC10 clear, 85 · 85 → 7225, 85 · -86 → -85 (이웃한 입력 비트가 모두 다른 값)
// 근거 : v2/docs/0-2_flow_test_design.md 3절(3.2 인터페이스, 3.3 구조, 3.5 수치), 5절, 7절 M1 ~ M4·R1
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언. parameter만 받는다.
module tb_mac_pipe #(
   parameter int unsigned MUL_STAGES = 1   // 곱 레지스터 수 (1 ~ 3), DUT에 그대로 넘긴다
);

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

   //---------------------------------------------------------
   // 지연 상수
   //---------------------------------------------------------
   // LATENCY : 입력을 받은 상승 에지부터 세어 LATENCY번째 상승 에지에 acc_out·acc_valid가 바뀐다.
   //           입력 레지스터 1 + 곱 레지스터 MUL_STAGES + 누산 레지스터 1 (설계 문서 3.3, 7절 M2).
   //           MUL_STAGES 1이면 3클럭 (설계 문서 3.4 타이밍 표 : c0에 넣은 입력이 c3에 acc_out으로 나옴).
   localparam int unsigned LATENCY = MUL_STAGES + 2;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 하강 에지에서 읽는다.
   //          입력을 넣고 하강 에지를 LATENCY번 지나면 그 입력의 결과를 읽는다.
   //          (첫 하강 에지 뒤에 in_valid를 내리고 나머지 LATENCY - 1번을 기다린다.)

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic               clk      = 1'b0;    // 클럭
   logic               rst      = 1'b1;    // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic               in_valid = 1'b0;    // '1' = 이번 클럭의 a_in·b_in이 유효
   logic               clear    = 1'b0;    // in_valid와 함께 '1'이면 이번 곱으로 누산을 새로 시작
   logic signed [7:0]  a_in     = 8'sd0;   // 곱할 값 A
   logic signed [7:0]  b_in     = 8'sd0;   // 곱할 값 B

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic signed [25:0] acc_out;            // 누산 값
   logic               acc_valid;          // '1' = 이번 클럭에 acc_out이 바뀌었음

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;           // FAIL 수
   int unsigned valid_seen  = 0;           // 감시 구간에서 acc_valid가 '1'이었던 클럭 수 (구간마다 0부터 센다)


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = mac_pipe 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   mac_pipe #(
      .MUL_STAGES (MUL_STAGES)
   ) dut (
      .clk       (clk),
      .rst       (rst),
      .in_valid  (in_valid),
      .clear     (clear),
      .a_in      (a_in),
      .b_in      (b_in),
      .acc_out   (acc_out),
      .acc_valid (acc_valid)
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
   // 모든 기다림이 정해진 클럭 수라 TB는 DUT와 상관없이 끝까지 돈다.
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 : 리셋 중 입력은 acc_valid를 만들지 않음
      //------------------------------------------------------
      // TC1 : rst '1' 동안 in_valid·clear '1', a 3 · b 3 → 리셋을 푼 뒤 LATENCY + 3클럭 동안 acc_valid '0'
      // 제어 지연 레지스터가 리셋되지 않으면, 리셋 중에 들어간 in_valid가 리셋을 푼 뒤 acc_valid로 나온다.
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd3;
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst      = 1'b0;
      in_valid = 1'b0;
      clear    = 1'b0;
      valid_seen = 0;
      repeat (LATENCY + 3) begin
         @(negedge clk);
         if (acc_valid == 1'b1) begin
            valid_seen++;
         end
      end
      assert (valid_seen == 0)
      else begin
         $error("TC1 FAIL : acc_valid was 1 in %0d clocks after reset release, expected 0", valid_seen);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : clear로 새로 시작
      //------------------------------------------------------
      // TC2 : in_valid·clear '1', a 3 · b 5 한 클럭 → LATENCY 뒤 acc_valid '1', acc_out 15
      //       다음 클럭 acc_valid '0', acc_out 15 유지
      // 리셋 뒤 첫 입력이라 clear와 함께 보낸다. clear가 데이터보다 늦거나 빠르게 닿으면 15가 아니다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd5;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC2 FAIL : acc_valid %b at latency %0d after clear 3 x 5, expected 1", acc_valid, LATENCY);
         error_count++;
      end
      assert (acc_out == 26'sd15)
      else begin
         $error("TC2 FAIL : acc_out %0d for clear 3 x 5, expected 15", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b0)
      else begin
         $error("TC2 FAIL : acc_valid %b one clock after the result, expected 0 (one clock pulse)", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd15)
      else begin
         $error("TC2 FAIL : acc_out %0d one clock after the result, expected 15 (hold)", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 음수 곱 누산
      //------------------------------------------------------
      // TC3 : in_valid '1', clear '0', a -4 · b 6 → 15 - 24 = -9
      // 곱 -24를 0 확장으로 더하면 15 + 65512 = 65527이 된다.
      in_valid = 1'b1;
      clear    = 1'b0;
      a_in     = -8'sd4;
      b_in     = 8'sd6;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC3 FAIL : acc_valid %b at latency %0d after -4 x 6, expected 1", acc_valid, LATENCY);
         error_count++;
      end
      assert (acc_out == -26'sd9)
      else begin
         $error("TC3 FAIL : acc_out %0d after adding -4 x 6, expected -9", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : in_valid 없는 clear는 무시 (7절 M3)
      //------------------------------------------------------
      // TC4 : in_valid '0', clear '1', a 100 · b 100을 3클럭 → acc_out -9 그대로, acc_valid '0'
      // 잘못 받아들였다면 그 결과가 LATENCY 뒤에 나오므로, 3클럭 뒤 LATENCY클럭을 더 지켜본다.
      // clear만으로 누산을 지우면 acc_out이 0, 곱까지 받으면 10000이 된다.
      in_valid = 1'b0;
      clear    = 1'b1;
      a_in     = 8'sd100;
      b_in     = 8'sd100;
      valid_seen = 0;
      repeat (3) begin
         @(negedge clk);
         if (acc_valid == 1'b1) begin
            valid_seen++;
         end
      end
      clear = 1'b0;
      repeat (LATENCY) begin
         @(negedge clk);
         if (acc_valid == 1'b1) begin
            valid_seen++;
         end
      end
      assert (valid_seen == 0)
      else begin
         $error("TC4 FAIL : acc_valid was 1 in %0d clocks with in_valid 0 and clear 1, expected 0", valid_seen);
         error_count++;
      end
      assert (acc_out == -26'sd9)
      else begin
         $error("TC4 FAIL : acc_out %0d after clear without in_valid, expected -9 (unchanged)", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 양 끝 값을 연속 3클럭
      //------------------------------------------------------
      // TC5 : (clear, -128 · -128), (-128 · 127), (127 · 127)를 연속 3클럭
      //       → acc_out 16384, 128, 16257이 3클럭 연속, 그동안 acc_valid '1'
      // -128 × -128 = 16384는 곱의 최댓값, -128 × 127 = -16256은 최솟값이다. 16384 - 16256 = 128, 128 + 16129 = 16257.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = -8'sd128;
      b_in     = -8'sd128;
      @(negedge clk);
      clear    = 1'b0;
      a_in     = -8'sd128;
      b_in     = 8'sd127;
      @(negedge clk);
      a_in     = 8'sd127;
      b_in     = 8'sd127;
      @(negedge clk);
      in_valid = 1'b0;
      // 입력 3개를 넣는 동안 하강 에지를 이미 3번 지났다. 첫 결과까지 LATENCY - 3번 더 기다린다 (MUL_STAGES 1이면 0번).
      repeat (LATENCY - 3) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC5 FAIL : acc_valid %b for the 1st of 3 inputs, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd16384)
      else begin
         $error("TC5 FAIL : acc_out %0d for clear -128 x -128, expected 16384", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC5 FAIL : acc_valid %b for the 2nd of 3 inputs, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd128)
      else begin
         $error("TC5 FAIL : acc_out %0d after adding -128 x 127, expected 128", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC5 FAIL : acc_valid %b for the 3rd of 3 inputs, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd16257)
      else begin
         $error("TC5 FAIL : acc_out %0d after adding 127 x 127, expected 16257", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 곱 하나의 범위를 넘는 음수 누산
      //------------------------------------------------------
      // TC6 : (clear, -1 · 1), (-128 · 127), (127 · -128)를 연속 3클럭 → acc_out -1, -16257, -32513
      // 곱을 0 확장하면 첫 값부터 -1이 아니라 65535가 된다.
      // -32513은 곱 하나의 범위(-16256 ~ 16384)를 넘지만 16비트 signed 범위 안이다. 누산 폭은 TC8이 확인한다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = -8'sd1;
      b_in     = 8'sd1;
      @(negedge clk);
      clear    = 1'b0;
      a_in     = -8'sd128;
      b_in     = 8'sd127;
      @(negedge clk);
      a_in     = 8'sd127;
      b_in     = -8'sd128;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 3) @(negedge clk);
      assert (acc_out == -26'sd1)
      else begin
         $error("TC6 FAIL : acc_out %0d for clear -1 x 1, expected -1", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_out == -26'sd16257)
      else begin
         $error("TC6 FAIL : acc_out %0d after adding -128 x 127, expected -16257", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_out == -26'sd32513)
      else begin
         $error("TC6 FAIL : acc_out %0d after adding 127 x -128, expected -32513", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC7 : 거품 (빈 클럭 사이의 입력)
      //------------------------------------------------------
      // TC7 : in_valid 1, 0, 1 (첫째 clear) : 2 · 3, 빈 클럭, 4 · 5 → acc_valid 1, 0, 1, acc_out 6, 그다음 26
      // 빈 클럭에 남은 a·b(2 · 3)를 더하면 26이 아니라 32가 된다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd2;
      b_in     = 8'sd3;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b0;
      @(negedge clk);
      in_valid = 1'b1;
      a_in     = 8'sd4;
      b_in     = 8'sd5;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 3) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC7 FAIL : acc_valid %b for the 1st input, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd6)
      else begin
         $error("TC7 FAIL : acc_out %0d for clear 2 x 3, expected 6", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b0)
      else begin
         $error("TC7 FAIL : acc_valid %b for the bubble, expected 0", acc_valid);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC7 FAIL : acc_valid %b for the 2nd input, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd26)
      else begin
         $error("TC7 FAIL : acc_out %0d after adding 4 x 5 behind a bubble, expected 26", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC8 : 26비트 되돌아감 (7절 M4, 포화 없음)
      //------------------------------------------------------
      // TC8 : (clear, -128 · -128) 한 클럭 뒤 같은 곱을 2046클럭 연속 → 2047항 합 2047 × 16384 = 33538048
      //       한 번 더 → 2048항 합 33554432는 26비트 signed 최댓값 33554431을 넘어 -33554432로 되돌아감
      // 2047항은 설계 문서 3.5의 "넘침 없이 더할 수 있는 항 수"다. 포화하면 마지막 값이 33554431이 된다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = -8'sd128;
      b_in     = -8'sd128;
      @(negedge clk);
      clear = 1'b0;
      repeat (2046) @(negedge clk);
      in_valid = 1'b0;
      // 마지막 입력의 결과까지 LATENCY - 1번이면 되지만, 넉넉히 LATENCY번 비운다
      repeat (LATENCY) @(negedge clk);
      assert (acc_out == 26'sd33538048)
      else begin
         $error("TC8 FAIL : acc_out %0d after 2047 terms of -128 x -128, expected 33538048", acc_out);
         error_count++;
      end
      in_valid = 1'b1;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      // -26'sd33554432 : 26'sd33554432의 비트 패턴이 26'h2000000(26비트 signed 최솟값)이고, 부호를 바꿔도 같은 패턴이다
      assert (acc_out == -26'sd33554432)
      else begin
         $error("TC8 FAIL : acc_out %0d after 2048 terms of -128 x -128, expected -33554432 (26-bit wrap)", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC9 : 리셋 우선
      //------------------------------------------------------
      // TC9 : (clear, 3 · 3)을 한 클럭 넣은 다음 클럭에 rst '1' 한 클럭 → 리셋을 푼 뒤 LATENCY + 3클럭 동안 acc_valid '0'
      // 입력 레지스터에 들어간 in_valid가 다음 클럭의 리셋으로 지워져야 한다.
      // 제어 지연 레지스터 일부가 리셋되지 않거나 리셋보다 in_valid를 먼저 보면 acc_valid가 나온다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd3;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b0;
      rst      = 1'b1;
      @(negedge clk);
      rst      = 1'b0;
      valid_seen = 0;
      repeat (LATENCY + 3) begin
         @(negedge clk);
         if (acc_valid == 1'b1) begin
            valid_seen++;
         end
      end
      assert (valid_seen == 0)
      else begin
         $error("TC9 FAIL : acc_valid was 1 in %0d clocks after a reset that followed an input, expected 0", valid_seen);
         error_count++;
      end

      //------------------------------------------------------
      // TC10 : 입력 비트 구별
      //------------------------------------------------------
      // TC10 : (clear, 85 · 85) 한 클럭 → acc_out 7225, 이어서 85 · -86 한 클럭 → 7225 - 7310 = -85
      // 85 = 8'b0101_0101, -86 = 8'b1010_1010으로 이웃한 비트가 모두 다르다.
      // TC1 ~ TC9의 a·b 값은 모두 3번과 4번, 5번과 6번 비트가 같아서 그 두 비트가 뒤바뀐 연결을 구별하지 못한다.
      // 예 : a_in[3]과 a_in[4]가 바뀌면 85가 77이 되어 첫 결과가 6545다.
      // TC9의 리셋 뒤 첫 입력이라 clear와 함께 보낸다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd85;
      b_in     = 8'sd85;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_out == 26'sd7225)
      else begin
         $error("TC10 FAIL : acc_out %0d for clear 85 x 85, expected 7225", acc_out);
         error_count++;
      end
      in_valid = 1'b1;
      a_in     = 8'sd85;
      b_in     = -8'sd86;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_out == -26'sd85)
      else begin
         $error("TC10 FAIL : acc_out %0d after adding 85 x -86, expected -85", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_mac_pipe MUL_STAGES %0d TC1-TC10 (reset, clear start, accumulate, clear without valid, extremes, negative sum, bubble, wrap, reset priority, bit distinction)", MUL_STAGES);
      end
      else begin
         $display("TEST FAIL tb_mac_pipe MUL_STAGES %0d errors %0d", MUL_STAGES, error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_mac_pipe
