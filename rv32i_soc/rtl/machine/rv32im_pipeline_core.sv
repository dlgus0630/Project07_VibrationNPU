//------------------------------------------------------------
// rv32im_pipeline_core : RV32IM + M 모드 trap·인터럽트 5단 파이프라인 코어 (M3)
//------------------------------------------------------------
// 영역 : RV32I SoC machine 확장 (rv32i_soc/rtl/machine)
// 동작 : M2(rv32_pipeline_core)의 단계 구분과 메모리 요청·응답 규약을 그대로 두고,
//        machine 연산을 EX·MEM에 더한다. 검증한 RV32I 하위 모듈은 바꾸지 않는다.
//        M 연산    rv32_muldiv. 결과가 나와 MEM으로 넘어갈 수 있을 때까지 EX를 붙잡는다.
//        CSR·MRET  앞선 명령이 MEM·WB를 모두 비운 뒤에 진행한다 (직렬화).
//        trap      MEM 단계 예외 또는 인터럽트를 받으면 mtvec 주소로 redirect한다 (멈추지 않음).
//        인터럽트  EX 후보 명령의 동기 예외가 대기 중인 인터럽트보다 우선한다.
//                  이미 시작한 M 연산은 끝까지 하고, 그 다음 명령 앞에서 인터럽트를 받는다.
//                  MEPC에 다음 명령 주소를 저장하기 전에 MEM과 WB를 비운다.
//        trace     WB에 명령(또는 인터럽트)이 있는 클럭의 다음 클럭에 한 클럭 낸다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32im_pipeline_core #(
   parameter logic [31:0] RESET_PC = 32'h0000_0000,   // 리셋 뒤 첫 명령 주소
   parameter bit SERIAL_MULTIPLY = 0,                 // 곱셈기 방식 (rv32_multiplier SERIAL)
   parameter int DIVIDE_STEPS = 1                     // 나눗셈 한 클럭 비트 수
) (
   // 입력 신호
   input  logic        clk,                 // 클럭
   input  logic        reset,               // 동기 리셋 (active high : '1' = 리셋)
   input  logic        timer_irq,           // 타이머 인터럽트 수준
   input  logic        external_irq,        // 외부 인터럽트 수준
   // 명령 메모리 (IF) 요청·응답
   output logic        if_req_valid,
   input  logic        if_req_ready,
   output logic [31:0] if_req_addr,
   input  logic        if_resp_valid,
   output logic        if_resp_ready,
   input  logic [31:0] if_resp_data,
   input  logic        if_resp_error,
   // 데이터 메모리 (MEM) 요청·응답
   output logic        data_req_valid,
   input  logic        data_req_ready,
   output logic [31:0] data_req_addr,
   output logic [31:0] data_req_wdata,
   output logic [3:0]  data_req_wstrb,      // 0이면 읽기
   input  logic        data_resp_valid,
   output logic        data_resp_ready,
   input  logic [31:0] data_resp_data,
   input  logic        data_resp_error,
   // 명령 완료 기록 (trace)
   output logic        trace_valid,         // 명령 하나 끝남 (한 클럭)
   output logic        trace_trap,
   output logic        trace_interrupt,     // 인터럽트로 들어간 trap
   output logic [31:0] trace_pc,
   output logic [31:0] trace_instruction,
   output logic [31:0] trace_tval,          // mtval에 적은 값 (trap 아니면 0)
   output logic [3:0]  trace_cause,
   output logic [4:0]  trace_rd,
   output logic [31:0] trace_rd_value,
   output logic [31:0] trace_store_addr,
   output logic [31:0] trace_store_data,
   output logic [3:0]  trace_store_mask
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 단계 사이 레지스터 형
   //---------------------------------------------------------
   // IF → ID
   typedef struct packed {
      logic valid;
      logic [31:0] pc;
      logic [31:0] instruction;
      logic trap;                // 명령 읽기 오류
      trap_cause_t cause;
   } if_id_t;
   // ID → EX
   typedef struct packed {
      logic valid;
      logic [31:0] pc;
      logic [31:0] instruction;
      logic [31:0] immediate;
      logic [31:0] rs1_value;    // ID에서 읽은 값 (EX에서 우회 경로로 바뀔 수 있음)
      logic [31:0] rs2_value;
      logic [4:0] rs1;
      logic [4:0] rs2;
      logic use_rs1;
      logic use_rs2;
      logic is_m;                // RV32M 곱셈·나눗셈
      logic is_csr;              // CSR 명령
      logic is_mret;             // MRET
      op_kind_t kind;
      imm_fmt_t imm_format;
      alu_op_t alu_op;
      logic trap;
      trap_cause_t cause;
   } id_ex_t;
   // EX → MEM
   typedef struct packed {
      logic valid;
      logic [31:0] pc;
      logic [31:0] instruction;
      logic [31:0] result;
      logic [31:0] address;
      logic [31:0] write_word;
      logic [31:0] trap_value;   // EX에서 정한 mtval
      logic [3:0] write_mask;
      logic rd_write;
      logic load;
      logic store;
      logic trap;
      trap_cause_t cause;
   } ex_mem_t;
   // MEM → WB
   typedef struct packed {
      logic valid;
      logic [31:0] pc;
      logic [31:0] instruction;
      logic [31:0] value;        // rd에 쓸 값 (load면 정렬한 load 값)
      logic [31:0] address;
      logic [31:0] write_word;
      logic [31:0] trap_value;
      logic [3:0] write_mask;
      logic rd_write;
      logic store;
      logic trap;
      logic interrupt;           // 인터럽트로 만든 항목
      trap_cause_t cause;
   } mem_wb_t;

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   // 단계 사이 레지스터
   if_id_t if_id;
   id_ex_t id_ex;
   ex_mem_t ex_mem;
   mem_wb_t mem_wb;

   // IF
   logic fetch_valid;
   logic fetch_ready;
   logic fetch_fault;
   logic fetch_discarding;
   logic [31:0] fetch_pc;
   logic [31:0] fetch_instruction;
   trap_cause_t fetch_cause;
   // ID
   logic [31:0] id_immediate;
   logic [31:0] id_rs1_value;
   logic [31:0] id_rs2_value;
   logic [4:0] id_rs1;
   logic [4:0] id_rs2;
   logic [4:0] wb_rd;
   logic id_use_rs1;
   logic id_use_rs2;
   logic id_issue;               // ID 명령을 EX로 넘김
   logic wb_write;               // WB가 이번 클럭에 레지스터에 씀
   op_kind_t id_kind;
   alu_op_t id_alu_op;
   imm_fmt_t id_imm_format;
   // EX
   logic [31:0] operand_a;
   logic [31:0] operand_b;
   logic [31:0] ex_result;
   logic [31:0] ex_address;
   logic [31:0] ex_target;
   logic [31:0] ex_write_word;
   logic [31:0] mem_load_value;
   logic [3:0] ex_write_mask;
   logic load_use_stall;
   logic forward_mem;
   logic forward_wb;
   logic ex_rd_write;
   logic ex_load;
   logic ex_store;
   logic ex_redirect;
   logic ex_fault;
   logic ex_misaligned;
   logic ex_trap;
   trap_cause_t ex_cause;
   trap_cause_t ex_trap_cause;
   // MEM
   logic mem_access;             // load·store라 버스를 씀
   logic mem_request_sent;       // 요청을 이미 냄 (응답 기다림)
   logic mem_complete;           // 이번 클럭에 MEM 단계가 끝남
   logic mem_trap;
   logic mem_ready;              // MEM이 새 명령을 받을 수 있음
   trap_cause_t mem_cause;
   // 흐름 제어
   logic ex_issue;               // EX 명령을 MEM으로 넘김
   logic pipeline_redirect;      // 주소 바꿈 (trap, mret, 분기·점프)
   logic flush_younger;          // 더 젊은 IF·ID 명령을 비움
   // machine 연산
   logic id_is_m;
   logic id_is_csr;
   logic id_is_mret;
   logic older_empty;            // MEM과 WB가 비어 있음
   logic serialize_ex;           // EX 명령이 CSR 또는 MRET (앞선 명령을 비우고 진행)
   logic m_busy;
   logic m_valid;
   logic m_start;
   logic [31:0] m_result;
   logic [31:0] final_ex_result;  // MEM으로 넘길 결과 (ALU, M, CSR 중 하나)
   logic [31:0] ex_trap_value;
   logic csr_illegal;
   logic csr_commit;
   logic csr_write_intent;
   logic return_commit;           // MRET이 이번 클럭에 확정됨
   logic [31:0] csr_operand;
   logic [31:0] csr_read_data;
   logic [31:0] trap_vector;
   logic [31:0] return_pc;
   logic [31:0] fetch_target;     // redirect 주소
   logic irq_eligible;
   logic irq_wait;                // 인터럽트를 받으려고 EX를 붙잡음
   logic irq_take;                // 이번 클럭에 인터럽트를 받음
   logic trap_enter;              // 이번 클럭에 trap 진입 (예외 또는 인터럽트)
   logic [3:0] irq_cause;
   logic [3:0] trap_enter_cause;
   logic [31:0] trap_enter_pc;
   logic [31:0] trap_enter_value;

   //---------------------------------------------------------
   // IF : 요청·응답과 잘못된 경로의 응답 버리기
   //---------------------------------------------------------
   rv32_fetch #(
      .RESET_PC (RESET_PC)
   ) u_fetch (
      .clk              (clk),
      .reset            (reset),
      .redirect         (pipeline_redirect),
      .stop             (1'b0),
      .redirect_pc      (fetch_target),
      .req_valid        (if_req_valid),
      .req_ready        (if_req_ready),
      .req_addr         (if_req_addr),
      .resp_valid       (if_resp_valid),
      .resp_ready       (if_resp_ready),
      .resp_data        (if_resp_data),
      .resp_error       (if_resp_error),
      .item_valid       (fetch_valid),
      .item_ready       (fetch_ready),
      .item_pc          (fetch_pc),
      .item_instruction (fetch_instruction),
      .item_fault       (fetch_fault),
      .item_cause       (fetch_cause),
      .discarding       (fetch_discarding)
   );

   //---------------------------------------------------------
   // ID : 해독과 레지스터 읽기 (같은 클럭의 WB 쓰기는 ID 경계에서 받는다)
   // M 연산 = OP(0x33)이고 funct7 0x01, CSR = SYSTEM(0x73)이고 funct3[1:0] ≠ 0, MRET = 0x3020_0073
   //---------------------------------------------------------
   assign id_rs1 = if_id.instruction[19:15];
   assign id_rs2 = if_id.instruction[24:20];
   assign wb_rd = mem_wb.instruction[11:7];
   assign wb_write = mem_wb.valid && !mem_wb.trap && mem_wb.rd_write && wb_rd != 0;
   assign id_is_m = if_id.instruction[6:0] == 7'h33 && if_id.instruction[31:25] == 7'h01;
   assign id_is_csr = if_id.instruction[6:0] == 7'h73 && if_id.instruction[13:12] != 0;
   assign id_is_mret = if_id.instruction == 32'h3020_0073;
   assign id_use_rs1 = id_is_m || (id_is_csr && !if_id.instruction[14]) ||
                       id_kind == OP_ALU || id_kind == OP_BRANCH || id_kind == OP_JALR ||
                       id_kind == OP_LOAD || id_kind == OP_STORE;
   assign id_use_rs2 = id_is_m || (id_kind == OP_ALU && id_imm_format == IMM_NONE) ||
                       id_kind == OP_BRANCH || id_kind == OP_STORE;

   rv32_decoder u_decode (
      .instruction (if_id.instruction),
      .kind        (id_kind),
      .imm_format  (id_imm_format),
      .alu_op      (id_alu_op)
   );

   rv32_immediate u_immediate (
      .instruction (if_id.instruction),
      .format      (id_imm_format),
      .immediate   (id_immediate)
   );

   rv32_regfile u_registers (
      .clk          (clk),
      .reset        (reset),
      .rs1          (id_rs1),
      .rs2          (id_rs2),
      .rd           (wb_rd),
      .write_enable (wb_write),
      .write_data   (mem_wb.value),
      .rs1_data     (id_rs1_value),
      .rs2_data     (id_rs2_value)
   );

   //---------------------------------------------------------
   // EX : 우회 경로로 피연산자를 정한 뒤 분기·ALU·LSU 주소 계산
   //---------------------------------------------------------
   rv32_forwarding u_forwarding (
      .rs1            (id_ex.rs1),
      .rs2            (id_ex.rs2),
      .mem_rd         (ex_mem.instruction[11:7]),
      .wb_rd          (wb_rd),
      .use_rs1        (id_ex.use_rs1),
      .use_rs2        (id_ex.use_rs2),
      .mem_write      (ex_mem.valid && !ex_mem.trap && ex_mem.rd_write),
      .mem_load       (ex_mem.load),
      .wb_write       (wb_write),
      .latched_rs1    (id_ex.rs1_value),
      .latched_rs2    (id_ex.rs2_value),
      .mem_value      (ex_mem.result),
      .wb_value       (mem_wb.value),
      .operand_a      (operand_a),
      .operand_b      (operand_b),
      .load_use_stall (load_use_stall),
      .forward_mem    (forward_mem),
      .forward_wb     (forward_wb)
   );

   rv32_execute u_execute (
      .kind              (id_ex.kind),
      .alu_op            (id_ex.alu_op),
      .imm_format        (id_ex.imm_format),
      .funct3            (id_ex.instruction[14:12]),
      .pc                (id_ex.pc),
      .immediate         (id_ex.immediate),
      .operand_a         (operand_a),
      .operand_b         (operand_b),
      .rd_write          (ex_rd_write),
      .load              (ex_load),
      .store             (ex_store),
      .redirect          (ex_redirect),
      .fault             (ex_fault),
      .cause             (ex_cause),
      .result            (ex_result),
      .effective_address (ex_address),
      .target_pc         (ex_target)
   );

   // store 데이터 정렬과 정렬 오류만 쓴다 (load 값은 MEM의 u_load_format)
   rv32_lsu u_address (
      .effective_address (ex_address),
      .store_data        (operand_b),
      .read_word         (32'b0),
      .funct3            (id_ex.instruction[14:12]),
      .misaligned        (ex_misaligned),
      .bus_address       (),
      .write_word        (ex_write_word),
      .write_strobe      (ex_write_mask),
      .load_value        ()
   );

   //---------------------------------------------------------
   // EX : M 연산. 결과가 나와 MEM으로 넘어갈 수 있을 때까지 EX를 붙잡는다.
   //---------------------------------------------------------
   rv32_muldiv #(
      .SERIAL_MULTIPLY (SERIAL_MULTIPLY),
      .DIVIDE_STEPS    (DIVIDE_STEPS)
   ) u_muldiv (
      .clk       (clk),
      .reset     (reset),
      .start     (m_start),
      .consume   (ex_issue && id_ex.is_m),
      .operation (id_ex.instruction[14:12]),
      .lhs       (operand_a),
      .rhs       (operand_b),
      .busy      (m_busy),
      .valid     (m_valid),
      .result    (m_result)
   );

   //---------------------------------------------------------
   // EX : CSR와 MRET. 앞선 명령이 WB까지 끝난 뒤에 진행한다.
   // CSR 피연산자 : funct3[2] = 1이면 rs1 칸의 5비트 즉시값, 아니면 rs1 값
   // 쓰려는 명령 : CSRRW 계열이거나 rs1 칸이 0이 아님
   //---------------------------------------------------------
   assign csr_operand = id_ex.instruction[14] ? {27'b0, id_ex.rs1} : operand_a;
   assign csr_write_intent = id_ex.instruction[13:12] == 2'b01 || id_ex.rs1 != 0;
   assign csr_commit = ex_issue && id_ex.is_csr && !ex_trap;
   assign return_commit = ex_issue && id_ex.is_mret && !ex_trap;

   rv32_machine_csrs u_csrs (
      .clk              (clk),
      .reset            (reset),
      .timer_irq        (timer_irq),
      .external_irq     (external_irq),
      .csr_address      (id_ex.instruction[31:20]),
      .csr_operation    (id_ex.instruction[13:12]),
      .csr_operand      (csr_operand),
      .csr_write_intent (csr_write_intent),
      .csr_commit       (csr_commit),
      .csr_read_data    (csr_read_data),
      .csr_illegal      (csr_illegal),
      .trap_enter       (trap_enter),
      .trap_interrupt   (irq_take),
      .mret             (return_commit),
      .trap_cause       (trap_enter_cause),
      .trap_pc          (trap_enter_pc),
      .trap_value       (trap_enter_value),
      .irq_eligible     (irq_eligible),
      .irq_cause        (irq_cause),
      .trap_vector      (trap_vector),
      .return_pc        (return_pc)
   );

   //---------------------------------------------------------
   // 조합 논리 : EX 결과와 예외
   // 결과 : M 연산 → CSR 읽기 값 → ALU 결과
   // 예외 우선순위 (뒤에 적은 것이 이김) : 실행 예외·CSR illegal → load·store 정렬 오류 → 앞 단계(IF) 예외
   // mtval : 잘못된 명령은 명령어, 목적지 정렬 오류는 목적지, load·store 정렬 오류는 주소, IF 예외는 pc
   //---------------------------------------------------------
   always_comb begin : ex_outcome_comb
      final_ex_result = ex_result;
      ex_trap = ex_fault;
      ex_trap_cause = ex_cause;
      ex_trap_value = 0;

      if (id_ex.is_m) begin
         final_ex_result = m_result;
         ex_trap = 0;
      end
      else if (id_ex.is_csr) begin
         final_ex_result = csr_read_data;
         ex_trap = csr_illegal;
         ex_trap_cause = CAUSE_ILLEGAL;
      end
      else if (id_ex.is_mret) begin
         ex_trap = 0;
      end

      if (ex_trap && ex_trap_cause == CAUSE_ILLEGAL) begin
         ex_trap_value = id_ex.instruction;
      end
      if (ex_trap && ex_trap_cause == CAUSE_TARGET_ALIGN) begin
         ex_trap_value = ex_target;
      end
      if ((ex_load || ex_store) && ex_misaligned) begin
         ex_trap = 1;
         ex_trap_cause = ex_load ? CAUSE_LOAD_ALIGN : CAUSE_STORE_ALIGN;
         ex_trap_value = ex_address;
      end
      if (id_ex.trap) begin
         ex_trap = 1;
         ex_trap_cause = id_ex.cause;
         ex_trap_value = id_ex.pc;
      end
   end

   //---------------------------------------------------------
   // MEM : 요청 하나를 내고 응답이 올 때까지 명령을 붙잡는다
   //---------------------------------------------------------
   assign mem_access = ex_mem.valid && !ex_mem.trap && (ex_mem.load || ex_mem.store);
   assign data_req_valid = mem_access && !mem_request_sent && !reset;
   assign data_resp_ready = mem_access && mem_request_sent && !reset;
   assign data_req_addr = {ex_mem.address[31:2], 2'b00};
   assign data_req_wdata = ex_mem.store ? ex_mem.write_word : 32'b0;
   assign data_req_wstrb = ex_mem.store ? ex_mem.write_mask : 4'b0;

   // 읽은 워드를 lane 정렬·부호 확장한다
   rv32_lsu u_load_format (
      .effective_address (ex_mem.address),
      .store_data        (32'b0),
      .read_word         (data_resp_data),
      .funct3            (ex_mem.instruction[14:12]),
      .misaligned        (),
      .bus_address       (),
      .write_word        (),
      .write_strobe      (),
      .load_value        (mem_load_value)
   );

   assign mem_complete = ex_mem.valid && (!mem_access || (data_resp_valid && data_resp_ready));
   assign mem_trap = mem_complete && (ex_mem.trap || (mem_access && data_resp_error));
   assign mem_cause = ex_mem.trap ? ex_mem.cause : (ex_mem.load ? CAUSE_LOAD_ACCESS : CAUSE_STORE_ACCESS);
   assign mem_ready = !ex_mem.valid || mem_complete;

   //---------------------------------------------------------
   // 흐름 제어 : 인터럽트, 직렬화, trap 진입, redirect
   // EX 후보 명령의 동기 예외가 대기 중인 인터럽트보다 우선한다.
   // 이미 시작한 M 연산은 끝까지 하고, 그 다음 명령 앞에서 인터럽트를 받는다.
   // MEPC에 다음 명령 주소(id_ex.pc)를 저장하기 전에 MEM과 WB를 비운다.
   //---------------------------------------------------------
   assign older_empty = !ex_mem.valid && !mem_wb.valid;
   assign serialize_ex = id_ex.is_csr || id_ex.is_mret;
   assign irq_wait = irq_eligible && id_ex.valid && !ex_trap &&
                     !(id_ex.is_m && (m_busy || m_valid));
   assign irq_take = irq_wait && older_empty;
   assign ex_issue = id_ex.valid && mem_ready && !mem_trap && !load_use_stall && !irq_wait &&
                     (!serialize_ex || older_empty) && (!id_ex.is_m || m_valid || ex_trap);
   assign m_start = id_ex.valid && id_ex.is_m && !ex_trap && mem_ready && !mem_trap &&
                    !load_use_stall && !irq_wait && !m_busy && !m_valid && !reset;

   assign trap_enter = mem_trap || irq_take;
   assign trap_enter_cause = irq_take ? irq_cause : mem_cause;
   assign trap_enter_pc = irq_take ? id_ex.pc : ex_mem.pc;
   assign trap_enter_value = irq_take ? 32'b0 : (ex_mem.trap ? ex_mem.trap_value : ex_mem.address);
   assign pipeline_redirect = trap_enter || return_commit || (ex_issue && ex_redirect && !ex_trap);
   assign fetch_target = trap_enter ? trap_vector : (return_commit ? return_pc : ex_target);
   assign flush_younger = pipeline_redirect;
   assign id_issue = if_id.valid && (!id_ex.valid || ex_issue) && !flush_younger;
   assign fetch_ready = !if_id.valid || id_issue;

   //---------------------------------------------------------
   // 순차 논리 : IF → ID 레지스터
   // 우선순위 : reset·flush(비움) → IF item 받기
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : if_id_proc
      if (reset || flush_younger) begin
         if_id <= '0;
      end
      else if (fetch_ready) begin
         if_id.valid <= fetch_valid;
         if (fetch_valid) begin
            if_id.pc <= fetch_pc;
            if_id.instruction <= fetch_instruction;
            if_id.trap <= fetch_fault;
            if_id.cause <= fetch_cause;
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : ID → EX 레지스터
   // 우선순위 : reset·flush(비움) → ID 명령 받기 → EX가 넘기면 비움 → 붙잡힌 동안 WB 값 반영
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : id_ex_proc
      if (reset || flush_younger) begin
         id_ex <= '0;
      end
      else if (id_issue) begin
         id_ex.valid <= 1'b1;
         id_ex.pc <= if_id.pc;
         id_ex.instruction <= if_id.instruction;
         id_ex.kind <= id_kind;
         id_ex.alu_op <= id_alu_op;
         id_ex.imm_format <= id_imm_format;
         id_ex.immediate <= id_immediate;
         id_ex.rs1 <= id_rs1;
         id_ex.rs2 <= id_rs2;
         id_ex.use_rs1 <= id_use_rs1;
         id_ex.use_rs2 <= id_use_rs2;
         id_ex.is_m <= id_is_m;
         id_ex.is_csr <= id_is_csr;
         id_ex.is_mret <= id_is_mret;
         id_ex.rs1_value <= (wb_write && wb_rd == id_rs1) ? mem_wb.value : id_rs1_value;
         id_ex.rs2_value <= (wb_write && wb_rd == id_rs2) ? mem_wb.value : id_rs2_value;
         id_ex.trap <= if_id.trap;
         id_ex.cause <= if_id.cause;
      end
      else if (ex_issue) begin
         id_ex.valid <= 1'b0;
      end
      else if (id_ex.valid && wb_write) begin
         // EX가 붙잡혀 있으면 WB 값을 받아 둔다. MEM/WB가 비워진 뒤에도 그 값이 남는다.
         if (id_ex.use_rs1 && wb_rd == id_ex.rs1) begin
            id_ex.rs1_value <= mem_wb.value;
         end
         if (id_ex.use_rs2 && wb_rd == id_ex.rs2) begin
            id_ex.rs2_value <= mem_wb.value;
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : EX → MEM 레지스터와 요청 상태
   // 우선순위 : reset → MEM이 비면 EX 명령 받기 → 요청을 보낸 클럭에 mem_request_sent
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : ex_mem_proc
      if (reset) begin
         ex_mem <= '0;
         mem_request_sent <= 1'b0;
      end
      else if (mem_ready) begin
         ex_mem.valid <= ex_issue;
         mem_request_sent <= 1'b0;
         if (ex_issue) begin
            ex_mem.pc <= id_ex.pc;
            ex_mem.instruction <= id_ex.instruction;
            ex_mem.result <= final_ex_result;
            ex_mem.address <= ex_address;
            ex_mem.write_word <= ex_write_word;
            ex_mem.write_mask <= ex_write_mask;
            ex_mem.rd_write <= ex_rd_write || id_ex.is_m || id_ex.is_csr;
            ex_mem.load <= ex_load;
            ex_mem.store <= ex_store;
            ex_mem.trap <= ex_trap;
            ex_mem.cause <= ex_trap_cause;
            ex_mem.trap_value <= ex_trap_value;
         end
      end
      else if (data_req_valid && data_req_ready) begin
         mem_request_sent <= 1'b1;
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : MEM → WB 레지스터
   // 우선순위 : reset → 인터럽트 항목 → MEM 완료 항목
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : mem_wb_proc
      if (reset) begin
         mem_wb <= '0;
      end
      else begin
         mem_wb.valid <= mem_complete || irq_take;
         if (irq_take) begin
            mem_wb.pc <= id_ex.pc;
            mem_wb.instruction <= '0;
            mem_wb.rd_write <= 0;
            mem_wb.store <= 0;
            mem_wb.trap <= 1;
            mem_wb.interrupt <= 1;
            mem_wb.cause <= trap_cause_t'(irq_cause);
            mem_wb.trap_value <= '0;
         end
         else if (mem_complete) begin
            mem_wb.pc <= ex_mem.pc;
            mem_wb.instruction <= ex_mem.instruction;
            mem_wb.rd_write <= ex_mem.rd_write;
            mem_wb.value <= ex_mem.load ? mem_load_value : ex_mem.result;
            mem_wb.store <= ex_mem.store;
            mem_wb.address <= data_req_addr;
            mem_wb.write_word <= data_req_wdata;
            mem_wb.write_mask <= data_req_wstrb;
            mem_wb.trap <= mem_trap;
            mem_wb.cause <= mem_cause;
            mem_wb.interrupt <= 0;
            mem_wb.trap_value <= trap_enter_value;
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : trace (WB에 항목이 있는 클럭의 다음 클럭에 한 클럭)
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : retire_proc
      if (reset) begin
         trace_valid <= 1'b0;
         trace_trap <= 1'b0;
         trace_interrupt <= 1'b0;
         trace_tval <= '0;
         trace_pc <= '0;
         trace_instruction <= '0;
         trace_cause <= '0;
         trace_rd <= '0;
         trace_rd_value <= '0;
         trace_store_addr <= '0;
         trace_store_data <= '0;
         trace_store_mask <= '0;
      end
      else begin
         trace_valid <= mem_wb.valid;
         if (mem_wb.valid) begin
            trace_interrupt <= mem_wb.interrupt;
            trace_tval <= mem_wb.trap ? mem_wb.trap_value : 32'b0;
            trace_trap <= mem_wb.trap;
            trace_pc <= mem_wb.pc;
            trace_instruction <= mem_wb.instruction;
            trace_cause <= mem_wb.trap ? mem_wb.cause : 4'b0;
            trace_rd <= wb_write ? wb_rd : 5'b0;
            trace_rd_value <= wb_write ? mem_wb.value : 32'b0;
            trace_store_addr <= (mem_wb.store && !mem_wb.trap) ? mem_wb.address : 32'b0;
            trace_store_data <= (mem_wb.store && !mem_wb.trap) ? mem_wb.write_word : 32'b0;
            trace_store_mask <= (mem_wb.store && !mem_wb.trap) ? mem_wb.write_mask : 4'b0;
         end
      end
   end
endmodule
