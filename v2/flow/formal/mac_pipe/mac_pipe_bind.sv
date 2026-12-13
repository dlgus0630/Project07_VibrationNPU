//------------------------------------------------------------
// mac_pipe_bind : mac_pipe에 mac_pipe_checker를 붙이는 bind 문
//------------------------------------------------------------
// 영역 : v2 0-2 흐름 시험 형식 검증 (v2/flow/formal/mac_pipe)
// 목적 : v2/rtl/core/mac_pipe.sv를 고치지 않고, mac_pipe의 모든 인스턴스 안에 검사 모듈 u_checker를 넣는다 (R13 방식).
// 연결 : 왼쪽 = mac_pipe_checker 포트·parameter, 오른쪽 = mac_pipe의 포트·parameter 이름
//        mac_pipe는 포트만 쓴다 (내부 신호 이름에 기대지 않는다).
// 형식 검증 전용. 파일 내용 전체가 `ifdef FORMAL 안에 있어 합성·시뮬레이션에서는 빠진다.
//------------------------------------------------------------
`ifdef FORMAL

bind mac_pipe mac_pipe_checker #(
   .MUL_STAGES (MUL_STAGES)
) u_checker (
   .clk       (clk),
   .rst       (rst),
   .in_valid  (in_valid),
   .clear     (clear),
   .a_in      (a_in),
   .b_in      (b_in),
   .acc_out   (acc_out),
   .acc_valid (acc_valid)
);

`endif
