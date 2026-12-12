//------------------------------------------------------------
// r14_unpacked_sum 모듈 단독 TB (SV 도구 호환 매트릭스 R14b)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r14_unpacked_sum.sv (최상위 포트에 unpacked 배열)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → sum_out 0
//        TC2 values 1, 2, 3, 4 → sum_out 10
//        TC3 values 255 네 개 → sum_out 1020 (10비트, 넘침 없음)
//        TC4 values 1, 2, 3, 4인 채로 rst '1' 한 클럭 → sum_out 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R14
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r14_unpacked_sum;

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
   logic       clk        = 1'b0;                              // 클럭
   logic       rst        = 1'b1;                              // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [7:0] values [4] = '{8'd0, 8'd0, 8'd0, 8'd0};         // 더할 바이트 네 개 (unpacked 배열)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [9:0] sum_out;                                        // 네 바이트의 합

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;                               // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r14_unpacked_sum 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r14_unpacked_sum dut (
      .clk     (clk),
      .rst     (rst),
      .values  (values),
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
      assert (sum_out == 10'd0)
      else begin
         $error("TC1 FAIL : sum_out %0d after reset, expected 0", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 합 확인
      //------------------------------------------------------
      // TC2 : values 1, 2, 3, 4 → sum_out 10
      values[0] = 8'd1;
      values[1] = 8'd2;
      values[2] = 8'd3;
      values[3] = 8'd4;
      @(negedge clk);
      assert (sum_out == 10'd10)
      else begin
         $error("TC2 FAIL : sum_out %0d for 1 + 2 + 3 + 4, expected 10", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 최댓값 합 확인
      //------------------------------------------------------
      // TC3 : values 255 네 개 → sum_out 1020
      // 255 × 4 = 1020 = 10'h3FC. 합을 8비트나 9비트로 만들면 위쪽 비트가 빠진다.
      values[0] = 8'd255;
      values[1] = 8'd255;
      values[2] = 8'd255;
      values[3] = 8'd255;
      @(negedge clk);
      assert (sum_out == 10'd1020)
      else begin
         $error("TC3 FAIL : sum_out %0d for 255 x 4, expected 1020", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 리셋 우선 확인
      //------------------------------------------------------
      // TC4 : values 1, 2, 3, 4인 채로 rst '1' 한 클럭 → sum_out 0
      // 리셋 전 sum_out은 TC3의 1020이다. 리셋이 입력보다 늦게 처리되면 10이 나온다.
      values[0] = 8'd1;
      values[1] = 8'd2;
      values[2] = 8'd3;
      values[3] = 8'd4;
      rst       = 1'b1;
      @(negedge clk);
      assert (sum_out == 10'd0)
      else begin
         $error("TC4 FAIL : sum_out %0d during reset, expected 0", sum_out);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r14_unpacked_sum TC1-TC4 (reset, sum, max sum, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r14_unpacked_sum errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r14_unpacked_sum
