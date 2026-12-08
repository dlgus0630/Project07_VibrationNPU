// Single implemented privilege level (M). Interrupt inputs are synchronous levels.
module rv32_machine_csrs (
    input  logic clk, reset, timer_irq, external_irq,
    input  logic [11:0] csr_address,
    input  logic [1:0] csr_operation,
    input  logic [31:0] csr_operand,
    input  logic csr_write_intent, csr_commit,
    output logic [31:0] csr_read_data,
    output logic csr_illegal,
    input  logic trap_enter, trap_interrupt, mret,
    input  logic [3:0] trap_cause,
    input  logic [31:0] trap_pc, trap_value,
    output logic irq_eligible,
    output logic [3:0] irq_cause,
    output logic [31:0] trap_vector, return_pc
);
    localparam logic [31:0] IRQ_MASK = 32'h0000_0880;
    localparam logic [31:0] M_STATUS_MPP = 32'h0000_1800;
    logic mie_global, previous_mie;
    logic [31:0] mie, mtvec, mscratch, mepc, mcause, mtval;
    logic [31:0] pending, active, csr_write_data, vector_base;

    assign pending = {20'b0, external_irq, 3'b0, timer_irq, 7'b0};
    assign active = mie & pending;
    assign irq_eligible = mie_global && active != 0;
    assign irq_cause = active[11] ? 4'd11 : 4'd7;
    assign vector_base = {mtvec[31:2], 2'b00};
    assign trap_vector = (mtvec[0] && trap_interrupt) ? vector_base + {26'b0, trap_cause, 2'b00} :
                         vector_base;
    assign return_pc = mepc;

    always_comb begin : csr_read_comb
        csr_illegal = 0;
        csr_read_data = '0;
        case (csr_address)
            12'h300: csr_read_data = M_STATUS_MPP | {24'b0, previous_mie, 3'b0, mie_global, 3'b0};
            12'h301: csr_read_data = 32'h4000_1100; // RV32, I and M. Constant WARL.
            12'h304: csr_read_data = mie;
            12'h305: csr_read_data = mtvec;
            12'h340: csr_read_data = mscratch;
            12'h341: csr_read_data = mepc;
            12'h342: csr_read_data = mcause;
            12'h343: csr_read_data = mtval;
            12'h344: csr_read_data = pending;       // Implemented bits are driven by hardware.
            12'hf14: csr_illegal = csr_write_intent; // mhartid is read-only.
            default: csr_illegal = 1;
        endcase
    end

    always_comb begin : csr_operation_comb
        case (csr_operation)
            2'b10: csr_write_data = csr_read_data | csr_operand;
            2'b11: csr_write_data = csr_read_data & ~csr_operand;
            default: csr_write_data = csr_operand;
        endcase
    end

    always_ff @(posedge clk) begin : architectural_csrs_proc
        if (reset) begin
            mie_global <= 0;
            previous_mie <= 0;
            mie <= 0;
            mtvec <= 0;
            mscratch <= 0;
            mepc <= 0;
            mcause <= 0;
            mtval <= 0;
        end else if (trap_enter) begin
            mepc <= {trap_pc[31:2], 2'b00};
            mcause <= {trap_interrupt, 27'b0, trap_cause};
            mtval <= trap_value;
            previous_mie <= mie_global;
            mie_global <= 0;
        end else if (mret) begin
            mie_global <= previous_mie;
            previous_mie <= 1;
        end else if (csr_commit && csr_write_intent && !csr_illegal) begin
            case (csr_address)
                12'h300: begin
                    mie_global <= csr_write_data[3];
                    previous_mie <= csr_write_data[7];
                end
                12'h304: mie <= csr_write_data & IRQ_MASK;
                12'h305: mtvec <= {csr_write_data[31:2], 1'b0, csr_write_data[1:0] == 2'b01};
                12'h340: mscratch <= csr_write_data;
                12'h341: mepc <= {csr_write_data[31:2], 2'b00};
                12'h342: mcause <= csr_write_data;
                12'h343: mtval <= csr_write_data;
                default: ; // misa and the hardware pending bits keep their values.
            endcase
        end
    end
endmodule
