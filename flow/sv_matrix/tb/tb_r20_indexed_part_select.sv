//------------------------------------------------------------
// r20_indexed_part_select 모듈 단독 TB (SV 도구 호환 매트릭스 R20)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r20_indexed_part_select.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        word_out 레지스터에는 리셋이 없으므로 load로 값을 실은 뒤에만 확인한다.
// 확인 : TC1 (C13) word_in 32'h44332211, rd_lane 0 ~ 3 → rd_byte 8'h11, 8'h22, 8'h33, 8'h44
//        TC2 (C14) word_out에 32'h44332211을 load한 뒤
//                  한 상승 에지에 wr_lane 1, 8'hAA → 32'h4433AA11
//                  다음 상승 에지에 wr_lane 3, 8'h55 → 32'h5533AA11
// 근거 : v2/flow/sv_matrix/README.md 3절 R20·9절, IEEE 1800-2017 11.5.1 (가변 위치 부분 선택)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r20_indexed_part_select;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // COMB_SETTLE : rd_lane을 바꾼 뒤 조합 출력 rd_byte를 읽기까지 기다리는 시간 (반 주기 5 ns보다 짧게)
   localparam realtime COMB_SETTLE = 1ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 load '0'으로 기다린 뒤 시작한다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 레지스터 출력은 다음 하강 에지에서 읽는다.
   //          조합 읽기는 rd_lane을 바꾼 뒤 COMB_SETTLE만 기다려 읽는다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic        clk     = 1'b0;            // 클럭
   logic [31:0] word_in = 32'h0000_0000;   // C13 읽을 값, C14 load 값
   logic [1:0]  rd_lane = 2'd0;            // C13 : 읽을 바이트 번호
   logic        load    = 1'b0;            // C14 : '1' = word_out ← word_in
   logic        wr_en   = 1'b0;            // C14 : '1' = wr_lane 바이트 쓰기
   logic [1:0]  wr_lane = 2'd0;            // C14 : 쓸 바이트 번호
   logic [7:0]  wr_byte = 8'h00;           // C14 : 쓸 바이트

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0]  rd_byte;                   // word_in[rd_base +: 8]
   logic [31:0] word_out;                  // 바이트 쓰기 레지스터

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;           // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r20_indexed_part_select 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r20_indexed_part_select dut (
      .clk      (clk),
      .word_in  (word_in),
      .rd_lane  (rd_lane),
      .load     (load),
      .wr_en    (wr_en),
      .wr_lane  (wr_lane),
      .wr_byte  (wr_byte),
      .rd_byte  (rd_byte),
      .word_out (word_out)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 지금 '0', 반 주기 뒤 '1', 반 주기 대기 후 반복
   //---------------------------------------------------------
   always begin : clock_gen_proc
      clk = 1'b0;
      #(CLK_P/2);
      clk = 1'b1;
      #(CLK_P/2);
   end


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      // GSR 10클럭 동안 load·wr_en '0'으로 기다린다 (word_out에는 리셋이 없다)
      repeat (GSR_CLOCKS) @(negedge clk);

      //------------------------------------------------------
      // TC1 (C13) : 가변 위치 조합 읽기
      //------------------------------------------------------
      // TC1 (C13) : word_in 32'h44332211, rd_lane 0 → 8'h11
      // 바이트마다 다른 값이라 시작 위치가 틀리면 다른 바이트가 보인다.
      word_in = 32'h4433_2211;
      rd_lane = 2'd0;
      #(COMB_SETTLE);
      assert (rd_byte == 8'h11)
      else begin
         $error("TC1 C13 FAIL : rd_byte %h at lane 0, expected 11", rd_byte);
         error_count++;
      end

      // TC1 (C13) : rd_lane 1 → 8'h22
      rd_lane = 2'd1;
      #(COMB_SETTLE);
      assert (rd_byte == 8'h22)
      else begin
         $error("TC1 C13 FAIL : rd_byte %h at lane 1, expected 22", rd_byte);
         error_count++;
      end

      // TC1 (C13) : rd_lane 2 → 8'h33
      rd_lane = 2'd2;
      #(COMB_SETTLE);
      assert (rd_byte == 8'h33)
      else begin
         $error("TC1 C13 FAIL : rd_byte %h at lane 2, expected 33", rd_byte);
         error_count++;
      end

      // TC1 (C13) : rd_lane 3 → 8'h44
      rd_lane = 2'd3;
      #(COMB_SETTLE);
      assert (rd_byte == 8'h44)
      else begin
         $error("TC1 C13 FAIL : rd_byte %h at lane 3, expected 44", rd_byte);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 (C14) : 가변 위치 바이트 쓰기
      //------------------------------------------------------
      // TC2 (C14) 준비 : load '1' 한 클럭 → word_out 32'h44332211
      @(negedge clk);
      word_in = 32'h4433_2211;
      load    = 1'b1;
      @(negedge clk);
      load = 1'b0;
      assert (word_out == 32'h4433_2211)
      else begin
         $error("TC2 C14 FAIL : word_out %h after load, expected 44332211", word_out);
         error_count++;
      end

      // TC2 (C14) : 한 상승 에지에 wr_lane 1, 8'hAA → 32'h4433AA11 (바이트 1만 바뀜)
      // 시작 위치를 무시하고 바이트 0에 쓰면 32'h443322AA가 된다.
      wr_en   = 1'b1;
      wr_lane = 2'd1;
      wr_byte = 8'hAA;
      @(negedge clk);
      assert (word_out == 32'h4433_AA11)
      else begin
         $error("TC2 C14 FAIL : word_out %h after lane 1 write aa, expected 4433aa11", word_out);
         error_count++;
      end

      // TC2 (C14) : 다음 상승 에지에 wr_lane 3, 8'h55 → 32'h5533AA11 (바이트 3만 바뀌고 앞의 AA는 유지)
      wr_lane = 2'd3;
      wr_byte = 8'h55;
      @(negedge clk);
      wr_en = 1'b0;
      assert (word_out == 32'h5533_AA11)
      else begin
         $error("TC2 C14 FAIL : word_out %h after lane 3 write 55, expected 5533aa11", word_out);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r20_indexed_part_select TC1-TC2 (C13 indexed read, C14 indexed write)");
      end
      else begin
         $display("TEST FAIL tb_r20_indexed_part_select errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r20_indexed_part_select
