//------------------------------------------------------------
// l19_plain_always : FORMAL 구역 밖의 always (L19에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L19가 always @(posedge clk)와 always @(*) 두 곳을 잡는지 본다. @(*)는 L03 속성이 아니다.
// 구성 : 포트 → 출력 처리 → 조합 논리
//------------------------------------------------------------
`timescale 1ns/1ps

module l19_plain_always (
   input  logic clk,              // 클럭
   input  logic d,                // 데이터 입력
   output logic q,                // d (한 클럭 뒤)
   output logic y                 // d (조합)
);

   always @(posedge clk) begin : flop_proc
      q <= d;
   end

   always @(*) begin : comb_proc
      y = d;
   end

endmodule : l19_plain_always
