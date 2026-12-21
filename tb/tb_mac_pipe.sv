//------------------------------------------------------------
// mac_pipe 모듈 단독 TB (v2 0-2 흐름 시험)
//------------------------------------------------------------
// DUT  : rtl/core/mac_pipe.sv (작업자 RTL)
//        parameter MUL_STAGES는 이 TB의 parameter로 받아 DUT에 넘긴다 (기본 1). 1, 2, 3을 따로 돌린다.
//        1 ~ 3 밖이면 시작할 때 $fatal로 멈춘다 (0이면 LATENCY - 3이 unsigned 아래로 넘쳐 매우 오래 기다린다).
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        TB 신호도 signed로 선언하고 기대값은 크기를 붙인 signed 10진 정수로 적는다.
// 지연 : 입력에서 acc_out·acc_valid까지 LATENCY = MUL_STAGES + 2 클럭
//        (입력 레지스터 1 + 곱 레지스터 MUL_STAGES + 누산 레지스터 1, 설계 문서 3.3)
// 리셋 : 리셋 직후 acc_out 값은 확인하지 않는다 (D6 : 데이터 경로는 리셋하지 않을 수 있다).
//        리셋 뒤 첫 입력은 clear와 함께 보낸다. acc_valid는 리셋 직후부터 확인한다.
// 확인 : TC1 rst '1' 동안 in_valid·clear '1', a 3 · b 3 → 리셋을 푼 뒤 LATENCY + 3클럭 동안 클럭마다 acc_valid '0'
//        TC2 clear, a 3 · b 5 → LATENCY - 1에 acc_valid '0', LATENCY에 '1'·acc_out 15, 다음 클럭 '0'·15 유지
//        TC3 a -4 · b 6 → 15 - 24 = -9
//        TC4 in_valid '0', clear '1', a 100 · b 100을 3클럭 → acc_out -9 그대로, 클럭마다 acc_valid '0'
//        TC5 연속 3클럭 : clear, -128 · -128 → 16384, -128 · 127 → 128, 127 · 127 → 16257 (acc_valid 3클럭 연속 '1')
//        TC6 연속 3클럭 : clear, -1 · 1 → -1, -128 · 127 → -16257, 127 · -128 → -32513, 세 결과 acc_valid '1', 다음 '0'
//        TC7 in_valid 1, 0, 1 : clear, 2 · 3 → 6, 빈 클럭에 6 유지, 4 · 5 → 26 (acc_valid 1, 0, 1)
//        TC8 clear, -128 · -128 뒤 같은 곱 2046번 더 → 408·480·1364·1536항과 2047·2048항의 acc_valid·acc_out
//        TC9 clear, 3 · 3을 넣은 다음 클럭에 rst '1' → 리셋을 푼 뒤 LATENCY + 3클럭 동안 클럭마다 acc_valid '0'
//        TC10 clear, 85 · 85 → 7225, 85 · -86 → -85, 두 결과 acc_valid '1' (이웃한 입력 비트가 모두 다른 값)
//        TC11 연속 두 클럭의 유효 clear : 24 · 72 → 1728, 48 · 48 → 2304, 그다음 클럭 acc_valid '0'
//        TC12 곱이 0인 유효 입력 연속 네 클럭 : clear 3 · 5 → 15, 0 · 5 → 15, 5 · 0 → 15, clear 0 · 5 → 0
//        TC13 in_valid '0'·clear '1' 한 클럭은 무시 : clear 3 · 5 뒤 1 · 2 → 17 (새로 시작하면 2)
//        TC14 clear, -128 · 127을 2065항 → 2064항 -33552384, 2065항 33540224, 이어서 1 · 1 → 33540225
//        TC15 파이프라인 모든 단에 유효 항이 있을 때 rst '1' → 리셋 중과 푼 뒤 LATENCY + 3클럭 동안 acc_valid '0'
// 근거 : docs/0-2_flow_test_design.md 3절(3.2 인터페이스, 3.3 구조, 3.5 수치), 5절, 7절 M1 ~ M4·R1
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
   int unsigned watch_clock = 0;           // 감시 구간에서 지난 클럭 수 (구간마다 0부터 세고 메시지에 적는다)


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
      // parameter 범위 : MUL_STAGES 1 ~ 3 (설계 문서 3.2, 7절 M2). 밖이면 바로 멈춘다 (TEST PASS를 찍지 않음)
      //------------------------------------------------------
      // 기다리는 클럭 수 LATENCY - 3, LATENCY - 2가 MUL_STAGES 1 이상을 전제로 한다.
      assert (MUL_STAGES >= 1 && MUL_STAGES <= 3)
      else begin
         $fatal(1, "MUL_STAGES %0d out of range, expected 1 to 3", MUL_STAGES);
      end

      //------------------------------------------------------
      // TC1 : 리셋 중 입력은 acc_valid를 만들지 않음
      //------------------------------------------------------
      // TC1 : rst '1' 동안 in_valid·clear '1', a 3 · b 3 → 리셋을 푼 뒤 LATENCY + 3클럭 동안 클럭마다 acc_valid '0'
      // 제어 지연 레지스터가 리셋되지 않으면, 리셋 중에 들어간 in_valid가 리셋을 푼 뒤 acc_valid로 나온다.
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      // 하강 에지마다 assert해서 '1'이 한 번만 나와도, X·Z여도 걸린다 (횟수만 세면 X·Z가 지나간다).
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd3;
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst      = 1'b0;
      in_valid = 1'b0;
      clear    = 1'b0;
      watch_clock = 0;
      repeat (LATENCY + 3) begin
         @(negedge clk);
         watch_clock++;
         assert (acc_valid == 1'b0)
         else begin
            $error("TC1 FAIL : acc_valid %b at clock %0d after reset release, expected 0", acc_valid, watch_clock);
            error_count++;
         end
      end

      //------------------------------------------------------
      // TC2 : clear로 새로 시작
      //------------------------------------------------------
      // TC2-1 : 결과 한 클럭 전(LATENCY - 1번째 상승 에지) → acc_valid '0' (결과가 일찍 나오지 않음)
      // TC2-2 : in_valid·clear '1', a 3 · b 5 한 클럭 → LATENCY 뒤 acc_valid '1', acc_out 15
      // TC2-3 : 다음 클럭 acc_valid '0', acc_out 15 유지
      // 리셋 뒤 첫 입력이라 clear와 함께 보낸다. clear가 데이터보다 늦거나 빠르게 닿으면 15가 아니다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd5;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b0;
      // 입력 상승 에지(1번)에서 결과 바로 전 상승 에지(LATENCY - 1번)까지 LATENCY - 2번 더 기다린다
      repeat (LATENCY - 2) @(negedge clk);
      assert (acc_valid == 1'b0)
      else begin
         $error("TC2 FAIL : acc_valid %b one clock before the result, expected 0 (not early)", acc_valid);
         error_count++;
      end
      @(negedge clk);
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
      // TC4 : in_valid '0', clear '1', a 100 · b 100을 3클럭 → acc_out -9 그대로, 클럭마다 acc_valid '0'
      // 잘못 받아들였다면 그 결과가 LATENCY 뒤에 나오므로, 3클럭 뒤 LATENCY클럭을 더 지켜본다.
      // clear만으로 누산을 지우면 acc_out이 0, 곱까지 받으면 10000이 된다.
      // 하강 에지마다 assert해서 '1'이 한 번만 나와도, X·Z여도 걸린다.
      in_valid = 1'b0;
      clear    = 1'b1;
      a_in     = 8'sd100;
      b_in     = 8'sd100;
      watch_clock = 0;
      repeat (3) begin
         @(negedge clk);
         watch_clock++;
         assert (acc_valid == 1'b0)
         else begin
            $error("TC4 FAIL : acc_valid %b at clock %0d of the clear, expected 0", acc_valid, watch_clock);
            error_count++;
         end
      end
      clear = 1'b0;
      repeat (LATENCY) begin
         @(negedge clk);
         watch_clock++;
         assert (acc_valid == 1'b0)
         else begin
            $error("TC4 FAIL : acc_valid %b at clock %0d after the clear, expected 0", acc_valid, watch_clock);
            error_count++;
         end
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
      //       세 결과마다 acc_valid '1', 마지막 결과 다음 클럭에 acc_valid '0'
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
      assert (acc_valid == 1'b1)
      else begin
         $error("TC6 FAIL : acc_valid %b for the 1st of 3 inputs, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == -26'sd1)
      else begin
         $error("TC6 FAIL : acc_out %0d for clear -1 x 1, expected -1", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC6 FAIL : acc_valid %b for the 2nd of 3 inputs, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == -26'sd16257)
      else begin
         $error("TC6 FAIL : acc_out %0d after adding -128 x 127, expected -16257", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC6 FAIL : acc_valid %b for the 3rd of 3 inputs, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == -26'sd32513)
      else begin
         $error("TC6 FAIL : acc_out %0d after adding 127 x -128, expected -32513", acc_out);
         error_count++;
      end
      // 세 결과 다음 클럭 : 더 넣은 입력이 없으므로(in_valid는 이미 '0') acc_valid가 내려간다
      @(negedge clk);
      assert (acc_valid == 1'b0)
      else begin
         $error("TC6 FAIL : acc_valid %b one clock after the 3rd result, expected 0", acc_valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC7 : 거품 (빈 클럭 사이의 입력)
      //------------------------------------------------------
      // TC7 : in_valid 1, 0, 1 (첫째 clear) : 2 · 3, 빈 클럭, 4 · 5 → acc_valid 1, 0, 1, acc_out 6, 그다음 26
      //       빈 클럭에는 acc_out이 6을 그대로 유지한다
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
      assert (acc_out == 26'sd6)
      else begin
         $error("TC7 FAIL : acc_out %0d for the bubble, expected 6 (hold)", acc_out);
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
      // 자극은 그대로 두고 누산 도중 네 항을 더 읽는다. n항 합은 n × 16384이고, 네 값의 15 ~ 24번 비트 모양이
      // 모두 달라 그 사이 비트 교환 45쌍을 가른다.
      // TC8-1 : 408항 → (408 × 16384) = 6684672
      // TC8-2 : 480항 → (480 × 16384) = 7864320
      // TC8-3 : 1364항 → (1364 × 16384) = 22347776
      // TC8-4 : 1536항 → (1536 × 16384) = 25165824
      // TC8-5 : 2047항 → 제시간(2047 + LATENCY - 1번째 상승 에지)에 acc_valid '1', acc_out 33538048
      // TC8-6 : 2048항 → acc_valid '1', acc_out -33554432
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = -8'sd128;
      b_in     = -8'sd128;
      @(negedge clk);
      clear = 1'b0;
      // 1항 입력 상승 에지(1번)에서 408항 결과 상승 에지(408 + LATENCY - 1번)까지
      repeat (408 + LATENCY - 2) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC8 FAIL : acc_valid %b at the result of term 408, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd6684672)
      else begin
         $error("TC8 FAIL : acc_out %0d after 408 terms of -128 x -128, expected 6684672", acc_out);
         error_count++;
      end
      // 408항 결과 상승 에지에서 480항 결과 상승 에지까지
      repeat (480 - 408) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC8 FAIL : acc_valid %b at the result of term 480, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd7864320)
      else begin
         $error("TC8 FAIL : acc_out %0d after 480 terms of -128 x -128, expected 7864320", acc_out);
         error_count++;
      end
      // 480항 결과 상승 에지에서 1364항 결과 상승 에지까지
      repeat (1364 - 480) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC8 FAIL : acc_valid %b at the result of term 1364, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd22347776)
      else begin
         $error("TC8 FAIL : acc_out %0d after 1364 terms of -128 x -128, expected 22347776", acc_out);
         error_count++;
      end
      // 1364항 결과 상승 에지에서 1536항 결과 상승 에지까지
      repeat (1536 - 1364) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC8 FAIL : acc_valid %b at the result of term 1536, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd25165824)
      else begin
         $error("TC8 FAIL : acc_out %0d after 1536 terms of -128 x -128, expected 25165824", acc_out);
         error_count++;
      end
      // 1536항 결과 상승 에지에서 2047항 입력 상승 에지(2047번)까지. 여기까지 2046번을 기다렸다.
      repeat (2047 - (1536 + LATENCY - 1)) @(negedge clk);
      in_valid = 1'b0;
      // 2047항 입력 상승 에지에서 그 결과 상승 에지(2047 + LATENCY - 1번)까지 LATENCY - 1번
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC8 FAIL : acc_valid %b at the result of term 2047, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd33538048)
      else begin
         $error("TC8 FAIL : acc_out %0d at the result of term 2047, expected 33538048", acc_out);
         error_count++;
      end
      // 결과 다음 클럭 : 더 넣은 입력이 없으므로 acc_valid가 내려가고 acc_out은 그대로다
      @(negedge clk);
      assert (acc_valid == 1'b0)
      else begin
         $error("TC8 FAIL : acc_valid %b one clock after term 2047, expected 0", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd33538048)
      else begin
         $error("TC8 FAIL : acc_out %0d after 2047 terms of -128 x -128, expected 33538048", acc_out);
         error_count++;
      end
      in_valid = 1'b1;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC8 FAIL : acc_valid %b at the result of term 2048, expected 1", acc_valid);
         error_count++;
      end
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
      watch_clock = 0;
      repeat (LATENCY + 3) begin
         @(negedge clk);
         watch_clock++;
         assert (acc_valid == 1'b0)
         else begin
            $error("TC9 FAIL : acc_valid %b at clock %0d after the reset, expected 0", acc_valid, watch_clock);
            error_count++;
         end
      end

      //------------------------------------------------------
      // TC10 : 입력 비트 구별
      //------------------------------------------------------
      // TC10 : (clear, 85 · 85) 한 클럭 → acc_out 7225, 이어서 85 · -86 한 클럭 → 7225 - 7310 = -85 (두 결과 acc_valid '1')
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
      assert (acc_valid == 1'b1)
      else begin
         $error("TC10 FAIL : acc_valid %b for clear 85 x 85, expected 1", acc_valid);
         error_count++;
      end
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
      assert (acc_valid == 1'b1)
      else begin
         $error("TC10 FAIL : acc_valid %b for 85 x -86, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == -26'sd85)
      else begin
         $error("TC10 FAIL : acc_out %0d after adding 85 x -86, expected -85", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC11 : 연속 두 클럭의 유효 clear
      //------------------------------------------------------
      // TC11-1 : (clear, 24 · 72) → LATENCY번째 상승 에지에 acc_valid '1', acc_out 1728 ((24 × 72) = 1728)
      // TC11-2 : 이어서 (clear, 48 · 48) → 다음 상승 에지에 acc_valid '1', acc_out 2304 ((48 × 48) = 2304)
      // TC11-3 : 그다음 클럭에 acc_valid '0'
      // 둘째 clear를 무시하고 더하면 (1728 + 2304) = 4032가 된다.
      // 24 = 8'b0001_1000, 72 = 8'b0100_1000, 48 = 8'b0011_0000이라 3번과 5번, 4번과 6번 비트가 서로 다르다.
      // 결과에서 '1'인 비트는 1728이 6·7·9·10번, 2304가 8·11번이라 acc_out의 (8,9) (8,13) (9,13)
      // (10,11) (10,12) (11,12) 비트 교환이 모두 값을 바꾼다. TC1 ~ TC10의 비교값으로는 이 여섯 쌍이 갈리지 않는다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd24;
      b_in     = 8'sd72;
      @(negedge clk);
      a_in     = 8'sd48;
      b_in     = 8'sd48;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b0;
      // 첫 입력 상승 에지(1번)에서 그 결과 상승 에지(LATENCY번)까지. 두 에지를 이미 지났다.
      repeat (LATENCY - 2) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC11 FAIL : acc_valid %b for clear 24 x 72, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd1728)
      else begin
         $error("TC11 FAIL : acc_out %0d for clear 24 x 72, expected 1728", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC11 FAIL : acc_valid %b for the 2nd clear 48 x 48, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd2304)
      else begin
         $error("TC11 FAIL : acc_out %0d for the 2nd clear 48 x 48, expected 2304", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b0)
      else begin
         $error("TC11 FAIL : acc_valid %b one clock after the 2nd result, expected 0", acc_valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC12 : 곱이 0인 유효 입력
      //------------------------------------------------------
      // TC12-1 : (clear, 3 · 5) → LATENCY번째 상승 에지에 acc_valid '1', acc_out 15
      // TC12-2 : (0 · 5) → 다음 상승 에지에 acc_valid '1', acc_out (15 + 0) = 15
      // TC12-3 : (5 · 0) → 다음 상승 에지에 acc_valid '1', acc_out (15 + 0) = 15
      // TC12-4 : (clear, 0 · 5) → 다음 상승 에지에 acc_valid '1', acc_out 0 (앞 합을 버리고 새로 시작)
      // acc_valid는 늦춘 in_valid에서 나오므로(설계 문서 3.3 구조 그림, 3.4 타이밍 표) 곱이 0이어도 '1'이다.
      // 연속 네 클럭이고 MUL_STAGES 1이면 첫 결과가 셋째 입력과 같은 클럭에 나오므로 구동과 확인을 fork로 나눈다.
      fork
         begin : tc12_drive_proc
            // 역할 : 연속 네 클럭에 유효 입력을 넣는다 (첫째와 넷째만 clear '1')
            in_valid = 1'b1;
            clear    = 1'b1;
            a_in     = 8'sd3;
            b_in     = 8'sd5;
            @(negedge clk);
            clear    = 1'b0;
            a_in     = 8'sd0;
            b_in     = 8'sd5;
            @(negedge clk);
            a_in     = 8'sd5;
            b_in     = 8'sd0;
            @(negedge clk);
            clear    = 1'b1;
            a_in     = 8'sd0;
            b_in     = 8'sd5;
            @(negedge clk);
            in_valid = 1'b0;
            clear    = 1'b0;
         end : tc12_drive_proc
         begin : tc12_check_proc
            // 역할 : 네 결과 상승 에지(LATENCY번부터 LATENCY + 3번까지)와 그다음 클럭을 확인한다
            repeat (LATENCY) @(negedge clk);
            assert (acc_valid == 1'b1)
            else begin
               $error("TC12 FAIL : acc_valid %b for clear 3 x 5, expected 1", acc_valid);
               error_count++;
            end
            assert (acc_out == 26'sd15)
            else begin
               $error("TC12 FAIL : acc_out %0d for clear 3 x 5, expected 15", acc_out);
               error_count++;
            end
            @(negedge clk);
            assert (acc_valid == 1'b1)
            else begin
               $error("TC12 FAIL : acc_valid %b for 0 x 5, expected 1 (a zero product is a valid term)", acc_valid);
               error_count++;
            end
            assert (acc_out == 26'sd15)
            else begin
               $error("TC12 FAIL : acc_out %0d after adding 0 x 5, expected 15", acc_out);
               error_count++;
            end
            @(negedge clk);
            assert (acc_valid == 1'b1)
            else begin
               $error("TC12 FAIL : acc_valid %b for 5 x 0, expected 1 (a zero product is a valid term)", acc_valid);
               error_count++;
            end
            assert (acc_out == 26'sd15)
            else begin
               $error("TC12 FAIL : acc_out %0d after adding 5 x 0, expected 15", acc_out);
               error_count++;
            end
            @(negedge clk);
            assert (acc_valid == 1'b1)
            else begin
               $error("TC12 FAIL : acc_valid %b for clear 0 x 5, expected 1", acc_valid);
               error_count++;
            end
            assert (acc_out == 26'sd0)
            else begin
               $error("TC12 FAIL : acc_out %0d for clear 0 x 5, expected 0 (the earlier sum is dropped)", acc_out);
               error_count++;
            end
            @(negedge clk);
            assert (acc_valid == 1'b0)
            else begin
               $error("TC12 FAIL : acc_valid %b one clock after the 4th result, expected 0", acc_valid);
               error_count++;
            end
         end : tc12_check_proc
      join

      //------------------------------------------------------
      // TC13 : 유효하지 않은 clear는 다음 항으로 넘어가지 않음 (7절 M3)
      //------------------------------------------------------
      // TC13-1 : (clear, 3 · 5) 한 클럭 → 합 15
      // TC13-2 : 이어서 in_valid '0'·clear '1'을 한 클럭 (a 100 · b 100) → 받아들이지 않는다
      // TC13-3 : 이어서 (clear '0', 1 · 2) 한 클럭 → acc_valid '1', acc_out ((3 × 5) + (1 × 2)) = 17
      // TC4는 무효 clear 뒤에 더 넣지 않아, 무효 clear를 기억했다가 다음 유효 항을 새로 시작하는 결함을 보지 못한다.
      // 그 결함이면 셋째 항이 새 누산의 첫 항이 되어 (1 × 2) = 2가 된다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd5;
      @(negedge clk);
      in_valid = 1'b0;
      clear    = 1'b1;
      a_in     = 8'sd100;
      b_in     = 8'sd100;
      @(negedge clk);
      in_valid = 1'b1;
      clear    = 1'b0;
      a_in     = 8'sd1;
      b_in     = 8'sd2;
      @(negedge clk);
      in_valid = 1'b0;
      // 셋째 입력 상승 에지(3번)에서 그 결과 상승 에지(LATENCY + 2번)까지 LATENCY - 1번
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC13 FAIL : acc_valid %b for 1 x 2 behind an invalid clear, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd17)
      else begin
         $error("TC13 FAIL : acc_out %0d after an invalid clear and 1 x 2, expected 17 (2 if it restarted)", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC14 : 음의 넘침과 되돌림 뒤 이어지는 누산 (7절 M4)
      //------------------------------------------------------
      // TC14-1 : (clear, -128 · 127) 한 클럭 뒤 같은 곱을 2064클럭 연속 → 2064항 합 (2064 × -16256) = -33552384
      //          26비트 signed 최솟값 -33554432보다 크다
      // TC14-2 : 2065항 합 (2065 × -16256) = -33568640은 그 최솟값보다 작아
      //          (-33568640 + 67108864) = 33540224로 되돌아간다
      // TC14-3 : 이어서 (1 · 1) 한 항 → (33540224 + 1) = 33540225
      // TC8은 양수 쪽 되돌아감만 본다. 음수 쪽에서 포화하면 2065항이 -33554432에 머물고,
      // 되돌림 다음 덧셈을 버리는 결함이면 마지막 값이 33540224에 머문다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = -8'sd128;
      b_in     = 8'sd127;
      @(negedge clk);
      clear = 1'b0;
      repeat (2064) @(negedge clk);
      in_valid = 1'b0;
      // 2065항 입력 상승 에지(2065번)에서 2064항 결과 상승 에지(2064 + LATENCY - 1번)까지
      repeat (LATENCY - 2) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC14 FAIL : acc_valid %b at the result of term 2064, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == -26'sd33552384)
      else begin
         $error("TC14 FAIL : acc_out %0d after 2064 terms of -128 x 127, expected -33552384", acc_out);
         error_count++;
      end
      @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC14 FAIL : acc_valid %b at the result of term 2065, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd33540224)
      else begin
         $error("TC14 FAIL : acc_out %0d after 2065 terms of -128 x 127, expected 33540224 (26-bit wrap)", acc_out);
         error_count++;
      end
      in_valid = 1'b1;
      a_in     = 8'sd1;
      b_in     = 8'sd1;
      @(negedge clk);
      in_valid = 1'b0;
      repeat (LATENCY - 1) @(negedge clk);
      assert (acc_valid == 1'b1)
      else begin
         $error("TC14 FAIL : acc_valid %b for 1 x 1 after the wrap, expected 1", acc_valid);
         error_count++;
      end
      assert (acc_out == 26'sd33540225)
      else begin
         $error("TC14 FAIL : acc_out %0d after adding 1 x 1 behind the wrap, expected 33540225", acc_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC15 : 파이프라인 모든 단에 유효 항이 있을 때 리셋
      //------------------------------------------------------
      // TC15-1 : (clear, 3 · 3)으로 시작해 연속 LATENCY - 1클럭 유효 입력 → 첫 결과가 나올 상승 에지에 rst '1' 한 클럭
      //          → 그 상승 에지 직후 acc_valid '0'
      // TC15-2 : 리셋을 푼 뒤 LATENCY + 3클럭 동안 클럭마다 acc_valid '0'
      // 제어 지연 레지스터는 1 + MUL_STAGES = LATENCY - 1단이다(설계 문서 3.3). 연속 LATENCY - 1개를 넣으면
      // 첫 결과가 나오기 전에 단마다 유효 항이 하나씩 들어차고, 그 상태에서 리셋이 걸린다.
      // TC9는 한 개만 넣고 다음 클럭에 리셋해 나이 1인 항만 시험한다(MUL_STAGES 2·3이면 나머지 단은 비어 있다).
      // 리셋을 한 클럭만 주는 것은 TC9와 같다. 남은 항이 한 클럭 늦게 나와도 감시 구간 안에 들어온다.
      in_valid = 1'b1;
      clear    = 1'b1;
      a_in     = 8'sd3;
      b_in     = 8'sd3;
      @(negedge clk);
      clear    = 1'b0;
      // 첫 입력 상승 에지(1번)에서 마지막 유효 입력 상승 에지(LATENCY - 1번)까지
      repeat (LATENCY - 2) @(negedge clk);
      in_valid = 1'b0;
      rst      = 1'b1;
      @(negedge clk);
      rst      = 1'b0;
      // 지금 지난 상승 에지(LATENCY번)가 리셋 에지이고, 리셋이 없었다면 첫 결과가 나올 에지였다
      assert (acc_valid == 1'b0)
      else begin
         $error("TC15 FAIL : acc_valid %b at the reset edge with every stage full, expected 0", acc_valid);
         error_count++;
      end
      watch_clock = 0;
      repeat (LATENCY + 3) begin
         @(negedge clk);
         watch_clock++;
         assert (acc_valid == 1'b0)
         else begin
            $error("TC15 FAIL : acc_valid %b at clock %0d after the reset, expected 0", acc_valid, watch_clock);
            error_count++;
         end
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_mac_pipe MUL_STAGES %0d TC1-TC15 (reset, clear start, accumulate, clear without valid, extremes, negative sum, bubble, wrap, reset priority, bit distinction, back-to-back clear, zero product, invalid clear not carried, negative wrap and continue, reset with full pipeline)", MUL_STAGES);
      end
      else begin
         $display("TEST FAIL tb_mac_pipe MUL_STAGES %0d errors %0d", MUL_STAGES, error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_mac_pipe
