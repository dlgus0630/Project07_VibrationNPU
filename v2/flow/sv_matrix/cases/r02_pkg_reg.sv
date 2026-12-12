//------------------------------------------------------------
// r02_pkg_reg : 패키지 형식(data_t)으로 폭을 정한 load 레지스터
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R02 : 모듈 머리 import로 패키지의 localparam(LIMIT_VALUE)과 typedef(data_t)를 쓸 때
//        도구마다 같은 회로가 나오는지 확인한다. 이 파일에는 R02의 문법과 R01의 문법만 쓴다.
// 동작 : 상승 에지마다
//          rst '1'          → data_out = 0 (리셋 우선)
//          아니고 load '1'   → data_out = data_in
//          둘 다 '0'         → data_out 유지
//        at_limit : data_out 레지스터가 LIMIT_VALUE(45)이면 '1' (조합 출력, data_out과 같은 클럭에 바뀜)
// 구성 : 포트 → 내부 신호 → 조합 논리(다음 값, 한계값 표시) → 출력 처리(데이터 레지스터)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r02_pkg_reg
   import r02_width_pkg::*;
(
   // 입력 신호
   input  logic  clk,        // 클럭
   input  logic  rst,        // 동기 리셋 (active high : '1' = 리셋)
   input  logic  load,       // 저장 허용 ('1' = 상승 에지에 data_in 저장)
   input  data_t data_in,    // 저장할 값 (6비트)

   // 출력 신호
   output data_t data_out,   // 저장한 값 (6비트)
   output logic  at_limit    // data_out이 LIMIT_VALUE일 때 '1' (조합 출력)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   data_t next_data;         // 다음 상승 에지에 data_out으로 옮길 값


   //---------------------------------------------------------
   // 조합 논리 : 다음 값
   // load '1' : data_in
   // load '0' : data_out 그대로
   //---------------------------------------------------------
   always_comb begin : next_data_proc
      if (load) begin
         next_data = data_in;
      end
      else begin
         next_data = data_out;
      end
   end

   //---------------------------------------------------------
   // 조합 논리 : 한계값 표시
   // at_limit : data_out 레지스터가 LIMIT_VALUE(패키지 상수 45)이면 '1', 아니면 '0'
   //---------------------------------------------------------
   always_comb begin : at_limit_proc
      at_limit = (data_out == LIMIT_VALUE);
   end


   //---------------------------------------------------------
   // 출력 처리 : 데이터 레지스터
   // 리셋 우선. 리셋이면 0, 아니면 상승 에지마다 next_data를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : data_out_proc
      if (rst) begin
         data_out <= 6'd0;
      end
      else begin
         data_out <= next_data;
      end
   end

endmodule : r02_pkg_reg
