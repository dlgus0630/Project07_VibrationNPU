module rv32_lsu (
    input  logic [31:0] effective_address, store_data, read_word,
    input  logic [2:0] funct3,
    output logic misaligned,
    output logic [31:0] bus_address, write_word, load_value,
    output logic [3:0] write_strobe
);
    logic [1:0] byte_lane;
    logic [31:0] shifted_word;

    assign byte_lane = effective_address[1:0];
    assign bus_address = {effective_address[31:2], 2'b00};
    assign shifted_word = read_word >> {byte_lane, 3'b000};

    always_comb begin : format_access_comb
        misaligned = 1'b0;
        write_word = 32'b0;
        write_strobe = 4'b0;
        load_value = 32'b0;

        case (funct3[1:0])
            2'd0: begin
                write_word = {24'b0, store_data[7:0]} << {byte_lane, 3'b000};
                write_strobe = 4'b0001 << byte_lane;
                load_value = {{24{shifted_word[7] && !funct3[2]}}, shifted_word[7:0]};
            end
            2'd1: begin
                misaligned = byte_lane[0];
                write_word = {16'b0, store_data[15:0]} << {byte_lane, 3'b000};
                write_strobe = 4'b0011 << byte_lane;
                load_value = {{16{shifted_word[15] && !funct3[2]}}, shifted_word[15:0]};
            end
            2'd2: begin
                misaligned = byte_lane != 0;
                write_word = store_data;
                write_strobe = 4'b1111;
                load_value = read_word;
            end
            default: misaligned = 1'b1;
        endcase
        if (misaligned)
            write_strobe = 4'b0;
    end
endmodule
