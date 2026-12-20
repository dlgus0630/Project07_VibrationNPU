//------------------------------------------------------------
// stream_send_select : stream_checker 자체 시험용 송신 모듈 고르개
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : parameter SENDER로 시험용 송신 모듈 하나를 넣고 그 포트를 그대로 밖으로 낸다.
//          검사기는 stream_checker_test_bind.sv가 이 모듈에 bind로 붙이므로, 시뮬레이션 TB와 형식 검증이
//          송신 모듈과 상관없이 같은 이름(dut.u_stream_checker)으로 검사기를 찾는다.
// SENDER : 0 stream_send_ok, 1 stream_send_drop_valid, 2 stream_send_change_data, 3 stream_send_change_last,
//          4 stream_send_valid_at_release, 5 stream_send_valid_from_ready. 다른 값은 쓰지 않는다 (TB가 시작할 때 멈춘다).
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_select #(
   parameter int unsigned SENDER = 0   // 넣을 송신 모듈 번호 (위 머리말)
) (
   input  logic       clk,         // 클럭
   input  logic       rst,         // 동기 리셋 (active high)
   input  logic       out_ready,   // 받는 쪽 : '1' = 받을 수 있음
   output logic       out_valid,   // '1' = out_data 있음
   output logic [7:0] out_data,    // 보내는 데이터
   output logic       out_last     // 부가 신호 : 묶음의 끝
);

   //---------------------------------------------------------
   // 송신 모듈 : SENDER마다 하나만 넣는다
   // 왼쪽 = 송신 모듈 포트, 오른쪽 = 이 모듈 포트
   //---------------------------------------------------------
   generate
      if (SENDER == 0) begin : g_send_ok
         stream_send_ok u_send (
            // 입력 신호
            .clk       (clk),
            .rst       (rst),
            .out_ready (out_ready),
            // 출력 신호
            .out_valid (out_valid),
            .out_data  (out_data),
            .out_last  (out_last)
         );
      end
      else if (SENDER == 1) begin : g_send_drop_valid
         stream_send_drop_valid u_send (
            // 입력 신호
            .clk       (clk),
            .rst       (rst),
            .out_ready (out_ready),
            // 출력 신호
            .out_valid (out_valid),
            .out_data  (out_data),
            .out_last  (out_last)
         );
      end
      else if (SENDER == 2) begin : g_send_change_data
         stream_send_change_data u_send (
            // 입력 신호
            .clk       (clk),
            .rst       (rst),
            .out_ready (out_ready),
            // 출력 신호
            .out_valid (out_valid),
            .out_data  (out_data),
            .out_last  (out_last)
         );
      end
      else if (SENDER == 3) begin : g_send_change_last
         stream_send_change_last u_send (
            // 입력 신호
            .clk       (clk),
            .rst       (rst),
            .out_ready (out_ready),
            // 출력 신호
            .out_valid (out_valid),
            .out_data  (out_data),
            .out_last  (out_last)
         );
      end
      else if (SENDER == 4) begin : g_send_valid_at_release
         stream_send_valid_at_release u_send (
            // 입력 신호
            .clk       (clk),
            .rst       (rst),
            .out_ready (out_ready),
            // 출력 신호
            .out_valid (out_valid),
            .out_data  (out_data),
            .out_last  (out_last)
         );
      end
      else if (SENDER == 5) begin : g_send_valid_from_ready
         stream_send_valid_from_ready u_send (
            // 입력 신호
            .clk       (clk),
            .rst       (rst),
            .out_ready (out_ready),
            // 출력 신호
            .out_valid (out_valid),
            .out_data  (out_data),
            .out_last  (out_last)
         );
      end
   endgenerate

endmodule : stream_send_select
