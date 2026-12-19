//------------------------------------------------------------
// r09_unique_case 모듈 단독 TB (SV 도구 호환 매트릭스 R09)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r09_unique_case.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → unique_out 0, priority_out 0
//        TC2 sel 0 → 두 출력 모두 8'h11
//        TC3 sel 1 → 두 출력 모두 8'h22
//        TC4 sel 2 → 두 출력 모두 8'h33
//        TC5 sel 3 (맞는 항목 없음) → 두 출력 모두 8'h00
// TC5 근거 : IEEE 1800-2017 12.5.3 (unique-case, unique0-case, priority-case)
//        unique case와 priority case는 맞는 case 항목이 없으면 위반을 알리고(violation report)
//        어느 항목의 문장도 실행하지 않는다. 그래서 case 앞에서 넣은 8'h00이 남아야 한다.
//        시뮬레이터가 위반 메시지를 내는지, 합성 넷리스트가 8'h00을 내는지가 이 행에서 보는 도구 차이다.
// 근거 : v2/flow/sv_matrix/README.md 3절 R09
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r09_unique_case;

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
   //          그 사이 상승 에지 하나에 DUT가 입력을 받아 두 출력을 바꾼다 (한 클럭 지연).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk = 1'b0;       // 클럭
   logic       rst = 1'b1;       // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [1:0] sel = 2'd0;       // 값 선택 0 ~ 3

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0] unique_out;       // unique case로 고른 값
   logic [7:0] priority_out;     // priority case로 고른 값

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r09_unique_case 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r09_unique_case dut (
      .clk          (clk),
      .rst          (rst),
      .sel          (sel),
      .unique_out   (unique_out),
      .priority_out (priority_out)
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
      // TC1 : 리셋 2클럭 → unique_out 0, priority_out 0
      // rst는 0 ns부터 '1', sel은 0이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (unique_out == 8'h00)
      else begin
         $error("TC1 FAIL : unique_out %h after reset, expected 00", unique_out);
         error_count++;
      end
      assert (priority_out == 8'h00)
      else begin
         $error("TC1 FAIL : priority_out %h after reset, expected 00", priority_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : sel 0 확인
      //------------------------------------------------------
      // TC2 : sel 0 → 두 출력 모두 8'h11
      sel = 2'd0;
      @(negedge clk);
      assert (unique_out == 8'h11)
      else begin
         $error("TC2 FAIL : unique_out %h with sel 0, expected 11", unique_out);
         error_count++;
      end
      assert (priority_out == 8'h11)
      else begin
         $error("TC2 FAIL : priority_out %h with sel 0, expected 11", priority_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : sel 1 확인
      //------------------------------------------------------
      // TC3 : sel 1 → 두 출력 모두 8'h22
      sel = 2'd1;
      @(negedge clk);
      assert (unique_out == 8'h22)
      else begin
         $error("TC3 FAIL : unique_out %h with sel 1, expected 22", unique_out);
         error_count++;
      end
      assert (priority_out == 8'h22)
      else begin
         $error("TC3 FAIL : priority_out %h with sel 1, expected 22", priority_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : sel 2 확인
      //------------------------------------------------------
      // TC4 : sel 2 → 두 출력 모두 8'h33
      sel = 2'd2;
      @(negedge clk);
      assert (unique_out == 8'h33)
      else begin
         $error("TC4 FAIL : unique_out %h with sel 2, expected 33", unique_out);
         error_count++;
      end
      assert (priority_out == 8'h33)
      else begin
         $error("TC4 FAIL : priority_out %h with sel 2, expected 33", priority_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 맞는 항목이 없는 값 확인
      //------------------------------------------------------
      // TC5 : sel 3 → 두 출력 모두 8'h00
      // 맞는 항목이 없으므로 case 앞에서 넣은 8'h00이 남는다 (머리 주석의 TC5 근거).
      // 리셋 전 출력은 TC4의 8'h33이다. 합성 도구가 sel 3을 다른 항목과 합치면 11·22·33 가운데 하나가 나온다.
      sel = 2'd3;
      @(negedge clk);
      assert (unique_out == 8'h00)
      else begin
         $error("TC5 FAIL : unique_out %h with sel 3 (no matching item), expected 00", unique_out);
         error_count++;
      end
      assert (priority_out == 8'h00)
      else begin
         $error("TC5 FAIL : priority_out %h with sel 3 (no matching item), expected 00", priority_out);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r09_unique_case TC1-TC5 (reset, sel 0, sel 1, sel 2, sel 3 no match)");
      end
      else begin
         $display("TEST FAIL tb_r09_unique_case errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r09_unique_case
