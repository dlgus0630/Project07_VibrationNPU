//------------------------------------------------------------
// l09_ok_parameter : parameter 목록 #( (L09 예외, 위반 0)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : 모듈 머리 #(, 모듈 머리 import 문 뒤의 #(, 인스턴스의 #( 가 L09에 걸리지 않는지 본다.
// 구성 : 패키지 → 안쪽 모듈 → 바깥 모듈(인스턴스)
//------------------------------------------------------------
`timescale 1ns/1ps

package l09_ok_pkg;
   localparam int unsigned WIDTH = 4;   // 데이터 폭
endpackage : l09_ok_pkg

module l09_ok_stage #(
   parameter int unsigned W = 4         // 데이터 폭
) (
   input  logic         clk,            // 클럭
   input  logic [W-1:0] d,              // 데이터 입력
   output logic [W-1:0] q               // d (한 클럭 뒤)
);

   always_ff @(posedge clk) begin : stage_proc
      q <= d;
   end

endmodule : l09_ok_stage

module l09_ok_parameter
   import l09_ok_pkg::*;
#(
   parameter int unsigned DEPTH = 1     // 단 수 (이 조각에서는 쓰지 않음)
) (
   input  logic             clk,        // 클럭
   input  logic [WIDTH-1:0] d,          // 데이터 입력
   output logic [WIDTH-1:0] q           // d (한 클럭 뒤)
);

   l09_ok_stage #(
      .W (WIDTH)
   ) u_stage (
      .clk (clk),
      .d   (d),
      .q   (q)
   );

endmodule : l09_ok_parameter
