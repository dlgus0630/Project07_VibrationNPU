// Comparison variant DF (direct load forwarding). Drop-in for the M2 core with
// the same name and ports. Only the EX operand source and the load-use stall
// differ; see experiments/alt_direct_fwd/README.md.
module rv32_pipeline_core #(
    parameter logic [31:0] RESET_PC = 32'h0000_0000
) (
    input  logic clk, reset,
    output logic        if_req_valid,
    input  logic        if_req_ready,
    output logic [31:0] if_req_addr,
    input  logic        if_resp_valid,
    output logic        if_resp_ready,
    input  logic [31:0] if_resp_data,
    input  logic        if_resp_error,
    output logic        data_req_valid,
    input  logic        data_req_ready,
    output logic [31:0] data_req_addr, data_req_wdata,
    output logic [3:0]  data_req_wstrb,
    input  logic        data_resp_valid,
    output logic        data_resp_ready,
    input  logic [31:0] data_resp_data,
    input  logic        data_resp_error,
    output logic        halted,
    output logic        trace_valid, trace_trap,
    output logic [31:0] trace_pc, trace_instruction,
    output logic [3:0]  trace_cause,
    output logic [4:0]  trace_rd,
    output logic [31:0] trace_rd_value,
    output logic [31:0] trace_store_addr, trace_store_data,
    output logic [3:0]  trace_store_mask
);
    import rv32_pkg::*;

    typedef struct packed {
        logic valid;
        logic [31:0] pc, instruction;
        logic trap;
        trap_cause_t cause;
    } if_id_t;
    typedef struct packed {
        logic valid;
        logic [31:0] pc, instruction, immediate, rs1_value, rs2_value;
        logic [4:0] rs1, rs2;
        logic use_rs1, use_rs2;
        op_kind_t kind;
        imm_fmt_t imm_format;
        alu_op_t alu_op;
        logic trap;
        trap_cause_t cause;
    } id_ex_t;
    typedef struct packed {
        logic valid;
        logic [31:0] pc, instruction, result, address, write_word;
        logic [3:0] write_mask;
        logic rd_write, load, store, trap;
        trap_cause_t cause;
    } ex_mem_t;
    typedef struct packed {
        logic valid;
        logic [31:0] pc, instruction, value, address, write_word;
        logic [3:0] write_mask;
        logic rd_write, store, trap;
        trap_cause_t cause;
    } mem_wb_t;

    if_id_t if_id;
    id_ex_t id_ex;
    ex_mem_t ex_mem;
    mem_wb_t mem_wb;

    logic fetch_valid, fetch_ready, fetch_fault, fetch_discarding;
    logic [31:0] fetch_pc, fetch_instruction;
    trap_cause_t fetch_cause;
    logic [31:0] id_immediate, id_rs1_value, id_rs2_value;
    logic [4:0] id_rs1, id_rs2, wb_rd;
    logic id_use_rs1, id_use_rs2, id_issue, wb_write;
    op_kind_t id_kind;
    alu_op_t id_alu_op;
    imm_fmt_t id_imm_format;
    logic [31:0] operand_a, operand_b, ex_result, ex_address, ex_target;
    logic [31:0] ex_write_word, mem_load_value;
    logic [3:0] ex_write_mask;
    logic load_use_stall, forward_mem, forward_wb;
    logic load_data_valid, forward_load;
    logic ex_rd_write, ex_load, ex_store, ex_redirect, ex_fault, ex_misaligned, ex_trap;
    trap_cause_t ex_cause, ex_trap_cause;
    logic mem_access, mem_request_sent, mem_complete, mem_trap, mem_ready;
    trap_cause_t mem_cause;
    logic ex_issue, pipeline_redirect, stop_fetch, flush_younger, trap_in_flight;

    // IF: request/response ownership and wrong-path draining.
    rv32_fetch #(.RESET_PC(RESET_PC)) u_fetch (
        .clk, .reset,
        .redirect(pipeline_redirect), .stop(stop_fetch), .redirect_pc(ex_target),
        .req_valid(if_req_valid), .req_ready(if_req_ready), .req_addr(if_req_addr),
        .resp_valid(if_resp_valid), .resp_ready(if_resp_ready),
        .resp_data(if_resp_data), .resp_error(if_resp_error),
        .item_valid(fetch_valid), .item_ready(fetch_ready), .item_pc(fetch_pc),
        .item_instruction(fetch_instruction), .item_fault(fetch_fault), .item_cause(fetch_cause),
        .discarding(fetch_discarding)
    );

    // ID: decode and capture operands, with current WB bypass at the ID boundary.
    assign id_rs1 = if_id.instruction[19:15];
    assign id_rs2 = if_id.instruction[24:20];
    assign wb_rd = mem_wb.instruction[11:7];
    assign wb_write = mem_wb.valid && !mem_wb.trap && mem_wb.rd_write && wb_rd != 0 && !halted;
    assign id_use_rs1 = id_kind == OP_ALU || id_kind == OP_BRANCH || id_kind == OP_JALR ||
                        id_kind == OP_LOAD || id_kind == OP_STORE;
    assign id_use_rs2 = (id_kind == OP_ALU && id_imm_format == IMM_NONE) ||
                        id_kind == OP_BRANCH || id_kind == OP_STORE;
    rv32_decoder u_decode (
        .instruction(if_id.instruction), .kind(id_kind), .imm_format(id_imm_format), .alu_op(id_alu_op)
    );
    rv32_immediate u_immediate (
        .instruction(if_id.instruction), .format(id_imm_format), .immediate(id_immediate)
    );
    rv32_regfile u_registers (
        .clk, .reset, .rs1(id_rs1), .rs2(id_rs2), .rd(wb_rd),
        .write_enable(wb_write), .write_data(mem_wb.value), .rs1_data(id_rs1_value), .rs2_data(id_rs2_value)
    );

    // EX: resolving operands before branch, ALU and LSU address calculation.
    // DF: the aligned load response reaches EX in the cycle it is accepted.
    rv32_forwarding_df u_forwarding (
        .rs1(id_ex.rs1), .rs2(id_ex.rs2), .mem_rd(ex_mem.instruction[11:7]), .wb_rd,
        .use_rs1(id_ex.use_rs1), .use_rs2(id_ex.use_rs2),
        .mem_write(ex_mem.valid && !ex_mem.trap && ex_mem.rd_write), .mem_load(ex_mem.load),
        .wb_write, .load_ready(load_data_valid),
        .latched_rs1(id_ex.rs1_value), .latched_rs2(id_ex.rs2_value),
        .mem_value(ex_mem.result), .load_value(mem_load_value), .wb_value(mem_wb.value),
        .operand_a, .operand_b, .load_use_stall, .forward_mem, .forward_wb, .forward_load
    );
    rv32_execute u_execute (
        .kind(id_ex.kind), .alu_op(id_ex.alu_op), .imm_format(id_ex.imm_format),
        .funct3(id_ex.instruction[14:12]), .pc(id_ex.pc), .immediate(id_ex.immediate), .operand_a, .operand_b,
        .rd_write(ex_rd_write), .load(ex_load), .store(ex_store), .redirect(ex_redirect), .fault(ex_fault),
        .cause(ex_cause), .result(ex_result), .effective_address(ex_address), .target_pc(ex_target)
    );
    rv32_lsu u_address (
        .effective_address(ex_address), .store_data(operand_b), .read_word(32'b0),
        .funct3(id_ex.instruction[14:12]), .misaligned(ex_misaligned),
        .bus_address(), .write_word(ex_write_word), .write_strobe(ex_write_mask), .load_value()
    );

    assign ex_trap = id_ex.trap || ex_fault || ((ex_load || ex_store) && ex_misaligned);
    always_comb begin : ex_fault_priority_comb
        ex_trap_cause = ex_cause;
        if (ex_load || ex_store)
            ex_trap_cause = ex_load ? CAUSE_LOAD_ALIGN : CAUSE_STORE_ALIGN;
        if (id_ex.trap)
            ex_trap_cause = id_ex.cause;
    end

    // MEM: hold one native command, then hold the instruction until its response.
    assign mem_access = ex_mem.valid && !ex_mem.trap && (ex_mem.load || ex_mem.store);
    assign data_req_valid = mem_access && !mem_request_sent && !reset && !halted;
    assign data_resp_ready = mem_access && mem_request_sent && !reset && !halted;
    assign data_req_addr = {ex_mem.address[31:2], 2'b00};
    assign data_req_wdata = ex_mem.store ? ex_mem.write_word : 32'b0;
    assign data_req_wstrb = ex_mem.store ? ex_mem.write_mask : 4'b0;

    rv32_lsu u_load_format (
        .effective_address(ex_mem.address), .store_data(32'b0), .read_word(data_resp_data),
        .funct3(ex_mem.instruction[14:12]), .misaligned(), .bus_address(),
        .write_word(), .write_strobe(), .load_value(mem_load_value)
    );

    // DF: only an accepted, error-free load response may be used by EX.
    assign load_data_valid = mem_access && ex_mem.load &&
                             data_resp_valid && data_resp_ready && !data_resp_error;
    assign mem_complete = ex_mem.valid && (!mem_access || (data_resp_valid && data_resp_ready));
    assign mem_trap = mem_complete && (ex_mem.trap || (mem_access && data_resp_error));
    assign mem_cause = ex_mem.trap ? ex_mem.cause : (ex_mem.load ? CAUSE_LOAD_ACCESS : CAUSE_STORE_ACCESS);
    assign mem_ready = !ex_mem.valid || mem_complete;

    // An older MEM exception beats a younger EX redirect even on the same edge.
    assign ex_issue = id_ex.valid && mem_ready && !mem_trap && !load_use_stall && !halted;
    assign pipeline_redirect = ex_issue && ex_redirect && !ex_trap;
    assign stop_fetch = mem_trap || (ex_issue && ex_trap);
    assign flush_younger = pipeline_redirect || stop_fetch;
    assign id_issue = if_id.valid && (!id_ex.valid || ex_issue) && !flush_younger && !trap_in_flight;
    assign fetch_ready = (!if_id.valid || id_issue) && !trap_in_flight;

    always_ff @(posedge clk) begin : if_id_proc
        if (reset || flush_younger) begin
            if_id <= '0;
        end else if (fetch_ready) begin
            if_id.valid <= fetch_valid;
            if (fetch_valid) begin
                if_id.pc <= fetch_pc;
                if_id.instruction <= fetch_instruction;
                if_id.trap <= fetch_fault;
                if_id.cause <= fetch_cause;
            end
        end
    end

    always_ff @(posedge clk) begin : id_ex_proc
        if (reset || flush_younger) begin
            id_ex <= '0;
        end else if (id_issue) begin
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
        end else if (ex_issue) begin
            id_ex.valid <= 1'b0;
        end else if (id_ex.valid && wb_write) begin
            // If EX is held, preserve any older WB value after MEM/WB is released.
            if (id_ex.use_rs1 && wb_rd == id_ex.rs1) id_ex.rs1_value <= mem_wb.value;
            if (id_ex.use_rs2 && wb_rd == id_ex.rs2) id_ex.rs2_value <= mem_wb.value;
        end
    end

    always_ff @(posedge clk) begin : ex_mem_proc
        if (reset) begin
            ex_mem <= '0;
            mem_request_sent <= 1'b0;
        end else if (mem_ready) begin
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
        end else if (data_req_valid && data_req_ready) begin
            mem_request_sent <= 1'b1;
        end
    end

    always_ff @(posedge clk) begin : mem_wb_proc
        if (reset) begin
            mem_wb <= '0;
        end else begin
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
        end else begin
            if (stop_fetch) trap_in_flight <= 1'b1;
            trace_valid <= mem_wb.valid && !halted;
            if (mem_wb.valid && !halted) begin
                if (mem_wb.trap) halted <= 1'b1;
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
