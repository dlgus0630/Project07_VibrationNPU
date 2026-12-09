//------------------------------------------------------------
// rv32_decoder 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/cpu/rv32_decoder.sv (조합 논리)
// 확인 : RV32I 명령 종류마다 kind·즉시값 형식·ALU 연산, 같은 opcode의 잘못된 funct3·funct7 → OP_ILLEGAL
//        OP_ILLEGAL이면 kind만 본다.
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_decoder"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_decoder;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic [31:0] instruction;   // 명령어

   // 읽는 선 (DUT 출력 → TB)
   op_kind_t    kind;          // 명령 종류
   imm_fmt_t    imm_format;    // 즉시값 형식
   alu_op_t     alu_op;        // ALU 연산


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_decoder 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_decoder dut (
      .instruction (instruction),
      .kind        (kind),
      .imm_format  (imm_format),
      .alu_op      (alu_op)
   );


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 명령어를 넣고 1 ns 뒤 비교한다. 형식·ALU 연산을 빼면 IMM_NONE·ALU_ADD를 기대한다.
   task automatic check(logic [31:0] bits, op_kind_t expected_kind,
                        imm_fmt_t expected_format = IMM_NONE, alu_op_t expected_alu = ALU_ADD);
      instruction = bits;
      #1;
      if (kind !== expected_kind ||
          (kind != OP_ILLEGAL && (imm_format !== expected_format || alu_op !== expected_alu))) begin
         $fatal(1, "Decode insn=%h kind=%0d format=%0d alu=%0d", bits, kind, imm_format, alu_op);
      end
   endtask


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      check(32'h0020_81b3, OP_ALU);                         // add  x3, x1, x2
      check(32'h4020_81b3, OP_ALU, IMM_NONE, ALU_SUB);      // sub  x3, x1, x2
      check(32'h4020_d193, OP_ALU, IMM_I, ALU_SRA);         // srai x3, x1, 2
      check(32'h0020_d193, OP_ALU, IMM_I, ALU_SRL);         // srli x3, x1, 2
      check(32'h0010_9193, OP_ALU, IMM_I, ALU_SLL);         // slli x3, x1, 1
      check(32'h4020_9193, OP_ILLEGAL);                     // slli인데 funct7 0x20
      check(32'h0220_8193, OP_ALU, IMM_I);                  // addi x3, x1, 0x22 (위 7비트는 즉시값)
      check(32'h0220_81b3, OP_ILLEGAL);                     // R형 funct7 0x01 (M 확장, 이 디코더 밖)
      check(32'h4020_91b3, OP_ILLEGAL);                     // sll인데 funct7 0x20
      check(32'h0000_00b7, OP_LUI, IMM_U);
      check(32'h0000_0097, OP_AUIPC, IMM_U);
      check(32'h0000_00ef, OP_JAL, IMM_J);
      check(32'h0000_0067, OP_JALR, IMM_I);
      check(32'h0000_1067, OP_ILLEGAL);                     // jalr funct3 1
      check(32'h0000_0063, OP_BRANCH, IMM_B);               // beq
      check(32'h0000_2063, OP_ILLEGAL);                     // 분기 funct3 2 (없는 조건)
      check(32'h0000_5003, OP_LOAD, IMM_I);                 // lhu
      check(32'h0000_6003, OP_ILLEGAL);                     // load funct3 6
      check(32'h0000_2023, OP_STORE, IMM_S);                // sw
      check(32'h0000_3023, OP_ILLEGAL);                     // store funct3 3
      check(32'h0ff0_000f, OP_FENCE);
      check(32'h0000_100f, OP_ILLEGAL);                     // MISC-MEM funct3 1
      check(32'h0000_0073, OP_ECALL);
      check(32'h0010_0073, OP_EBREAK);
      check(32'h0010_8073, OP_ILLEGAL);                     // ebreak인데 rs1 1
      check(32'hffff_ffff, OP_ILLEGAL);
      $display("PASS tb_decoder");
      $finish;
   end
endmodule
