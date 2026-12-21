//------------------------------------------------------------
// l09_delay : # 지연 (L09에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L09가 #1 과 #(2) 두 곳을 잡는지 본다. #( 이지만 앞이 <= 라 parameter 목록이 아니다.
// 구성 : 포트 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module l09_delay (
   input  logic clk,              // 클럭
   input  logic d,                // 데이터 입력
   output logic q_one,            // d (지연 1 ns를 붙임)
   output logic q_two             // d (지연 2 ns를 붙임)
);

   always_ff @(posedge clk) begin : delay_proc
      q_one <= #1 d;
      q_two <= #(2) d;
   end

endmodule : l09_delay
