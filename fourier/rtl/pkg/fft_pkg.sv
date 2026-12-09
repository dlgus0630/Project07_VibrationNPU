//------------------------------------------------------------
// fft_pkg : 64점 FFT와 대역 특징의 구조 상수, 상태 형, twiddle 파일 이름
//------------------------------------------------------------
// 근거 : DESIGN.md "수치 형식"(INT16 샘플·FFT, Q1.15 twiddle), reference/verilog_2026-09/rtl/fft64_features.v
// 수치 : radix-2 DIT, butterfly마다 /2. 최종 결과 ≈ FFT(x) / 64
//        (단마다 버리는 시프트와 Q1.15 twiddle 때문의 근삿값)
//------------------------------------------------------------
`timescale 1ns/1ps
package fft_pkg;
   import vibration_types_pkg::*;
   import constants_pkg::*;

   // FFT 구조 (FFT_POINTS는 constants_pkg)
   localparam int unsigned FFT_ADDR_W      = $clog2(FFT_POINTS);
   localparam int unsigned FFT_STAGES      = FFT_ADDR_W;
   localparam int unsigned FFT_FIRST_STAGE = 1;
   localparam int unsigned FFT_STAGE_W     = $clog2(FFT_STAGES + 1);
   localparam int unsigned FFT_SPAN_W      = FFT_ADDR_W + 1;              // group 폭 2 .. 64
   localparam int unsigned FFT_TWIDDLES    = FFT_POINTS / 2;
   localparam int unsigned FFT_LAST_ADDR   = FFT_POINTS - 1;

   // 고정소수점 폭 : twiddle Q1.15, 곱 32비트, 회전값 33비트, butterfly 합 34비트, |re|+|im| 18비트
   localparam int unsigned TWIDDLE_FRAC  = 15;
   localparam int unsigned FFT_PRODUCT_W = 2 * INT16_W;
   localparam int unsigned FFT_ROTATED_W = FFT_PRODUCT_W + 1;
   localparam int unsigned FFT_SUM_W     = FFT_ROTATED_W + 1;
   localparam int unsigned FFT_ABS_W     = INT16_W + 1;
   localparam int unsigned FFT_MAG_W     = FFT_ABS_W + 1;

   // 특징 : bin 1 .. 31의 |re| + |im|를 네 대역으로 더한 뒤 >> 5, 127에서 포화
   // 대역 수·경계·시프트(FEATURE_BANDS, FEATURE_FIRST_BIN, BAND0..2_LAST_BIN, FEATURE_SHIFT)는 constants_pkg
   localparam int unsigned FEATURE_BAND_W   = $clog2(FEATURE_BANDS);
   localparam int unsigned FEATURE_LAST_BIN = FFT_POINTS / 2 - 1;
   localparam int unsigned FEATURE_W        = FEATURE_BANDS * INT8_W;

   // 처리 시간 계약 FFT_LATENCY(constants_pkg)
   //    = 입력 3클럭 × 64 + butterfly 3클럭 × 32 × 6단 + 특징 31클럭 + 마무리 1클럭 = 800클럭

   // twiddle 파일 (실행 폴더 기준 이름)
   localparam string FFT_TW_RE_FILE = "tw_re.mem";
   localparam string FFT_TW_IM_FILE = "tw_im.mem";

   // FFT 상태
   typedef enum logic [3:0] {
      FFT_IDLE   = 4'd0,   // start 기다림
      FFT_LREQ   = 4'd1,   // 입력 샘플 읽기 요청
      FFT_LWAIT  = 4'd2,   // BRAM 읽기 지연
      FFT_LSTORE = 4'd3,   // 비트 역순 위치에 저장
      FFT_READ   = 4'd4,   // butterfly 두 점 읽기
      FFT_MULT   = 4'd5,   // twiddle 곱
      FFT_WRITE  = 4'd6,   // butterfly 결과 쓰기
      FFT_FACC   = 4'd7,   // 대역 크기 합
      FFT_FINISH = 4'd8    // 특징 출력, done
   } fft_state_t;

endpackage : fft_pkg
