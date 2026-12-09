//------------------------------------------------------------
// rv32_immediate 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/cpu/rv32_immediate.sv (조합 논리)
// 확인 : 형식마다 즉시값의 가장 작은 값(음수)과 가장 큰 값, IMM_NONE은 0
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_immediate"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_immediate;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   imm_fmt_t    format;        // 즉시값 형식
   logic [31:0] instruction;   // 명령어

   // 읽는 선 (DUT 출력 → TB)
   logic [31:0] immediate;     // 32비트 즉시값


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_immediate 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_immediate dut (
      .instruction (instruction),
      .format      (format),
      .immediate   (immediate)
   );


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 형식과 명령어를 넣고 1 ns 뒤 즉시값을 기대값과 비교한다.
   task automatic check(imm_fmt_t form, logic [31:0] bits, expected);
      format = form;
      instruction = bits;
      #1;
      if (immediate !== expected) begin
         $fatal(1, "Immediate format=%0d insn=%h expected=%h got=%h",
                form, bits, expected, immediate);
      end
   endtask


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      check(IMM_NONE, '1, 0);                         // IMM_NONE : 명령어 비트가 모두 1이어도 0
      check(IMM_I, 32'h8000_0093, 32'hffff_f800);     // I : -2048
      check(IMM_I, 32'h7ff0_0093, 2047);              // I : 2047
      check(IMM_S, 32'hfe10_2e23, 32'hffff_fffc);     // S : -4
      check(IMM_S, 32'h7e10_2fa3, 2047);              // S : 2047
      check(IMM_B, 32'h8000_0063, 32'hffff_f000);     // B : -4096
      check(IMM_B, 32'h7e00_0fe3, 4094);              // B : 4094
      check(IMM_U, 32'hfedcb0b7, 32'hfedcb000);       // U : 위 20비트, 아래 12비트 0
      check(IMM_J, 32'h8000_006f, 32'hfff0_0000);     // J : -1,048,576
      check(IMM_J, 32'h7fff_f06f, 1048574);           // J : 1,048,574
      $display("PASS tb_immediate");
      $finish;
   end
endmodule
