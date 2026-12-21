//------------------------------------------------------------
// clean : 모든 규칙을 지킨 조각 (글자 검사, 구조 검사, 린트 모두 위반 0)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : 규칙을 지킨 작은 카운터가 어느 검사에도 걸리지 않는지 본다. 예외 꼴도 함께 쓴다.
//        parameter 목록 #(, '0 채움, `ifdef FORMAL 안의 initial과 always @(posedge clk), 즉시 assert와 $past.
// 동작 : 리셋 우선. enable '1'이면 상승 에지마다 1 증가 (넘치면 0으로 돌아감).
// 구성 : parameter·포트 → 내부 신호 → 조합 논리 → 출력 처리 → 형식 검증 구역
//------------------------------------------------------------
`timescale 1ns/1ps

module clean #(
   parameter int unsigned WIDTH = 4         // 카운터 폭
) (
   input  logic             clk,            // 클럭
   input  logic             rst,            // 동기 리셋 (active high : '1' = 리셋)
   input  logic             enable,         // '1' = 상승 에지마다 1 증가
   output logic [WIDTH-1:0] count           // 카운터 값
);

   logic [WIDTH-1:0] next_count;            // 다음 상승 에지에 count로 옮길 값

   always_comb begin : next_count_proc
      next_count = count;
      if (enable) begin
         next_count = count + WIDTH'(1);
      end
   end

   always_ff @(posedge clk) begin : count_proc
      if (rst) begin
         count <= '0;
      end
      else begin
         count <= next_count;
      end
   end

`ifdef FORMAL
   logic past_valid;                        // '1' = $past 값을 믿을 수 있음

   initial past_valid = 1'b0;

   always @(posedge clk) begin : past_valid_proc
      past_valid <= 1'b1;
   end

   always @(posedge clk) begin : reset_check_proc
      if (past_valid && $past(rst)) begin
         assert (count == '0);
      end
   end
`endif

endmodule : clean
