//------------------------------------------------------------
// y04_blackbox_cell : 내용 없는 모듈의 인스턴스 (구조 검사 Y04에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : 포트만 있는 모듈(제조사 primitive 껍데기와 같은 꼴)이 합성 뒤 정의 없는 셀로 남아 Y04에
//        걸리는지 본다. --memory-wrapper y04_ext_macro로 허용하면 위반이 0이어야 한다.
// 구성 : 껍데기 모듈 → 최상위(인스턴스)
//------------------------------------------------------------
`timescale 1ns/1ps

module y04_ext_macro (
   input  logic       clk,        // 클럭
   input  logic [7:0] d,          // 데이터 입력
   output logic [7:0] q           // 데이터 출력
);
endmodule : y04_ext_macro

module y04_blackbox_cell (
   input  logic       clk,        // 클럭
   input  logic [7:0] d,          // 데이터 입력
   output logic [7:0] q           // 껍데기 모듈의 출력
);

   y04_ext_macro u_macro (
      .clk (clk),
      .d   (d),
      .q   (q)
   );

endmodule : y04_blackbox_cell
