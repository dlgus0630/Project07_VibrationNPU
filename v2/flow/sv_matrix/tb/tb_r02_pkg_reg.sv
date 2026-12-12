//------------------------------------------------------------
// r02_pkg_reg 모듈 단독 TB (SV 도구 호환 매트릭스 R02)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r02_pkg_reg.sv (패키지 v2/flow/sv_matrix/cases/r02_width_pkg.sv)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → data_out 0, at_limit 0
//        TC2 load '1', data_in 45 → data_out 45, at_limit 1
//        TC3 load '0', data_in 10으로 2클럭 → data_out 45 유지, at_limit 1
//        TC4 load '1', data_in 63 → data_out 63 (6비트 전체 1), at_limit 0
//        TC5 load '1', data_in 45인 채로 rst '1' 한 클럭 → data_out 0, at_limit 0 (리셋이 load보다 먼저)
// 근거 : v2/flow/sv_matrix/README.md 3절 R02
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r02_pkg_reg;

   timeunit 1ns;
   timeprecision 1ps;

   import r02_width_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 기다린 뒤 리셋 2클럭을 준다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 다음 하강 에지에서 읽는다.
   //          그 사이 상승 에지에 DUT가 data_out을 바꾸고, at_limit는 data_out을 따라 바로 바뀐다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic  clk     = 1'b0;        // 클럭
   logic  rst     = 1'b1;        // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic  load    = 1'b0;        // 저장 허용 ('1' = 상승 에지에 data_in 저장)
   data_t data_in = 6'd0;        // 저장할 값 (6비트)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   data_t data_out;              // 저장한 값 (6비트)
   logic  at_limit;              // data_out이 45일 때 '1'

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r02_pkg_reg 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r02_pkg_reg dut (
      .clk      (clk),
      .rst      (rst),
      .load     (load),
      .data_in  (data_in),
      .data_out (data_out),
      .at_limit (at_limit)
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
      // TC1 : 리셋 2클럭 → data_out 0, at_limit 0
      // rst는 0 ns부터 '1', load는 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (data_out == 6'd0)
      else begin
         $error("TC1 FAIL : data_out %0d after reset, expected 0", data_out);
         error_count++;
      end
      assert (at_limit == 1'b0)
      else begin
         $error("TC1 FAIL : at_limit %b after reset, expected 0", at_limit);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 저장과 한계값 표시 확인
      //------------------------------------------------------
      // TC2 : load '1', data_in 45 → data_out 45, at_limit 1
      // 45 = LIMIT_VALUE (패키지 상수)
      load    = 1'b1;
      data_in = 6'd45;
      @(negedge clk);
      assert (data_out == 6'd45)
      else begin
         $error("TC2 FAIL : data_out %0d, expected 45", data_out);
         error_count++;
      end
      assert (at_limit == 1'b1)
      else begin
         $error("TC2 FAIL : at_limit %b at data_out 45, expected 1", at_limit);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 유지 확인
      //------------------------------------------------------
      // TC3 : load '0', data_in 10으로 2클럭 → data_out 45 유지, at_limit 1
      // load가 무시되면 10이 나온다.
      load    = 1'b0;
      data_in = 6'd10;
      repeat (2) @(negedge clk);
      assert (data_out == 6'd45)
      else begin
         $error("TC3 FAIL : data_out %0d with load 0, expected 45 (hold)", data_out);
         error_count++;
      end
      assert (at_limit == 1'b1)
      else begin
         $error("TC3 FAIL : at_limit %b at data_out 45, expected 1", at_limit);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 6비트 전체 확인
      //------------------------------------------------------
      // TC4 : load '1', data_in 63 → data_out 63, at_limit 0
      // 63 = 6'b11_1111. 폭이 6비트보다 좁게 만들어지면 위쪽 비트가 빠져 63이 나오지 않는다.
      load    = 1'b1;
      data_in = 6'd63;
      @(negedge clk);
      assert (data_out == 6'd63)
      else begin
         $error("TC4 FAIL : data_out %0d, expected 63 (all 6 bits 1)", data_out);
         error_count++;
      end
      assert (at_limit == 1'b0)
      else begin
         $error("TC4 FAIL : at_limit %b at data_out 63, expected 0", at_limit);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 리셋 우선 확인
      //------------------------------------------------------
      // TC5 : load '1', data_in 45인 채로 rst '1' 한 클럭 → data_out 0, at_limit 0
      // 리셋 전 data_out은 TC4의 63이다. 리셋이 load보다 늦게 처리되면 45가 나온다.
      load    = 1'b1;
      data_in = 6'd45;
      rst     = 1'b1;
      @(negedge clk);
      assert (data_out == 6'd0)
      else begin
         $error("TC5 FAIL : data_out %0d during reset with load 1, expected 0", data_out);
         error_count++;
      end
      assert (at_limit == 1'b0)
      else begin
         $error("TC5 FAIL : at_limit %b during reset, expected 0", at_limit);
         error_count++;
      end
      rst  = 1'b0;
      load = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r02_pkg_reg TC1-TC5 (reset, load, hold, full width, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r02_pkg_reg errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r02_pkg_reg
