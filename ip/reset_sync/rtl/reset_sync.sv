//------------------------------------------------------------
// reset_sync : 비동기 인가, 동기 해제 리셋 동기화기
// 영역 : 공통 IP (다른 설계에서 그대로 쓸 수 있음)
// 기준 : reference/verilog_2026-09/rtl/reset_sync.v와 포트 동작이 클럭 단위로 같다.
// 동작 : async_reset이 1이 되는 즉시 sync_reset = 1. async_reset이 0이 된 뒤
//        두 번째 clk 상승 에지에서 sync_reset = 0. 전원 투입 직후에도 1로 시작한다.
//------------------------------------------------------------
`timescale 1ns/1ps
module reset_sync (
    input  logic clk,
    input  logic async_reset,
    output logic sync_reset
);

    localparam int unsigned STAGES = 2;

    // 전원 투입 값 1 : FPGA 구성 직후에도 리셋 상태로 시작한다(INIT = 1).
    (* ASYNC_REG = "TRUE" *) logic [STAGES-1:0] reset_pipe = '1;

    // 설계 규칙 예외 : 순차 논리는 clk 에지만 쓰지만, 비동기 인가가 이 모듈의 기능이므로
    // async_reset 에지를 감지 목록에 둔다. 이 예외는 이 모듈에만 허용한다.
    always_ff @(posedge clk or posedge async_reset) begin : reset_pipe_proc
        if (async_reset) begin
            reset_pipe <= '1;
        end else begin
            reset_pipe <= {reset_pipe[STAGES-2:0], 1'b0};
        end
    end

    assign sync_reset = reset_pipe[STAGES-1];

endmodule : reset_sync
