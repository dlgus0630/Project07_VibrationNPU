//------------------------------------------------------------
// core_pkg : 가속기 코어(FFT → NPU → BRAM 결과 기록)의 결과 순서와 상태 형
//------------------------------------------------------------
// 근거 : DESIGN.md "BRAM"(input word 0..63, result feature 256..259, hidden 260..263, logits 264..265, class 266),
//        reference/verilog_2026-09/rtl/vibration_core.v
// BRAM 폭·주소(BRAM_*)와 처리 시간 CORE_LATENCY는 펌웨어와 같은 계약이라
// constants_pkg(config/constants.json에서 생성)에 있다.
//------------------------------------------------------------
`timescale 1ns/1ps
package core_pkg;
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
   import npu_pkg::*;

   // 결과 기록 : RESULT_BASE부터 feature 4, hidden 4, logits 2(부호 확장), class 1.
   // 기록 순서 번호(result_index)로 쓴다.
   localparam int unsigned RESULT_BASE    = BRAM_RESULT_WORD;
   localparam int unsigned RESULT_FEATURE = BRAM_FEATURE_WORD - BRAM_RESULT_WORD;
   localparam int unsigned RESULT_HIDDEN  = BRAM_HIDDEN_WORD - BRAM_RESULT_WORD;
   localparam int unsigned RESULT_LOGIT   = BRAM_LOGIT_WORD - BRAM_RESULT_WORD;
   localparam int unsigned RESULT_CLASS   = BRAM_CLASS_WORD - BRAM_RESULT_WORD;
   localparam int unsigned RESULT_WORDS   = BRAM_RESULT_WORDS;
   localparam int unsigned RESULT_LAST    = RESULT_WORDS - 1;
   localparam int unsigned RESULT_INDEX_W = $clog2(RESULT_WORDS);
   localparam int unsigned CORE_CYCLES_W  = INT32_W;

   // 처리 시간 계약 CORE_LATENCY(constants_pkg)
   //    = FSTART 1 + FFT + FWAIT 1 + NSTART 1 + NPU + NWAIT 1 + 결과 기록 = 833클럭

   // 코어 상태
   typedef enum logic [2:0] {
      CORE_IDLE   = 3'd0,   // start 기다림
      CORE_FSTART = 3'd1,   // FFT 시작 펄스
      CORE_FWAIT  = 3'd2,   // FFT 끝 기다림
      CORE_NSTART = 3'd3,   // NPU 시작 펄스
      CORE_NWAIT  = 3'd4,   // NPU 끝 기다림
      CORE_STORE  = 3'd5    // 결과 11워드 기록
   } core_state_t;

endpackage : core_pkg
