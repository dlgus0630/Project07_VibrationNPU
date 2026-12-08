module tb_lsu;
    logic [31:0] effective_address, store_data, read_word, bus_address, write_word, load_value;
    logic [2:0] funct3;
    logic misaligned;
    logic [3:0] write_strobe;
    rv32_lsu dut (.*);

    task automatic check(logic [2:0] encoding, logic [1:0] lane, logic bad,
                         logic [3:0] mask, logic [31:0] written, loaded);
        funct3 = encoding;
        effective_address = 32'h1000_0000 + {30'b0, lane};
        #1;
        if (bus_address !== 32'h1000_0000 || misaligned !== bad || write_strobe !== mask ||
            (!bad && (write_word !== written || load_value !== loaded)))
            $fatal(1, "LSU funct3=%b lane=%0d mask=%b write=%h read=%h",
                   encoding, lane, write_strobe, write_word, load_value);
    endtask

    initial begin : test_proc
        store_data = 32'h1234_abcd;
        read_word = 32'h8081_7e7f;
        check(0, 0, 0, 4'b0001, 32'h0000_00cd, 127);
        check(0, 1, 0, 4'b0010, 32'h0000_cd00, 126);
        check(0, 2, 0, 4'b0100, 32'h00cd_0000, 32'hffff_ff81);
        check(4, 3, 0, 4'b1000, 32'hcd00_0000, 128);
        check(1, 0, 0, 4'b0011, 32'h0000_abcd, 32'h0000_7e7f);
        check(1, 2, 0, 4'b1100, 32'habcd_0000, 32'hffff_8081);
        check(5, 2, 0, 4'b1100, 32'habcd_0000, 32'h0000_8081);
        check(2, 0, 0, 4'b1111, 32'h1234_abcd, 32'h8081_7e7f);
        check(1, 1, 1, 0, 0, 0);
        check(1, 3, 1, 0, 0, 0);
        check(2, 2, 1, 0, 0, 0);
        $display("PASS tb_lsu");
        $finish;
    end
endmodule
