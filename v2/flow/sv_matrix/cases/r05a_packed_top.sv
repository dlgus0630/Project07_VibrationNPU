//------------------------------------------------------------
// r05a_packed_top : 1차원 벡터 포트 최상위 안에서 packed 2차원 포트 모듈을 연결
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R05a : 결정 B와 같은 쓰임. 따로 합성되는 최상위의 포트는 1차원 벡터이고,
//        packed 2차원 포트(logic [3:0][7:0])는 안쪽 모듈(r05_packed_bytes)과의 연결에만 쓴다.
//        이 파일에는 R05의 문법과 앞 행(R01 ~ R04)의 문법만 쓴다 (README 7절 시험 방법).
// 동작 : word_bits를 r05_packed_bytes의 word_in에 바로 잇고, word_swapped를 swapped_bits로 바로 내보낸다.
//        비트 배치 : word_bits[7:0] = word_in[0], [15:8] = [1], [23:16] = [2], [31:24] = [3]
//        byte_out과 swapped_bits는 한 클럭 뒤 값이다 (r05_packed_bytes의 동작).
// 구성 : 포트 → 하위 모듈(r05_packed_bytes)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r05a_packed_top (
   // 입력 신호
   input  logic        clk,            // 클럭
   input  logic        rst,            // 동기 리셋 (active high : '1' = 리셋)
   input  logic [31:0] word_bits,      // 입력 4바이트 : [7:0]이 바이트 0, [31:24]가 바이트 3
   input  logic [1:0]  byte_sel,       // 고를 바이트 번호 0 ~ 3

   // 출력 신호
   output logic [7:0]  byte_out,       // 고른 바이트 (한 클럭 뒤)
   output logic [31:0] swapped_bits    // 바이트 순서를 뒤집은 word_bits (한 클럭 뒤)
);

   //---------------------------------------------------------
   // 하위 모듈 : 바이트 선택과 바이트 순서 뒤집기 (한 클럭 지연)
   // 32비트 벡터를 logic [3:0][7:0] 포트에 바로 잇는다 (같은 32비트, [3:0] 차원의 0번이 [7:0]).
   //---------------------------------------------------------
   r05_packed_bytes u_bytes (
      // 입력 신호
      .clk          (clk),
      .rst          (rst),
      .word_in      (word_bits),
      .byte_sel     (byte_sel),

      // 출력 신호
      .byte_out     (byte_out),
      .word_swapped (swapped_bits)
   );

endmodule : r05a_packed_top
