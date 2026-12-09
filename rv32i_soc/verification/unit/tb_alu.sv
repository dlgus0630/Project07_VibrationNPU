//------------------------------------------------------------
// rv32_alu 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/cpu/rv32_alu.sv (조합 논리)
// 확인 : 연산마다 경계값 결과 (자리 넘침, 시프트 양은 rhs 아래 5비트, 산술·논리 시프트 차이)
//        비교 출력 equal·less_signed·less_unsigned (부호 있는·없는 비교가 다른 경우, 같은 값)
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_alu"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_alu;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   alu_op_t     op;              // 연산
   logic [31:0] lhs;             // 왼쪽 피연산자
   logic [31:0] rhs;             // 오른쪽 피연산자

   // 읽는 선 (DUT 출력 → TB)
   logic [31:0] result;          // 연산 결과
   logic        equal;           // lhs = rhs
   logic        less_signed;     // lhs < rhs (부호 있음)
   logic        less_unsigned;   // lhs < rhs (부호 없음)


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_alu 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_alu dut (
      .op            (op),
      .lhs           (lhs),
      .rhs           (rhs),
      .result        (result),
      .equal         (equal),
      .less_signed   (less_signed),
      .less_unsigned (less_unsigned)
   );


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 연산과 피연산자를 넣고 1 ns 뒤 result를 기대값과 비교한다. 비교 출력은 남겨 두어 다음 줄에서 본다.
   task automatic check(alu_op_t function_code, logic [31:0] a, b, expected);
      op = function_code;
      lhs = a;
      rhs = b;
      #1;
      if (result !== expected) begin
         $fatal(1, "ALU op=%0d a=%h b=%h expected=%h actual=%h",
                op, a, b, expected, result);
      end
   endtask


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      check(ALU_ADD, 32'hffff_ffff, 1, 0);                        // 자리 올림은 버림
      check(ALU_ADD, 32'h7fff_ffff, 1, 32'h8000_0000);            // 부호 넘침도 그대로 더함
      check(ALU_SUB, 0, 1, 32'hffff_ffff);
      check(ALU_SLL, 1, 63, 32'h8000_0000);                       // 시프트 양 63 → 아래 5비트 31
      check(ALU_SRL, 32'h8000_0000, 0, 32'h8000_0000);
      check(ALU_SRL, 32'h8000_0000, 31, 1);                       // 논리 시프트 : 0을 채움
      check(ALU_SRA, 32'h8000_0000, 63, 32'hffff_ffff);           // 산술 시프트 : 부호 비트를 채움
      check(ALU_SRA, 32'h7fff_ffff, 31, 0);
      check(ALU_SLT, 32'h8000_0000, 0, 1);                        // 부호 있음 : 음수 < 0
      // 같은 입력에서 부호 없는 비교는 0x8000_0000 > 0이다.
      if ({equal, less_signed, less_unsigned} !== 3'b010) begin
         $fatal(1, "Signed and unsigned comparisons must disagree");
      end
      check(ALU_SLTU, 32'h8000_0000, 0, 0);
      check(ALU_XOR, 32'hffff_0000, 32'hff00_ff00, 32'h00ff_ff00);
      check(ALU_OR, 32'hffff_0000, 32'hff00_ff00, 32'hffff_ff00);
      check(ALU_AND, 32'hffff_0000, 32'hff00_ff00, 32'hff00_0000);
      check(ALU_SLT, 32'h8000_0000, 32'h8000_0000, 0);            // 같은 값은 작지 않다
      if ({equal, less_signed, less_unsigned} !== 3'b100) begin
         $fatal(1, "Equal operands must not compare less");
      end
      $display("PASS tb_alu");
      $finish;
   end
endmodule
