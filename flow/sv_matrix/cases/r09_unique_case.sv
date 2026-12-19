//------------------------------------------------------------
// r09_unique_case : default 없는 unique case와 priority case의 값 선택
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R09 (금지 후보) : unique case와 priority case에서 맞는 항목이 없는 값(sel 3)이 들어왔을 때
//        도구마다 어떻게 동작하는지 본다. 이 파일에는 R09의 문법과 앞 행(R01 ~ R07)의 문법만 쓴다.
// 동작 : 한 클럭 지연. 리셋 우선, 리셋 중에는 두 출력 모두 8'h00이다.
//        sel 0 → 8'h11, sel 1 → 8'h22, sel 2 → 8'h33 (unique_out, priority_out 같음)
//        sel 3 : 맞는 항목이 없다. 두 case 앞에서 넣은 8'h00이 남는 것이 IEEE 1800의 동작이다
//                (맞는 항목이 없으면 위반을 알리고 어느 항목도 실행하지 않음). 합성 도구는 다르게 만들 수 있다.
// 구성 : 포트 → 내부 신호 → 조합 논리(unique case, priority case) → 출력 처리(출력 레지스터)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r09_unique_case (
   // 입력 신호
   input  logic       clk,            // 클럭
   input  logic       rst,            // 동기 리셋 (active high : '1' = 리셋)
   input  logic [1:0] sel,            // 값 선택 0 ~ 3 (3은 맞는 항목이 없음)

   // 출력 신호
   output logic [7:0] unique_out,     // unique case로 고른 값 (한 클럭 뒤)
   output logic [7:0] priority_out    // priority case로 고른 값 (한 클럭 뒤)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [7:0] next_unique;           // 다음 상승 에지에 unique_out으로 옮길 값
   logic [7:0] next_priority;         // 다음 상승 에지에 priority_out으로 옮길 값


   //---------------------------------------------------------
   // 조합 논리 : unique case (default 없음)
   // 먼저 8'h00을 넣고, sel 0 · 1 · 2이면 그 항목의 값으로 바꾼다.
   //---------------------------------------------------------
   always_comb begin : next_unique_proc
      next_unique = 8'h00;
      unique case (sel)
         2'b00 : begin
            next_unique = 8'h11;
         end
         2'b01 : begin
            next_unique = 8'h22;
         end
         2'b10 : begin
            next_unique = 8'h33;
         end
      endcase
   end

   //---------------------------------------------------------
   // 조합 논리 : priority case (default 없음)
   // 먼저 8'h00을 넣고, sel 0 · 1 · 2이면 그 항목의 값으로 바꾼다.
   //---------------------------------------------------------
   always_comb begin : next_priority_proc
      next_priority = 8'h00;
      priority case (sel)
         2'b00 : begin
            next_priority = 8'h11;
         end
         2'b01 : begin
            next_priority = 8'h22;
         end
         2'b10 : begin
            next_priority = 8'h33;
         end
      endcase
   end


   //---------------------------------------------------------
   // 출력 처리 : 출력 레지스터
   // 리셋 우선. 리셋이면 8'h00, 아니면 상승 에지마다 next_unique와 next_priority를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : output_proc
      if (rst) begin
         unique_out   <= 8'h00;
         priority_out <= 8'h00;
      end
      else begin
         unique_out   <= next_unique;
         priority_out <= next_priority;
      end
   end

endmodule : r09_unique_case
