module tb_machine_csrs;
    logic clk = 0, reset = 1, timer_irq = 0, external_irq = 0;
    logic [11:0] csr_address = 0;
    logic [1:0] csr_operation = 1;
    logic [31:0] csr_operand = 0, csr_read_data;
    logic csr_write_intent = 0, csr_commit = 0, csr_illegal;
    logic trap_enter = 0, trap_interrupt = 0, mret = 0;
    logic [3:0] trap_cause = 0, irq_cause;
    logic [31:0] trap_pc = 0, trap_value = 0, trap_vector, return_pc;
    logic irq_eligible;

    rv32_machine_csrs dut (.*);
    always #5 clk = !clk;

    task automatic write_csr(input logic [11:0] address, input logic [31:0] value,
                             input logic [1:0] operation = 1);
        csr_address = address;
        csr_operation = operation;
        csr_operand = value;
        csr_write_intent = 1;
        csr_commit = 1;
        @(negedge clk);
        csr_commit = 0;
        csr_write_intent = 0;
    endtask

    task automatic read_csr(input logic [11:0] address, input logic [31:0] expected);
        csr_address = address;
        #1;
        if (csr_illegal || csr_read_data !== expected)
            $fatal(1, "CSR %h expected %h got %h", address, expected, csr_read_data);
        @(negedge clk);
    endtask

    initial begin : test_proc
        repeat (2) @(negedge clk);
        reset = 0;
        read_csr(12'h300, 32'h1800);
        read_csr(12'h301, 32'h40001100);
        write_csr(12'h305, 32'h101);
        write_csr(12'h304, '1);
        read_csr(12'h304, 32'h880);
        write_csr(12'h300, 8, 2);
        external_irq = 1;
        timer_irq = 1;
        #1;
        if (!irq_eligible || irq_cause != 11) $fatal(1, "External priority");
        @(negedge clk);
        trap_pc = 32'h48;
        trap_interrupt = 1;
        trap_cause = 11;
        trap_enter = 1;
        #1;
        if (trap_vector != 32'h12c) $fatal(1, "Vectored trap address");
        @(negedge clk);
        trap_enter = 0;
        read_csr(12'h341, 32'h48);
        read_csr(12'h342, 32'h8000000b);
        read_csr(12'h300, 32'h1880);
        read_csr(12'h344, 32'h880);
        write_csr(12'h344, 0);
        read_csr(12'h344, 32'h880);
        external_irq = 0;
        mret = 1;
        @(negedge clk);
        mret = 0;
        if (return_pc != 32'h48 || !irq_eligible || irq_cause != 7)
            $fatal(1, "MRET state or timer pending");
        timer_irq = 0;
        read_csr(12'h300, 32'h1888);
        write_csr(12'h341, 32'h4b);
        read_csr(12'h341, 32'h48);
        write_csr(12'h305, 32'h103);
        read_csr(12'h305, 32'h100);
        read_csr(12'hf14, 0);
        csr_write_intent = 1;
        #1;
        if (!csr_illegal) $fatal(1, "Read-only CSR write accepted");
        csr_write_intent = 0;
        csr_address = 12'h777;
        #1;
        if (!csr_illegal) $fatal(1, "Unknown CSR accepted");
        $display("PASS tb_machine_csrs");
        $finish;
    end
endmodule
