//------------------------------------------------------------
// l08_initial : FORMAL 구역 밖의 initial (L08에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L08이 세 곳을 잡는지 본다. 조건부 컴파일 밖, `ifndef FORMAL 의 첫 가지, `ifdef FORMAL 의 `else 가지.
// 구성 : 포트 → 초기값 세 곳 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module l08_initial (
   input  logic       clk,        // 클럭
   input  logic       rst,        // 동기 리셋 (active high : '1' = 리셋)
   output logic [3:0] count       // 카운터 값
);

   initial count = 4'd0;

`ifndef FORMAL
   initial begin : start_proc
      count = 4'd0;
   end
`endif

`ifdef FORMAL
`else
   initial count = 4'd0;
`endif

   always_ff @(posedge clk) begin : count_proc
      if (rst) begin
         count <= 4'd0;
      end
      else begin
         count <= count + 4'd1;
      end
   end

endmodule : l08_initial
