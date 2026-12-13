//------------------------------------------------------------
// r17_signed_types 모듈 단독 TB (SV 도구 호환 매트릭스 R17)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r17_signed_types.sv
//        (패키지 v2/flow/sv_matrix/cases/r17_types_pkg.sv, 안쪽 모듈 v2/flow/sv_matrix/cases/r17_int8_mul.sv)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다.
//        DUT는 조합 회로다 (클럭·레지스터 없음). DUT 포트가 1차원 unsigned 벡터라 TB는 패키지를 import하지 않고
//        기대값을 16진 비트 값으로 적는다.
// 확인 : TC1 (C01·C02) int16_t 16'hFF80 (-128)을 int32_t'(…)로 → 32'hFFFFFF80
//        TC2 (C03) 바이트 8'h80, 8'hFF, 8'h7F를 32'(int8_t'(…))로 → 32'hFFFFFF80, 32'hFFFFFFFF, 32'h0000007F
//        TC3 (C06) int8_t 포트에 -128 (8'h80)과 2 (8'h02) → int16_t 곱 -256 (16'hFF00)
// 근거 : v2/flow/sv_matrix/README.md 3절 R17·9절, IEEE 1800-2017 6.24.1 (캐스트), 11.8.1 (식의 형)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r17_signed_types;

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
   logic [15:0] c02_word    = 16'h0000;   // C02 : int16_t로 볼 16비트 값
   logic [7:0]  c03_byte    = 8'h00;      // C03 : unsigned 바이트
   logic [7:0]  c06_a       = 8'h00;      // C06 : 곱할 값 A의 비트
   logic [7:0]  c06_b       = 8'h00;      // C06 : 곱할 값 B의 비트

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [31:0] c02_ext;                  // int32_t'(c02_word를 int16_t로 본 값)
   logic [31:0] c03_ext;                  // 32'(int8_t'(c03_byte))
   logic [15:0] c06_product;              // int8_t × int8_t 곱의 비트

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;          // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r17_signed_types 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r17_signed_types dut (
      .c02_word    (c02_word),
      .c03_byte    (c03_byte),
      .c06_a       (c06_a),
      .c06_b       (c06_b),
      .c02_ext     (c02_ext),
      .c03_ext     (c03_ext),
      .c06_product (c06_product)
   );


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 (C01·C02) : 이름 형 캐스트로 넓히기
      //------------------------------------------------------
      // TC1 (C01·C02) : int16_t 16'hFF80 (-128) → int32_t'(…) → 32'hFFFFFF80
      // 부호 확장 대신 0으로 채우면 32'h0000FF80이 된다.
      c02_word = 16'hFF80;
      #(COMB_SETTLE);
      assert (c02_ext == 32'hFFFF_FF80)
      else begin
         $error("TC1 C01-C02 FAIL : c02_ext %h for int16 ff80, expected ffffff80", c02_ext);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 (C03) : unsigned 바이트를 int8_t로 보고 넓히기
      //------------------------------------------------------
      // TC2 (C03) : 바이트 8'h80 (int8_t -128) → 32'(int8_t'(…)) → 32'hFFFFFF80
      // int8_t' 캐스트가 빠지면 unsigned 128을 0으로 채워 32'h00000080이 된다.
      c03_byte = 8'h80;
      #(COMB_SETTLE);
      assert (c03_ext == 32'hFFFF_FF80)
      else begin
         $error("TC2 C03 FAIL : c03_ext %h for byte 80, expected ffffff80", c03_ext);
         error_count++;
      end

      // TC2 (C03) : 바이트 8'hFF (int8_t -1) → 32'hFFFFFFFF
      c03_byte = 8'hFF;
      #(COMB_SETTLE);
      assert (c03_ext == 32'hFFFF_FFFF)
      else begin
         $error("TC2 C03 FAIL : c03_ext %h for byte ff, expected ffffffff", c03_ext);
         error_count++;
      end

      // TC2 (C03) : 바이트 8'h7F (int8_t 127) → 32'h0000007F
      // 부호 비트가 '0'이라 위쪽 24비트가 0이어야 한다 (늘 1로 채우는 잘못을 잡는다).
      c03_byte = 8'h7F;
      #(COMB_SETTLE);
      assert (c03_ext == 32'h0000_007F)
      else begin
         $error("TC2 C03 FAIL : c03_ext %h for byte 7f, expected 0000007f", c03_ext);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 (C06) : signed 형 포트의 곱셈
      //------------------------------------------------------
      // TC3 (C06) : a 8'h80 (int8_t -128), b 8'h02 (int8_t 2) → 곱 -256 = 16'hFF00
      // 포트가 unsigned로 다뤄지면 128 × 2 = 256 = 16'h0100이 된다.
      c06_a = 8'h80;
      c06_b = 8'h02;
      #(COMB_SETTLE);
      assert (c06_product == 16'hFF00)
      else begin
         $error("TC3 C06 FAIL : c06_product %h for -128 x 2, expected ff00", c06_product);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r17_signed_types TC1-TC3 (C01-C02 name cast, C03 byte cast, C06 int8 ports)");
      end
      else begin
         $display("TEST FAIL tb_r17_signed_types errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r17_signed_types
