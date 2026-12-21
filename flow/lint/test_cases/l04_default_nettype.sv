//------------------------------------------------------------
// l04_default_nettype : `default_nettype 지시어 (L04에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L04가 `default_nettype 지시어를 잡는지 본다.
// 구성 : 지시어 → 포트 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps
`default_nettype none

module l04_default_nettype (
   input  logic a,                // 입력
   output logic y                 // a를 그대로
);

   assign y = a;

endmodule : l04_default_nettype
