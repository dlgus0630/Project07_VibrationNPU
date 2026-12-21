//------------------------------------------------------------
// l11_class_string_real : string, real, shortreal, DPI, class (L11에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L11이 다섯 곳을 잡는지 본다.
// 구성 : 포트 → 내부 신호 → DPI 선언 → 출력 처리 → 클래스
//------------------------------------------------------------
`timescale 1ns/1ps

module l11_class_string_real (
   input  logic [7:0] a,          // 입력
   output logic [7:0] y           // a를 그대로
);

   string    name_text;           // 이름 글
   real      gain;                // 이득
   shortreal half_gain;           // 이득의 절반

   import "DPI-C" function int l11_dpi_add (input int x, input int z);

   assign y = a;

endmodule : l11_class_string_real

class l11_box;
   int value;                     // 담는 값
endclass : l11_box
