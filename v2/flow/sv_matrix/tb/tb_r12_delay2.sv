//------------------------------------------------------------
// r12_delay2 모듈 단독 TB (SV 도구 호환 매트릭스 R12)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r12_delay2.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        FORMAL을 정의하지 않으므로 DUT의 형식 검증 구역은 빠진다.
// 확인 : TC1 리셋 2클럭 → ack 0
//        TC2 req 한 클럭 펄스 → 1클럭 뒤 ack 0, 2클럭 뒤 ack 1, 3클럭 뒤 ack 0
//        TC3 req '1' 3클럭 유지 → ack가 2클럭 늦게 3클럭 유지 (1 ~ 5클럭 뒤 0, 1, 1, 1, 0)
//        TC4 ack '1'이 된 뒤 req '1'인 채로 rst '1' 한 클럭 → ack 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R12
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r12_delay2;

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
   //          req가 ack에 닿기까지 상승 에지 두 개가 필요하다 (req → req_d1 → ack).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic clk = 1'b0;             // 클럭
   logic rst = 1'b1;             // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic req = 1'b0;             // 요청

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic ack;                    // req를 2클럭 늦춘 값

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r12_delay2 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r12_delay2 dut (
      .clk (clk),
      .rst (rst),
      .req (req),
      .ack (ack)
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
      // TC1 : 리셋 2클럭 → ack 0
      // rst는 0 ns부터 '1', req는 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (ack == 1'b0)
      else begin
         $error("TC1 FAIL : ack %b after reset, expected 0", ack);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 한 클럭 펄스 지연 확인
      //------------------------------------------------------
      // TC2 : req를 한 클럭만 '1'로 → 1클럭 뒤 ack 0, 2클럭 뒤 ack 1, 3클럭 뒤 ack 0
      // 지연이 1클럭이면 1클럭 뒤에 1이 나오고, 3클럭이면 2클럭 뒤에 0이 나온다.
      req = 1'b1;
      @(negedge clk);
      assert (ack == 1'b0)
      else begin
         $error("TC2 FAIL : ack %b 1 clock after req pulse, expected 0", ack);
         error_count++;
      end
      req = 1'b0;
      @(negedge clk);
      assert (ack == 1'b1)
      else begin
         $error("TC2 FAIL : ack %b 2 clocks after req pulse, expected 1", ack);
         error_count++;
      end
      @(negedge clk);
      assert (ack == 1'b0)
      else begin
         $error("TC2 FAIL : ack %b 3 clocks after req pulse, expected 0", ack);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 유지 지연 확인
      //------------------------------------------------------
      // TC3 : req '1' 3클럭 유지 → 1 ~ 5클럭 뒤 ack 0, 1, 1, 1, 0
      // req를 3클럭 동안 '1'로 둔 뒤 '0'으로 내린다. ack는 2클럭 늦게 같은 길이로 '1'이다.
      req = 1'b1;
      @(negedge clk);
      assert (ack == 1'b0)
      else begin
         $error("TC3 FAIL : ack %b 1 clock after req rise, expected 0", ack);
         error_count++;
      end
      @(negedge clk);
      assert (ack == 1'b1)
      else begin
         $error("TC3 FAIL : ack %b 2 clocks after req rise, expected 1", ack);
         error_count++;
      end
      @(negedge clk);
      assert (ack == 1'b1)
      else begin
         $error("TC3 FAIL : ack %b 3 clocks after req rise, expected 1", ack);
         error_count++;
      end
      req = 1'b0;
      @(negedge clk);
      assert (ack == 1'b1)
      else begin
         $error("TC3 FAIL : ack %b 4 clocks after req rise, expected 1", ack);
         error_count++;
      end
      @(negedge clk);
      assert (ack == 1'b0)
      else begin
         $error("TC3 FAIL : ack %b 5 clocks after req rise, expected 0", ack);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 리셋 우선 확인
      //------------------------------------------------------
      // TC4 : 준비로 req '1' 2클럭 → ack 1을 먼저 확인한다.
      //       그 다음 req '1'인 채로 rst '1' 한 클럭 → ack 0
      // 리셋이 무시되면 ack는 1로 남는다.
      req = 1'b1;
      repeat (2) @(negedge clk);
      assert (ack == 1'b1)
      else begin
         $error("TC4 FAIL : ack %b before reset, expected 1 (setup)", ack);
         error_count++;
      end
      rst = 1'b1;
      @(negedge clk);
      assert (ack == 1'b0)
      else begin
         $error("TC4 FAIL : ack %b during reset with req 1, expected 0", ack);
         error_count++;
      end
      rst = 1'b0;
      req = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r12_delay2 TC1-TC4 (reset, pulse delay, held delay, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r12_delay2 errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r12_delay2
