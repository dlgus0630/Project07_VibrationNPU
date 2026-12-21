//------------------------------------------------------------
// l18_clock_gating : 클럭 게이팅 의심 (L18에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L18이 세 곳을 잡는지 본다. assign으로 클럭에 AND, assign으로 클럭 복사, 포트 연결에서 클럭 반전.
//        왼쪽 이름(gated_clk, copy_clk)과 @(posedge clk), .clk (clk) 꼴은 걸리지 않는다.
// 구성 : 포트 → 내부 신호 → 클럭 대입 → 인스턴스 → 안쪽 모듈
//------------------------------------------------------------
`timescale 1ns/1ps

module l18_clock_gating (
   input  logic clk,              // 클럭
   input  logic enable,           // 클럭을 통과시킬 때 '1'
   input  logic d,                // 데이터 입력
   output logic q,                // d (반전 클럭의 에지에서)
   output logic q_gated           // d (게이팅한 클럭의 에지에서)
);

   logic gated_clk;               // 게이팅한 클럭
   logic copy_clk;                // 클럭 복사

   assign gated_clk = clk & enable;
   assign copy_clk  = clk;

   l18_sink u_sink (
      .clk (~clk),
      .d   (d),
      .q   (q)
   );

   l18_sink u_gated_sink (
      .clk (gated_clk),
      .d   (d),
      .q   (q_gated)
   );

endmodule : l18_clock_gating

module l18_sink (
   input  logic clk,              // 클럭
   input  logic d,                // 데이터 입력
   output logic q                 // d (한 클럭 뒤)
);

   always_ff @(posedge clk) begin : sink_proc
      q <= d;
   end

endmodule : l18_sink
