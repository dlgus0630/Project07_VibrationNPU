module tb_immediate;
    import rv32_pkg::*;
    imm_fmt_t format;
    logic [31:0] instruction, immediate;
    rv32_immediate dut (.*);

    task automatic check(imm_fmt_t form, logic [31:0] bits, expected);
        format = form;
        instruction = bits;
        #1;
        if (immediate !== expected)
            $fatal(1, "Immediate format=%0d insn=%h expected=%h got=%h",
                   form, bits, expected, immediate);
    endtask

    initial begin : test_proc
        check(IMM_NONE, '1, 0);
        check(IMM_I, 32'h8000_0093, 32'hffff_f800);
        check(IMM_I, 32'h7ff0_0093, 2047);
        check(IMM_S, 32'hfe10_2e23, 32'hffff_fffc);
        check(IMM_S, 32'h7e10_2fa3, 2047);
        check(IMM_B, 32'h8000_0063, 32'hffff_f000);
        check(IMM_B, 32'h7e00_0fe3, 4094);
        check(IMM_U, 32'hfedcb0b7, 32'hfedcb000);
        check(IMM_J, 32'h8000_006f, 32'hfff0_0000);
        check(IMM_J, 32'h7fff_f06f, 1048574);
        $display("PASS tb_immediate");
        $finish;
    end
endmodule
