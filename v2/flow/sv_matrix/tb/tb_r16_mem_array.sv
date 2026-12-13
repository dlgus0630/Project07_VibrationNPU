//------------------------------------------------------------
// r16_mem_array 모듈 단독 TB (SV 도구 호환 매트릭스 R16)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r16_mem_array.sv (기본값 DATA_W 8, ADDR_W 3 → 8비트 × 8개)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        메모리에는 리셋이 없으므로 쓰지 않은 주소는 읽지 않는다 (시뮬레이터마다 초깃값이 다르다).
// 확인 : TC1 주소 0 ~ 7에 11, 22, 33, 44, 55, 66, 77, 88을 차례로 쓰고 8개 주소를 차례로 읽음
//        TC2 wr_en '0'인 채 wr_addr·wr_data를 바꾸며 2클럭 → 주소 3, 5의 내용 그대로
//        TC3 주소 4를 A5로 덮어쓰기 → 주소 4만 A5, 이웃 주소 3, 5는 그대로
//        TC4 주소 6을 읽는 중 주소 6에 5A를 씀 → 상승 에지 전 77(옛 값), 에지 뒤 5A(새 값)
//        TC5 클럭 Low 동안 rd_addr만 0 → 7로 바꿈 → rd_data가 11 → 88로 바로 바뀜 (조합 읽기)
// 근거 : v2/flow/sv_matrix/README.md 3절 R16
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r16_mem_array;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // COMB_SETTLE : rd_addr를 바꾼 뒤 조합 출력 rd_data를 읽기까지 기다리는 시간 (반 주기 5 ns보다 짧게)
   localparam realtime COMB_SETTLE = 1ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 wr_en '0'으로 기다린 뒤 쓰기 시작한다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 쓰기 결과는 다음 하강 에지에서 읽는다.
   //          조합 읽기는 rd_addr를 바꾼 뒤 COMB_SETTLE만 기다려 읽는다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk     = 1'b0;   // 클럭
   logic       wr_en   = 1'b0;   // '1' = 상승 에지에 쓰기
   logic [2:0] wr_addr = 3'd0;   // 쓸 주소
   logic [7:0] wr_data = 8'h00;  // 쓸 데이터
   logic [2:0] rd_addr = 3'd0;   // 읽을 주소

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0] rd_data;          // mem[rd_addr]

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스 (parameter는 기본값)
   // 왼쪽 = r16_mem_array 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r16_mem_array dut (
      .clk     (clk),
      .wr_en   (wr_en),
      .wr_addr (wr_addr),
      .wr_data (wr_data),
      .rd_addr (rd_addr),
      .rd_data (rd_data)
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

      // GSR 10클럭 동안 wr_en '0'으로 기다린다 (메모리에는 리셋이 없다)
      repeat (GSR_CLOCKS) @(negedge clk);

      //------------------------------------------------------
      // TC1 : 8개 주소 쓰기와 읽기
      //------------------------------------------------------
      // TC1 : 주소 0 ~ 7에 11, 22, 33, 44, 55, 66, 77, 88을 한 클럭씩 쓴다
      wr_en   = 1'b1;
      wr_addr = 3'd0;
      wr_data = 8'h11;
      @(negedge clk);
      wr_addr = 3'd1;
      wr_data = 8'h22;
      @(negedge clk);
      wr_addr = 3'd2;
      wr_data = 8'h33;
      @(negedge clk);
      wr_addr = 3'd3;
      wr_data = 8'h44;
      @(negedge clk);
      wr_addr = 3'd4;
      wr_data = 8'h55;
      @(negedge clk);
      wr_addr = 3'd5;
      wr_data = 8'h66;
      @(negedge clk);
      wr_addr = 3'd6;
      wr_data = 8'h77;
      @(negedge clk);
      wr_addr = 3'd7;
      wr_data = 8'h88;
      @(negedge clk);
      wr_en = 1'b0;

      // TC1 : 8개 주소를 차례로 읽는다 (주소마다 다른 값이라 주소가 섞이면 드러난다)
      rd_addr = 3'd0;
      #(COMB_SETTLE);
      assert (rd_data == 8'h11)
      else begin
         $error("TC1 FAIL : rd_data %h at address 0, expected 11", rd_data);
         error_count++;
      end
      rd_addr = 3'd1;
      #(COMB_SETTLE);
      assert (rd_data == 8'h22)
      else begin
         $error("TC1 FAIL : rd_data %h at address 1, expected 22", rd_data);
         error_count++;
      end
      rd_addr = 3'd2;
      #(COMB_SETTLE);
      assert (rd_data == 8'h33)
      else begin
         $error("TC1 FAIL : rd_data %h at address 2, expected 33", rd_data);
         error_count++;
      end
      rd_addr = 3'd3;
      #(COMB_SETTLE);
      assert (rd_data == 8'h44)
      else begin
         $error("TC1 FAIL : rd_data %h at address 3, expected 44", rd_data);
         error_count++;
      end
      @(negedge clk);
      rd_addr = 3'd4;
      #(COMB_SETTLE);
      assert (rd_data == 8'h55)
      else begin
         $error("TC1 FAIL : rd_data %h at address 4, expected 55", rd_data);
         error_count++;
      end
      rd_addr = 3'd5;
      #(COMB_SETTLE);
      assert (rd_data == 8'h66)
      else begin
         $error("TC1 FAIL : rd_data %h at address 5, expected 66", rd_data);
         error_count++;
      end
      rd_addr = 3'd6;
      #(COMB_SETTLE);
      assert (rd_data == 8'h77)
      else begin
         $error("TC1 FAIL : rd_data %h at address 6, expected 77", rd_data);
         error_count++;
      end
      rd_addr = 3'd7;
      #(COMB_SETTLE);
      assert (rd_data == 8'h88)
      else begin
         $error("TC1 FAIL : rd_data %h at address 7, expected 88", rd_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 쓰기 허용 없이는 내용 유지
      //------------------------------------------------------
      // TC2 : wr_en '0'인 채 주소 3에 EE, 주소 5에 DD를 한 클럭씩 내놓는다 → 주소 3은 44, 주소 5는 66 그대로
      // wr_en이 무시되면 주소 3이 EE, 주소 5가 DD로 바뀐다.
      @(negedge clk);
      wr_en   = 1'b0;
      wr_addr = 3'd3;
      wr_data = 8'hEE;
      @(negedge clk);
      wr_addr = 3'd5;
      wr_data = 8'hDD;
      @(negedge clk);
      rd_addr = 3'd3;
      #(COMB_SETTLE);
      assert (rd_data == 8'h44)
      else begin
         $error("TC2 FAIL : rd_data %h at address 3 with wr_en 0, expected 44 (unchanged)", rd_data);
         error_count++;
      end
      rd_addr = 3'd5;
      #(COMB_SETTLE);
      assert (rd_data == 8'h66)
      else begin
         $error("TC2 FAIL : rd_data %h at address 5 with wr_en 0, expected 66 (unchanged)", rd_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 한 주소 덮어쓰기
      //------------------------------------------------------
      // TC3 : 주소 4에 A5를 한 클럭 쓴다 → 주소 4는 A5, 이웃 주소 3은 44, 주소 5는 66 그대로
      // 주소 해석이 틀리면 이웃 주소가 함께 바뀐다.
      @(negedge clk);
      wr_en   = 1'b1;
      wr_addr = 3'd4;
      wr_data = 8'hA5;
      @(negedge clk);
      wr_en = 1'b0;
      rd_addr = 3'd4;
      #(COMB_SETTLE);
      assert (rd_data == 8'hA5)
      else begin
         $error("TC3 FAIL : rd_data %h at address 4 after overwrite, expected a5", rd_data);
         error_count++;
      end
      rd_addr = 3'd3;
      #(COMB_SETTLE);
      assert (rd_data == 8'h44)
      else begin
         $error("TC3 FAIL : rd_data %h at neighbor address 3, expected 44 (unchanged)", rd_data);
         error_count++;
      end
      rd_addr = 3'd5;
      #(COMB_SETTLE);
      assert (rd_data == 8'h66)
      else begin
         $error("TC3 FAIL : rd_data %h at neighbor address 5, expected 66 (unchanged)", rd_data);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 같은 주소를 읽는 중 쓰기
      //------------------------------------------------------
      // TC4 : rd_addr 6을 읽는 채로 주소 6에 5A를 쓴다
      //       상승 에지 전 : 77 (옛 값)
      //       상승 에지 뒤 COMB_SETTLE : 5A (새 값, 조합 읽기라 다음 에지를 기다리지 않음)
      // 읽기가 레지스터를 거치면 에지 뒤에도 77이 보인다.
      @(negedge clk);
      wr_en   = 1'b1;
      wr_addr = 3'd6;
      wr_data = 8'h5A;
      rd_addr = 3'd6;
      #(COMB_SETTLE);
      assert (rd_data == 8'h77)
      else begin
         $error("TC4 FAIL : rd_data %h at address 6 before the write edge, expected 77 (old value)", rd_data);
         error_count++;
      end
      @(posedge clk);
      #(COMB_SETTLE);
      assert (rd_data == 8'h5A)
      else begin
         $error("TC4 FAIL : rd_data %h at address 6 after the write edge, expected 5a (new value)", rd_data);
         error_count++;
      end
      @(negedge clk);
      wr_en = 1'b0;

      //------------------------------------------------------
      // TC5 : 클럭 없이 읽기 주소만 바꾸기
      //------------------------------------------------------
      // TC5 : 클럭이 '0'인 반 주기 안에서 rd_addr만 0 → 7로 바꾼다 → rd_data 11 → 88
      // 두 확인 사이에 상승 에지가 없다 (하강 에지 뒤 1 ns, 2 ns).
      rd_addr = 3'd0;
      #(COMB_SETTLE);
      assert (rd_data == 8'h11)
      else begin
         $error("TC5 FAIL : rd_data %h at address 0 without a clock edge, expected 11", rd_data);
         error_count++;
      end
      rd_addr = 3'd7;
      #(COMB_SETTLE);
      assert (rd_data == 8'h88)
      else begin
         $error("TC5 FAIL : rd_data %h at address 7 without a clock edge, expected 88", rd_data);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r16_mem_array TC1-TC5 (write and read 8, no write, overwrite, read during write, comb read)");
      end
      else begin
         $display("TEST FAIL tb_r16_mem_array errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r16_mem_array
