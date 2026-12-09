//------------------------------------------------------------
// rv32_execute : 실행 단계 (ALU, 분기 판단, 목적지 주소, 예외)
//------------------------------------------------------------
// 영역 : RV32I SoC 파이프라인 (rv32i_soc/rtl/pipeline). 조합 논리만 있다.
// 동작 : ALU 오른쪽 피연산자는 I 형식과 STORE면 즉시값, 그 밖에는 operand_b다.
//        effective_address = ALU 결과 (load·store 주소)
//        target_pc = pc + 즉시값. JALR만 (rs1 + 즉시값)의 최하위 비트를 0으로 한 값이다.
//        ECALL·EBREAK·지원하지 않는 명령은 fault. 분기·점프 목적지가 4의 배수가 아니면
//        redirect와 rd 쓰기를 취소하고 CAUSE_TARGET_ALIGN fault로 바꾼다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_execute (
   // 입력 신호
   input  rv32_pkg::op_kind_t    kind,                // 명령 종류
   input  rv32_pkg::alu_op_t     alu_op,              // ALU 연산
   input  rv32_pkg::imm_fmt_t    imm_format,          // 즉시값 형식
   input  logic [2:0]            funct3,              // 분기 조건
   input  logic [31:0]           pc,                  // 명령 주소
   input  logic [31:0]           immediate,           // 즉시값
   input  logic [31:0]           operand_a,           // rs1 값 (우회 경로 반영)
   input  logic [31:0]           operand_b,           // rs2 값 (우회 경로 반영)

   // 출력 신호
   output logic                  rd_write,            // rd에 씀
   output logic                  load,                // load 명령
   output logic                  store,               // store 명령
   output logic                  redirect,            // 다음 주소를 target_pc로 바꿈
   output logic                  fault,               // 예외
   output rv32_pkg::trap_cause_t cause,               // 예외 원인
   output logic [31:0]           result,              // rd에 쓸 값
   output logic [31:0]           effective_address,   // load·store 주소
   output logic [31:0]           target_pc            // 분기·점프 목적지
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [31:0] alu_rhs;      // ALU 오른쪽 피연산자
   logic [31:0] alu_result;   // ALU 결과
   logic equal;               // operand_a = alu_rhs
   logic less_signed;         // operand_a < alu_rhs (부호 있음)
   logic less_unsigned;       // operand_a < alu_rhs (부호 없음)
   logic taken;               // 분기 조건 성립

   assign alu_rhs = (imm_format == IMM_I || kind == OP_STORE) ? immediate : operand_b;
   assign effective_address = alu_result;

   //---------------------------------------------------------
   // 하위 모듈 : ALU
   //---------------------------------------------------------
   rv32_alu u_alu (
      // 입력 신호
      .op            (alu_op),
      .lhs           (operand_a),
      .rhs           (alu_rhs),

      // 출력 신호
      .result        (alu_result),
      .equal         (equal),
      .less_signed   (less_signed),
      .less_unsigned (less_unsigned)
   );

   //---------------------------------------------------------
   // 조합 논리 : 분기 조건 (BEQ, BNE, BLT, BGE, BLTU, BGEU)
   //---------------------------------------------------------
   always_comb begin : branch_decision_comb
      case (funct3)
         3'd0:    taken = equal;
         3'd1:    taken = !equal;
         3'd4:    taken = less_signed;
         3'd5:    taken = !less_signed;
         3'd6:    taken = less_unsigned;
         3'd7:    taken = !less_unsigned;
         default: taken = 1'b0;
      endcase
   end

   //---------------------------------------------------------
   // 조합 논리 : 명령 종류별 결과
   // 기본값은 쓰기 없음, 결과 = ALU 결과, 목적지 = pc + 즉시값이고 종류별로 덮어쓴다.
   //---------------------------------------------------------
   always_comb begin : execute_result_comb
      rd_write = 1'b0;
      load = 1'b0;
      store = 1'b0;
      redirect = 1'b0;
      fault = 1'b0;
      cause = CAUSE_ILLEGAL;
      result = alu_result;
      target_pc = pc + immediate;

      case (kind)
         OP_ALU: rd_write = 1'b1;
         OP_LUI: begin
            rd_write = 1'b1;
            result = immediate;
         end
         OP_AUIPC: begin
            rd_write = 1'b1;
            result = target_pc;
         end
         OP_JAL, OP_JALR: begin
            rd_write = 1'b1;
            result = pc + 32'd4;
            if (kind == OP_JALR) begin
               target_pc = alu_result & 32'hffff_fffe;
            end
            redirect = 1'b1;
         end
         OP_BRANCH: redirect = taken;
         OP_LOAD: begin
            rd_write = 1'b1;
            load = 1'b1;
         end
         OP_STORE: store = 1'b1;
         OP_FENCE: ;   // 앞선 메모리 접근이 끝난 뒤에야 이 명령이 진행하므로 할 일이 없다
         OP_ECALL: begin
            fault = 1'b1;
            cause = CAUSE_ECALL;
         end
         OP_EBREAK: begin
            fault = 1'b1;
            cause = CAUSE_BREAKPOINT;
         end
         default: fault = 1'b1;
      endcase

      // 목적지 정렬 오류 : redirect와 rd 쓰기를 취소하고 예외로 바꾼다
      if (redirect && target_pc[1:0] != 0) begin
         fault = 1'b1;
         cause = CAUSE_TARGET_ALIGN;
         redirect = 1'b0;
         rd_write = 1'b0;
      end
   end
endmodule
