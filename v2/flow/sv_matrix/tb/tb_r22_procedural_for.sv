//------------------------------------------------------------
// r22_procedural_for 모듈 단독 TB (SV 도구 호환 매트릭스 R22)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r22_procedural_for.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
// 확인 : TC1 (C24) 함수 안 for로 6비트 비트 뒤집기 : 1 → 32, 3 → 48, 13 → 44
//        TC2 (C25) regs 원소 0 ~ 3에 8'hA1, 8'hB2, 8'hC3, 8'hD4를 쓰고 조합 읽기로 확인
//                  → rst '1' 한 클럭 뒤 원소 네 개 모두 8'h00 (always_ff 안 for 리셋)
//        TC3 (C27) always_comb 안 for로 바이트 네 개 합 : 바이트 1, 2, 3, 4 → 10, 마지막 바이트만 8 → 14
// 근거 : v2/flow/sv_matrix/README.md 3절 R22·9절, IEEE 1800-2017 12.7.1 (for 반복문)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r22_procedural_for;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // COMB_SETTLE : 입력을 바꾼 뒤 조합 출력을 읽기까지 기다리는 시간 (반 주기 5 ns보다 짧게)
   localparam realtime COMB_SETTLE = 1ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 기다린 뒤 리셋 2클럭을 준다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 레지스터 결과는 다음 하강 에지에서 읽는다.
   //          조합 출력(rev_out, rdata, sum_out)은 입력을 바꾼 뒤 COMB_SETTLE만 기다려 읽는다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic        clk      = 1'b0;            // 클럭
   logic        rst      = 1'b1;            // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [5:0]  rev_in   = 6'd0;            // C24 : 비트를 뒤집을 값
   logic        we       = 1'b0;            // C25 : '1' = regs[waddr] ← wdata
   logic [1:0]  waddr    = 2'd0;            // C25 : 쓸 원소 번호
   logic [7:0]  wdata    = 8'h00;           // C25 : 쓸 데이터
   logic [1:0]  raddr    = 2'd0;            // C25 : 읽을 원소 번호
   logic [31:0] sum_word = 32'h0000_0000;   // C27 : 더할 바이트 네 개

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [5:0]  rev_out;                    // rev_in을 뒤집은 값
   logic [7:0]  rdata;                      // regs[raddr]
   logic [9:0]  sum_out;                    // 바이트 네 개 합

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;            // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r22_procedural_for 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r22_procedural_for dut (
      .clk      (clk),
      .rst      (rst),
      .rev_in   (rev_in),
      .we       (we),
      .waddr    (waddr),
      .wdata    (wdata),
      .raddr    (raddr),
      .sum_word (sum_word),
      .rev_out  (rev_out),
      .rdata    (rdata),
      .sum_out  (sum_out)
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

      // rst는 0 ns부터 '1', we는 '0'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;

      //------------------------------------------------------
      // TC1 (C24) : 함수 안 for (비트 뒤집기)
      //------------------------------------------------------
      // TC1 (C24) : 6'b000001 (1) → 6'b100000 (32)
      rev_in = 6'd1;
      #(COMB_SETTLE);
      assert (rev_out == 6'd32)
      else begin
         $error("TC1 C24 FAIL : rev_out %0d for 1, expected 32", rev_out);
         error_count++;
      end

      // TC1 (C24) : 6'b000011 (3) → 6'b110000 (48)
      rev_in = 6'd3;
      #(COMB_SETTLE);
      assert (rev_out == 6'd48)
      else begin
         $error("TC1 C24 FAIL : rev_out %0d for 3, expected 48", rev_out);
         error_count++;
      end

      // TC1 (C24) : 6'b001101 (13) → 6'b101100 (44)
      // 좌우 대칭이 아닌 값이라 비트 번호가 하나라도 어긋나면 다른 값이 나온다.
      rev_in = 6'd13;
      #(COMB_SETTLE);
      assert (rev_out == 6'd44)
      else begin
         $error("TC1 C24 FAIL : rev_out %0d for 13, expected 44", rev_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 (C25) : always_ff 안 for (리셋)
      //------------------------------------------------------
      // TC2 (C25) 준비 : 원소 0 ~ 3에 8'hA1, 8'hB2, 8'hC3, 8'hD4를 한 클럭씩 쓴다
      @(negedge clk);
      we    = 1'b1;
      waddr = 2'd0;
      wdata = 8'hA1;
      @(negedge clk);
      waddr = 2'd1;
      wdata = 8'hB2;
      @(negedge clk);
      waddr = 2'd2;
      wdata = 8'hC3;
      @(negedge clk);
      waddr = 2'd3;
      wdata = 8'hD4;
      @(negedge clk);
      we = 1'b0;

      // TC2 (C25) : 쓴 값 확인 → 원소 0 ~ 3이 A1, B2, C3, D4 (리셋 뒤 0이 되는지 보려면 먼저 0이 아니어야 한다)
      raddr = 2'd0;
      #(COMB_SETTLE);
      assert (rdata == 8'hA1)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 0 after write, expected a1", rdata);
         error_count++;
      end
      raddr = 2'd1;
      #(COMB_SETTLE);
      assert (rdata == 8'hB2)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 1 after write, expected b2", rdata);
         error_count++;
      end
      raddr = 2'd2;
      #(COMB_SETTLE);
      assert (rdata == 8'hC3)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 2 after write, expected c3", rdata);
         error_count++;
      end
      raddr = 2'd3;
      #(COMB_SETTLE);
      assert (rdata == 8'hD4)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 3 after write, expected d4", rdata);
         error_count++;
      end

      // TC2 (C25) : rst '1' 한 클럭 → 원소 0 ~ 3 모두 8'h00
      // for가 덜 돌면 (예 : 원소 0만) 나머지 원소에 쓴 값이 남는다.
      @(negedge clk);
      rst = 1'b1;
      @(negedge clk);
      rst = 1'b0;
      raddr = 2'd0;
      #(COMB_SETTLE);
      assert (rdata == 8'h00)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 0 after reset, expected 00", rdata);
         error_count++;
      end
      raddr = 2'd1;
      #(COMB_SETTLE);
      assert (rdata == 8'h00)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 1 after reset, expected 00", rdata);
         error_count++;
      end
      raddr = 2'd2;
      #(COMB_SETTLE);
      assert (rdata == 8'h00)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 2 after reset, expected 00", rdata);
         error_count++;
      end
      raddr = 2'd3;
      #(COMB_SETTLE);
      assert (rdata == 8'h00)
      else begin
         $error("TC2 C25 FAIL : rdata %h at element 3 after reset, expected 00", rdata);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 (C27) : always_comb 안 for (바이트 합)
      //------------------------------------------------------
      // TC3 (C27) : 바이트 1, 2, 3, 4 (32'h04030201) → 1 + 2 + 3 + 4 = 10
      sum_word = {8'd4, 8'd3, 8'd2, 8'd1};
      #(COMB_SETTLE);
      assert (sum_out == 10'd10)
      else begin
         $error("TC3 C27 FAIL : sum_out %0d for bytes 1 2 3 4, expected 10", sum_out);
         error_count++;
      end

      // TC3 (C27) : 마지막 바이트만 8 (32'h08030201) → 1 + 2 + 3 + 8 = 14
      // 마지막 반복 (i = 3)이 빠지면 6, 마지막 바이트를 두 번 더하면 22가 된다.
      sum_word = {8'd8, 8'd3, 8'd2, 8'd1};
      #(COMB_SETTLE);
      assert (sum_out == 10'd14)
      else begin
         $error("TC3 C27 FAIL : sum_out %0d for bytes 1 2 3 8, expected 14", sum_out);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r22_procedural_for TC1-TC3 (C24 for in function, C25 for in always_ff reset, ",
                  "C27 for in always_comb)");
      end
      else begin
         $display("TEST FAIL tb_r22_procedural_for errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r22_procedural_for
