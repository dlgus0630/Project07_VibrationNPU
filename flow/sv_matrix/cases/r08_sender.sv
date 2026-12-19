//------------------------------------------------------------
// r08_sender : 입력을 한 클럭 저장해 인터페이스(source modport)로 내보내는 모듈
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R08 (금지 후보) : modport 포트(r08_link_if.source)로 신호를 내보내는 쪽.
//        이 파일에는 R08의 문법과 앞 행(R01 ~ R07)의 문법만 쓴다.
// 동작 : 상승 에지마다 link.data ← in_data, link.valid ← in_valid (한 클럭 지연)
//        리셋 우선, 리셋이면 link.data 0, link.valid 0
// 구성 : 포트 → 출력 처리(인터페이스로 내보내는 레지스터)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r08_sender (
   // 입력 신호
   input  logic        clk,        // 클럭
   input  logic        rst,        // 동기 리셋 (active high : '1' = 리셋)
   input  logic [7:0]  in_data,    // 보낼 데이터
   input  logic        in_valid,   // in_data가 유효할 때 '1'

   // 출력 신호 (인터페이스)
   r08_link_if.source  link        // 받는 쪽으로 가는 data·valid
);

   //---------------------------------------------------------
   // 출력 처리 : 인터페이스로 내보내는 레지스터
   // 리셋 우선. 리셋이면 data·valid 0, 아니면 상승 에지마다 in_data·in_valid를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : link_out_proc
      if (rst) begin
         link.data  <= 8'h00;
         link.valid <= 1'b0;
      end
      else begin
         link.data  <= in_data;
         link.valid <= in_valid;
      end
   end

endmodule : r08_sender
