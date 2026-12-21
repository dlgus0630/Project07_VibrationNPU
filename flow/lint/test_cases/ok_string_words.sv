//------------------------------------------------------------
// ok_string_words : 문자열 안의 금지어 (모든 글자 규칙의 예외, 위반 0)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : 문자열 상수에만 있는 금지어가 걸리지 않는지 본다. 문자열 안의 // 와 /* 는 주석이 아니고,
//        \" 는 문자열을 닫지 않는다.
// 구성 : 포트 → 상수 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module ok_string_words (
   input  logic [7:0] a,          // 입력
   output logic [7:0] y           // a ^ NOTE_TEXT[7:0] ^ MORE_TEXT[7:0]
);

   localparam logic [8*24-1:0] NOTE_TEXT = "initial unique 'x #1 ##2";
   localparam logic [8*24-1:0] MORE_TEXT = "real // class /* clk & e";
   localparam logic [8*24-1:0] DPI_TEXT  = "import \"DPI-C\" $signed(";

   assign y = a ^ NOTE_TEXT[7:0] ^ MORE_TEXT[7:0] ^ DPI_TEXT[7:0];

endmodule : ok_string_words
