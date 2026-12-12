//------------------------------------------------------------
// r10_fill 모듈 단독 TB (SV 도구 호환 매트릭스 R10)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r10_fill.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → mask_out 12'h000, pick_out 8'h00
//        TC2 set_all '1' 한 클럭 → mask_out 12'hFFF ('1이 12비트 전체를 채움)
//        TC3 set_all '0'으로 2클럭 → mask_out 12'hFFF 유지
//        TC4 rst '1' 한 클럭 → mask_out 12'h000 ('0)
//        TC5 sel 0 → pick_out 8'h11, 이어서 sel 1 → 8'h22, sel 2 → 8'h33
//        TC6 sel 3 ('x 갈래) → 판정하지 않고 pick_out 값을 INFO 줄로 찍는다
// TC6은 'x 대입의 도구별 값을 기록만 한다. TEST PASS·FAIL은 TC1 ~ TC5로만 정한다.
// 근거 : v2/flow/sv_matrix/README.md 3절 R10, IEEE 1800-2017 5.7.1 (크기 없는 '0 · '1 · 'x는 대입 대상의 폭만큼 채움)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r10_fill;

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
   //          그 사이 상승 에지 하나에 DUT가 입력을 받아 출력을 바꾼다 (한 클럭 지연).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic        clk     = 1'b0;  // 클럭
   logic        rst     = 1'b1;  // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic        set_all = 1'b0;  // '1' = mask_out을 모두 1로
   logic [1:0]  sel     = 2'd0;  // pick_out 값 선택 0 ~ 3

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [11:0] mask_out;        // 12비트 마스크
   logic [7:0]  pick_out;        // 고른 값

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r10_fill 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r10_fill dut (
      .clk      (clk),
      .rst      (rst),
      .set_all  (set_all),
      .sel      (sel),
      .mask_out (mask_out),
      .pick_out (pick_out)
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
      // TC1 : 리셋 2클럭 → mask_out 12'h000, pick_out 8'h00
      // rst는 0 ns부터 '1', set_all은 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (mask_out == 12'h000)
      else begin
         $error("TC1 FAIL : mask_out %h after reset, expected 000", mask_out);
         error_count++;
      end
      assert (pick_out == 8'h00)
      else begin
         $error("TC1 FAIL : pick_out %h after reset, expected 00", pick_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : '1 채움 확인
      //------------------------------------------------------
      // TC2 : set_all '1' 한 클럭 → mask_out 12'hFFF
      // '1이 1'b1로 처리되어 0을 붙여 늘리면 12'h001이 나온다.
      set_all = 1'b1;
      @(negedge clk);
      assert (mask_out == 12'hFFF)
      else begin
         $error("TC2 FAIL : mask_out %h after set_all, expected FFF", mask_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 유지 확인
      //------------------------------------------------------
      // TC3 : set_all '0'으로 2클럭 → mask_out 12'hFFF 유지
      set_all = 1'b0;
      repeat (2) @(negedge clk);
      assert (mask_out == 12'hFFF)
      else begin
         $error("TC3 FAIL : mask_out %h with set_all 0, expected FFF (hold)", mask_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : '0 채움 확인
      //------------------------------------------------------
      // TC4 : rst '1' 한 클럭 → mask_out 12'h000
      // 리셋 전 mask_out은 12'hFFF다.
      set_all = 1'b0;
      rst     = 1'b1;
      @(negedge clk);
      assert (mask_out == 12'h000)
      else begin
         $error("TC4 FAIL : mask_out %h during reset, expected 000", mask_out);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // TC5 : 값 선택 확인
      //------------------------------------------------------
      // TC5 : sel 0 → pick_out 8'h11, 이어서 sel 1 → 8'h22, sel 2 → 8'h33
      sel = 2'd0;
      @(negedge clk);
      assert (pick_out == 8'h11)
      else begin
         $error("TC5 FAIL : pick_out %h with sel 0, expected 11", pick_out);
         error_count++;
      end
      sel = 2'd1;
      @(negedge clk);
      assert (pick_out == 8'h22)
      else begin
         $error("TC5 FAIL : pick_out %h with sel 1, expected 22", pick_out);
         error_count++;
      end
      sel = 2'd2;
      @(negedge clk);
      assert (pick_out == 8'h33)
      else begin
         $error("TC5 FAIL : pick_out %h with sel 2, expected 33", pick_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 'x 갈래 값 기록 (판정 없음)
      //------------------------------------------------------
      // TC6 : sel 3 한 클럭 → pick_out 값을 INFO 줄로 찍는다
      // RTL 시뮬레이션은 x가 보일 수 있고, 넷리스트는 합성 도구가 고른 값이 보인다.
      sel = 2'd3;
      @(negedge clk);
      $display("INFO TC6 pick_out %h (sel 3, 'x branch)", pick_out);

      //------------------------------------------------------
      // 결과 출력과 끝 : TC1 ~ TC5에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r10_fill TC1-TC5 (reset, fill ones, hold, fill zeros, select), TC6 recorded only");
      end
      else begin
         $display("TEST FAIL tb_r10_fill errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r10_fill
