module tb_muldiv;
    logic clk = 0, reset = 1, start = 0, consume = 0;
    logic [2:0] operation;
    logic [31:0] lhs, rhs;
    logic busy_fast, valid_fast, busy_other, valid_other;
    logic [31:0] fast_result, other_result;

    always #5 clk = !clk;
    rv32_muldiv fast_unit (
        .clk, .reset, .start, .consume, .operation, .lhs, .rhs,
        .busy(busy_fast), .valid(valid_fast), .result(fast_result)
    );
    rv32_muldiv #(.SERIAL_MULTIPLY(1), .DIVIDE_STEPS(2)) other_unit (
        .clk, .reset, .start, .consume, .operation, .lhs, .rhs,
        .busy(busy_other), .valid(valid_other), .result(other_result)
    );

    assert property (@(posedge clk) disable iff (reset)
        valid_fast && !consume |=> valid_fast && $stable(fast_result))
        else $fatal(1, "Fast M result changed before consumption");
    assert property (@(posedge clk) disable iff (reset)
        valid_other && !consume |=> valid_other && $stable(other_result))
        else $fatal(1, "Alternate M result changed before consumption");

    initial begin : test_proc
        int descriptor, fields, count, fast_cycles, other_cycles;
        logic [31:0] expected;
        logic corner;
        count = 0;
        operation = 0;
        lhs = 0;
        rhs = 0;
        descriptor = $fopen("m_vectors.txt", "r");
        if (!descriptor) $fatal(1, "Cannot open math oracle vectors");
        repeat (2) @(negedge clk);
        reset = 0;
        while (!$feof(descriptor)) begin
            fields = $fscanf(descriptor, "%h %h %h %h\n", operation, lhs, rhs, expected);
            if (fields != 4) $fatal(1, "Malformed math vector");
            start = 1;
            @(negedge clk);
            start = 0;
            fast_cycles = 0;
            other_cycles = 0;
            while (!(valid_fast && valid_other)) begin
                if (!valid_fast) fast_cycles++;
                if (!valid_other) other_cycles++;
                if (fast_cycles > 32 || other_cycles > 32) $fatal(1, "M operation timeout");
                @(negedge clk);
            end
            if (fast_result !== expected || other_result !== expected)
                $fatal(1, "M mismatch op=%h lhs=%h rhs=%h fast=%h other=%h expected=%h",
                       operation, lhs, rhs, fast_result, other_result, expected);
            corner = rhs == 0 || (!operation[0] && lhs == 32'h80000000 && rhs == 32'hffffffff);
            if (operation < 4) begin
                if (fast_cycles != 1 || other_cycles != 32) $fatal(1, "Unexpected multiply latency");
            end else if (fast_cycles != (corner ? 0 : 32) || other_cycles != (corner ? 0 : 16)) begin
                $fatal(1, "Unexpected divide latency");
            end
            repeat (2) @(negedge clk);
            consume = 1;
            @(negedge clk);
            consume = 0;
            if (busy_fast || valid_fast || busy_other || valid_other)
                $fatal(1, "Handshake left an unfinished command");
            count++;
        end
        $fclose(descriptor);
        operation = 4;
        lhs = 1234;
        rhs = 3;
        start = 1;
        @(negedge clk);
        start = 0;
        if (!busy_fast || !busy_other) $fatal(1, "Reset stimulus did not reach a busy divide");
        reset = 1;
        @(negedge clk);
        if (busy_fast || valid_fast || busy_other || valid_other)
            $fatal(1, "Reset did not abort divide");
        $display("M_VECTORS %0d", count);
        $display("PASS tb_muldiv");
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "M unit timeout");
    end
endmodule
