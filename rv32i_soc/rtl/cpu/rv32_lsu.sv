//------------------------------------------------------------
// rv32_lsu : load·store의 바이트 lane 정렬, write strobe, load 부호 확장
//------------------------------------------------------------
// 영역 : RV32I SoC CPU (rv32i_soc/rtl/cpu). 조합 논리만 있다.
// 동작 : funct3[1:0]  0 = 바이트, 1 = 하프워드, 2 = 워드, 3 = 없는 크기 (정렬 오류로 처리)
//        funct3[2]    1이면 부호 없는 load (LBU, LHU)
//        버스 주소는 워드 주소(아래 2비트 0)이고, byte_lane = effective_address[1:0]이다.
//        store  데이터를 lane 위치로 옮기고 그 lane의 strobe를 켠다.
//        load   읽은 워드를 lane만큼 오른쪽으로 옮긴 뒤 크기만큼 자르고 부호 또는 0으로 확장한다.
//        정렬 오류 (하프워드가 홀수 주소, 워드가 4의 배수가 아닌 주소)면 strobe를 모두 끈다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_lsu (
   // 입력 신호
   input  logic [31:0] effective_address,   // rs1 + 즉시값
   input  logic [31:0] store_data,          // store할 rs2 값
   input  logic [31:0] read_word,           // 버스에서 읽은 워드
   input  logic [2:0]  funct3,              // 접근 크기와 부호

   // 출력 신호
   output logic        misaligned,          // 정렬 오류
   output logic [31:0] bus_address,         // 워드 주소 (아래 2비트 0)
   output logic [31:0] write_word,          // lane 위치로 옮긴 store 데이터
   output logic [31:0] load_value,          // 정렬·확장한 load 값
   output logic [3:0]  write_strobe         // 바이트 쓰기 허가 (정렬 오류면 0)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [1:0]  byte_lane;      // 워드 안의 바이트 위치
   logic [31:0] shifted_word;   // read_word >> (byte_lane × 8)

   assign byte_lane = effective_address[1:0];
   assign bus_address = {effective_address[31:2], 2'b00};
   assign shifted_word = read_word >> {byte_lane, 3'b000};

   //---------------------------------------------------------
   // 조합 논리 : 크기별 정렬과 strobe
   //---------------------------------------------------------
   always_comb begin : format_access_comb
      misaligned = 1'b0;
      write_word = 32'b0;
      write_strobe = 4'b0;
      load_value = 32'b0;

      case (funct3[1:0])
         // 바이트
         2'd0: begin
            write_word = {24'b0, store_data[7:0]} << {byte_lane, 3'b000};
            write_strobe = 4'b0001 << byte_lane;
            load_value = {{24{shifted_word[7] && !funct3[2]}}, shifted_word[7:0]};
         end
         // 하프워드 : 홀수 주소면 정렬 오류
         2'd1: begin
            misaligned = byte_lane[0];
            write_word = {16'b0, store_data[15:0]} << {byte_lane, 3'b000};
            write_strobe = 4'b0011 << byte_lane;
            load_value = {{16{shifted_word[15] && !funct3[2]}}, shifted_word[15:0]};
         end
         // 워드 : 4의 배수가 아니면 정렬 오류
         2'd2: begin
            misaligned = byte_lane != 0;
            write_word = store_data;
            write_strobe = 4'b1111;
            load_value = read_word;
         end
         default: misaligned = 1'b1;
      endcase

      // 정렬 오류면 아무 바이트도 쓰지 않는다
      if (misaligned) begin
         write_strobe = 4'b0;
      end
   end
endmodule
