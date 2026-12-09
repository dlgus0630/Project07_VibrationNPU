//------------------------------------------------------------
// rv32_regfile 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/cpu/rv32_regfile.sv
// 확인 : 리셋 뒤 0, 두 읽기 포트로 x1·x31 동시 읽기, x0 쓰기 무시, write_enable '0'이면 쓰지 않음
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_regfile"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_regfile;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic        clk = 0;        // 클럭 (10 ns)
   logic        reset;          // 동기 리셋 (active high : '1' = 리셋)
   logic [4:0]  rs1;            // 읽기 레지스터 번호 1
   logic [4:0]  rs2;            // 읽기 레지스터 번호 2
   logic [4:0]  rd;             // 쓰기 레지스터 번호
   logic        write_enable;   // 쓰기 허가
   logic [31:0] write_data;     // 쓰기 데이터

   // 읽는 선 (DUT 출력 → TB)
   logic [31:0] rs1_data;       // rs1 값
   logic [31:0] rs2_data;       // rs2 값


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_regfile 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_regfile dut (
      .clk          (clk),
      .reset        (reset),
      .rs1          (rs1),
      .rs2          (rs2),
      .rd           (rd),
      .write_enable (write_enable),
      .write_data   (write_data),
      .rs1_data     (rs1_data),
      .rs2_data     (rs2_data)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 쓰기 한 번 : 하강 에지에서 rd·write_data를 바꾸고 다음 상승 에지 1 ns 뒤에 돌아온다.
   //              write_enable은 부르는 쪽이 정한다.
   task automatic write_register(logic [4:0] address, logic [31:0] value);
      @(negedge clk);
      rd = address;
      write_data = value;
      @(posedge clk);
      #1;
   endtask


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      // 리셋 중 x1·x31을 읽어 0인지 본다.
      reset = 1;
      rs1 = 1;
      rs2 = 31;
      rd = 0;
      write_enable = 0;
      write_data = 0;
      @(negedge clk);
      if ({rs1_data, rs2_data} !== 64'b0) begin
         $fatal(1, "Register file reset");
      end

      // x1·x31에 쓰고 두 읽기 포트로 함께 읽는다.
      reset = 0;
      write_enable = 1;
      write_register(1, 32'habcdef01);
      write_register(31, 32'h80000000);
      if (rs1_data !== 32'habcdef01 || rs2_data !== 32'h80000000) begin
         $fatal(1, "Dual read and endpoint addresses");
      end

      // x0에 쓴 값은 남지 않는다.
      write_register(0, 32'hffffffff);
      rs1 = 0;
      #1;
      if (rs1_data !== 0) begin
         $fatal(1, "x0 must read zero");
      end

      // write_enable '0'이면 x31을 바꾸지 않는다.
      write_enable = 0;
      write_register(31, 32'h11111111);
      if (rs2_data !== 32'h80000000) begin
         $fatal(1, "Disabled write modified register");
      end
      $display("PASS tb_regfile");
      $finish;
   end
endmodule
