//------------------------------------------------------------
// core_pkg : 가속기 코어(FFT → NPU → BRAM 결과 기록)의 BRAM 배치, 상태 형, 처리 시간
// 근거 : DESIGN.md "BRAM"(input word 0..63, result feature 256..259, hidden 260..263, logits 264..265, class 266),
//        reference/verilog_2026-09/rtl/vibration_core.v
// BRAM 주소 상수는 펌웨어와 같은 계약이다. W1-7에서 config/constants.json 생성으로 옮길 대상이다.
//------------------------------------------------------------
`timescale 1ns/1ps
package core_pkg;
    import vibration_types_pkg::*;
    import fft_pkg::*;
    import npu_pkg::*;

    // BRAM 포트 B : 4 KiB = 1024 word × 32비트, byte write enable 4개
    localparam int unsigned BRAM_ADDR_W = 10;
    localparam int unsigned BRAM_DATA_W = 32;
    localparam int unsigned BRAM_WE_W   = BRAM_DATA_W / 8;

    // 결과 기록 : RESULT_BASE부터 feature 4, hidden 4, logits 2(부호 확장), class 1
    localparam int unsigned RESULT_BASE    = 256;
    localparam int unsigned RESULT_FEATURE = 0;
    localparam int unsigned RESULT_HIDDEN  = RESULT_FEATURE + FEATURE_BANDS;
    localparam int unsigned RESULT_LOGIT   = RESULT_HIDDEN + NPU_HIDDEN;
    localparam int unsigned RESULT_CLASS   = RESULT_LOGIT + NPU_OUTPUTS;
    localparam int unsigned RESULT_WORDS   = RESULT_CLASS + 1;
    localparam int unsigned RESULT_LAST    = RESULT_WORDS - 1;
    localparam int unsigned RESULT_INDEX_W = $clog2(RESULT_WORDS);
    localparam int unsigned CORE_CYCLES_W  = INT32_W;

    // 처리 시간 : FSTART 1 + FFT + FWAIT 1 + NSTART 1 + NPU + NWAIT 1 + 결과 기록 (현재 833클럭)
    localparam int unsigned CORE_LATENCY = 1 + FFT_LATENCY + 1 + 1 + NPU_LATENCY + 1 + RESULT_WORDS;

    typedef enum logic [2:0] {
        CORE_IDLE   = 3'd0,
        CORE_FSTART = 3'd1,
        CORE_FWAIT  = 3'd2,
        CORE_NSTART = 3'd3,
        CORE_NWAIT  = 3'd4,
        CORE_STORE  = 3'd5
    } core_state_t;

endpackage : core_pkg
