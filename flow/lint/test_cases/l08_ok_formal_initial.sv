//------------------------------------------------------------
// l08_ok_formal_initial : FORMAL 구역 안의 initial과 always (L08·L19 예외, 위반 0)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : FORMAL 구역으로 보는 네 꼴에서 initial과 always @(posedge clk)가 걸리지 않는지 본다.
//        `ifdef FORMAL 첫 가지, 그 안에 중첩된 `ifdef, `ifndef FORMAL 의 `else 가지, `elsif FORMAL 가지.
// 구성 : 포트 → 카운터 → 형식 검증 구역
//------------------------------------------------------------
`timescale 1ns/1ps

module l08_ok_formal_initial (
   input  logic       clk,        // 클럭
   input  logic       rst,        // 동기 리셋 (active high : '1' = 리셋)
   output logic [3:0] count       // 카운터 값
);

   always_ff @(posedge clk) begin : count_proc
      if (rst) begin
         count <= 4'd0;
      end
      else begin
         count <= count + 4'd1;
      end
   end

`ifdef FORMAL
   logic past_valid;              // '1' = $past 값을 믿을 수 있음

   initial past_valid = 1'b0;

   always @(posedge clk) begin : past_valid_proc
      past_valid <= 1'b1;
   end

   always @(posedge clk) begin : reset_check_proc
      if (past_valid && $past(rst)) begin
         assert (count == 4'd0);
      end
   end

`ifdef FORMAL_EXTRA
   initial assume (rst);
`endif
`endif

`ifndef FORMAL
`else
   initial assume (rst);
`endif

`ifdef SYNTHESIS
`elsif FORMAL
   initial assume (rst);
`endif

endmodule : l08_ok_formal_initial
