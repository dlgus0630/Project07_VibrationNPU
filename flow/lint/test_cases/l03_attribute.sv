//------------------------------------------------------------
// l03_attribute : 합성 속성 (L03에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L03이 (* use_dsp *) 와 (* ASYNC_REG *) 두 곳을 잡는지 본다.
// 구성 : 포트 → 내부 신호 → 조합 논리 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module l03_attribute (
   input  logic        clk,       // 클럭
   input  logic [7:0]  a,         // 곱할 값 a
   input  logic [7:0]  b,         // 곱할 값 b
   output logic [15:0] product_q  // a × b (두 클럭 뒤)
);

   (* use_dsp = "yes" *)
   logic [15:0] product;          // a × b (조합)

   (* ASYNC_REG = "TRUE" *) logic [15:0] product_meta;

   always_comb begin : product_proc
      product = a * b;
   end

   always_ff @(posedge clk) begin : output_proc
      product_meta <= product;
      product_q    <= product_meta;
   end

endmodule : l03_attribute
