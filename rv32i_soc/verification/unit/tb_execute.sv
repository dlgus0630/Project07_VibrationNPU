//------------------------------------------------------------
// rv32_execute 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/pipeline/rv32_execute.sv (조합 논리)
// 확인 : 분기 taken·목적지 정렬 오류 → 예외 (not taken이면 예외 없음), JALR 목적지 bit 0 지움과 link 값,
//        AUIPC 음수 즉시값, store 유효 주소, ECALL 예외
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_execute"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_execute;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ DUT = 넣는 선, ← DUT = 읽는 선)
   //---------------------------------------------------------
   op_kind_t    kind;                // → DUT : 명령 종류
   alu_op_t     alu_op;              // → DUT : ALU 연산
   imm_fmt_t    imm_format;          // → DUT : 즉시값 형식
   trap_cause_t cause;               // ← DUT : 예외 원인
   logic [2:0]  funct3;              // → DUT : 분기 조건
   logic [31:0] pc;                  // → DUT : 명령 주소
   logic [31:0] immediate;           // → DUT : 즉시값
   logic [31:0] operand_a;           // → DUT : rs1 값
   logic [31:0] operand_b;           // → DUT : rs2 값
   logic [31:0] result;              // ← DUT : rd에 쓸 값
   logic [31:0] effective_address;   // ← DUT : load·store 주소
   logic [31:0] target_pc;           // ← DUT : 분기·점프 목적지
   logic        rd_write;            // ← DUT : rd에 씀
   logic        load;                // ← DUT : load 명령
   logic        store;               // ← DUT : store 명령
   logic        redirect;            // ← DUT : 다음 주소를 target_pc로 바꿈
   logic        fault;               // ← DUT : 예외


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_execute 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_execute dut (
      .kind              (kind),
      .alu_op            (alu_op),
      .imm_format        (imm_format),
      .funct3            (funct3),
      .pc                (pc),
      .immediate         (immediate),
      .operand_a         (operand_a),
      .operand_b         (operand_b),
      .rd_write          (rd_write),
      .load              (load),
      .store             (store),
      .redirect          (redirect),
      .fault             (fault),
      .cause             (cause),
      .result            (result),
      .effective_address (effective_address),
      .target_pc         (target_pc)
   );


   //---------------------------------------------------------
   // 시험 : 입력을 바꾸고 1 ns 뒤 출력을 본다.
   //---------------------------------------------------------
   initial begin : test_proc
      // BLT -1 < 1 → taken, 목적지 0x100 + 2 = 0x102는 4의 배수가 아니다 → 예외, redirect 없음
      pc = 32'h100;
      operand_a = 32'hffff_ffff;
      operand_b = 1;
      immediate = 2;
      kind = OP_BRANCH;
      imm_format = IMM_B;
      alu_op = ALU_ADD;
      funct3 = 3'd4;
      #1;
      if (!fault || cause != CAUSE_TARGET_ALIGN || redirect) begin
         $fatal(1, "Taken signed branch must trap on misaligned target");
      end

      // BLTU 0xffff_ffff < 1 → not taken, 목적지가 어긋나도 예외 없음
      funct3 = 3'd6;
      #1;
      if (fault || redirect) begin
         $fatal(1, "Untaken unsigned branch must not trap");
      end

      // JALR : (0x200 + 5)에서 bit 0을 지워 0x204, link = pc + 4 = 0x104
      kind = OP_JALR;
      imm_format = IMM_I;
      operand_a = 32'h200;
      immediate = 5;
      #1;
      if (fault || !redirect || !rd_write || target_pc != 32'h204 || result != 32'h104) begin
         $fatal(1, "JALR target bit zero and link");
      end

      // AUIPC : 0x100 + 0xffff_f000 = 0xffff_f100
      kind = OP_AUIPC;
      immediate = 32'hffff_f000;
      #1;
      if (!rd_write || result != 32'hffff_f100) begin
         $fatal(1, "AUIPC wrap");
      end

      // store : 유효 주소 0x200 + 7, rd에 쓰지 않음
      kind = OP_STORE;
      immediate = 7;
      #1;
      if (!store || load || rd_write || effective_address != 32'h207) begin
         $fatal(1, "Store effective address");
      end

      // ECALL : 예외, rd에 쓰지 않음
      kind = OP_ECALL;
      #1;
      if (!fault || cause != CAUSE_ECALL || rd_write) begin
         $fatal(1, "ECALL");
      end
      $display("PASS tb_execute");
      $finish;
   end
endmodule
