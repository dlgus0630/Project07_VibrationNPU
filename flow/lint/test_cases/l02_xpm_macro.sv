//------------------------------------------------------------
// l02_xpm_macro : Xilinx 매크로 인스턴스 (L02에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L02가 xpm_cdc_single 인스턴스를 잡는지 본다. #( 는 parameter 목록이라 L09에 걸리지 않는다.
// 구성 : 포트 → 인스턴스
//------------------------------------------------------------
`timescale 1ns/1ps

module l02_xpm_macro (
   input  logic src_clk,          // 보내는 쪽 클럭
   input  logic dest_clk,         // 받는 쪽 클럭
   input  logic d,                // 보내는 쪽 데이터
   output logic q                 // 받는 쪽으로 동기된 데이터
);

   xpm_cdc_single #(
      .DEST_SYNC_FF (2)
   ) u_sync (
      .src_clk  (src_clk),
      .src_in   (d),
      .dest_clk (dest_clk),
      .dest_out (q)
   );

endmodule : l02_xpm_macro
