//------------------------------------------------------------
// encoder_pkg : 모터 엔코더 입력의 폭, 위상 이름, 시간 초과 계산
// 근거 : reference/verilog_2026-09/rtl/encoder_quadrature.v
// 위치·잘못된 전이 수·duty 폭은 AXI 레지스터 필드(constants_pkg의 QUAD_*, DUTY_VALUE_W)와 같은 계약이다.
//------------------------------------------------------------
`timescale 1ns/1ps
package encoder_pkg;
    import constants_pkg::*;

    localparam int unsigned ENCODER_SYNC_STAGES = 2;                     // A·B 입력 동기화 단수
    localparam int unsigned ENCODER_DUTY_W      = DUTY_VALUE_W;          // 구동 duty 13비트
    localparam int unsigned QUAD_POSITION_W     = 32;                    // signed 위치
    localparam int unsigned QUAD_COUNT_W        = QUAD_ILLEGAL_COUNT_W;  // 잘못된 전이 수 16비트 (최댓값에서 멈춤)
    localparam int unsigned QUAD_TIMEOUT_W      = 32;                    // 시간 초과 카운터 폭 (Verilog 참조와 같음)

    // 모듈 parameter 기본값 : Verilog 참조와 같다. 최상위는 constants_pkg::CLK_HZ를 넘긴다.
    localparam int unsigned QUAD_DEFAULT_CLK_HZ     = 100_000_000;
    localparam int unsigned QUAD_DEFAULT_TIMEOUT_MS = 200;

    // 위상 = {동기화한 A, 동기화한 B}. 정방향은 00 → 10 → 11 → 01 → 00이다(2026-09-16 보드 배선에서 확인).
    // 역방향은 그 반대이고, 두 비트가 한꺼번에 바뀌면(00 ↔ 11, 01 ↔ 10) 잘못된 전이다.
    typedef enum logic [1:0] {
        PHASE_00 = 2'b00,
        PHASE_01 = 2'b01,
        PHASE_10 = 2'b10,
        PHASE_11 = 2'b11
    } quad_phase_t;

    // 구동 중 위상 변화 없이 이 클럭 수가 지나면 시간 초과다.
    function automatic int unsigned quad_timeout_clocks(input int unsigned clk_hz, input int unsigned timeout_ms);
        return (clk_hz / 1000) * timeout_ms;
    endfunction
endpackage : encoder_pkg
