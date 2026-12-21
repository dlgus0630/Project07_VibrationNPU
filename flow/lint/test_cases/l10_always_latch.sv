//------------------------------------------------------------
// l10_always_latch : always_latch (L10에 걸리는 조각, 구조 검사 Y02 시험에도 씀)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L10이 always_latch를 잡는지, 구조 검사가 래치 셀을 잡는지 본다.
// 구성 : 포트 → 래치
//------------------------------------------------------------
`timescale 1ns/1ps

module l10_always_latch (
   input  logic       en,         // '1' = d를 통과시킴
   input  logic [3:0] d,          // 데이터 입력
   output logic [3:0] q           // en '0'이면 값을 잡고 있음
);

   always_latch begin : hold_proc
      if (en) begin
         q <= d;
      end
   end

endmodule : l10_always_latch
