// sim_runner.py 자체 시험용 SystemVerilog TB (판정 규칙 작성에 쓰지 않은 새 사례)
// +CASE=n 으로 경우를 고른다. 판정 문구의 이름은 tb_selftest_sv이다.
`timescale 1ns / 1ps

module tb_selftest_sv;

   integer   case_id = 0;
   reg [7:0] table_mem [0:3];

   // 24번 : $finish 뒤 final 블록에서 $error
   final begin
      if (case_id == 24) $error("TC24 FAIL : error in final block after $finish");
   end

   // 25번 : PASS 뒤 다른 initial에서 나중 시각에 $fatal
   initial begin : late_monitor_proc
      #1;
      if (case_id == 25) begin
         #20;
         $fatal(1, "TC25 FAIL : late monitor fatal 10 ns after PASS");
      end
   end

   initial begin : stimulus_proc
      if (!$value$plusargs("CASE=%d", case_id)) case_id = 21;
      #10;
      case (case_id)
         21 : begin
            $display("TEST PASS tb_selftest_sv case 21 : control");
            $finish;
         end
         22 : begin
            $readmemh("few_words.mem", table_mem);
            $display("TEST PASS tb_selftest_sv case 22 : after short readmemh file, table_mem[3] = %h", table_mem[3]);
            $finish;
         end
         23 : begin
            $readmemh("bad_chars.mem", table_mem);
            $display("TEST PASS tb_selftest_sv case 23 : after bad readmemh file, table_mem[1] = %h", table_mem[1]);
            $finish;
         end
         24 : begin
            $display("TEST PASS tb_selftest_sv case 24 : before final block");
            $finish;
         end
         25 : begin
            $display("TEST PASS tb_selftest_sv case 25 : PASS before late monitor");
            #30;
            $finish;
         end
         26 : begin
            $display("Error: case 26 prints a line that only looks like a simulator error");
            $display("TEST PASS tb_selftest_sv case 26 : after look-alike line");
            $finish;
         end
         27 : begin
            $write("TEST PASS tb_selftest_sv case 27 : PASS without newline");
            $finish;
         end
         default : begin
            $display("unknown case %0d", case_id);
            $finish;
         end
      endcase
   end

endmodule


// 컴파일 오류 자체 시험은 SELFTEST_COMPILE_ERROR를 정의해 이 모듈을 닫지 않는다.
module tb_selftest_elab_sv;
   initial begin
      $display("TEST PASS tb_selftest_elab_sv");
      $finish;
   end
`ifndef SELFTEST_COMPILE_ERROR
endmodule
`endif
