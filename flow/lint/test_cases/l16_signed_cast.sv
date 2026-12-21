//------------------------------------------------------------
// l16_signed_cast : $signed(, $unsigned( (L16에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L16이 $signed 두 곳(같은 줄)과 $unsigned 한 곳을 잡는지 본다.
// 구성 : 포트 → 조합 논리
//------------------------------------------------------------
`timescale 1ns/1ps

module l16_signed_cast (
   input  logic [7:0]  a,         // 곱할 값 a (signed로 다시 봄)
   input  logic [7:0]  b,         // 곱할 값 b (signed로 다시 봄)
   output logic [15:0] product,   // a × b
   output logic [15:0] magnitude  // product를 unsigned로 다시 봄
);

   assign product   = $signed(a) * $signed(b);
   assign magnitude = $unsigned(product);

endmodule : l16_signed_cast
