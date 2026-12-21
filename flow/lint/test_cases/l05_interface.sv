//------------------------------------------------------------
// l05_interface : interface, modport와 인터페이스 포트 (L05에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L05가 interface 선언, modport 선언, 모듈 머리의 인터페이스.modport 포트 세 곳을 잡는지 본다.
// 구성 : 인터페이스 → 포트 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

interface l05_link_if;
   logic [7:0] data;              // 보내는 데이터
   modport source (output data);
endinterface : l05_link_if

module l05_interface (
   l05_link_if.source link,       // 인터페이스 포트
   input  logic [7:0] in_data     // 보낼 데이터
);

   assign link.data = in_data;

endmodule : l05_interface
