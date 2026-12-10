// XSim 종료·판정 동작 실험용 SystemVerilog TB (프로젝트 코드 아님, 스크래치 전용)
// +CASE=n 으로 한 경우만 실행한다. 판정 문구의 이름은 tb_xexp_sv이다.
`timescale 1ns / 1ps

module tb_xexp_sv;

   reg     clk     = 1'b0;
   integer case_id = 0;
   reg [7:0] mem [0:3];

`ifdef XEXP_SYNTAX_ERROR
   this is not systemverilog;
`endif

   // 12·13·15번만 클럭이 계속 돈다
   initial begin : clock_gen_proc
      if (!$value$plusargs("CASE=%d", case_id)) case_id = 1;
      if (case_id == 12 || case_id == 13 || case_id == 15)
         forever #5 clk = ~clk;
   end

   // 13번 : TB 내부 시간 초과 (시뮬레이션 시간 1 us), 프로젝트 TB처럼 TEST FAIL 출력 뒤 $finish
   initial begin : timeout_proc
      #1;
      if (case_id == 13) begin
         #1000;
         $display("TEST FAIL tb_xexp_sv case 13 : TB timeout 1 us");
         $finish;
      end
   end

   // 15번 : 동시 assertion 실패
   property never_high;
      @(posedge clk) disable iff (case_id != 15) 1'b0;
   endproperty
   a15_check : assert property (never_high);

   initial begin : stimulus_proc
      #10;
      case (case_id)
         1 : begin
            $display("TEST PASS tb_xexp_sv case 1 : $finish");
            $finish;
         end
         2 : begin
            $display("TEST PASS tb_xexp_sv case 2 : $stop");
            $stop;
         end
         3 : begin
            $fatal(1, "TC3 FAIL : expected 1 actual 0 ($fatal)");
            $display("TEST PASS tb_xexp_sv case 3 : after $fatal");
            $finish;
         end
         4 : begin
            $error("TC4 FAIL : expected 1 actual 0 ($error)");
            $display("TEST PASS tb_xexp_sv case 4 : after $error");
            $finish;
         end
         5 : begin
            $warning("case 5 : $warning");
            $display("TEST PASS tb_xexp_sv case 5 : after $warning");
            $finish;
         end
         6 : begin
            $info("case 6 : $info");
            $display("TEST PASS tb_xexp_sv case 6 : after $info");
            $finish;
         end
         7 : begin
            assert (case_id == 0);
            $display("TEST PASS tb_xexp_sv case 7 : after immediate assert without action");
            $finish;
         end
         8 : begin
            assert (case_id == 0) else $error("TC8 FAIL : expected 0 actual %0d", case_id);
            $display("TEST PASS tb_xexp_sv case 8 : after assert else $error");
            $finish;
         end
         9 : begin
            $display("TEST PASS tb_xexp_sv case 9 : $error after PASS");
            $error("TC9 FAIL : error after PASS");
            $finish;
         end
         10 : begin
            $display("case 10 : no verdict text");
            $finish;
         end
         11 : begin
            $display("TEST FAIL tb_xexp_sv case 11 : FAIL then PASS");
            $display("TEST PASS tb_xexp_sv case 11 : FAIL then PASS");
            $finish;
         end
         12 : begin
         end
         13 : begin
         end
         14 : begin
            $display("TEST PASS tb_xexp_sv case 14 : natural end");
         end
         15 : begin
            #50;
            $display("TEST PASS tb_xexp_sv case 15 : after concurrent assertion");
            $finish;
         end
         16 : begin
            $readmemh("no_such_file.mem", mem);
            $display("TEST PASS tb_xexp_sv case 16 : after missing readmemh file, mem[0] = %h", mem[0]);
            $finish;
         end
         17 : begin
            $display("TEST PASS tb_xexp_sv case 17 : $fatal after PASS");
            $fatal(1, "TC17 FAIL : fatal after PASS");
         end
         default : begin
            $display("unknown case %0d", case_id);
            $finish;
         end
      endcase
   end

endmodule


// 엘라보레이션 오류 실험 : 없는 모듈을 인스턴스
module tb_xexp_elab_sv;
   missing_module u_missing ();
   initial begin
      $display("TEST PASS tb_xexp_elab_sv");
      $finish;
   end
endmodule
