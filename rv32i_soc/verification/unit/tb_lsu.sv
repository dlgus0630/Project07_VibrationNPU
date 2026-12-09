//------------------------------------------------------------
// rv32_lsu 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/cpu/rv32_lsu.sv (조합 논리)
// 확인 : 바이트·하프워드·워드의 lane별 write strobe, store 데이터 위치, load 부호·0 확장
//        정렬 오류 (하프워드 홀수 주소, 워드 4의 배수 아닌 주소) → strobe 0
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_lsu"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_lsu;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ DUT = 넣는 선, ← DUT = 읽는 선)
   //---------------------------------------------------------
   logic [31:0] effective_address;   // → DUT : rs1 + 즉시값
   logic [31:0] store_data;          // → DUT : store할 값 (시험 내내 0x1234_abcd)
   logic [31:0] read_word;           // → DUT : 버스에서 읽은 워드 (시험 내내 0x8081_7e7f)
   logic [31:0] bus_address;         // ← DUT : 워드 주소
   logic [31:0] write_word;          // ← DUT : lane 위치로 옮긴 store 데이터
   logic [31:0] load_value;          // ← DUT : 정렬·확장한 load 값
   logic [2:0]  funct3;              // → DUT : 접근 크기와 부호
   logic        misaligned;          // ← DUT : 정렬 오류
   logic [3:0]  write_strobe;        // ← DUT : 바이트 쓰기 허가


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_lsu 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_lsu dut (
      .effective_address (effective_address),
      .store_data        (store_data),
      .read_word         (read_word),
      .funct3            (funct3),
      .misaligned        (misaligned),
      .bus_address       (bus_address),
      .write_word        (write_word),
      .load_value        (load_value),
      .write_strobe      (write_strobe)
   );


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // funct3와 주소 0x1000_0000 + lane을 넣고 1 ns 뒤 비교한다.
   // 주소·정렬 오류·strobe는 늘 보고, store·load 값은 정렬 오류가 아닐 때만 본다.
   task automatic check(logic [2:0] encoding, logic [1:0] lane, logic bad,
                        logic [3:0] mask, logic [31:0] written, loaded);
      funct3 = encoding;
      effective_address = 32'h1000_0000 + {30'b0, lane};
      #1;
      if (bus_address !== 32'h1000_0000 || misaligned !== bad || write_strobe !== mask ||
          (!bad && (write_word !== written || load_value !== loaded))) begin
         $fatal(1, "LSU funct3=%b lane=%0d mask=%b write=%h read=%h",
                encoding, lane, write_strobe, write_word, load_value);
      end
   endtask


   //---------------------------------------------------------
   // 시험
   // check(funct3, lane, 정렬 오류, strobe, store 워드, load 값)
   //---------------------------------------------------------
   initial begin : test_proc
      store_data = 32'h1234_abcd;
      read_word = 32'h8081_7e7f;
      check(0, 0, 0, 4'b0001, 32'h0000_00cd, 127);              // 바이트 lane 0 : 0x7f
      check(0, 1, 0, 4'b0010, 32'h0000_cd00, 126);              // 바이트 lane 1 : 0x7e
      check(0, 2, 0, 4'b0100, 32'h00cd_0000, 32'hffff_ff81);    // 바이트 lane 2 : 0x81 부호 확장
      check(4, 3, 0, 4'b1000, 32'hcd00_0000, 128);              // LBU lane 3 : 0x80 0 확장
      check(1, 0, 0, 4'b0011, 32'h0000_abcd, 32'h0000_7e7f);    // 하프워드 lane 0
      check(1, 2, 0, 4'b1100, 32'habcd_0000, 32'hffff_8081);    // 하프워드 lane 2 : 부호 확장
      check(5, 2, 0, 4'b1100, 32'habcd_0000, 32'h0000_8081);    // LHU lane 2 : 0 확장
      check(2, 0, 0, 4'b1111, 32'h1234_abcd, 32'h8081_7e7f);    // 워드
      check(1, 1, 1, 0, 0, 0);                                  // 하프워드 홀수 주소 → 정렬 오류
      check(1, 3, 1, 0, 0, 0);
      check(2, 2, 1, 0, 0, 0);                                  // 워드 lane 2 → 정렬 오류
      $display("PASS tb_lsu");
      $finish;
   end
endmodule
