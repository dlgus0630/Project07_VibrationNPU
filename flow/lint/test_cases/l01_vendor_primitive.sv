//------------------------------------------------------------
// l01_vendor_primitive : 제조사 primitive 인스턴스 (L01에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L01이 BUFG, FDRE, DSP48E1 #(…) 인스턴스 세 곳을 잡는지 본다. 설계로 쓰는 모듈이 아니다.
// 구성 : 포트 → 내부 신호 → 인스턴스
//------------------------------------------------------------
`timescale 1ns/1ps

module l01_vendor_primitive (
   input  logic clk,              // 클럭
   input  logic d,                // 데이터 입력
   output logic q                 // 데이터 출력
);

   logic clk_buf;                 // 버퍼를 지난 클럭

   BUFG u_clk_buf (
      .I (clk),
      .O (clk_buf)
   );

   FDRE u_flop (
      .C  (clk_buf),
      .CE (1'b1),
      .R  (1'b0),
      .D  (d),
      .Q  (q)
   );

   DSP48E1 #(
      .AREG (1)
   ) u_dsp ();

endmodule : l01_vendor_primitive
