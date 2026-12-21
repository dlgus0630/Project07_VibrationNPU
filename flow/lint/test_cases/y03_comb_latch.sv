//------------------------------------------------------------
// y03_comb_latch : always_comb의 래치 (구조 검사 Y03, 린트 V01에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : en '0'일 때 q에 값을 주지 않는 always_comb. 글자 검사로는 못 잡고(위반 0),
//        구조 검사(check의 조합 되먹임)와 린트(LATCH 경고)가 잡는지 본다.
// 구성 : 포트 → 조합 논리
//------------------------------------------------------------
`timescale 1ns/1ps

module y03_comb_latch (
   input  logic       en,         // '1' = d를 통과시킴
   input  logic [3:0] d,          // 데이터 입력
   output logic [3:0] q           // en '0'이면 값을 주지 않음 (래치)
);

   always_comb begin : hold_proc
      if (en) begin
         q = d;
      end
   end

endmodule : y03_comb_latch
