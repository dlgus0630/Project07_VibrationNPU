//------------------------------------------------------------
// rv32_pipeline_core (비교 실험 DF) : load 응답 직접 우회판 RV32I 5단 파이프라인 코어
//------------------------------------------------------------
// 영역 : RV32I SoC 비교 실험 alt_direct_fwd (rv32i_soc/experiments/alt_direct_fwd/rtl)
// 동작 : M2 코어(rtl/pipeline/rv32_pipeline_core.sv)와 이름·포트가 같아 그대로 바꿔 끼운다.
//        다른 곳은 EX 피연산자 선택과 load-use 정지 둘뿐이다 (experiments/alt_direct_fwd/README.md).
//        EX   우회 경로를 rv32_forwarding_df로 바꿔, 오류 없이 받은 load 응답을 받는 클럭에 EX가 바로 쓴다.
//        위험 : load-use 정지는 load 응답을 받기 전까지만이다.
//        나머지 단계(IF, ID, MEM, WB)와 예외 우선순위는 M2 코어와 같다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_pipeline_core #(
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
   // 상태와 명령 완료 기록 (trace)
   output logic        halted,              // trap으로 멈춤
   output logic        trace_valid,         // 명령 하나 끝남 (한 클럭)
   output logic        trace_trap,
   output logic [31:0] trace_pc,
   output logic [31:0] trace_instruction,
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
      logic [3:0] write_mask;
      logic rd_write;
      logic store;
      logic trap;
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
   logic id_issue;              // ID 명령을 EX로 넘김
   logic wb_write;              // WB가 이번 클럭에 레지스터에 씀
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
   logic load_data_valid;       // DF : 이 클럭에 load 응답을 오류 없이 받음 (EX가 쓸 수 있음)
   logic forward_load;          // DF : load 응답 값으로 바로 우회함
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
   logic mem_access;            // load·store라 버스를 씀
   logic mem_request_sent;      // 요청을 이미 냄 (응답 기다림)
   logic mem_complete;          // 이번 클럭에 MEM 단계가 끝남
   logic mem_trap;
   logic mem_ready;             // MEM이 새 명령을 받을 수 있음
   trap_cause_t mem_cause;
   // 흐름 제어
   logic ex_issue;              // EX 명령을 MEM으로 넘김
   logic pipeline_redirect;     // EX의 분기·점프로 주소 바꿈
   logic stop_fetch;            // 예외로 명령 읽기를 멈춤
   logic flush_younger;         // 더 젊은 IF·ID 명령을 비움
   logic trap_in_flight;        // 예외 명령이 WB로 가는 중

   //---------------------------------------------------------
   // IF : 요청·응답과 잘못된 경로의 응답 버리기
   //---------------------------------------------------------
   rv32_fetch #(
      .RESET_PC (RESET_PC)
   ) u_fetch (
      .clk              (clk),
      .reset            (reset),
      .redirect         (pipeline_redirect),
      .stop             (stop_fetch),
      .redirect_pc      (ex_target),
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
   //---------------------------------------------------------
   assign id_rs1 = if_id.instruction[19:15];
   assign id_rs2 = if_id.instruction[24:20];
   assign wb_rd = mem_wb.instruction[11:7];
   assign wb_write = mem_wb.valid && !mem_wb.trap && mem_wb.rd_write && wb_rd != 0 && !halted;
   assign id_use_rs1 = id_kind == OP_ALU || id_kind == OP_BRANCH || id_kind == OP_JALR ||
                       id_kind == OP_LOAD || id_kind == OP_STORE;
   assign id_use_rs2 = (id_kind == OP_ALU && id_imm_format == IMM_NONE) ||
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
   // DF : 정렬한 load 응답이 받는 클럭에 EX로 바로 간다.
   //---------------------------------------------------------
   rv32_forwarding_df u_forwarding (
      .rs1            (id_ex.rs1),
      .rs2            (id_ex.rs2),
      .mem_rd         (ex_mem.instruction[11:7]),
      .wb_rd          (wb_rd),
      .use_rs1        (id_ex.use_rs1),
      .use_rs2        (id_ex.use_rs2),
      .mem_write      (ex_mem.valid && !ex_mem.trap && ex_mem.rd_write),
      .mem_load       (ex_mem.load),
      .wb_write       (wb_write),
      .load_ready     (load_data_valid),
      .latched_rs1    (id_ex.rs1_value),
      .latched_rs2    (id_ex.rs2_value),
      .mem_value      (ex_mem.result),
      .load_value     (mem_load_value),
      .wb_value       (mem_wb.value),
      .operand_a      (operand_a),
      .operand_b      (operand_b),
      .load_use_stall (load_use_stall),
      .forward_mem    (forward_mem),
      .forward_wb     (forward_wb),
      .forward_load   (forward_load)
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

   assign ex_trap = id_ex.trap || ex_fault || ((ex_load || ex_store) && ex_misaligned);

   // EX 예외 원인 우선순위 : 앞 단계(IF) 예외 → load·store 정렬 오류 → 실행 예외
   always_comb begin : ex_fault_priority_comb
      ex_trap_cause = ex_cause;
      if (ex_load || ex_store) begin
         ex_trap_cause = ex_load ? CAUSE_LOAD_ALIGN : CAUSE_STORE_ALIGN;
      end
      if (id_ex.trap) begin
         ex_trap_cause = id_ex.cause;
      end
   end

   //---------------------------------------------------------
   // MEM : 요청 하나를 내고 응답이 올 때까지 명령을 붙잡는다
   //---------------------------------------------------------
   assign mem_access = ex_mem.valid && !ex_mem.trap && (ex_mem.load || ex_mem.store);
   assign data_req_valid = mem_access && !mem_request_sent && !reset && !halted;
   assign data_resp_ready = mem_access && mem_request_sent && !reset && !halted;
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

   // DF : 오류 없이 받은 load 응답만 EX가 쓸 수 있다.
   assign load_data_valid = mem_access && ex_mem.load &&
                            data_resp_valid && data_resp_ready && !data_resp_error;
   assign mem_complete = ex_mem.valid && (!mem_access || (data_resp_valid && data_resp_ready));
   assign mem_trap = mem_complete && (ex_mem.trap || (mem_access && data_resp_error));
   assign mem_cause = ex_mem.trap ? ex_mem.cause : (ex_mem.load ? CAUSE_LOAD_ACCESS : CAUSE_STORE_ACCESS);
   assign mem_ready = !ex_mem.valid || mem_complete;

   //---------------------------------------------------------
   // 흐름 제어
   // 더 오래된 MEM 예외는 같은 클럭의 더 젊은 EX redirect보다 우선한다.
   //---------------------------------------------------------
   assign ex_issue = id_ex.valid && mem_ready && !mem_trap && !load_use_stall && !halted;
   assign pipeline_redirect = ex_issue && ex_redirect && !ex_trap;
   assign stop_fetch = mem_trap || (ex_issue && ex_trap);
   assign flush_younger = pipeline_redirect || stop_fetch;
   assign id_issue = if_id.valid && (!id_ex.valid || ex_issue) && !flush_younger && !trap_in_flight;
   assign fetch_ready = (!if_id.valid || id_issue) && !trap_in_flight;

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
            ex_mem.result <= ex_result;
            ex_mem.address <= ex_address;
            ex_mem.write_word <= ex_write_word;
            ex_mem.write_mask <= ex_write_mask;
            ex_mem.rd_write <= ex_rd_write;
            ex_mem.load <= ex_load;
            ex_mem.store <= ex_store;
            ex_mem.trap <= ex_trap;
            ex_mem.cause <= ex_trap_cause;
         end
      end
      else if (data_req_valid && data_req_ready) begin
         mem_request_sent <= 1'b1;
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : MEM → WB 레지스터 (MEM이 끝난 클럭에 저장)
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : mem_wb_proc
      if (reset) begin
         mem_wb <= '0;
      end
      else begin
         mem_wb.valid <= mem_complete;
         if (mem_complete) begin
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
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : WB 완료, trace, 멈춤
   // WB에 명령이 있는 클럭의 다음 클럭에 trace를 한 클럭 낸다. trap이면 halted.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : retire_proc
      if (reset) begin
         halted <= 1'b0;
         trap_in_flight <= 1'b0;
         trace_valid <= 1'b0;
         trace_trap <= 1'b0;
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
         if (stop_fetch) begin
            trap_in_flight <= 1'b1;
         end
         trace_valid <= mem_wb.valid && !halted;
         if (mem_wb.valid && !halted) begin
            if (mem_wb.trap) begin
               halted <= 1'b1;
            end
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
