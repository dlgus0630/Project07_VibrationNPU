//------------------------------------------------------------
// rv32_reference_core : 여러 클럭에 명령 하나씩 처리하는 RV32I 기준 코어
//------------------------------------------------------------
// 영역 : RV32I SoC CPU (rv32i_soc/rtl/cpu). 파이프라인 코어를 확인할 때 쓰는 구조 기준이다.
// 동작 : 명령 읽기(IF)와 데이터(LSU) 포트를 따로 두고, 상태를 차례로 지난다.
//          FETCH_REQ → FETCH_RESP → EXECUTE → (load·store면 DATA_REQ → DATA_RESP) → FETCH_REQ
//        명령이 끝나는(retire) 클럭에 pc를 바꾸고 다음 클럭에 trace를 한 클럭 낸다.
//        예외(trap)가 나면 HALTED에서 멈춘다 (trap 처리기 없음).
//          명령 주소 정렬 오류, 명령 읽기 접근 오류, 잘못된 명령, ECALL·EBREAK,
//          load·store 정렬 오류, load·store 접근 오류
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_reference_core #(
   parameter logic [31:0] RESET_PC = 32'h0000_0000   // 리셋 뒤 첫 명령 주소
) (
   // 입력 신호
   input  logic        clk,                 // 클럭
   input  logic        reset,               // 동기 리셋 (active high : '1' = 리셋)

   // 명령 메모리 (IF) 요청·응답
   output logic        if_req_valid,
   input  logic        if_req_ready,
   output logic [31:0] if_req_addr,
   input  logic        if_resp_valid,
   output logic        if_resp_ready,
   input  logic [31:0] if_resp_data,
   input  logic        if_resp_error,

   // 데이터 메모리 (LSU) 요청·응답
   output logic        data_req_valid,
   input  logic        data_req_ready,
   output logic [31:0] data_req_addr,
   output logic [31:0] data_req_wdata,
   output logic [3:0]  data_req_wstrb,      // 0이면 읽기
   input  logic        data_resp_valid,
   output logic        data_resp_ready,
   input  logic [31:0] data_resp_data,
   input  logic        data_resp_error,

   // 상태와 명령 완료 기록 (trace)
   output logic        halted,              // trap으로 멈춤
   output logic        trace_valid,         // 명령 하나 끝남 (한 클럭)
   output logic        trace_trap,          // 그 명령이 trap
   output logic [31:0] trace_pc,
   output logic [31:0] trace_instruction,   // 명령 읽기 오류면 0
   output logic [3:0]  trace_cause,         // trap 원인 (trap 아니면 0)
   output logic [4:0]  trace_rd,            // 쓴 레지스터 (안 썼으면 0)
   output logic [31:0] trace_rd_value,
   output logic [31:0] trace_store_addr,    // store 주소 (store 아니면 0)
   output logic [31:0] trace_store_data,
   output logic [3:0]  trace_store_mask
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // FSM 상태
   //---------------------------------------------------------
   typedef enum logic [2:0] {
      FETCH_REQ,    // 명령 읽기 요청
      FETCH_RESP,   // 명령 응답 기다림
      EXECUTE,      // 실행 (load·store가 아니면 이 클럭에 끝남)
      DATA_REQ,     // 데이터 요청
      DATA_RESP,    // 데이터 응답 기다림
      HALTED        // trap으로 멈춤
   } state_t;

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   state_t state;
   logic [31:0] pc;
   logic [31:0] instruction;
   logic [31:0] immediate;
   logic [31:0] rs1_value;
   logic [31:0] rs2_value;
   logic [31:0] alu_rhs;
   logic [31:0] alu_result;
   logic [31:0] sequential_pc;           // pc + 4
   logic [31:0] target_pc;               // 분기·점프 목적지
   logic        equal;
   logic        less_signed;
   logic        less_unsigned;
   logic        branch_taken;
   logic [31:0] lsu_address;
   logic [31:0] lsu_write_word;
   logic [31:0] lsu_load_value;
   logic [3:0]  lsu_write_strobe;
   logic        lsu_misaligned;
   // 실행 결과
   logic        execute_fault;
   logic        execute_memory;          // load·store라 DATA_REQ로 감
   logic        execute_write;
   logic [31:0] execute_value;
   logic [31:0] execute_next_pc;
   trap_cause_t execute_cause;
   // 명령 완료
   logic        retire;                  // 이번 클럭에 명령이 끝남
   logic        trap;                    // 이번 클럭에 trap
   logic        register_write;
   logic        store_retire;
   logic [31:0] write_value;
   logic [31:0] next_pc;
   logic [31:0] reported_instruction;    // trace에 적을 명령
   trap_cause_t trap_cause;
   // 명령 필드와 해독 결과
   logic [2:0] funct3;
   logic [4:0] rd;
   op_kind_t kind;
   imm_fmt_t imm_format;
   alu_op_t alu_op;

   assign funct3 = instruction[14:12];
   assign rd = instruction[11:7];
   assign sequential_pc = pc + 32'd4;
   assign target_pc = (kind == OP_JALR) ? (alu_result & 32'hffff_fffe) : pc + immediate;

   //---------------------------------------------------------
   // 하위 모듈 : 해독, 즉시값, 레지스터 파일, ALU, LSU
   //---------------------------------------------------------
   rv32_decoder u_decode (
      .instruction (instruction),
      .kind        (kind),
      .imm_format  (imm_format),
      .alu_op      (alu_op)
   );

   rv32_immediate u_immediate (
      .instruction (instruction),
      .format      (imm_format),
      .immediate   (immediate)
   );

   rv32_regfile u_registers (
      // 입력 신호
      .clk          (clk),
      .reset        (reset),
      .rs1          (instruction[19:15]),
      .rs2          (instruction[24:20]),
      .rd           (rd),
      .write_enable (register_write),
      .write_data   (write_value),

      // 출력 신호
      .rs1_data     (rs1_value),
      .rs2_data     (rs2_value)
   );

   assign alu_rhs = (imm_format == IMM_I || kind == OP_STORE) ? immediate : rs2_value;

   rv32_alu u_alu (
      // 입력 신호
      .op            (alu_op),
      .lhs           (rs1_value),
      .rhs           (alu_rhs),

      // 출력 신호
      .result        (alu_result),
      .equal         (equal),
      .less_signed   (less_signed),
      .less_unsigned (less_unsigned)
   );

   rv32_lsu u_lsu (
      // 입력 신호
      .effective_address (alu_result),
      .store_data        (rs2_value),
      .read_word         (data_resp_data),
      .funct3            (funct3),

      // 출력 신호
      .misaligned        (lsu_misaligned),
      .bus_address       (lsu_address),
      .write_word        (lsu_write_word),
      .load_value        (lsu_load_value),
      .write_strobe      (lsu_write_strobe)
   );

   //---------------------------------------------------------
   // 조합 논리 : 분기 조건 (BEQ, BNE, BLT, BGE, BLTU, BGEU)
   //---------------------------------------------------------
   always_comb begin : branch_condition_comb
      case (funct3)
         3'd0:    branch_taken = equal;
         3'd1:    branch_taken = !equal;
         3'd4:    branch_taken = less_signed;
         3'd5:    branch_taken = !less_signed;
         3'd6:    branch_taken = less_unsigned;
         3'd7:    branch_taken = !less_unsigned;
         default: branch_taken = 1'b0;
      endcase
   end

   //---------------------------------------------------------
   // 조합 논리 : EXECUTE 상태의 결과
   //---------------------------------------------------------
   always_comb begin : execute_control_comb
      execute_next_pc = sequential_pc;
      execute_value = 32'b0;
      execute_write = 1'b0;
      execute_memory = 1'b0;
      execute_fault = 1'b0;
      execute_cause = CAUSE_ILLEGAL;

      case (kind)
         OP_ALU, OP_LUI, OP_AUIPC: begin
            execute_write = 1'b1;
            case (kind)
               OP_LUI:   execute_value = immediate;
               OP_AUIPC: execute_value = pc + immediate;
               default:  execute_value = alu_result;
            endcase
         end
         OP_JAL, OP_JALR, OP_BRANCH: begin
            // 점프와 성립한 분기 : 목적지가 4의 배수가 아니면 정렬 오류
            if (kind != OP_BRANCH || branch_taken) begin
               execute_next_pc = target_pc;
               execute_fault = target_pc[1:0] != 0;
               execute_cause = CAUSE_TARGET_ALIGN;
            end
            execute_write = kind != OP_BRANCH;
            execute_value = sequential_pc;
         end
         OP_LOAD, OP_STORE: begin
            execute_memory = 1'b1;
            execute_fault = lsu_misaligned;
            execute_cause = (kind == OP_LOAD) ? CAUSE_LOAD_ALIGN : CAUSE_STORE_ALIGN;
         end
         OP_FENCE: ;   // 앞선 메모리 접근은 이미 응답을 받았다
         OP_ECALL, OP_EBREAK: begin
            execute_fault = 1'b1;
            execute_cause = (kind == OP_ECALL) ? CAUSE_ECALL : CAUSE_BREAKPOINT;
         end
         default: execute_fault = 1'b1;
      endcase
   end

   //---------------------------------------------------------
   // 조합 논리 : 메모리 포트
   //---------------------------------------------------------
   assign if_req_valid = !reset && state == FETCH_REQ && pc[1:0] == 0;
   assign if_req_addr = pc;
   assign if_resp_ready = !reset && state == FETCH_RESP;
   assign data_req_valid = !reset && state == DATA_REQ;
   assign data_req_addr = lsu_address;
   assign data_req_wdata = (kind == OP_STORE) ? lsu_write_word : 32'b0;
   assign data_req_wstrb = (kind == OP_STORE) ? lsu_write_strobe : 4'b0;
   assign data_resp_ready = !reset && state == DATA_RESP;
   assign halted = state == HALTED;

   //---------------------------------------------------------
   // 조합 논리 : 명령 완료와 trap 판단 (상태별)
   //---------------------------------------------------------
   always_comb begin : completion_comb
      retire = 1'b0;
      trap = 1'b0;
      register_write = 1'b0;
      store_retire = 1'b0;
      write_value = 32'b0;
      next_pc = sequential_pc;
      reported_instruction = instruction;
      trap_cause = CAUSE_ILLEGAL;

      case (state)
         // 명령 주소 정렬 오류 : 요청을 내지 않고 바로 trap
         FETCH_REQ: begin
            if (pc[1:0] != 0) begin
               trap = 1'b1;
               trap_cause = CAUSE_TARGET_ALIGN;
               reported_instruction = 32'b0;
            end
         end
         FETCH_RESP: begin
            if (if_resp_valid && if_resp_error) begin
               trap = 1'b1;
               trap_cause = CAUSE_FETCH_ACCESS;
               reported_instruction = 32'b0;
            end
         end
         EXECUTE: begin
            trap = execute_fault;
            trap_cause = execute_cause;
            retire = !execute_fault && !execute_memory;
            register_write = retire && execute_write && rd != 0;
            write_value = execute_value;
            next_pc = execute_next_pc;
         end
         DATA_RESP: begin
            if (data_resp_valid) begin
               trap = data_resp_error;
               trap_cause = (kind == OP_LOAD) ? CAUSE_LOAD_ACCESS : CAUSE_STORE_ACCESS;
               retire = !data_resp_error;
               register_write = retire && kind == OP_LOAD && rd != 0;
               store_retire = retire && kind == OP_STORE;
               write_value = lsu_load_value;
            end
         end
         default: ;
      endcase
   end

   //---------------------------------------------------------
   // 순차 논리 : 명령 상태
   // 우선순위 : reset → trap(HALTED) → retire(다음 pc, FETCH_REQ) → 상태 진행
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : instruction_state_proc
      if (reset) begin
         pc <= RESET_PC;
         instruction <= 32'b0;
         state <= FETCH_REQ;
      end
      else if (trap) begin
         state <= HALTED;
      end
      else if (retire) begin
         pc <= next_pc;
         state <= FETCH_REQ;
      end
      else begin
         case (state)
            FETCH_REQ: begin
               if (if_req_ready) begin
                  state <= FETCH_RESP;
               end
            end
            FETCH_RESP: begin
               if (if_resp_valid) begin
                  instruction <= if_resp_data;
                  state <= EXECUTE;
               end
            end
            EXECUTE: begin
               if (execute_memory) begin
                  state <= DATA_REQ;
               end
            end
            DATA_REQ: begin
               if (data_req_ready) begin
                  state <= DATA_RESP;
               end
            end
            default: ;
         endcase
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : trace (명령이 끝나거나 trap인 클럭의 다음 클럭에 한 클럭)
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : retire_trace_proc
      if (reset) begin
         trace_valid <= 1'b0;
         trace_trap <= 1'b0;
         trace_pc <= 32'b0;
         trace_instruction <= 32'b0;
         trace_cause <= 4'b0;
         trace_rd <= 5'b0;
         trace_rd_value <= 32'b0;
         trace_store_addr <= 32'b0;
         trace_store_data <= 32'b0;
         trace_store_mask <= 4'b0;
      end
      else begin
         trace_valid <= retire || trap;
         if (retire || trap) begin
            trace_trap <= trap;
            trace_pc <= pc;
            trace_instruction <= reported_instruction;
            trace_cause <= trap ? trap_cause : 4'b0;
            trace_rd <= register_write ? rd : 5'b0;
            trace_rd_value <= register_write ? write_value : 32'b0;
            trace_store_addr <= store_retire ? data_req_addr : 32'b0;
            trace_store_data <= store_retire ? data_req_wdata : 32'b0;
            trace_store_mask <= store_retire ? data_req_wstrb : 4'b0;
         end
      end
   end
endmodule
