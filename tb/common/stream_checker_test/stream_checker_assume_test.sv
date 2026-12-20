//------------------------------------------------------------
// stream_checker_assume_test : stream_checker 받는 쪽 검증(CHECK_MODE 1) 모드의 형식 검증 자체 시험
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 목적 : 형식 검증에서 CHECK_MODE 1이 sv_subset 범위(즉시 assume, 레지스터에 담은 앞 에지 값) 안에서
//        입력 가정으로 동작하는지 본다.
// 방법 : 스트림 신호(rst, valid, ready, data, side)가 모두 이 모듈의 입력이라 증명기가 단계마다 자유롭게 고른다.
//        같은 신호에 검사기를 두 번 붙인다.
//        u_assume_checker : CHECK_MODE 1 (assume). USE_ASSUME 1일 때만 넣는다.
//        u_assert_checker : CHECK_MODE 0 (assert). 늘 넣는다.
//        USE_ASSUME 1 : 가정이 입력을 규칙을 지키는 것으로 묶으므로 같은 규칙의 단언이 증명되어야 한다 (PASS).
//        USE_ASSUME 0 : 입력을 묶는 것이 없으므로 단언이 반례로 깨져야 한다 (FAIL). 가정이 실제로 입력을 묶는다는 대조다.
// 형식 검증 전용 (stream_checker_test.sby의 assume_on, assume_off, cover_assume_on 작업).
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_checker_assume_test #(
   parameter int unsigned USE_ASSUME = 1   // 1 = 받는 쪽 검증 검사기를 넣음, 0 = 넣지 않음 (대조)
) (
   input  logic       clk,     // 클럭
   input  logic       rst,     // 동기 리셋 (active high), 자유 입력
   input  logic       valid,   // 보내는 쪽 : 데이터 있음, 자유 입력
   input  logic       ready,   // 받는 쪽 : 받을 수 있음, 자유 입력
   input  logic [7:0] data,    // 데이터, 자유 입력
   input  logic [1:0] side     // 부가 신호 2비트, 자유 입력
);

   //---------------------------------------------------------
   // 받는 쪽 검증 검사기 (가정) : USE_ASSUME 1일 때만
   // 왼쪽 = stream_checker 포트·parameter, 오른쪽 = 이 모듈 입력
   //---------------------------------------------------------
   generate
      if (USE_ASSUME == 1) begin : g_assume
         stream_checker #(
            .DATA_W     (8),
            .SIDE_W     (2),
            .CHECK_MODE (1)
         ) u_assume_checker (
            .clk   (clk),
            .rst   (rst),
            .valid (valid),
            .ready (ready),
            .data  (data),
            .side  (side)
         );
      end
   endgenerate

   //---------------------------------------------------------
   // 보내는 쪽 검증 검사기 (단언) : 같은 신호를 본다
   //---------------------------------------------------------
   stream_checker #(
      .DATA_W     (8),
      .SIDE_W     (2),
      .CHECK_MODE (0)
   ) u_assert_checker (
      .clk   (clk),
      .rst   (rst),
      .valid (valid),
      .ready (ready),
      .data  (data),
      .side  (side)
   );

endmodule : stream_checker_assume_test
