module tb_regfile;
    logic clk = 0, reset;
    logic [4:0] rs1, rs2, rd;
    logic write_enable;
    logic [31:0] write_data, rs1_data, rs2_data;
    rv32_regfile dut (.*);

    always #5 clk = !clk;

    task automatic write_register(logic [4:0] address, logic [31:0] value);
        @(negedge clk);
        rd = address;
        write_data = value;
        @(posedge clk);
        #1;
    endtask

    initial begin : test_proc
        reset = 1;
        rs1 = 1;
        rs2 = 31;
        rd = 0;
        write_enable = 0;
        write_data = 0;
        @(negedge clk);
        if ({rs1_data, rs2_data} !== 64'b0)
            $fatal(1, "Register file reset");
        reset = 0;
        write_enable = 1;
        write_register(1, 32'habcdef01);
        write_register(31, 32'h80000000);
        if (rs1_data !== 32'habcdef01 || rs2_data !== 32'h80000000)
            $fatal(1, "Dual read and endpoint addresses");
        write_register(0, 32'hffffffff);
        rs1 = 0;
        #1;
        if (rs1_data !== 0)
            $fatal(1, "x0 must read zero");
        write_enable = 0;
        write_register(31, 32'h11111111);
        if (rs2_data !== 32'h80000000)
            $fatal(1, "Disabled write modified register");
        $display("PASS tb_regfile");
        $finish;
    end
endmodule
