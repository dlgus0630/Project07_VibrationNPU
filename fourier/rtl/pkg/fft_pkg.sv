//------------------------------------------------------------
// fft_pkg : 64점 FFT와 대역 특징의 구조 상수, 상태 형, twiddle 파일 이름
// 근거 : DESIGN.md "수치 형식"(INT16 샘플·FFT, Q1.15 twiddle), reference/verilog_2026-09/rtl/fft64_features.v
// 수치 : radix-2 DIT, butterfly마다 /2, 최종 결과는 FFT(x)/64
//------------------------------------------------------------
`timescale 1ns/1ps
package fft_pkg;
    import vibration_types_pkg::*;

    // FFT 구조
    localparam int unsigned FFT_POINTS    = 64;
    localparam int unsigned FFT_ADDR_W    = $clog2(FFT_POINTS);
    localparam int unsigned FFT_STAGES    = FFT_ADDR_W;
    localparam int unsigned FFT_FIRST_STAGE = 1;
    localparam int unsigned FFT_STAGE_W   = $clog2(FFT_STAGES + 1);
    localparam int unsigned FFT_SPAN_W    = FFT_ADDR_W + 1;              // group 폭 2 .. 64
    localparam int unsigned FFT_TWIDDLES  = FFT_POINTS / 2;
    localparam int unsigned FFT_LAST_ADDR = FFT_POINTS - 1;

    // 고정소수점 폭 : twiddle Q1.15, 곱 32비트, 회전값 33비트, butterfly 합 34비트, |re|+|im| 18비트
    localparam int unsigned TWIDDLE_FRAC  = 15;
    localparam int unsigned FFT_PRODUCT_W = 2 * INT16_W;
    localparam int unsigned FFT_ROTATED_W = FFT_PRODUCT_W + 1;
    localparam int unsigned FFT_SUM_W     = FFT_ROTATED_W + 1;
    localparam int unsigned FFT_ABS_W     = INT16_W + 1;
    localparam int unsigned FFT_MAG_W     = FFT_ABS_W + 1;

    // 특징 : bin 1 .. 31의 |re| + |im|를 네 대역으로 더한 뒤 >> 5, 127에서 포화
    localparam int unsigned FEATURE_BANDS     = 4;
    localparam int unsigned FEATURE_BAND_W    = $clog2(FEATURE_BANDS);
    localparam int unsigned FEATURE_FIRST_BIN = 1;
    localparam int unsigned FEATURE_LAST_BIN  = FFT_POINTS / 2 - 1;
    localparam int unsigned BAND0_LAST_BIN    = 6;
    localparam int unsigned BAND1_LAST_BIN    = 12;
    localparam int unsigned BAND2_LAST_BIN    = 20;
    localparam int unsigned FEATURE_SHIFT     = 5;
    localparam int unsigned FEATURE_W         = FEATURE_BANDS * INT8_W;

    // 처리 시간 : 입력 3클럭 × 64, butterfly 3클럭 × 32 × 6단, 특징 31클럭, 마무리 1클럭 (현재 800클럭)
    localparam int unsigned FFT_LOAD_CLOCKS      = 3;
    localparam int unsigned FFT_BUTTERFLY_CLOCKS = 3;
    localparam int unsigned FFT_LATENCY = FFT_LOAD_CLOCKS * FFT_POINTS
                                        + FFT_BUTTERFLY_CLOCKS * (FFT_POINTS / 2) * FFT_STAGES
                                        + (FEATURE_LAST_BIN - FEATURE_FIRST_BIN + 1) + 1;

    // twiddle 파일 (실행 폴더 기준 이름)
    localparam string FFT_TW_RE_FILE = "tw_re.mem";
    localparam string FFT_TW_IM_FILE = "tw_im.mem";

    typedef enum logic [3:0] {
        FFT_IDLE   = 4'd0,
        FFT_LREQ   = 4'd1,
        FFT_LWAIT  = 4'd2,
        FFT_LSTORE = 4'd3,
        FFT_READ   = 4'd4,
        FFT_MULT   = 4'd5,
        FFT_WRITE  = 4'd6,
        FFT_FACC   = 4'd7,
        FFT_FINISH = 4'd8
    } fft_state_t;

endpackage : fft_pkg
