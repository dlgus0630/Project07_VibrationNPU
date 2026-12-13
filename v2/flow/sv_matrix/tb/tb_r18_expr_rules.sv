//------------------------------------------------------------
// r18_expr_rules 모듈 단독 TB (SV 도구 호환 매트릭스 R18)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r18_expr_rules.sv
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다.
//        DUT는 조합 회로다 (클럭·레지스터 없음). TB 신호도 DUT 포트와 같은 signed·unsigned로 선언한다.
// 확인 : TC1 (C04) signed 16'hFF80의 [7:0]을 32'(…)로 → 32'h00000080 (부분 선택은 unsigned)
//        TC2 (C07) signed 34비트 v와 한계 -32768, 32767 : v = -32769 → below 1, above 0 / -32768 → 0, 0
//                  / 32767 → 0, 0 / 32768 → 0, 1
//        TC3 (C10) 17비트 -32768의 부호 반전 → 32768, 16비트 -32768의 부호 반전 → -32768 (되돌아감)
//        TC4 (C12) a 100, b 3 → 16'({a * b}) = 16'h002C (연결 안 곱은 8비트)
//        TC5 (C30) x8 -1, y16 2 → sel 1 : 16'hFFFF, sel 0 : 16'h0002
//        TC6 (C35) s -1 : u 255 → 0, u 0 → 0 / s 127 : u 127 → 0, u 128 → 1 (unsigned 비교)
// 근거 : v2/flow/sv_matrix/README.md 3절 R18·9절, IEEE 1800-2017 11.4.4 (관계 연산), 11.6.1 (식의 폭),
//        11.8.1 (식의 형)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r18_expr_rules;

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
   logic signed [15:0] c04_word    = 16'sd0;   // C04 : signed 16비트 값
   logic signed [33:0] c07_value   = 34'sd0;   // C07 : signed 34비트 값 v
   logic signed [16:0] c10_in17    = 17'sd0;   // C10 : signed 17비트 값
   logic signed [15:0] c10_in16    = 16'sd0;   // C10 : signed 16비트 값
   logic        [7:0]  c12_a       = 8'd0;     // C12 : unsigned 8비트 a
   logic        [7:0]  c12_b       = 8'd0;     // C12 : unsigned 8비트 b
   logic               c30_sel     = 1'b0;     // C30 : '1' = x8 쪽, '0' = y16 쪽
   logic signed [7:0]  c30_x8      = 8'sd0;    // C30 : signed 8비트 x8
   logic signed [15:0] c30_y16     = 16'sd0;   // C30 : signed 16비트 y16
   logic        [7:0]  c35_u       = 8'd0;     // C35 : unsigned 8비트 u
   logic signed [31:0] c35_s       = 32'sd0;   // C35 : signed 32비트 s

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic        [31:0] c04_low_ext;            // 32'(c04_word[7:0])
   logic               c07_below;              // v < -32768
   logic               c07_above;              // v > 32767
   logic signed [16:0] c10_neg17;              // -c10_in17
   logic signed [15:0] c10_neg16;              // -c10_in16
   logic        [15:0] c12_out;                // 16'({a * b})
   logic signed [15:0] c30_out;                // sel ? x8 : y16
   logic               c35_gt;                 // u > s (unsigned 비교)

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;               // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r18_expr_rules 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r18_expr_rules dut (
      .c04_word    (c04_word),
      .c07_value   (c07_value),
      .c10_in17    (c10_in17),
      .c10_in16    (c10_in16),
      .c12_a       (c12_a),
      .c12_b       (c12_b),
      .c30_sel     (c30_sel),
      .c30_x8      (c30_x8),
      .c30_y16     (c30_y16),
      .c35_u       (c35_u),
      .c35_s       (c35_s),
      .c04_low_ext (c04_low_ext),
      .c07_below   (c07_below),
      .c07_above   (c07_above),
      .c10_neg17   (c10_neg17),
      .c10_neg16   (c10_neg16),
      .c12_out     (c12_out),
      .c30_out     (c30_out),
      .c35_gt      (c35_gt)
   );


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글. %0d는 signed 신호를 부호 있는 10진수로 찍는다.
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 (C04) : signed 벡터의 부분 선택
      //------------------------------------------------------
      // TC1 (C04) : c04_word 16'hFF80 (-128) → 32'(c04_word[7:0]) = 32'h00000080
      // 부분 선택을 signed로 다루면 32'hFFFFFF80이 된다.
      c04_word = 16'shFF80;
      #(COMB_SETTLE);
      assert (c04_low_ext == 32'h0000_0080)
      else begin
         $error("TC1 C04 FAIL : c04_low_ext %h for ff80[7:0], expected 00000080", c04_low_ext);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 (C07) : 폭이 다른 signed 비교
      //------------------------------------------------------
      // TC2 (C07) : v = -32769 → below 1, above 0 (아래 한계보다 1 작음)
      c07_value = -34'sd32769;
      #(COMB_SETTLE);
      assert (c07_below == 1'b1)
      else begin
         $error("TC2 C07 FAIL : below %b for v -32769, expected 1", c07_below);
         error_count++;
      end
      assert (c07_above == 1'b0)
      else begin
         $error("TC2 C07 FAIL : above %b for v -32769, expected 0", c07_above);
         error_count++;
      end

      // TC2 (C07) : v = -32768 → below 0, above 0 (아래 한계와 같음)
      // 한계를 0으로 채워 넓히면 한계가 큰 양수가 되어 below가 1이 된다.
      c07_value = -34'sd32768;
      #(COMB_SETTLE);
      assert (c07_below == 1'b0)
      else begin
         $error("TC2 C07 FAIL : below %b for v -32768, expected 0", c07_below);
         error_count++;
      end
      assert (c07_above == 1'b0)
      else begin
         $error("TC2 C07 FAIL : above %b for v -32768, expected 0", c07_above);
         error_count++;
      end

      // TC2 (C07) : v = 32767 → below 0, above 0 (위 한계와 같음)
      c07_value = 34'sd32767;
      #(COMB_SETTLE);
      assert (c07_below == 1'b0)
      else begin
         $error("TC2 C07 FAIL : below %b for v 32767, expected 0", c07_below);
         error_count++;
      end
      assert (c07_above == 1'b0)
      else begin
         $error("TC2 C07 FAIL : above %b for v 32767, expected 0", c07_above);
         error_count++;
      end

      // TC2 (C07) : v = 32768 → below 0, above 1 (위 한계보다 1 큼)
      c07_value = 34'sd32768;
      #(COMB_SETTLE);
      assert (c07_below == 1'b0)
      else begin
         $error("TC2 C07 FAIL : below %b for v 32768, expected 0", c07_below);
         error_count++;
      end
      assert (c07_above == 1'b1)
      else begin
         $error("TC2 C07 FAIL : above %b for v 32768, expected 1", c07_above);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 (C10) : 단항 음수
      //------------------------------------------------------
      // TC3 (C10) : 17비트 -32768 → 부호 반전 32768 (17비트 signed 범위 안)
      c10_in17 = -17'sd32768;
      #(COMB_SETTLE);
      assert (c10_neg17 == 17'sd32768)
      else begin
         $error("TC3 C10 FAIL : neg17 %0d for -(-32768) in 17 bits, expected 32768", c10_neg17);
         error_count++;
      end

      // TC3 (C10) : 16비트 -32768 → 부호 반전 -32768 (32768은 16비트 signed 범위 밖이라 16'h8000으로 되돌아감)
      c10_in16 = -16'sd32768;
      #(COMB_SETTLE);
      assert (c10_neg16 == -16'sd32768)
      else begin
         $error("TC3 C10 FAIL : neg16 %0d for -(-32768) in 16 bits, expected -32768", c10_neg16);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 (C12) : 연결 안의 곱
      //------------------------------------------------------
      // TC4 (C12) : a 100, b 3 → 16'({a * b}) = 16'h002C (300을 8비트로 자른 44)
      // 곱을 16비트 문맥으로 계산하면 16'h012C (300)이 된다.
      c12_a = 8'd100;
      c12_b = 8'd3;
      #(COMB_SETTLE);
      assert (c12_out == 16'h002C)
      else begin
         $error("TC4 C12 FAIL : c12_out %h for {100 x 3}, expected 002c", c12_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 (C30) : ?: 의 두 값
      //------------------------------------------------------
      // TC5 (C30) : sel 1, x8 -1 → 16'hFFFF (x8을 부호 확장)
      // x8을 0으로 채워 넓히면 16'h00FF가 된다.
      c30_x8  = -8'sd1;
      c30_y16 = 16'sd2;
      c30_sel = 1'b1;
      #(COMB_SETTLE);
      assert (c30_out == 16'shFFFF)
      else begin
         $error("TC5 C30 FAIL : c30_out %h for sel 1 and x8 -1, expected ffff", c30_out);
         error_count++;
      end

      // TC5 (C30) : sel 0, y16 2 → 16'h0002
      c30_sel = 1'b0;
      #(COMB_SETTLE);
      assert (c30_out == 16'sh0002)
      else begin
         $error("TC5 C30 FAIL : c30_out %h for sel 0 and y16 2, expected 0002", c30_out);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 (C35) : signed·unsigned 비교
      //------------------------------------------------------
      // TC6 (C35) : s -1, u 255 → gt 0
      // u가 unsigned라 비교 전체가 unsigned이고 s는 32'hFFFFFFFF로 비교된다. signed로 잘못 비교하면 255 > -1로 1이다.
      c35_s = -32'sd1;
      c35_u = 8'd255;
      #(COMB_SETTLE);
      assert (c35_gt == 1'b0)
      else begin
         $error("TC6 C35 FAIL : gt %b for u 255 and s -1, expected 0 (unsigned compare)", c35_gt);
         error_count++;
      end

      // TC6 (C35) : s -1, u 0 → gt 0 (signed로 잘못 비교하면 0 > -1로 1이다)
      c35_u = 8'd0;
      #(COMB_SETTLE);
      assert (c35_gt == 1'b0)
      else begin
         $error("TC6 C35 FAIL : gt %b for u 0 and s -1, expected 0 (unsigned compare)", c35_gt);
         error_count++;
      end

      // TC6 (C35) : s 127, u 127 → gt 0 (같은 값)
      c35_s = 32'sd127;
      c35_u = 8'd127;
      #(COMB_SETTLE);
      assert (c35_gt == 1'b0)
      else begin
         $error("TC6 C35 FAIL : gt %b for u 127 and s 127, expected 0", c35_gt);
         error_count++;
      end

      // TC6 (C35) : s 127, u 128 → gt 1
      // u를 signed 8비트로 잘못 보면 -128이 되어 0이다.
      c35_u = 8'd128;
      #(COMB_SETTLE);
      assert (c35_gt == 1'b1)
      else begin
         $error("TC6 C35 FAIL : gt %b for u 128 and s 127, expected 1", c35_gt);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r18_expr_rules TC1-TC6 (C04 part select, C07 signed compare, C10 negate, ",
                  "C12 concat product, C30 conditional, C35 mixed compare)");
      end
      else begin
         $display("TEST FAIL tb_r18_expr_rules errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r18_expr_rules
