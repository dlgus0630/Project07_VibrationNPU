//------------------------------------------------------------
// r08_iface_top 모듈 단독 TB (SV 도구 호환 매트릭스 R08)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r08_iface_top.sv
//        (인터페이스 r08_link_if.sv, 하위 모듈 r08_sender.sv·r08_receiver.sv)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        DUT 포트는 1차원 벡터라 TB는 인터페이스를 쓰지 않는다.
// 확인 : TC1 리셋 2클럭 → out_data 0, out_valid 0
//        TC2 in_data 8'h10, in_valid 1 → 두 클럭 뒤 out_data 8'h11, out_valid 1
//        TC3 in_valid 0 → 두 클럭 뒤 out_valid 0
//        TC4 in_data 8'hFF, in_valid 1 → 두 클럭 뒤 out_data 8'h00 (넘침 버림), out_valid 1
//        TC5 in_data 8'h10, in_valid 1인 채로 rst '1' 한 클럭 → out_data 0, out_valid 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R08
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r08_iface_top;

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

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 두 번째 하강 에지에서 읽는다.
   //          그 사이 상승 에지 두 개에 보내는 쪽과 받는 쪽이 한 클럭씩 옮긴다 (두 클럭 지연).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk      = 1'b0;  // 클럭
   logic       rst      = 1'b1;  // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [7:0] in_data  = 8'h00; // 입력 데이터
   logic       in_valid = 1'b0;  // in_data가 유효할 때 '1'

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0] out_data;         // in_data + 1 (두 클럭 뒤)
   logic       out_valid;        // in_valid (두 클럭 뒤)

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r08_iface_top 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r08_iface_top dut (
      .clk       (clk),
      .rst       (rst),
      .in_data   (in_data),
      .in_valid  (in_valid),
      .out_data  (out_data),
      .out_valid (out_valid)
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
      // TC1 : 리셋 2클럭 → out_data 0, out_valid 0
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (out_data == 8'h00)
      else begin
         $error("TC1 FAIL : out_data %h after reset, expected 00", out_data);
         error_count++;
      end
      assert (out_valid == 1'b0)
      else begin
         $error("TC1 FAIL : out_valid %b after reset, expected 0", out_valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 인터페이스를 거친 전달 확인
      //------------------------------------------------------
      // TC2 : in_data 8'h10, in_valid 1 → 두 클럭 뒤 out_data 8'h11, out_valid 1
      in_data  = 8'h10;
      in_valid = 1'b1;
      repeat (2) @(negedge clk);
      assert (out_data == 8'h11)
      else begin
         $error("TC2 FAIL : out_data %h, expected 11", out_data);
         error_count++;
      end
      assert (out_valid == 1'b1)
      else begin
         $error("TC2 FAIL : out_valid %b, expected 1", out_valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : valid 전달 확인
      //------------------------------------------------------
      // TC3 : in_valid 0 → 두 클럭 뒤 out_valid 0 (in_data는 8'h10 그대로)
      in_data  = 8'h10;
      in_valid = 1'b0;
      repeat (2) @(negedge clk);
      assert (out_valid == 1'b0)
      else begin
         $error("TC3 FAIL : out_valid %b, expected 0", out_valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : data 넘침 확인
      //------------------------------------------------------
      // TC4 : in_data 8'hFF, in_valid 1 → 두 클럭 뒤 out_data 8'h00, out_valid 1
      // FF + 1 = 100에서 9번째 비트를 버려 00
      in_data  = 8'hFF;
      in_valid = 1'b1;
      repeat (2) @(negedge clk);
      assert (out_data == 8'h00)
      else begin
         $error("TC4 FAIL : out_data %h, expected 00 (overflow dropped)", out_data);
         error_count++;
      end
      assert (out_valid == 1'b1)
      else begin
         $error("TC4 FAIL : out_valid %b, expected 1", out_valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 리셋 우선 확인
      //------------------------------------------------------
      // TC5 : in_data 8'h10, in_valid 1인 채로 rst '1' 한 클럭 → out_data 0, out_valid 0
      // 리셋 전 출력은 TC4의 data 00, valid 1이다. 받는 쪽이 리셋을 늦게 처리하면 valid 1이 남는다.
      in_data  = 8'h10;
      in_valid = 1'b1;
      rst      = 1'b1;
      @(negedge clk);
      assert (out_data == 8'h00)
      else begin
         $error("TC5 FAIL : out_data %h during reset, expected 00", out_data);
         error_count++;
      end
      assert (out_valid == 1'b0)
      else begin
         $error("TC5 FAIL : out_valid %b during reset, expected 0", out_valid);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r08_iface_top TC1-TC5 (reset, pass through, valid, overflow, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r08_iface_top errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r08_iface_top
