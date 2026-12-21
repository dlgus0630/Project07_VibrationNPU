//------------------------------------------------------------
// l07_ok_fill : '0·'1 채움과 보통 수 (L07 예외, 위반 0)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : '0, '1, 16진·2진 수, 크기 캐스트 16'(x)가 L07에 걸리지 않는지 본다.
// 구성 : 포트 → 조합 논리 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module l07_ok_fill (
   input  logic        clk,       // 클럭
   input  logic        rst,       // 동기 리셋 (active high : '1' = 리셋)
   input  logic [7:0]  narrow,    // 넓힐 값
   output logic [11:0] zeros_q,   // 리셋 때 '0
   output logic [11:0] ones_q,    // 리셋 때 '1
   output logic [15:0] wide       // narrow를 16비트로
);

   always_comb begin : wide_proc
      wide = 16'(narrow);
   end

   always_ff @(posedge clk) begin : fill_proc
      if (rst) begin
         zeros_q <= '0;
         ones_q  <= '1;
      end
      else begin
         zeros_q <= 12'h0A5;
         ones_q  <= 12'b1010_0101_1111;
      end
   end

endmodule : l07_ok_fill
