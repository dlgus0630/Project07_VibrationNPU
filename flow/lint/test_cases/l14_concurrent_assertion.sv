//------------------------------------------------------------
// l14_concurrent_assertion : 동시 assertion의 |->, |=>, ## (L14에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L14가 `ifdef FORMAL 구역 안에서도 |-> 와 ##(첫 속성), |=>(둘째 속성)를 잡는지 본다.
// 구성 : 포트 → 출력 처리 → 형식 검증 구역
//------------------------------------------------------------
`timescale 1ns/1ps

module l14_concurrent_assertion (
   input  logic clk,              // 클럭
   input  logic rst,              // 동기 리셋 (active high : '1' = 리셋)
   input  logic req,              // 요청
   output logic ack               // req (두 클럭 뒤)
);

   logic req_q;                   // req (한 클럭 뒤)

   always_ff @(posedge clk) begin : ack_proc
      if (rst) begin
         req_q <= 1'b0;
         ack   <= 1'b0;
      end
      else begin
         req_q <= req;
         ack   <= req_q;
      end
   end

`ifdef FORMAL
   p_req_ack  : assert property (@(posedge clk) disable iff (rst) req |-> ##2 ack);
   p_req_next : assert property (@(posedge clk) disable iff (rst) req_q |=> ack);
`endif

endmodule : l14_concurrent_assertion
