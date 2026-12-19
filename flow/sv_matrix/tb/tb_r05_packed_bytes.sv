//------------------------------------------------------------
// r05_packed_bytes 모듈 단독 TB (SV 도구 호환 매트릭스 R05)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r05_packed_bytes.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 리셋 2클럭 → byte_out 0, word_swapped 0
//        TC2 word_in 32'h44332211, byte_sel 0 → byte_out 8'h11 (word_in[0]이 LSB 바이트)
//        TC3 byte_sel 1 → 8'h22, 이어서 byte_sel 2 → 8'h33
//        TC4 byte_sel 3 → 8'h44
//        TC5 word_swapped 전체 32'h11223344, word_swapped[0] 8'h44
//        TC6 word_in 32'h44332211, byte_sel 3인 채로 rst '1' 한 클럭 → byte_out 0, word_swapped 0 (리셋 우선)
// 근거 : v2/flow/sv_matrix/README.md 3절 R05, IEEE 1800-2017 7.4.1 (packed 배열의 오른쪽 끝 차원이 가장 빨리 바뀜)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r05_packed_bytes;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 기다린 뒤 리셋 2클럭을 준다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 다음 하강 에지에서 읽는다.
   //          그 사이 상승 에지 하나에 DUT가 입력을 받아 출력을 바꾼다 (한 클럭 지연).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic            clk      = 1'b0;           // 클럭
   logic            rst      = 1'b1;           // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [3:0][7:0] word_in  = 32'h0000_0000;  // 입력 4바이트 ([0]이 LSB 바이트)
   logic [1:0]      byte_sel = 2'd0;           // 고를 바이트 번호 0 ~ 3

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0]      byte_out;                  // 고른 바이트
   logic [3:0][7:0] word_swapped;              // 바이트 순서를 뒤집은 word_in

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;               // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r05_packed_bytes 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r05_packed_bytes dut (
      .clk          (clk),
      .rst          (rst),
      .word_in      (word_in),
      .byte_sel     (byte_sel),
      .byte_out     (byte_out),
      .word_swapped (word_swapped)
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

      //------------------------------------------------------
      // TC1 : 리셋 값 확인
      //------------------------------------------------------
      // TC1 : 리셋 2클럭 → byte_out 0, word_swapped 0
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (byte_out == 8'h00)
      else begin
         $error("TC1 FAIL : byte_out %h after reset, expected 00", byte_out);
         error_count++;
      end
      assert (word_swapped == 32'h0000_0000)
      else begin
         $error("TC1 FAIL : word_swapped %h after reset, expected 00000000", word_swapped);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 바이트 0 선택 확인
      //------------------------------------------------------
      // TC2 : word_in = 32'h44332211 (통째로), byte_sel 0 → byte_out 8'h11
      // word_in[0] = [7:0] = 11, [1] = 22, [2] = 33, [3] = [31:24] = 44
      word_in  = 32'h4433_2211;
      byte_sel = 2'd0;
      @(negedge clk);
      assert (byte_out == 8'h11)
      else begin
         $error("TC2 FAIL : byte_out %h with byte_sel 0, expected 11", byte_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 바이트 1·2 선택 확인
      //------------------------------------------------------
      // TC3 : byte_sel 1 → 8'h22, 이어서 byte_sel 2 → 8'h33 (word_in은 그대로)
      byte_sel = 2'd1;
      @(negedge clk);
      assert (byte_out == 8'h22)
      else begin
         $error("TC3 FAIL : byte_out %h with byte_sel 1, expected 22", byte_out);
         error_count++;
      end
      byte_sel = 2'd2;
      @(negedge clk);
      assert (byte_out == 8'h33)
      else begin
         $error("TC3 FAIL : byte_out %h with byte_sel 2, expected 33", byte_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 바이트 3 선택 확인
      //------------------------------------------------------
      // TC4 : byte_sel 3 → 8'h44 (가장 높은 바이트 [31:24])
      byte_sel = 2'd3;
      @(negedge clk);
      assert (byte_out == 8'h44)
      else begin
         $error("TC4 FAIL : byte_out %h with byte_sel 3, expected 44", byte_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 바이트 순서 뒤집기 확인
      //------------------------------------------------------
      // TC5 : word_swapped 전체 → 32'h11223344, word_swapped[0] → 8'h44 (같은 클럭, 기다리지 않음)
      // word_in은 TC2부터 32'h44332211이므로 word_swapped는 이미 그 값을 뒤집은 값이다.
      //   [3] = word_in[0] = 11, [2] = 22, [1] = 33, [0] = word_in[3] = 44 → 32'h11223344
      assert (word_swapped == 32'h1122_3344)
      else begin
         $error("TC5 FAIL : word_swapped %h, expected 11223344", word_swapped);
         error_count++;
      end
      assert (word_swapped[0] == 8'h44)
      else begin
         $error("TC5 FAIL : word_swapped[0] %h, expected 44", word_swapped[0]);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 리셋 우선 확인
      //------------------------------------------------------
      // TC6 : word_in 32'h44332211, byte_sel 3인 채로 rst '1' 한 클럭 → byte_out 0, word_swapped 0
      // 리셋이 입력보다 늦게 처리되면 byte_out 44, word_swapped 11223344가 나온다.
      word_in  = 32'h4433_2211;
      byte_sel = 2'd3;
      rst      = 1'b1;
      @(negedge clk);
      assert (byte_out == 8'h00)
      else begin
         $error("TC6 FAIL : byte_out %h during reset, expected 00", byte_out);
         error_count++;
      end
      assert (word_swapped == 32'h0000_0000)
      else begin
         $error("TC6 FAIL : word_swapped %h during reset, expected 00000000", word_swapped);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r05_packed_bytes TC1-TC6 (reset, byte 0, byte 1-2, byte 3, byte swap, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r05_packed_bytes errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r05_packed_bytes
