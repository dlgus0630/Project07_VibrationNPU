//------------------------------------------------------------
// l07_x_value : 'x 대입과 x 자리가 든 수 (L07에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L07이 8'hxx 와 'x 두 곳을 잡는지 본다.
// 구성 : 포트 → 조합 논리
//------------------------------------------------------------
`timescale 1ns/1ps

module l07_x_value (
   input  logic [1:0] sel,        // 값 선택
   output logic [7:0] pick        // 고른 값
);

   always_comb begin : pick_proc
      case (sel)
         2'b00   : pick = 8'h11;
         2'b01   : pick = 8'hxx;
         default : pick = 'x;
      endcase
   end

endmodule : l07_x_value
