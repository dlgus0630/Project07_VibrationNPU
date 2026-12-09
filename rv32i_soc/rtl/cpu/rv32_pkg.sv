//------------------------------------------------------------
// rv32_pkg : RV32I 코어가 함께 쓰는 열거형
//------------------------------------------------------------
// 영역 : RV32I SoC CPU (rv32i_soc/rtl/cpu)
// 내용 : ALU 연산, 즉시값 형식, 명령 종류, trap 원인 번호
//        값을 적지 않은 열거형은 위에서부터 0, 1, 2 … 순서로 번호가 붙는다.
//------------------------------------------------------------
package rv32_pkg;

   // ALU 연산 (rv32_decoder → rv32_alu)
   typedef enum logic [3:0] {
      ALU_ADD,    // 덧셈
      ALU_SUB,    // 뺄셈
      ALU_SLL,    // 왼쪽 논리 시프트
      ALU_SLT,    // 부호 있는 비교 (작으면 1)
      ALU_SLTU,   // 부호 없는 비교 (작으면 1)
      ALU_XOR,
      ALU_SRL,    // 오른쪽 논리 시프트
      ALU_SRA,    // 오른쪽 산술 시프트
      ALU_OR,
      ALU_AND
   } alu_op_t;

   // 즉시값 형식 (rv32_decoder → rv32_immediate)
   typedef enum logic [2:0] {
      IMM_NONE,   // 즉시값 없음 (0)
      IMM_I,
      IMM_S,
      IMM_B,
      IMM_U,
      IMM_J
   } imm_fmt_t;

   // 명령 종류 (rv32_decoder 출력)
   typedef enum logic [3:0] {
      OP_ILLEGAL,   // 지원하지 않는 명령
      OP_ALU,       // 레지스터·즉시값 산술 논리
      OP_LUI,
      OP_AUIPC,
      OP_JAL,
      OP_JALR,
      OP_BRANCH,
      OP_LOAD,
      OP_STORE,
      OP_FENCE,
      OP_ECALL,
      OP_EBREAK
   } op_kind_t;

   // trap 원인 번호 (RISC-V mcause 예외 코드와 같은 값)
   typedef enum logic [3:0] {
      CAUSE_TARGET_ALIGN = 0,    // 명령 주소 정렬 오류 (분기·점프 목적지)
      CAUSE_FETCH_ACCESS = 1,    // 명령 읽기 접근 오류
      CAUSE_ILLEGAL = 2,         // 잘못된 명령
      CAUSE_BREAKPOINT = 3,      // EBREAK
      CAUSE_LOAD_ALIGN = 4,      // load 주소 정렬 오류
      CAUSE_LOAD_ACCESS = 5,     // load 접근 오류
      CAUSE_STORE_ALIGN = 6,     // store 주소 정렬 오류
      CAUSE_STORE_ACCESS = 7,    // store 접근 오류
      CAUSE_ECALL = 11           // M 모드 ECALL
   } trap_cause_t;
endpackage
