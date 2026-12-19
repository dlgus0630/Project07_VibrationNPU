//------------------------------------------------------------
// r03_enum_fsm 모듈 단독 TB (SV 도구 호환 매트릭스 R03)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r03_enum_fsm.sv (패키지 v2/flow/sv_matrix/cases/r03_fsm_pkg.sv)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        상태는 enum 이름이 아니라 state_code의 비트 값으로 확인한다 (ST_IDLE 00, ST_RUN 01, ST_DONE 10).
//        합성 도구가 상태 인코딩을 바꿔도 출력 값은 이 값이어야 하므로 패키지를 import하지 않는다.
// 확인 : TC1 리셋 2클럭 → state_code 00 (ST_IDLE), busy 0
//        TC2 start 없이 2클럭 → state_code 00 유지
//        TC3 start '1' 한 클럭 → state_code 01 (ST_RUN), busy 1
//        TC4 ST_RUN에서 stop 없이 2클럭 → state_code 01 유지
//        TC5 stop '1' 한 클럭 → state_code 10 (ST_DONE), busy 0
//        TC6 한 클럭 뒤 → state_code 00 (ST_IDLE)
//        TC7 ST_RUN 중 rst '1' 한 클럭 → state_code 00 (ST_IDLE), busy 0
// 근거 : v2/flow/sv_matrix/README.md 3절 R03
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r03_enum_fsm;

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
   //          그 사이 상승 에지에 DUT가 상태를 바꾸고, state_code와 busy는 상태를 따라 바로 바뀐다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk   = 1'b0;     // 클럭
   logic       rst   = 1'b1;     // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic       start = 1'b0;     // 시작 ('1' = ST_IDLE에서 ST_RUN으로)
   logic       stop  = 1'b0;     // 멈춤 ('1' = ST_RUN에서 ST_DONE으로)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [1:0] state_code;       // 지금 상태의 값 (ST_IDLE 00, ST_RUN 01, ST_DONE 10)
   logic       busy;             // ST_RUN일 때 '1'

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r03_enum_fsm 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r03_enum_fsm dut (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .stop       (stop),
      .state_code (state_code),
      .busy       (busy)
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
      // TC1 : 리셋 2클럭 → state_code 00 (ST_IDLE), busy 0
      // rst는 0 ns부터 '1', start·stop은 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (state_code == 2'b00)
      else begin
         $error("TC1 FAIL : state_code %b after reset, expected 00 (ST_IDLE)", state_code);
         error_count++;
      end
      assert (busy == 1'b0)
      else begin
         $error("TC1 FAIL : busy %b after reset, expected 0", busy);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : ST_IDLE 유지 확인
      //------------------------------------------------------
      // TC2 : start '0', stop '0'으로 2클럭 → state_code 00 유지
      // start 없이 ST_RUN으로 가면 01이 나온다.
      start = 1'b0;
      stop  = 1'b0;
      repeat (2) @(negedge clk);
      assert (state_code == 2'b00)
      else begin
         $error("TC2 FAIL : state_code %b without start, expected 00 (ST_IDLE hold)", state_code);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : ST_IDLE → ST_RUN 확인
      //------------------------------------------------------
      // TC3 : start '1' 한 클럭 → state_code 01 (ST_RUN), busy 1
      start = 1'b1;
      stop  = 1'b0;
      @(negedge clk);
      assert (state_code == 2'b01)
      else begin
         $error("TC3 FAIL : state_code %b after start, expected 01 (ST_RUN)", state_code);
         error_count++;
      end
      assert (busy == 1'b1)
      else begin
         $error("TC3 FAIL : busy %b in ST_RUN, expected 1", busy);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : ST_RUN 유지 확인
      //------------------------------------------------------
      // TC4 : start '0', stop '0'으로 2클럭 → state_code 01 유지
      // stop 없이 ST_DONE으로 가면 10이나 00이 나온다.
      start = 1'b0;
      stop  = 1'b0;
      repeat (2) @(negedge clk);
      assert (state_code == 2'b01)
      else begin
         $error("TC4 FAIL : state_code %b without stop, expected 01 (ST_RUN hold)", state_code);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : ST_RUN → ST_DONE 확인
      //------------------------------------------------------
      // TC5 : stop '1' 한 클럭 → state_code 10 (ST_DONE), busy 0
      start = 1'b0;
      stop  = 1'b1;
      @(negedge clk);
      assert (state_code == 2'b10)
      else begin
         $error("TC5 FAIL : state_code %b after stop, expected 10 (ST_DONE)", state_code);
         error_count++;
      end
      assert (busy == 1'b0)
      else begin
         $error("TC5 FAIL : busy %b in ST_DONE, expected 0", busy);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : ST_DONE → ST_IDLE 확인
      //------------------------------------------------------
      // TC6 : start '0', stop '0'으로 한 클럭 → state_code 00 (ST_IDLE)
      // ST_DONE은 입력과 관계없이 다음 클럭에 ST_IDLE로 간다.
      start = 1'b0;
      stop  = 1'b0;
      @(negedge clk);
      assert (state_code == 2'b00)
      else begin
         $error("TC6 FAIL : state_code %b one clock after ST_DONE, expected 00 (ST_IDLE)", state_code);
         error_count++;
      end

      //------------------------------------------------------
      // TC7 : 리셋 우선 확인
      //------------------------------------------------------
      // TC7 : ST_RUN 중 rst '1' 한 클럭 → state_code 00 (ST_IDLE), busy 0
      // 먼저 start '1' 한 클럭으로 ST_RUN에 들어간 것을 확인한다.
      start = 1'b1;
      stop  = 1'b0;
      @(negedge clk);
      assert (state_code == 2'b01)
      else begin
         $error("TC7 FAIL : state_code %b before reset, expected 01 (ST_RUN)", state_code);
         error_count++;
      end
      // ST_RUN에서 start·stop '0'이면 유지이므로, 리셋이 무시되면 01이 나온다.
      start = 1'b0;
      stop  = 1'b0;
      rst   = 1'b1;
      @(negedge clk);
      assert (state_code == 2'b00)
      else begin
         $error("TC7 FAIL : state_code %b during reset in ST_RUN, expected 00 (ST_IDLE)", state_code);
         error_count++;
      end
      assert (busy == 1'b0)
      else begin
         $error("TC7 FAIL : busy %b during reset, expected 0", busy);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r03_enum_fsm TC1-TC7 (reset, idle hold, start, run hold, stop, done to idle, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r03_enum_fsm errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r03_enum_fsm
