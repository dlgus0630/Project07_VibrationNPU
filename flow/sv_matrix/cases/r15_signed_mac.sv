//------------------------------------------------------------
// r15_signed_mac : signed 8비트 곱셈과 26비트 누산, 산술 시프트
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R15 : signed 형 선언, signed 곱셈, 크기 캐스트로 쓴 부호 확장, 산술 시프트(>>>)를
//        도구마다 같은 회로로 받는지 확인한다.
//        0-2 시험 설계 mac_pipe(INT8 × INT8, 26비트 누산)가 쓸 문법의 전제다.
// 동작 : product   = a_in × b_in (signed 16비트, 조합)
//        상승 에지마다 acc_out (리셋 우선)
//          rst '1'          → 0
//          아니고 clear '1' → product를 26비트로 부호 확장한 값 (이전 누산을 버리고 새로 시작)
//          아니고 en '1'    → acc_out + 부호 확장한 product
//          모두 '0'         → 유지
//        acc_shift = acc_out >>> 4 (조합, 산술 시프트 : 빈 위쪽 4비트를 부호 비트로 채움)
// signed 규칙 : 식의 피연산자가 하나라도 unsigned이면 식 전체가 unsigned로 계산되어 부호 확장 대신 0 확장이 된다.
//               그래서 곱셈·덧셈·시프트에 쓰는 신호와 상수를 모두 signed로 둔다 ($signed는 쓰지 않는다).
// 구성 : 포트 → 내부 신호 → 조합 논리(곱셈, 부호 확장, 다음 누산 값, 시프트) → 출력 처리(누산 레지스터)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r15_signed_mac (
   // 입력 신호
   input  logic               clk,         // 클럭
   input  logic               rst,         // 동기 리셋 (active high : '1' = 리셋)
   input  logic               clear,       // '1' = 누산을 버리고 이번 곱으로 새로 시작
   input  logic               en,          // '1' = 이번 곱을 누산에 더함
   input  logic signed [7:0]  a_in,        // 곱할 값 A (-128 ~ 127)
   input  logic signed [7:0]  b_in,        // 곱할 값 B (-128 ~ 127)

   // 출력 신호
   output logic signed [25:0] acc_out,     // 누산 값 (2의 보수 26비트)
   output logic signed [25:0] acc_shift    // acc_out >>> 4 (조합 출력)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic signed [15:0] product;            // a_in × b_in (-16256 ~ 16384, 16비트 signed에 들어감)
   logic signed [25:0] product_ext;        // product를 26비트로 부호 확장한 값
   logic signed [25:0] next_acc;           // 다음 상승 에지에 acc_out으로 옮길 값


   //---------------------------------------------------------
   // 조합 논리 : 곱셈
   // a_in, b_in이 모두 signed이므로 signed 곱셈이다. 식의 폭은 왼쪽 product의 16비트이고,
   // 두 피연산자는 곱하기 전에 16비트로 부호 확장된다. 결과는 넘침 없이 16비트에 들어간다.
   //---------------------------------------------------------
   always_comb begin : product_proc
      product = a_in * b_in;
   end

   //---------------------------------------------------------
   // 조합 논리 : 부호 확장 (확장은 여기 한 곳에서만 일어난다)
   // 26'(product) : 크기 캐스트. product가 signed이므로 결과도 signed 26비트이고,
   //                늘어난 위쪽 10비트를 product[15]로 채운다 (크기 캐스트는 signed·unsigned를 바꾸지 않는다).
   // 캐스트 없이 product_ext = product로 써도 값은 같지만, 린트가 폭 불일치(WIDTHEXPAND) 경고를 내고
   // 경고를 오류로 다루는 빌드(vl_sim 열)가 멈춘다. 그래서 확장을 캐스트로 드러낸다.
   //---------------------------------------------------------
   always_comb begin : product_ext_proc
      product_ext = 26'(product);
   end

   //---------------------------------------------------------
   // 조합 논리 : 다음 누산 값
   // clear '1' : product_ext (새로 시작)
   // en '1'    : acc_out + product_ext (두 피연산자 모두 signed 26비트, 26비트 넘침은 버린다)
   // 둘 다 '0' : acc_out 그대로
   //---------------------------------------------------------
   always_comb begin : next_acc_proc
      if (clear) begin
         next_acc = product_ext;
      end
      else if (en) begin
         next_acc = acc_out + product_ext;
      end
      else begin
         next_acc = acc_out;
      end
   end

   //---------------------------------------------------------
   // 조합 논리 : 산술 시프트
   // acc_out이 signed이므로 >>>는 빈 위쪽 4비트를 acc_out[25]로 채운다 (-1 >>> 4 = -1).
   // acc_out이 unsigned였다면 >>>도 0으로 채운다.
   //---------------------------------------------------------
   always_comb begin : acc_shift_proc
      acc_shift = acc_out >>> 4;
   end


   //---------------------------------------------------------
   // 출력 처리 : 누산 레지스터
   // 리셋 우선. 리셋이면 0, 아니면 상승 에지마다 next_acc를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : acc_proc
      if (rst) begin
         acc_out <= 26'sd0;
      end
      else begin
         acc_out <= next_acc;
      end
   end

endmodule : r15_signed_mac
