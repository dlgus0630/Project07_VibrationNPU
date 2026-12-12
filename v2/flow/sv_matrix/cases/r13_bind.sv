//------------------------------------------------------------
// r13_bind : r01_counter에 r13_counter_checker를 붙이는 bind 문
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R13 : r01_counter.sv를 고치지 않고, r01_counter의 모든 인스턴스 안에 검사 모듈 u_checker를 넣는다.
// 연결 : 왼쪽 = r13_counter_checker 포트, 오른쪽 = r01_counter 안의 신호 이름
// 형식 검증 전용. 파일 내용 전체가 `ifdef FORMAL 안에 있어 합성·시뮬레이션에서는 빠진다.
//------------------------------------------------------------
`ifdef FORMAL

bind r01_counter r13_counter_checker u_checker (
   .clk    (clk),
   .rst    (rst),
   .enable (enable),
   .count  (count),
   .at_max (at_max)
);

`endif
