//------------------------------------------------------------
// r06_delay_line 모듈 단독 TB (SV 도구 호환 매트릭스 R06)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r06_delay_line.sv, 기본 parameter (WIDTH 8, DEPTH 5, tap_sel 3비트)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → out_data 0
//        TC2 in_data 11, 22, 33, 44, 55를 한 클럭씩 → out_data 8'h11 (5단 지연)
//        TC3 tap_sel 0 → tap_data 8'h55 (가장 새 값)
//        TC4 tap_sel 4 → tap_data 8'h11 (가장 오래된 값, out_data와 같음)
//        TC5 tap_sel 2 → tap_data 8'h33
//        TC6 rst '1' 한 클럭 (in_data 66) → out_data 0, tap_data 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R06
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r06_delay_line;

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

   // COMB_SETTLE : tap_data는 조합 출력이다. TC3 ~ TC5는 같은 저장 값에서 tap_sel만 바꿔 읽어야 하므로
   //               하강 에지 뒤 tap_sel을 바꾸고 1 ns 기다려 읽는다. 세 번 합쳐 3 ns라 다음 상승 에지(5 ns 뒤) 전이다.
   localparam realtime COMB_SETTLE = 1ns;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 다음 하강 에지에서 읽는다 (TC3 ~ TC5만 위의 COMB_SETTLE).
   //          그 사이 상승 에지마다 DUT가 지연선을 한 단씩 민다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk     = 1'b0;   // 클럭
   logic       rst     = 1'b1;   // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [7:0] in_data = 8'h00;  // 입력 데이터 (WIDTH 8)
   logic [2:0] tap_sel = 3'd0;   // 읽을 단 번호 ($clog2(5) = 3비트)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0] out_data;         // 마지막 단 (5클럭 지연)
   logic [7:0] tap_data;         // tap_sel 단

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스 (기본 parameter : WIDTH 8, DEPTH 5)
   // 왼쪽 = r06_delay_line 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r06_delay_line dut (
      .clk      (clk),
      .rst      (rst),
      .in_data  (in_data),
      .tap_sel  (tap_sel),
      .out_data (out_data),
      .tap_data (tap_data)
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
      // TC1 : 리셋 2클럭 → out_data 0
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (out_data == 8'h00)
      else begin
         $error("TC1 FAIL : out_data %h after reset, expected 00", out_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 5단 지연 확인
      //------------------------------------------------------
      // TC2 : in_data 11, 22, 33, 44, 55를 한 클럭씩 넣은 뒤 → out_data 8'h11
      // 다섯 번째 상승 에지 뒤 단의 값 : [0] 55, [1] 44, [2] 33, [3] 22, [4] 11
      in_data = 8'h11;
      @(negedge clk);
      in_data = 8'h22;
      @(negedge clk);
      in_data = 8'h33;
      @(negedge clk);
      in_data = 8'h44;
      @(negedge clk);
      in_data = 8'h55;
      @(negedge clk);
      assert (out_data == 8'h11)
      else begin
         $error("TC2 FAIL : out_data %h after 5 clocks, expected 11", out_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : tap 0 확인
      //------------------------------------------------------
      // TC3 : tap_sel 0 → tap_data 8'h55 (가장 새 값). 단의 값은 TC2 그대로다.
      tap_sel = 3'd0;
      #(COMB_SETTLE);
      assert (tap_data == 8'h55)
      else begin
         $error("TC3 FAIL : tap_data %h with tap_sel 0, expected 55", tap_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : tap 4 확인
      //------------------------------------------------------
      // TC4 : tap_sel 4 → tap_data 8'h11 (가장 오래된 값, out_data와 같음)
      // tap_sel이 2비트로 만들어지면 4가 0으로 잘려 55가 나온다.
      tap_sel = 3'd4;
      #(COMB_SETTLE);
      assert (tap_data == 8'h11)
      else begin
         $error("TC4 FAIL : tap_data %h with tap_sel 4, expected 11", tap_data);
         error_count++;
      end
      assert (tap_data == out_data)
      else begin
         $error("TC4 FAIL : tap_data %h with tap_sel 4, expected out_data %h", tap_data, out_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : tap 2 확인
      //------------------------------------------------------
      // TC5 : tap_sel 2 → tap_data 8'h33
      tap_sel = 3'd2;
      #(COMB_SETTLE);
      assert (tap_data == 8'h33)
      else begin
         $error("TC5 FAIL : tap_data %h with tap_sel 2, expected 33", tap_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 리셋 우선 확인
      //------------------------------------------------------
      // TC6 : 다음 하강 에지에서 rst '1', in_data 66으로 한 클럭 → out_data 0, tap_data(tap_sel 2) 0
      // 다음 하강 에지까지 상승 에지 하나가 지나 단의 값은 [0] 55, [1] 55, [2] 44, [3] 33, [4] 22다.
      // 리셋이 무시되면 out_data 33, tap_data 55가 나온다.
      @(negedge clk);
      in_data = 8'h66;
      rst     = 1'b1;
      @(negedge clk);
      assert (out_data == 8'h00)
      else begin
         $error("TC6 FAIL : out_data %h during reset, expected 00", out_data);
         error_count++;
      end
      assert (tap_data == 8'h00)
      else begin
         $error("TC6 FAIL : tap_data %h with tap_sel 2 during reset, expected 00", tap_data);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r06_delay_line TC1-TC6 (reset, 5-stage delay, tap 0, tap 4, tap 2, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r06_delay_line errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r06_delay_line
