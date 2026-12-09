//------------------------------------------------------------
// fft64_features : 64점 radix-2 DIT FFT와 네 대역 특징
//------------------------------------------------------------
// 영역 : 데이터 (fourier/rtl/accel). 기준 구성 코드다.
// 목적 : BRAM의 진동 샘플 64개를 FFT하고, 주파수 대역 네 개의 크기 합을 특징 4바이트로 낸다.
// 순서 : IDLE → 입력 64개(LREQ → LWAIT → LSTORE, bit-reverse 자리에 저장)
//        → butterfly 6단 × 32개(READ → MULT → WRITE) → 특징 누적(FACC, bin 1 ~ 31) → FINISH
// 수치 : butterfly마다 /2 (산술 시프트 뒤 INT16 포화), 최종 결과 ≈ FFT(x) / 64
//        (단마다 버리는 시프트와 Q1.15 twiddle 때문의 근삿값).
//        특징은 대역별 (|re| + |im|) 합을 >> 5 하고 127에서 포화한다.
// 입력 : 샘플은 외부 BRAM에서 읽는다. sample_en 다음 클럭에 sample_data가 오고, 그다음 클럭(LSTORE)에 저장한다.
// 기준 : reference/verilog_2026-09/rtl/fft64_features.v와 포트 동작이 클럭 단위로 같다.
// 구성 : 포트 → 상태·계수 → 작업 메모리 → twiddle ROM → butterfly 레지스터 → 조합 신호 → 함수
//        → 조합 논리(주소·곱·크기) → FSM
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module fft64_features
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
(
   // 제어 입력
   input  logic                  clk,           // 클럭
   input  logic                  rst,           // 동기 리셋 (active high : '1' = 리셋)
   input  logic                  start,         // 처리 시작 (FFT_IDLE에서만 받음)

   // BRAM 샘플 읽기
   output logic                  sample_en,     // 샘플 읽기 요청 (FFT_LREQ)
   output logic [FFT_ADDR_W-1:0] sample_addr,   // 샘플 번호 0 ~ 63
   input  int16_t                sample_data,   // 읽은 샘플 (요청 다음 클럭)

   // 상태와 결과 출력
   output logic                  busy,          // 처리 중
   output logic                  done,          // 처리 끝 (한 클럭 '1')
   output logic [FEATURE_W-1:0]  features       // 대역 특징 4바이트
);

   //---------------------------------------------------------
   // 내부 신호 : 상태와 계수
   //---------------------------------------------------------
   // FSM 상태 (fft_pkg::fft_state_t)
   //   FFT_IDLE   : start를 기다린다. start면 busy '1', load_index 0
   //   FFT_LREQ   : 샘플 읽기 요청 (sample_en '1')
   //   FFT_LWAIT  : BRAM 응답을 기다린다
   //   FFT_LSTORE : 샘플을 bit-reverse 자리에 저장 (허수부 0). 64개를 다 실으면 1단 butterfly로
   //   FFT_READ   : butterfly 입력 a(위), b(아래), twiddle w를 레지스터에 읽는다
   //   FFT_MULT   : 회전값 t = (b × w) >>> 15
   //   FFT_WRITE  : a' = sat((a + t) / 2), b' = sat((a − t) / 2)를 같은 자리에 쓰고 다음 쌍·group·단으로
   //   FFT_FACC   : bin 1 ~ 31의 (|re| + |im|)를 대역 합에 더한다
   //   FFT_FINISH : 대역 합을 특징 바이트로 바꾸고 done
   // 시간 : (3 × 64) + (3 × 32 × 6) + 31 + 1 = 800클럭 (fft_pkg의 FFT_LATENCY 설명)
   fft_state_t              state;        // FSM 상태
   logic [FFT_ADDR_W-1:0]   load_index;   // 입력 샘플 번호
   logic [FFT_ADDR_W-1:0]   group_base;   // 이번 butterfly group의 시작 주소
   logic [FFT_ADDR_W-1:0]   pair_index;   // group 안의 butterfly 번호
   logic [FFT_ADDR_W-1:0]   freq_bin;     // 특징 누적 중인 bin
   logic [FFT_STAGE_W-1:0]  stage;        // butterfly 단 (1 ~ 6)

   //---------------------------------------------------------
   // 작업 메모리 (리셋 없음)
   // 입력을 bit-reverse 자리에 싣고, 같은 자리에서 butterfly를 계산한다.
   //---------------------------------------------------------
   int16_t bin_re [FFT_POINTS];   // 실수부
   int16_t bin_im [FFT_POINTS];   // 허수부

   //---------------------------------------------------------
   // twiddle ROM (Q1.15)
   // 합성에서는 초기값, 시뮬레이션에서는 실행 폴더의 .mem 파일이다.
   //---------------------------------------------------------
   int16_t twiddle_re [FFT_TWIDDLES];   // cos 쪽
   int16_t twiddle_im [FFT_TWIDDLES];   // sin 쪽

   initial begin : rom_load_proc
      $readmemh(FFT_TW_RE_FILE, twiddle_re);
      $readmemh(FFT_TW_IM_FILE, twiddle_im);
   end

   //---------------------------------------------------------
   // 내부 신호 : butterfly 레지스터
   // 위 입력 a, 아래 입력 b, twiddle w, 회전값 t = b × w
   //---------------------------------------------------------
   int16_t                          upper_re;                    // a 실수부
   int16_t                          upper_im;                    // a 허수부
   int16_t                          lower_re;                    // b 실수부
   int16_t                          lower_im;                    // b 허수부
   int16_t                          tw_re;                       // w 실수부
   int16_t                          tw_im;                       // w 허수부
   logic signed [FFT_ROTATED_W-1:0] rotated_re;                  // t 실수부
   logic signed [FFT_ROTATED_W-1:0] rotated_im;                  // t 허수부
   logic [INT32_W-1:0]              band_sum [FEATURE_BANDS];    // 대역별 크기 합

   //---------------------------------------------------------
   // 내부 신호 : 조합 신호
   //---------------------------------------------------------
   logic [FFT_SPAN_W-1:0]           span;             // group 폭 2 ~ 64
   logic [FFT_ADDR_W-1:0]           half;             // group 폭의 절반
   logic [FFT_ADDR_W-1:0]           upper_addr;       // a 주소
   logic [FFT_ADDR_W-1:0]           lower_addr;       // b 주소
   logic [FFT_ADDR_W-1:0]           twiddle_addr;     // w 주소
   logic signed [FFT_PRODUCT_W-1:0] product_rr;       // b 실수 × w 실수
   logic signed [FFT_PRODUCT_W-1:0] product_ii;       // b 허수 × w 허수
   logic signed [FFT_PRODUCT_W-1:0] product_ri;       // b 실수 × w 허수
   logic signed [FFT_PRODUCT_W-1:0] product_ir;       // b 허수 × w 실수
   logic signed [FFT_ROTATED_W-1:0] real_product;     // rr − ii
   logic signed [FFT_ROTATED_W-1:0] imag_product;     // ri + ir
   logic signed [FFT_SUM_W-1:0]     upper_re_ext;     // a 실수부 부호 확장
   logic signed [FFT_SUM_W-1:0]     upper_im_ext;     // a 허수부 부호 확장
   logic signed [FFT_SUM_W-1:0]     rotated_re_ext;   // t 실수부 부호 확장
   logic signed [FFT_SUM_W-1:0]     rotated_im_ext;   // t 허수부 부호 확장
   logic signed [FFT_ABS_W-1:0]     bin_re_ext;       // 특징 bin 실수부 부호 확장
   logic signed [FFT_ABS_W-1:0]     bin_im_ext;       // 특징 bin 허수부 부호 확장
   logic [FFT_ABS_W-1:0]            abs_re;           // |re|
   logic [FFT_ABS_W-1:0]            abs_im;           // |im|
   logic [FFT_MAG_W-1:0]            magnitude;        // |re| + |im|
   logic [FEATURE_BAND_W-1:0]       band;             // freq_bin이 속한 대역

   //---------------------------------------------------------
   // 함수 : 주소 0 ~ 63의 비트 순서 뒤집기 (입력 bit-reverse 저장)
   //---------------------------------------------------------
   function automatic logic [FFT_ADDR_W-1:0] reverse_bits(input logic [FFT_ADDR_W-1:0] value);
      logic [FFT_ADDR_W-1:0] reversed;
      for (int bit_id = 0; bit_id < FFT_ADDR_W; bit_id++) begin
         reversed[bit_id] = value[FFT_ADDR_W - 1 - bit_id];
      end
      return reversed;
   endfunction

   //---------------------------------------------------------
   // 함수 : butterfly의 /2
   // 1비트 산술 시프트 뒤 INT16 포화
   //---------------------------------------------------------
   function automatic int16_t saturate_half(input logic signed [FFT_SUM_W-1:0] value);
      logic signed [FFT_SUM_W-1:0] halved;
      halved = value >>> 1;
      if (halved > INT16_MAX) begin
         return int16_t'(INT16_MAX);
      end
      else if (halved < INT16_MIN) begin
         return int16_t'(INT16_MIN);
      end
      else begin
         return halved[INT16_W-1:0];
      end
   endfunction

   //---------------------------------------------------------
   // 함수 : 대역 합 → 특징 한 바이트
   // >> FEATURE_SHIFT 뒤 127에서 포화
   //---------------------------------------------------------
   function automatic logic [INT8_W-1:0] quantize_feature(input logic [INT32_W-1:0] value);
      if ((value >> FEATURE_SHIFT) > INT8_MAX) begin
         return INT8_W'(INT8_MAX);
      end
      else begin
         return value[FEATURE_SHIFT +: INT8_W];
      end
   endfunction


   //---------------------------------------------------------
   // 조합 논리 : 주소, 곱, 부호 확장, 크기
   // span = 1 << stage, half = span / 2
   // upper_addr = group_base + pair_index (6비트에서 wrap), lower_addr = upper_addr + half
   // twiddle_addr = pair_index << (6 − stage)
   // 폭과 부호가 결과에 영향을 주는 식은 Verilog 참조와 같은 모양으로 쓴다.
   //---------------------------------------------------------
   always_comb begin : butterfly_comb_proc
      span           = FFT_SPAN_W'(1) << stage;
      half           = span[FFT_SPAN_W-1:1];
      upper_addr     = group_base + pair_index;
      lower_addr     = group_base + pair_index + half;
      twiddle_addr   = pair_index << (FFT_STAGES - stage);
      product_rr     = lower_re * tw_re;
      product_ii     = lower_im * tw_im;
      product_ri     = lower_re * tw_im;
      product_ir     = lower_im * tw_re;
      real_product   = {product_rr[FFT_PRODUCT_W-1], product_rr} - {product_ii[FFT_PRODUCT_W-1], product_ii};
      imag_product   = {product_ri[FFT_PRODUCT_W-1], product_ri} + {product_ir[FFT_PRODUCT_W-1], product_ir};
      upper_re_ext   = {{(FFT_SUM_W - INT16_W){upper_re[INT16_W-1]}}, upper_re};
      upper_im_ext   = {{(FFT_SUM_W - INT16_W){upper_im[INT16_W-1]}}, upper_im};
      rotated_re_ext = {rotated_re[FFT_ROTATED_W-1], rotated_re};
      rotated_im_ext = {rotated_im[FFT_ROTATED_W-1], rotated_im};
      bin_re_ext     = {bin_re[freq_bin][INT16_W-1], bin_re[freq_bin]};
      bin_im_ext     = {bin_im[freq_bin][INT16_W-1], bin_im[freq_bin]};
      abs_re         = bin_re_ext[FFT_ABS_W-1] ? -bin_re_ext : bin_re_ext;
      abs_im         = bin_im_ext[FFT_ABS_W-1] ? -bin_im_ext : bin_im_ext;
      magnitude      = {1'b0, abs_re} + {1'b0, abs_im};
      band           = (freq_bin <= BAND0_LAST_BIN) ? FEATURE_BAND_W'(0) :
                       (freq_bin <= BAND1_LAST_BIN) ? FEATURE_BAND_W'(1) :
                       (freq_bin <= BAND2_LAST_BIN) ? FEATURE_BAND_W'(2) : FEATURE_BAND_W'(3);
      sample_en      = (state == FFT_LREQ);
      sample_addr    = load_index;
   end


   //---------------------------------------------------------
   // 제어 경로 : FSM, butterfly 데이터 경로, 특징
   // done은 매 클럭 '0'이 기본이다. 리셋 우선 (작업 메모리 bin_re·bin_im은 리셋 없음).
   // FFT_WRITE의 다음 위치 : 쌍 → group → 단 순서로 넘어가고, 6단이 끝나면 특징 누적으로
   // 정의되지 않은 상태는 FFT_IDLE로 돌아가고 busy '0'
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : control_proc
      done <= 1'b0;
      if (rst) begin
         state      <= FFT_IDLE;
         busy       <= 1'b0;
         features   <= '0;
         load_index <= '0;
         stage      <= FFT_STAGE_W'(FFT_FIRST_STAGE);
         group_base <= '0;
         pair_index <= '0;
         freq_bin   <= FFT_ADDR_W'(FEATURE_FIRST_BIN);
         upper_re   <= '0;
         upper_im   <= '0;
         lower_re   <= '0;
         lower_im   <= '0;
         tw_re      <= '0;
         tw_im      <= '0;
         rotated_re <= '0;
         rotated_im <= '0;
         for (int band_id = 0; band_id < FEATURE_BANDS; band_id++) begin
            band_sum[band_id] <= '0;
         end
      end
      else begin
         case (state)
            FFT_IDLE: begin
               if (start) begin
                  busy       <= 1'b1;
                  load_index <= '0;
                  state      <= FFT_LREQ;
               end
            end
            FFT_LREQ: begin
               state <= FFT_LWAIT;
            end
            FFT_LWAIT: begin
               state <= FFT_LSTORE;
            end
            FFT_LSTORE: begin
               bin_re[reverse_bits(load_index)] <= sample_data;
               bin_im[reverse_bits(load_index)] <= '0;
               if (load_index == FFT_LAST_ADDR) begin
                  stage      <= FFT_STAGE_W'(FFT_FIRST_STAGE);
                  group_base <= '0;
                  pair_index <= '0;
                  state      <= FFT_READ;
               end
               else begin
                  load_index <= load_index + 1'b1;
                  state      <= FFT_LREQ;
               end
            end
            FFT_READ: begin
               upper_re <= bin_re[upper_addr];
               upper_im <= bin_im[upper_addr];
               lower_re <= bin_re[lower_addr];
               lower_im <= bin_im[lower_addr];
               tw_re    <= twiddle_re[twiddle_addr];
               tw_im    <= twiddle_im[twiddle_addr];
               state    <= FFT_MULT;
            end
            FFT_MULT: begin
               rotated_re <= real_product >>> TWIDDLE_FRAC;
               rotated_im <= imag_product >>> TWIDDLE_FRAC;
               state      <= FFT_WRITE;
            end
            FFT_WRITE: begin
               bin_re[upper_addr] <= saturate_half(upper_re_ext + rotated_re_ext);
               bin_im[upper_addr] <= saturate_half(upper_im_ext + rotated_im_ext);
               bin_re[lower_addr] <= saturate_half(upper_re_ext - rotated_re_ext);
               bin_im[lower_addr] <= saturate_half(upper_im_ext - rotated_im_ext);
               // half - 1은 32비트로 계산한다 (Verilog 참조와 같은 비교 폭)
               if (pair_index == half - 1) begin
                  pair_index <= '0;
                  if ({1'b0, group_base} + span >= FFT_POINTS) begin
                     group_base <= '0;
                     if (stage == FFT_STAGES) begin
                        freq_bin <= FFT_ADDR_W'(FEATURE_FIRST_BIN);
                        for (int band_id = 0; band_id < FEATURE_BANDS; band_id++) begin
                           band_sum[band_id] <= '0;
                        end
                        state <= FFT_FACC;
                     end
                     else begin
                        stage <= stage + 1'b1;
                        state <= FFT_READ;
                     end
                  end
                  else begin
                     group_base <= group_base + span;
                     state      <= FFT_READ;
                  end
               end
               else begin
                  pair_index <= pair_index + 1'b1;
                  state      <= FFT_READ;
               end
            end
            FFT_FACC: begin
               band_sum[band] <= band_sum[band] + magnitude;
               if (freq_bin == FEATURE_LAST_BIN) begin
                  state <= FFT_FINISH;
               end
               else begin
                  freq_bin <= freq_bin + 1'b1;
               end
            end
            FFT_FINISH: begin
               for (int band_id = 0; band_id < FEATURE_BANDS; band_id++) begin
                  features[band_id * INT8_W +: INT8_W] <= quantize_feature(band_sum[band_id]);
               end
               busy  <= 1'b0;
               done  <= 1'b1;
               state <= FFT_IDLE;
            end
            default: begin
               busy  <= 1'b0;
               state <= FFT_IDLE;
            end
         endcase
      end
   end

endmodule : fft64_features
