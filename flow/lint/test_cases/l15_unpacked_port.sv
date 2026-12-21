//------------------------------------------------------------
// l15_unpacked_port : unpacked 배열 포트 (L15에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L15가 세 곳을 잡는지 본다. ANSI 머리의 포트, 쉼표로 이어진 포트, 옛 형식 몸통의 포트 선언.
// 구성 : ANSI 모듈 → 옛 형식 모듈
//------------------------------------------------------------
`timescale 1ns/1ps

module l15_unpacked_port (
   input  logic [7:0] values [4],                 // 바이트 네 개
   output logic [7:0] first_out, pair_out [2]     // 첫 바이트, 둘째·셋째 바이트
);

   assign first_out   = values[0];
   assign pair_out[0] = values[1];
   assign pair_out[1] = values[2];

endmodule : l15_unpacked_port

module l15_old_style (values, first_out);
   input  logic [7:0] values [4];                 // 바이트 네 개
   output logic [7:0] first_out;                  // 첫 바이트

   assign first_out = values[0];

endmodule : l15_old_style
