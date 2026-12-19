//------------------------------------------------------------
// r07_sat_add 모듈 단독 TB (SV 도구 호환 매트릭스 R07)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r07_sat_add.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → sum_out 0
//        TC2 10 + 20 → 30
//        TC3 200 + 100 → 255 (합 300, 포화)
//        TC4 128 + 127 → 255 (합 255, 경계 : 넘치지 않음)
//        TC5 128 + 128 → 255 (합 256, 포화)
//        TC6 255 + 0 → 255
//        TC7 0 + 0 → 0
//        TC8 a 10, b 20인 채로 rst '1' 한 클럭 → 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R07
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r07_sat_add;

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
   //          그 사이 상승 에지 하나에 DUT가 입력을 받아 sum_out을 바꾼다 (한 클럭 지연).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk  = 1'b0;      // 클럭
   logic       rst  = 1'b1;      // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [7:0] a_in = 8'd0;      // 더할 값 a
   logic [7:0] b_in = 8'd0;      // 더할 값 b

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0] sum_out;          // 포화 합

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r07_sat_add 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r07_sat_add dut (
      .clk     (clk),
      .rst     (rst),
      .a_in    (a_in),
      .b_in    (b_in),
      .sum_out (sum_out)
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
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 : 리셋 값 확인
      //------------------------------------------------------
      // TC1 : 리셋 2클럭 → sum_out 0
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (sum_out == 8'd0)
      else begin
         $error("TC1 FAIL : sum_out %0d after reset, expected 0", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 넘치지 않는 합 확인
      //------------------------------------------------------
      // TC2 : 10 + 20 → 30
      a_in = 8'd10;
      b_in = 8'd20;
      @(negedge clk);
      assert (sum_out == 8'd30)
      else begin
         $error("TC2 FAIL : sum_out %0d for 10 + 20, expected 30", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 포화 확인
      //------------------------------------------------------
      // TC3 : 200 + 100 → 255
      // 합 300 = 9'h12C. 포화하지 않으면 아래 8비트 8'h2C = 44가 나온다.
      a_in = 8'd200;
      b_in = 8'd100;
      @(negedge clk);
      assert (sum_out == 8'd255)
      else begin
         $error("TC3 FAIL : sum_out %0d for 200 + 100, expected 255 (saturated)", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 경계 확인 (넘치지 않음)
      //------------------------------------------------------
      // TC4 : 128 + 127 → 255
      // 합 255 = 9'h0FF. 9번째 비트가 '0'이라 포화가 아니라 그대로 255다.
      a_in = 8'd128;
      b_in = 8'd127;
      @(negedge clk);
      assert (sum_out == 8'd255)
      else begin
         $error("TC4 FAIL : sum_out %0d for 128 + 127, expected 255 (no overflow)", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 경계 바로 위 포화 확인
      //------------------------------------------------------
      // TC5 : 128 + 128 → 255
      // 합 256 = 9'h100. 포화하지 않으면 아래 8비트 0이 나온다.
      a_in = 8'd128;
      b_in = 8'd128;
      @(negedge clk);
      assert (sum_out == 8'd255)
      else begin
         $error("TC5 FAIL : sum_out %0d for 128 + 128, expected 255 (saturated)", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 최댓값 더하기 0 확인
      //------------------------------------------------------
      // TC6 : 255 + 0 → 255
      a_in = 8'd255;
      b_in = 8'd0;
      @(negedge clk);
      assert (sum_out == 8'd255)
      else begin
         $error("TC6 FAIL : sum_out %0d for 255 + 0, expected 255", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC7 : 0 더하기 0 확인
      //------------------------------------------------------
      // TC7 : 0 + 0 → 0
      // 앞 TC들의 출력이 모두 255라, 출력이 바뀌지 않는 회로는 여기서 틀린다.
      a_in = 8'd0;
      b_in = 8'd0;
      @(negedge clk);
      assert (sum_out == 8'd0)
      else begin
         $error("TC7 FAIL : sum_out %0d for 0 + 0, expected 0", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC8 : 리셋 우선 확인
      //------------------------------------------------------
      // TC8 : a 10, b 20인 채로 rst '1' 한 클럭 → sum_out 0
      // 리셋 전 출력은 TC7의 0이다. 리셋이 입력보다 늦게 처리되면 30이 나온다.
      a_in = 8'd10;
      b_in = 8'd20;
      rst  = 1'b1;
      @(negedge clk);
      assert (sum_out == 8'd0)
      else begin
         $error("TC8 FAIL : sum_out %0d during reset, expected 0", sum_out);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r07_sat_add TC1-TC8 (reset, sum, saturate, boundary 255, saturate 256, 255 + 0, 0 + 0, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r07_sat_add errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r07_sat_add
