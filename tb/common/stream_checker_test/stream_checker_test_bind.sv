//------------------------------------------------------------
// stream_checker_test_bind : 시험용 송신 모듈 고르개에 stream_checker를 붙이는 bind 문
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 목적 : stream_send_select를 고치지 않고, 그 출력 스트림에 보내는 쪽 검증(CHECK_MODE 0, assert)으로
//        검사기 u_stream_checker를 넣는다. 시뮬레이션 TB와 형식 검증이 같은 파일을 쓴다.
// 연결 : 왼쪽 = stream_checker 포트·parameter, 오른쪽 = stream_send_select 안의 이름
//        부가 신호는 out_last 하나라 SIDE_W 1이다.
//------------------------------------------------------------

bind stream_send_select stream_checker #(
   .DATA_W     (8),
   .SIDE_W     (1),
   .CHECK_MODE (0)
) u_stream_checker (
   .clk   (clk),
   .rst   (rst),
   .valid (out_valid),
   .ready (out_ready),
   .data  (out_data),
   .side  (out_last)
);
