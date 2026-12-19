//------------------------------------------------------------
// r08_receiver : 인터페이스(sink modport)에서 받아 data + 1을 한 클럭 저장하는 모듈
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R08 (금지 후보) : modport 포트(r08_link_if.sink)로 신호를 받는 쪽.
//        이 파일에는 R08의 문법과 앞 행(R01 ~ R07)의 문법만 쓴다.
// 동작 : 상승 에지마다 out_data ← link.data + 1 (8비트 넘침은 버림, 8'hFF → 8'h00), out_valid ← link.valid
//        리셋 우선, 리셋이면 out_data 0, out_valid 0
// 구성 : 포트 → 내부 신호 → 조합 논리(다음 값) → 출력 처리(출력 레지스터)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r08_receiver (
   // 입력 신호
   input  logic        clk,        // 클럭
   input  logic        rst,        // 동기 리셋 (active high : '1' = 리셋)
   r08_link_if.sink    link,       // 보내는 쪽에서 오는 data·valid

   // 출력 신호
   output logic [7:0]  out_data,   // link.data + 1 (한 클럭 뒤)
   output logic        out_valid   // link.valid (한 클럭 뒤)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [7:0] next_data;          // 다음 상승 에지에 out_data로 옮길 값


   //---------------------------------------------------------
   // 조합 논리 : 다음 값
   // next_data : link.data + 1, 8비트 넘침은 버린다 (8'hFF + 1 → 8'h00)
   //---------------------------------------------------------
   always_comb begin : next_data_proc
      next_data = link.data + 8'd1;
   end


   //---------------------------------------------------------
   // 출력 처리 : 출력 레지스터
   // 리셋 우선. 리셋이면 0, 아니면 상승 에지마다 next_data와 link.valid를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : out_proc
      if (rst) begin
         out_data  <= 8'h00;
         out_valid <= 1'b0;
      end
      else begin
         out_data  <= next_data;
         out_valid <= link.valid;
      end
   end

endmodule : r08_receiver
