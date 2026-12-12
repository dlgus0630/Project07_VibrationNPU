//------------------------------------------------------------
// r04_struct_port : packed struct 포트를 받아 필드별로 바꿔 내보냄
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases). 매트릭스의 대표 사례다.
// 목적 : R04 : 패키지 안 packed struct를 포트에 쓸 때 도구마다 같은 회로가 나오는지 확인한다.
// 동작 : 한 클럭 지연. in_sample을 필드 이름으로 바꿔 다음 상승 에지에 out_sample로 내보낸다.
//        data  : in_sample.data + 1 (8비트 넘침은 버림, 8'hFF → 8'h00)
//        tag   : ~in_sample.tag (비트 반전)
//        valid : in_sample.valid 그대로
//        리셋 중에는 out_sample 전체가 0이다.
// 구성 : 포트 → 내부 신호 → 조합 논리(다음 값) → 출력 처리(출력 레지스터)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r04_struct_port
   import r04_struct_pkg::*;
(
   // 입력 신호
   input  logic    clk,          // 클럭
   input  logic    rst,          // 동기 리셋 (active high : '1' = 리셋)
   input  sample_t in_sample,    // 입력 표본 {data, tag, valid}

   // 출력 신호
   output sample_t out_sample    // 출력 표본 (한 클럭 뒤, 필드별로 바꾼 값)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   sample_t next_sample;         // 다음 상승 에지에 out_sample로 옮길 값


   //---------------------------------------------------------
   // 조합 논리 : 다음 값 (필드 이름으로 대입)
   // data  : in_sample.data + 1, 8비트 넘침은 버린다 (8'hFF + 1 → 8'h00)
   // tag   : in_sample.tag 비트 반전
   // valid : in_sample.valid 그대로
   //---------------------------------------------------------
   always_comb begin : next_sample_proc
      next_sample.data  = in_sample.data + 8'd1;
      next_sample.tag   = ~in_sample.tag;
      next_sample.valid = in_sample.valid;
   end


   //---------------------------------------------------------
   // 출력 처리 : 출력 레지스터
   // 리셋 우선. 리셋이면 전체 0, 아니면 상승 에지마다 next_sample을 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : out_sample_proc
      if (rst) begin
         out_sample <= '0;
      end
      else begin
         out_sample <= next_sample;
      end
   end

endmodule : r04_struct_port
