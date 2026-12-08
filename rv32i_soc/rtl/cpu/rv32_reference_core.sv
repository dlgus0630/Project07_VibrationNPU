// Multi-cycle architectural reference with separate synchronous IF and LSU ports.
module rv32_reference_core #(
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

    typedef enum logic [2:0] {
        FETCH_REQ, FETCH_RESP, EXECUTE, DATA_REQ, DATA_RESP, HALTED
    } state_t;

    state_t state;
    logic [31:0] pc, instruction, immediate;
    logic [31:0] rs1_value, rs2_value, alu_rhs, alu_result;
    logic [31:0] sequential_pc, target_pc;
    logic        equal, less_signed, less_unsigned, branch_taken;
    logic [31:0] lsu_address, lsu_write_word, lsu_load_value;
    logic [3:0]  lsu_write_strobe;
    logic        lsu_misaligned;
    logic        execute_fault, execute_memory, execute_write;
    logic [31:0] execute_value, execute_next_pc;
    trap_cause_t execute_cause;
    logic        retire, trap, register_write, store_retire;
    logic [31:0] write_value, next_pc, reported_instruction;
    trap_cause_t trap_cause;
    logic [2:0] funct3;
    logic [4:0] rd;
    op_kind_t kind;
    imm_fmt_t imm_format;
    alu_op_t alu_op;

    assign funct3 = instruction[14:12];
    assign rd = instruction[11:7];
    assign sequential_pc = pc + 32'd4;
    assign target_pc = (kind == OP_JALR) ? (alu_result & 32'hffff_fffe) : pc + immediate;

    rv32_decoder u_decode (.instruction, .kind, .imm_format, .alu_op);
    rv32_immediate u_immediate (.instruction, .format(imm_format), .immediate);
    rv32_regfile u_registers (
        .clk, .reset, .rs1(instruction[19:15]), .rs2(instruction[24:20]), .rd,
        .write_enable(register_write), .write_data(write_value),
        .rs1_data(rs1_value), .rs2_data(rs2_value)
    );
    assign alu_rhs = (imm_format == IMM_I || kind == OP_STORE) ? immediate : rs2_value;
    rv32_alu u_alu (
        .op(alu_op), .lhs(rs1_value), .rhs(alu_rhs), .result(alu_result),
        .equal, .less_signed, .less_unsigned
    );
    rv32_lsu u_lsu (
        .effective_address(alu_result), .store_data(rs2_value), .read_word(data_resp_data),
        .funct3, .misaligned(lsu_misaligned), .bus_address(lsu_address),
        .write_word(lsu_write_word), .load_value(lsu_load_value), .write_strobe(lsu_write_strobe)
    );

    always_comb begin : branch_condition_comb
        case (funct3)
            3'd0: branch_taken = equal;
            3'd1: branch_taken = !equal;
            3'd4: branch_taken = less_signed;
            3'd5: branch_taken = !less_signed;
            3'd6: branch_taken = less_unsigned;
            3'd7: branch_taken = !less_unsigned;
            default: branch_taken = 1'b0;
        endcase
    end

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
                    OP_LUI: execute_value = immediate;
                    OP_AUIPC: execute_value = pc + immediate;
                    default: execute_value = alu_result;
                endcase
            end
            OP_JAL, OP_JALR, OP_BRANCH: begin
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
            OP_FENCE: ;  // Earlier memory operations have received their response.
            OP_ECALL, OP_EBREAK: begin
                execute_fault = 1'b1;
                execute_cause = (kind == OP_ECALL) ? CAUSE_ECALL : CAUSE_BREAKPOINT;
            end
            default: execute_fault = 1'b1;
        endcase
    end

    assign if_req_valid = !reset && state == FETCH_REQ && pc[1:0] == 0;
    assign if_req_addr = pc;
    assign if_resp_ready = !reset && state == FETCH_RESP;
    assign data_req_valid = !reset && state == DATA_REQ;
    assign data_req_addr = lsu_address;
    assign data_req_wdata = (kind == OP_STORE) ? lsu_write_word : 32'b0;
    assign data_req_wstrb = (kind == OP_STORE) ? lsu_write_strobe : 4'b0;
    assign data_resp_ready = !reset && state == DATA_RESP;
    assign halted = state == HALTED;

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
            FETCH_REQ: if (pc[1:0] != 0) begin
                trap = 1'b1;
                trap_cause = CAUSE_TARGET_ALIGN;
                reported_instruction = 32'b0;
            end
            FETCH_RESP: if (if_resp_valid && if_resp_error) begin
                trap = 1'b1;
                trap_cause = CAUSE_FETCH_ACCESS;
                reported_instruction = 32'b0;
            end
            EXECUTE: begin
                trap = execute_fault;
                trap_cause = execute_cause;
                retire = !execute_fault && !execute_memory;
                register_write = retire && execute_write && rd != 0;
                write_value = execute_value;
                next_pc = execute_next_pc;
            end
            DATA_RESP: if (data_resp_valid) begin
                trap = data_resp_error;
                trap_cause = (kind == OP_LOAD) ? CAUSE_LOAD_ACCESS : CAUSE_STORE_ACCESS;
                retire = !data_resp_error;
                register_write = retire && kind == OP_LOAD && rd != 0;
                store_retire = retire && kind == OP_STORE;
                write_value = lsu_load_value;
            end
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin : instruction_state_proc
        if (reset) begin
            pc <= RESET_PC;
            instruction <= 32'b0;
            state <= FETCH_REQ;
        end else if (trap) begin
            state <= HALTED;
        end else if (retire) begin
            pc <= next_pc;
            state <= FETCH_REQ;
        end else begin
            case (state)
                FETCH_REQ: if (if_req_ready) state <= FETCH_RESP;
                FETCH_RESP: if (if_resp_valid) begin
                    instruction <= if_resp_data;
                    state <= EXECUTE;
                end
                EXECUTE: if (execute_memory) state <= DATA_REQ;
                DATA_REQ: if (data_req_ready) state <= DATA_RESP;
                default: ;
            endcase
        end
    end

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
        end else begin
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
