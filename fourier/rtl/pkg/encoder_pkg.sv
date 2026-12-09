//------------------------------------------------------------
// encoder_pkg : 모터 엔코더 입력(직교 엔코더, 속도 엔코더)의 폭, 위상 이름, 시간 초과·속도 상수 계산
//------------------------------------------------------------
// 근거 : reference/verilog_2026-09/rtl/encoder_quadrature.v, reference/verilog_2026-09/rtl/encoder_speed_hybrid.v
// 위치·잘못된 전이 수·duty·속도 폭은 AXI 레지스터 필드(constants_pkg의 QUAD_*, DUTY_VALUE_W)와 같은 계약이다.
//------------------------------------------------------------
`timescale 1ns/1ps
package encoder_pkg;
   import constants_pkg::*;

   //---------------------------------------------------------
   // 직교 엔코더 (encoder_quadrature)
   //---------------------------------------------------------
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

   // 시간 초과 클럭 수 = (clk_hz / 1000) × timeout_ms
   // 직교 엔코더는 구동 중 위상 변화 없이, 속도 엔코더는 마지막 펄스 뒤 이만큼 지나면 시간 초과다.
   function automatic int unsigned encoder_timeout_clocks(input int unsigned clk_hz, input int unsigned timeout_ms);
      return (clk_hz / 1000) * timeout_ms;
   endfunction

   //---------------------------------------------------------
   // 속도 엔코더 (encoder_speed_hybrid)
   //---------------------------------------------------------
   localparam int unsigned SPEED_W          = DUTY_VALUE_W;       // 속도 13비트 (REG_SPEED_MEASURED 필드)
   localparam int unsigned SPEED_FULL_SCALE = 4096;               // 최대 속도
   localparam int unsigned SPEED_Q_SHIFT    = 12;                 // 창 속도 곱의 소수 비트 수
   localparam int unsigned SPEED_COUNT_W    = 32;                 // 펄스 주기·창 펄스 카운터, 나눗셈기 폭 (Verilog 참조와 같음)
   localparam int unsigned SPEED_WINDOW_W   = SPEED_COUNT_W + 1;  // 창 펄스 수 + 이번 클럭 펄스
   localparam int unsigned SPEED_PRODUCT_W  = 34;                 // 창 펄스 수 × RECIP_Q12 (Verilog 참조와 같음)

   // 모듈 parameter 기본값 : Verilog 참조와 같다. 최상위는 constants_pkg::CLK_HZ를 넘긴다.
   localparam int unsigned SPEED_DEFAULT_CLK_HZ            = 100_000_000;
   localparam int unsigned SPEED_DEFAULT_SAMPLE_HZ         = 100;  // 샘플 창 10 ms
   localparam int unsigned SPEED_DEFAULT_COUNTS_FULL_SCALE = 18;   // 창 하나에 이 펄스 수면 최대 속도
   localparam int unsigned SPEED_DEFAULT_HIGH_COUNT        = 14;   // 창 펄스 수가 이 값 이상이면 고속 경로
   localparam int unsigned SPEED_DEFAULT_LOW_COUNT         = 10;   // 창 펄스 수가 이 값 이하면 저속 경로
   localparam int unsigned SPEED_DEFAULT_TIMEOUT_MS        = 100;

   // 창 펄스 수의 역수 : (2^24 + COUNTS_FULL_SCALE / 2) / COUNTS_FULL_SCALE (반올림한 정수)
   // (펄스 수 × 이 값) >> 12 ≈ (펄스 수 × 4096) / COUNTS_FULL_SCALE (근삿값)
   function automatic int unsigned speed_recip_q12(input int unsigned counts_full_scale);
      return ((1 << 24) + counts_full_scale / 2) / counts_full_scale;
   endfunction

   // 저속 경로의 분자 : 펄스 주기 P클럭이면 속도 = 4096 × CLK_HZ / (COUNTS_FULL_SCALE × SAMPLE_HZ) / P
   // 64비트로 계산하고 아래 32비트를 쓴다(Verilog 참조와 같음).
   function automatic logic [SPEED_COUNT_W-1:0] speed_numerator(input int unsigned clk_hz,
                                                              input int unsigned counts_full_scale,
                                                              input int unsigned sample_hz);
      logic [63:0] scaled_clock;   // 4096 × CLK_HZ
      logic [63:0] window_counts;  // COUNTS_FULL_SCALE × SAMPLE_HZ
      logic [63:0] numerator;
      scaled_clock  = 64'(SPEED_FULL_SCALE) * 64'(clk_hz);
      window_counts = 64'(counts_full_scale) * 64'(sample_hz);
      numerator     = scaled_clock / window_counts;
      return numerator[SPEED_COUNT_W-1:0];
   endfunction
endpackage : encoder_pkg
