//------------------------------------------------------------
// r21_sync_read_mem 모듈 단독 TB (SV 도구 호환 매트릭스 R21)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r21_sync_read_mem.sv (8비트 × 8개)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        메모리에는 리셋이 없으므로 쓰지 않은 주소의 값은 판정하지 않는다 (시뮬레이터마다 초깃값이 다르다).
// 확인 : TC1 (C15) 주소 1에 8'h11, 2에 8'h22를 쓴 뒤 raddr 1로 한 에지 → rdata 11
//                  raddr를 2로 바꾼 직후 (상승 에지 전) → rdata 그대로 11, 다음 상승 에지 뒤 → 22
//        TC2 (C18) 주소 3에 8'h33을 써 둔 뒤, 같은 에지에 주소 3을 읽으면서 8'h3C를 씀
//                  → 그 에지 뒤 rdata 33 (옛 값), 다음 에지 뒤 3C (새 값)
// 근거 : v2/flow/sv_matrix/README.md 3절 R21·9절, IEEE 1800-2017 10.4.2 (비블로킹 대입)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r21_sync_read_mem;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // COMB_SETTLE : 입력을 바꾼 뒤 또는 상승 에지 뒤 rdata를 읽기까지 기다리는 시간 (반 주기 5 ns보다 짧게)
   localparam realtime COMB_SETTLE = 1ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 we '0'으로 기다린 뒤 쓰기 시작한다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 결과는 다음 하강 에지에서 읽는다.
   //          동기 읽기가 아직 바뀌지 않았는지는 입력을 바꾼 뒤 COMB_SETTLE (상승 에지 전)에 본다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic       clk   = 1'b0;   // 클럭
   logic       we    = 1'b0;   // '1' = 상승 에지에 쓰기
   logic [2:0] waddr = 3'd0;   // 쓸 주소
   logic [7:0] wdata = 8'h00;  // 쓸 데이터
   logic [2:0] raddr = 3'd0;   // 읽을 주소

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [7:0] rdata;          // 상승 에지에 담은 mem[raddr]

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r21_sync_read_mem 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r21_sync_read_mem dut (
      .clk   (clk),
      .we    (we),
      .waddr (waddr),
      .wdata (wdata),
      .raddr (raddr),
      .rdata (rdata)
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

      // GSR 10클럭 동안 we '0'으로 기다린다 (메모리에는 리셋이 없다)
      repeat (GSR_CLOCKS) @(negedge clk);

      //------------------------------------------------------
      // TC1 (C15) : 동기 읽기
      //------------------------------------------------------
      // TC1 (C15) 준비 : 주소 1에 8'h11, 주소 2에 8'h22를 한 클럭씩 쓴다
      we    = 1'b1;
      waddr = 3'd1;
      wdata = 8'h11;
      @(negedge clk);
      waddr = 3'd2;
      wdata = 8'h22;
      @(negedge clk);
      we = 1'b0;

      // TC1 (C15) : raddr 1로 한 상승 에지 → rdata 11
      raddr = 3'd1;
      @(negedge clk);
      assert (rdata == 8'h11)
      else begin
         $error("TC1 C15 FAIL : rdata %h one edge after raddr 1, expected 11", rdata);
         error_count++;
      end

      // TC1 (C15) : raddr를 2로 바꾼 직후 (상승 에지 전) → rdata 그대로 11
      // 읽기가 조합이면 여기서 22가 보인다.
      raddr = 3'd2;
      #(COMB_SETTLE);
      assert (rdata == 8'h11)
      else begin
         $error("TC1 C15 FAIL : rdata %h right after raddr 1 -> 2 (before the edge), expected 11", rdata);
         error_count++;
      end

      // TC1 (C15) : 다음 상승 에지 뒤 COMB_SETTLE → rdata 22
      @(posedge clk);
      #(COMB_SETTLE);
      assert (rdata == 8'h22)
      else begin
         $error("TC1 C15 FAIL : rdata %h after the edge with raddr 2, expected 22", rdata);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 (C18) : 같은 주소를 읽는 중 쓰기
      //------------------------------------------------------
      // TC2 (C18) 준비 : 주소 3에 8'h33을 한 클럭 쓴다 (raddr는 2 그대로)
      @(negedge clk);
      we    = 1'b1;
      waddr = 3'd3;
      wdata = 8'h33;
      @(negedge clk);

      // TC2 (C18) : 같은 에지에 raddr 3을 읽으면서 주소 3에 8'h3C를 씀 → 그 에지 뒤 rdata 33 (옛 값)
      // 쓰기가 읽기보다 먼저 반영되면 (write-first) 3C가 보인다.
      wdata = 8'h3C;
      raddr = 3'd3;
      @(negedge clk);
      we = 1'b0;
      assert (rdata == 8'h33)
      else begin
         $error("TC2 C18 FAIL : rdata %h after read and write 3c at address 3, expected 33 (old value)", rdata);
         error_count++;
      end

      // TC2 (C18) : 다음 에지 뒤 → rdata 3C (새 값)
      @(negedge clk);
      assert (rdata == 8'h3C)
      else begin
         $error("TC2 C18 FAIL : rdata %h one edge later at address 3, expected 3c (new value)", rdata);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r21_sync_read_mem TC1-TC2 (C15 sync read, C18 read during write)");
      end
      else begin
         $display("TEST FAIL tb_r21_sync_read_mem errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r21_sync_read_mem
