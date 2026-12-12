//------------------------------------------------------------
// r11_counter_formal 모듈 단독 TB (SV 도구 호환 매트릭스 R11)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r11_counter_formal.sv
//        tb_r01_counter.sv와 같은 TC1 ~ TC6이고 DUT 이름만 바꾼 사본이다.
//        FORMAL을 정의하지 않으므로 DUT의 형식 검증 구역은 빠진다.
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → count 0, at_max 0
//        TC2 enable '1' 3클럭 → count 3, at_max 0
//        TC3 enable '0' 2클럭 → count 3 유지
//        TC4 enable '1' 12클럭 → count 15, at_max 1
//        TC5 enable '1' 한 클럭 더 → count 0 (15 다음 0으로 돌아감), at_max 0
//        TC6 enable '1'인 채로 rst '1' 한 클럭 → count 0 (리셋이 enable보다 먼저)
// 근거 : v2/flow/sv_matrix/README.md 3절 R11
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r11_counter_formal;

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
   //          그 사이 상승 에지마다 DUT가 count를 바꾸고, at_max는 count를 따라 바로 바뀐다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk    = 1'b0;    // 클럭
   logic       rst    = 1'b1;    // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic       enable = 1'b0;    // 세기 허용 ('1' = 상승 에지마다 1 증가)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [3:0] count;            // 카운터 값 0 ~ 15
   logic       at_max;           // count가 15일 때 '1'

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r11_counter_formal 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r11_counter_formal dut (
      .clk    (clk),
      .rst    (rst),
      .enable (enable),
      .count  (count),
      .at_max (at_max)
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
      // TC1 : 리셋 2클럭 → count 0, at_max 0
      // rst는 0 ns부터 '1', enable은 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (count == 4'd0)
      else begin
         $error("TC1 FAIL : count %0d after reset, expected 0", count);
         error_count++;
      end
      assert (at_max == 1'b0)
      else begin
         $error("TC1 FAIL : at_max %b after reset, expected 0", at_max);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 세기 확인
      //------------------------------------------------------
      // TC2 : enable '1' 3클럭 → count 3, at_max 0
      // 상승 에지 3개에서 0 → 1 → 2 → 3
      enable = 1'b1;
      repeat (3) @(negedge clk);
      assert (count == 4'd3)
      else begin
         $error("TC2 FAIL : count %0d, expected 3", count);
         error_count++;
      end
      assert (at_max == 1'b0)
      else begin
         $error("TC2 FAIL : at_max %b at count 3, expected 0", at_max);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 유지 확인
      //------------------------------------------------------
      // TC3 : enable '0' 2클럭 → count 3 유지
      // enable이 무시되면 5가 나온다.
      enable = 1'b0;
      repeat (2) @(negedge clk);
      assert (count == 4'd3)
      else begin
         $error("TC3 FAIL : count %0d with enable 0, expected 3 (hold)", count);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 최댓값 표시 확인
      //------------------------------------------------------
      // TC4 : enable '1' 12클럭 → count 15, at_max 1
      // 3에서 상승 에지 12개를 세면 3 + 12 = 15
      enable = 1'b1;
      repeat (12) @(negedge clk);
      assert (count == 4'd15)
      else begin
         $error("TC4 FAIL : count %0d, expected 15", count);
         error_count++;
      end
      assert (at_max == 1'b1)
      else begin
         $error("TC4 FAIL : at_max %b at count 15, expected 1", at_max);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 되돌아감 확인
      //------------------------------------------------------
      // TC5 : enable '1' 한 클럭 더 → count 0, at_max 0
      // 4비트 넘침을 버려 15 다음은 0이다. 넘침을 버리지 않는 회로는 여기서 틀린다.
      enable = 1'b1;
      @(negedge clk);
      assert (count == 4'd0)
      else begin
         $error("TC5 FAIL : count %0d after 15, expected 0 (wrap)", count);
         error_count++;
      end
      assert (at_max == 1'b0)
      else begin
         $error("TC5 FAIL : at_max %b at count 0, expected 0", at_max);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 리셋 우선 확인
      //------------------------------------------------------
      // TC6 : enable '1'인 채로 rst '1' 한 클럭 → count 0
      // 리셋 전 count는 TC5의 0이다. 리셋이 enable보다 늦게 처리되면 1이 나온다.
      enable = 1'b1;
      rst    = 1'b1;
      @(negedge clk);
      assert (count == 4'd0)
      else begin
         $error("TC6 FAIL : count %0d during reset with enable 1, expected 0", count);
         error_count++;
      end
      rst    = 1'b0;
      enable = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r11_counter_formal TC1-TC6 (reset, count, hold, at_max, wrap, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r11_counter_formal errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r11_counter_formal
