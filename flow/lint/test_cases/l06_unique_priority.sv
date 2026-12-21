//------------------------------------------------------------
// l06_unique_priority : unique, unique0, priority (L06에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L06이 unique case, priority case, unique0 case, unique if 네 곳을 잡는지 본다.
// 구성 : 포트 → 조합 논리 네 개
//------------------------------------------------------------
`timescale 1ns/1ps

module l06_unique_priority (
   input  logic [1:0] sel,        // 값 선택
   output logic [7:0] pick_a,     // unique case로 고른 값
   output logic [7:0] pick_b,     // priority case로 고른 값
   output logic [7:0] pick_c,     // unique0 case로 고른 값
   output logic [7:0] pick_d      // unique if로 고른 값
);

   always_comb begin : pick_a_proc
      pick_a = 8'h00;
      unique case (sel)
         2'b00   : pick_a = 8'h11;
         default : pick_a = 8'h22;
      endcase
   end

   always_comb begin : pick_b_proc
      pick_b = 8'h00;
      priority case (sel)
         2'b00   : pick_b = 8'h11;
         default : pick_b = 8'h22;
      endcase
   end

   always_comb begin : pick_c_proc
      pick_c = 8'h00;
      unique0 case (sel)
         2'b00   : pick_c = 8'h11;
         default : pick_c = 8'h22;
      endcase
   end

   always_comb begin : pick_d_proc
      pick_d = 8'h00;
      unique if (sel == 2'b00) begin
         pick_d = 8'h11;
      end
      else if (sel == 2'b01) begin
         pick_d = 8'h22;
      end
   end

endmodule : l06_unique_priority
