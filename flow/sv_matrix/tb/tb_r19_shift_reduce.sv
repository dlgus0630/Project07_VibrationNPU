//------------------------------------------------------------
// r19_shift_reduce 모듈 단독 TB (SV 도구 호환 매트릭스 R19)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r19_shift_reduce.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다.
//        DUT는 조합 회로다 (클럭·레지스터 없음). TB 신호도 DUT 포트와 같은 signed·unsigned로 선언한다.
// 확인 : TC1 (C08) signed -3 >>> s, s = 0, 1, 31, 32 → -3, -2, -1, -1
//        TC2 (C09) 7비트 1 << s, s = 0, 5, 6, 7 → 1, 32, 64, 0
//        TC3 (C39) |x, x = 4'b0000, 4'b0001, 4'b1000, 4'b1111 → 0, 1, 1, 1
// 근거 : v2/flow/sv_matrix/README.md 3절 R19·9절, IEEE 1800-2017 11.4.9 (축약 연산), 11.4.10 (시프트)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r19_shift_reduce;

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // COMB_SETTLE : 입력을 바꾼 뒤 조합 출력을 읽기까지 기다리는 시간
   localparam realtime COMB_SETTLE = 1ns;

   // 타이밍 : 클럭이 없다. 입력을 바꾸고 COMB_SETTLE 뒤 출력을 읽는다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic signed [31:0] c08_value  = 32'sd0;   // C08 : 시프트할 signed 32비트 값
   logic        [5:0]  c08_amount = 6'd0;     // C08 : 시프트 양
   logic        [2:0]  c09_amount = 3'd0;     // C09 : 시프트 양
   logic        [3:0]  c39_bits   = 4'b0000;  // C39 : 축약 OR 할 4비트

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic signed [31:0] c08_shifted;           // c08_value >>> c08_amount
   logic        [6:0]  c09_onehot;            // 7'd1 << c09_amount
   logic               c39_any;               // |c39_bits

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;              // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r19_shift_reduce 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r19_shift_reduce dut (
      .c08_value   (c08_value),
      .c08_amount  (c08_amount),
      .c09_amount  (c09_amount),
      .c39_bits    (c39_bits),
      .c08_shifted (c08_shifted),
      .c09_onehot  (c09_onehot),
      .c39_any     (c39_any)
   );


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글. %0d는 signed 신호를 부호 있는 10진수로 찍는다.
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 (C08) : 가변량 산술 시프트
      //------------------------------------------------------
      // TC1 (C08) : -3 >>> 0 → -3 (시프트 없음)
      c08_value  = -32'sd3;
      c08_amount = 6'd0;
      #(COMB_SETTLE);
      assert (c08_shifted == -32'sd3)
      else begin
         $error("TC1 C08 FAIL : shifted %0d for -3 >>> 0, expected -3", c08_shifted);
         error_count++;
      end

      // TC1 (C08) : -3 >>> 1 → -2 (-1.5를 내림)
      // 0으로 채우면 2147483646이 된다.
      c08_amount = 6'd1;
      #(COMB_SETTLE);
      assert (c08_shifted == -32'sd2)
      else begin
         $error("TC1 C08 FAIL : shifted %0d for -3 >>> 1, expected -2", c08_shifted);
         error_count++;
      end

      // TC1 (C08) : -3 >>> 31 → -1 (남은 비트가 모두 부호 비트)
      c08_amount = 6'd31;
      #(COMB_SETTLE);
      assert (c08_shifted == -32'sd1)
      else begin
         $error("TC1 C08 FAIL : shifted %0d for -3 >>> 31, expected -1", c08_shifted);
         error_count++;
      end

      // TC1 (C08) : -3 >>> 32 → -1 (시프트 양이 폭과 같아도 부호 비트로 채움)
      // 시프트 양을 5비트로 잘라 쓰면 -3 >>> 0 = -3이 된다.
      c08_amount = 6'd32;
      #(COMB_SETTLE);
      assert (c08_shifted == -32'sd1)
      else begin
         $error("TC1 C08 FAIL : shifted %0d for -3 >>> 32, expected -1", c08_shifted);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 (C09) : 가변량 왼쪽 시프트
      //------------------------------------------------------
      // TC2 (C09) : 1 << 0 → 1
      c09_amount = 3'd0;
      #(COMB_SETTLE);
      assert (c09_onehot == 7'd1)
      else begin
         $error("TC2 C09 FAIL : onehot %0d for 1 << 0, expected 1", c09_onehot);
         error_count++;
      end

      // TC2 (C09) : 1 << 5 → 32
      c09_amount = 3'd5;
      #(COMB_SETTLE);
      assert (c09_onehot == 7'd32)
      else begin
         $error("TC2 C09 FAIL : onehot %0d for 1 << 5, expected 32", c09_onehot);
         error_count++;
      end

      // TC2 (C09) : 1 << 6 → 64 (7비트의 맨 위 비트)
      c09_amount = 3'd6;
      #(COMB_SETTLE);
      assert (c09_onehot == 7'd64)
      else begin
         $error("TC2 C09 FAIL : onehot %0d for 1 << 6, expected 64", c09_onehot);
         error_count++;
      end

      // TC2 (C09) : 1 << 7 → 0 (7비트 밖으로 밀려남)
      c09_amount = 3'd7;
      #(COMB_SETTLE);
      assert (c09_onehot == 7'd0)
      else begin
         $error("TC2 C09 FAIL : onehot %0d for 1 << 7, expected 0", c09_onehot);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 (C39) : 축약 OR
      //------------------------------------------------------
      // TC3 (C39) : 4'b0000 → 0
      c39_bits = 4'b0000;
      #(COMB_SETTLE);
      assert (c39_any == 1'b0)
      else begin
         $error("TC3 C39 FAIL : any %b for 0000, expected 0", c39_any);
         error_count++;
      end

      // TC3 (C39) : 4'b0001 → 1 (맨 아래 비트만 '1')
      c39_bits = 4'b0001;
      #(COMB_SETTLE);
      assert (c39_any == 1'b1)
      else begin
         $error("TC3 C39 FAIL : any %b for 0001, expected 1", c39_any);
         error_count++;
      end

      // TC3 (C39) : 4'b1000 → 1 (맨 위 비트만 '1')
      c39_bits = 4'b1000;
      #(COMB_SETTLE);
      assert (c39_any == 1'b1)
      else begin
         $error("TC3 C39 FAIL : any %b for 1000, expected 1", c39_any);
         error_count++;
      end

      // TC3 (C39) : 4'b1111 → 1
      c39_bits = 4'b1111;
      #(COMB_SETTLE);
      assert (c39_any == 1'b1)
      else begin
         $error("TC3 C39 FAIL : any %b for 1111, expected 1", c39_any);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r19_shift_reduce TC1-TC3 (C08 arithmetic shift, C09 left shift, C39 reduction or)");
      end
      else begin
         $display("TEST FAIL tb_r19_shift_reduce errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r19_shift_reduce
