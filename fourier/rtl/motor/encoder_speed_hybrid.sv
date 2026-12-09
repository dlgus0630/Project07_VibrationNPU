//------------------------------------------------------------
// encoder_speed_hybrid : 엔코더 A 채널 속도 추정
//------------------------------------------------------------
// 영역 : 모터 (fourier/rtl/motor). 기준 구성 코드다.
// 목적 : 엔코더 A 펄스로 속도를 구한다. 저속은 펄스 주기의 역수, 고속은 샘플 창 안의 펄스 수를 쓴다.
// 단위 : 4096 = 최대 속도 (샘플 창 하나에 COUNTS_FULL_SCALE 펄스). 출력은 0 ~ 4096.
// 동작 : 펄스      A를 2단 동기화한 뒤 상승 에지에서 한 클럭 '1' (pulse 출력)
//        저속 경로 펄스 사이 클럭 수 P로 SPEED_NUMERATOR / P를 나눗셈기로 구하고 4096에서 자른다.
//                  1/4 필터로 period_speed에 반영한다 (첫 값은 그대로).
//                  펄스 뒤 TIMEOUT_MS 동안 새 펄스가 없으면 0.
//        고속 경로 샘플 창(sample_tick 사이)의 펄스 수 N으로 (min(N, COUNTS_FULL_SCALE) × RECIP_Q12) >> 12
//                  (N이 COUNTS_FULL_SCALE 이상이면 4096)
//        선택      N ≥ HIGH_COUNT_THRESHOLD면 고속, N ≤ LOW_COUNT_THRESHOLD면 저속, 그 사이는 직전 선택 유지.
//                  저속 값이 없거나(첫 나눗셈 전) 시간 초과면 0.
//        두 단계   sample_tick 클럭에 판단에 쓸 값을 모두 저장하고(1단계), 다음 클럭에 선택해 speed를 바꾸며
//                  speed_valid를 한 클럭 '1'로 한다(2단계). tick 클럭의 펄스는 그 창에 들어간다.
// 알려진 동작 (Verilog 참조와 같음) :
//        tick이 연속 두 클럭이면 두 번째 tick의 2단계는 없다.
//        펄스 간격이 2^32클럭 이상이면 측정 주기가 0으로 넘쳐 나눗셈 몫이 최댓값(속도 4096)이 된다.
// 기준 : reference/verilog_2026-09/rtl/encoder_speed_hybrid.v와 포트 동작이 클럭 단위로 같다.
// 구성 : parameter·포트 → 내부 상수 → 내부 신호 → 하위 모듈(나눗셈기) → 조합 논리 → 순차 논리(입력 동기화)
//        → 데이터 경로(저속, 고속) → 제어 경로(1단계 저장) → 출력 처리(2단계 선택)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module encoder_speed_hybrid
   import encoder_pkg::*;
#(
   parameter int unsigned CLK_HZ               = SPEED_DEFAULT_CLK_HZ,             // 클럭 주파수 (Hz)
   parameter int unsigned SAMPLE_HZ            = SPEED_DEFAULT_SAMPLE_HZ,          // sample_tick 주파수 (Hz)
   parameter int unsigned COUNTS_FULL_SCALE    = SPEED_DEFAULT_COUNTS_FULL_SCALE,  // 이 창 펄스 수 = 4096
   parameter int unsigned HIGH_COUNT_THRESHOLD = SPEED_DEFAULT_HIGH_COUNT,         // 창 펄스 수 이상 → 고속
   parameter int unsigned LOW_COUNT_THRESHOLD  = SPEED_DEFAULT_LOW_COUNT,          // 창 펄스 수 이하 → 저속
   parameter int unsigned TIMEOUT_MS           = SPEED_DEFAULT_TIMEOUT_MS          // 펄스 없음 시간 초과 (ms)
) (
   // 입력 신호
   input  logic               clk,           // 클럭
   input  logic               rst,           // 동기 리셋 (active high : '1' = 리셋)
   input  logic               sample_tick,   // 속도 갱신 tick (한 클럭 '1')
   input  logic               encoder_a,     // 엔코더 A 채널 (비동기, 안에서 2단 동기화)

   // 출력 신호
   output logic [SPEED_W-1:0] speed,         // 속도 0 ~ 4096 (speed_valid 클럭에만 바뀜)
   output logic               pulse,         // A 상승 펄스 (한 클럭 '1')
   output logic               speed_valid    // speed를 바꾼 클럭 (한 클럭 '1')
);

   //---------------------------------------------------------
   // 내부 상수
   //---------------------------------------------------------
   // RECIP_Q12       : 고속 경로 역수 (2^24 + (COUNTS_FULL_SCALE / 2)) / COUNTS_FULL_SCALE (반올림한 정수)
   //                   (창 펄스 수 × RECIP_Q12) >> 12 ≈ (창 펄스 수 × 4096) / COUNTS_FULL_SCALE (근삿값)
   // SPEED_NUMERATOR : 저속 경로 분자 (4096 × CLK_HZ) / (COUNTS_FULL_SCALE × SAMPLE_HZ)
   //                   64비트로 계산한 아래 32비트. 저속 값 = SPEED_NUMERATOR / 펄스 주기 P
   // TIMEOUT_CLOCKS  : 시간 초과 클럭 수 (CLK_HZ / 1000) × TIMEOUT_MS
   // TIMEOUT_LAST    : period_count가 이 값 이상이면 시간 초과
   // COUNT_MAX       : period_count와 window_count의 최댓값 (여기서 멈춤)
   // FULL_SCALE      : 최대 속도 4096
   localparam int unsigned              RECIP_Q12       = speed_recip_q12(COUNTS_FULL_SCALE);
   localparam logic [SPEED_COUNT_W-1:0] SPEED_NUMERATOR = speed_numerator(CLK_HZ, COUNTS_FULL_SCALE, SAMPLE_HZ);
   localparam int unsigned              TIMEOUT_CLOCKS  = encoder_timeout_clocks(CLK_HZ, TIMEOUT_MS);
   localparam logic [SPEED_COUNT_W-1:0] TIMEOUT_LAST    = SPEED_COUNT_W'(TIMEOUT_CLOCKS - 1);
   localparam logic [SPEED_COUNT_W-1:0] COUNT_MAX       = '1;
   localparam logic [SPEED_W-1:0]       FULL_SCALE      = SPEED_W'(SPEED_FULL_SCALE);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   // 입력 동기화 : ASYNC_REG로 동기화 플립플롭임을 표시한다.
   (* ASYNC_REG = "TRUE" *) logic [ENCODER_SYNC_STAGES-1:0] sync;   // A 동기화 단 (ENCODER_SYNC_STAGES = 2)

   // 펄스와 저속 경로
   logic                       previous;               // 지난 클럭의 동기화된 A
   logic                       have_edge;              // 리셋 뒤 펄스를 하나 이상 받음
   logic [SPEED_COUNT_W-1:0]   period_count;           // 마지막 펄스 뒤 클럭 수 (최댓값에서 멈춤)
   logic [SPEED_COUNT_W-1:0]   period_divisor;         // 나눗셈기에 넘긴 측정 주기
   logic                       divider_start;          // 나눗셈 요청 (한 클럭 '1')
   logic                       divider_busy;           // 나눗셈 중
   logic                       divider_done;           // 몫이 바뀐 클럭 (한 클럭 '1')
   logic [SPEED_COUNT_W-1:0]   divider_quotient;       // 나눗셈 몫 (다음 done까지 유지)
   logic                       period_valid;           // 저속 값이 있음
   logic [SPEED_W-1:0]         period_speed;           // 1/4 필터를 거친 저속 값
   logic [SPEED_W-1:0]         reciprocal_speed;       // 이번 나눗셈 몫을 4096에서 자른 값
   logic [SPEED_COUNT_W-1:0]   filter_step_up;         // 필터 증분 (올라갈 때)
   logic [SPEED_COUNT_W-1:0]   filter_step_down;       // 필터 증분 (내려갈 때)
   logic                       period_timeout;         // 마지막 펄스 뒤 시간 초과

   // 고속 경로
   logic [SPEED_COUNT_W-1:0]   window_count;           // 이번 창의 펄스 수 (이번 클럭 펄스 제외)
   logic [SPEED_WINDOW_W-1:0]  window_total;           // 이번 클럭 펄스까지 더한 창 펄스 수
   logic [SPEED_W-1:0]         bounded_count;          // COUNTS_FULL_SCALE에서 자른 펄스 수
   logic [SPEED_PRODUCT_W-1:0] window_product;         // bounded_count × RECIP_Q12
   logic                       high_speed_mode;        // 지난 선택이 고속

   // 1단계 저장 값 (sample_tick 클럭에 저장)
   logic [SPEED_WINDOW_W-1:0]  window_total_snap;      // 창 펄스 수
   logic [SPEED_PRODUCT_W-1:0] window_product_reg;     // 고속 곱
   logic                       period_valid_snap;      // 저속 값이 있음
   logic                       period_timeout_snap;    // 시간 초과
   logic                       high_speed_mode_snap;   // 지난 선택이 고속
   logic [SPEED_W-1:0]         period_speed_snap;      // 저속 값
   logic                       speed_calc_pending;     // 다음 클럭에 2단계
   logic [SPEED_W-1:0]         window_speed;           // 저장 값으로 계산한 고속 값


   //---------------------------------------------------------
   // 하위 모듈 : 나눗셈기 (SPEED_NUMERATOR / 측정 주기)
   // 결과 생성 : start를 받은 에지 뒤 SPEED_COUNT_W(32)번째 에지에 divider_quotient가 바뀌고
   //             divider_done이 한 클럭 '1'이다.
   // 결과 반영 : 이 모듈은 그 다음 에지에 period_speed 레지스터로 옮긴다 (period_speed_proc).
   //---------------------------------------------------------
   unsigned_divider #(
      .WIDTH (SPEED_COUNT_W)
   ) u_divider (
      // 입력 신호
      .clk      (clk),
      .rst      (rst),
      .start    (divider_start),
      .dividend (SPEED_NUMERATOR),
      .divisor  (period_divisor),

      // 출력 신호
      .busy     (divider_busy),
      .done     (divider_done),
      .quotient (divider_quotient)
   );


   //---------------------------------------------------------
   // 조합 논리 : 펄스 검출과 시간 초과 판정
   // pulse          : 동기화된 A가 '1'이고 지난 클럭 값이 '0' (상승 에지, 한 클럭)
   // period_timeout : period_count ≥ TIMEOUT_CLOCKS − 1
   //                  펄스 에지 P 뒤 에지 P + TIMEOUT_CLOCKS부터 시간 초과로 처리된다.
   //---------------------------------------------------------
   always_comb begin : pulse_proc
      pulse          = sync[ENCODER_SYNC_STAGES-1] && !previous;
      period_timeout = (period_count >= TIMEOUT_LAST);
   end

   //---------------------------------------------------------
   // 조합 논리 : 창 펄스 수와 고속 값 (고속 경로)
   // window_total   : 창 펄스 수 + 이번 클럭 펄스 (tick과 같은 클럭의 펄스도 그 창에 넣음)
   // window_product : bounded_count × RECIP_Q12, 1단계에서 window_product_reg로 저장한다.
   // window_speed   : 저장한 창 펄스 수가 COUNTS_FULL_SCALE 이상이면 4096, 아니면 (window_product_reg >> 12)
   //---------------------------------------------------------
   always_comb begin : window_proc
      window_total   = SPEED_WINDOW_W'(window_count) + SPEED_WINDOW_W'(pulse);
      bounded_count  = (window_total >= SPEED_WINDOW_W'(COUNTS_FULL_SCALE))
                       ? SPEED_W'(COUNTS_FULL_SCALE)
                       : window_total[SPEED_W-1:0];
      window_product = SPEED_PRODUCT_W'(bounded_count) * SPEED_PRODUCT_W'(RECIP_Q12);
      window_speed   = (window_total_snap >= SPEED_WINDOW_W'(COUNTS_FULL_SCALE))
                       ? FULL_SCALE
                       : window_product_reg[SPEED_Q_SHIFT +: SPEED_W];
   end

   //---------------------------------------------------------
   // 조합 논리 : 나눗셈 몫 제한과 1/4 필터 증분 (저속 경로)
   // reciprocal_speed : 나눗셈 몫을 4096에서 자른 값 (필터의 목표)
   // filter_step_up   : (목표 − 앞 값 + 2) >> 2, 목표가 앞 값 이상일 때 쓴다.
   // filter_step_down : (앞 값 − 목표 + 2) >> 2, 목표가 앞 값보다 작을 때 쓴다.
   // 증분은 32비트로 계산한다 (Verilog 참조의 식 폭과 같음).
   //---------------------------------------------------------
   always_comb begin : period_filter_proc
      reciprocal_speed = (divider_quotient >= SPEED_COUNT_W'(SPEED_FULL_SCALE))
                         ? FULL_SCALE
                         : divider_quotient[SPEED_W-1:0];
      filter_step_up   = (SPEED_COUNT_W'(reciprocal_speed) - SPEED_COUNT_W'(period_speed) + SPEED_COUNT_W'(2)) >> 2;
      filter_step_down = (SPEED_COUNT_W'(period_speed) - SPEED_COUNT_W'(reciprocal_speed) + SPEED_COUNT_W'(2)) >> 2;
   end


   //---------------------------------------------------------
   // 순차 논리 : A 입력 동기화
   // 리셋 우선. sync는 ENCODER_SYNC_STAGES단 시프트이고 previous는 마지막 단의 지난 값이다.
   // A 상승 → 2클럭 뒤 pulse '1'
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : input_sync_proc
      if (rst) begin
         sync     <= '0;
         previous <= 1'b0;
      end
      else begin
         sync     <= {sync[ENCODER_SYNC_STAGES-2:0], encoder_a};
         previous <= sync[ENCODER_SYNC_STAGES-1];
      end
   end


   //---------------------------------------------------------
   // 데이터 경로 (저속) : 마지막 펄스 뒤 클럭 수
   // 리셋 우선. 첫 펄스 뒤부터 매 클럭 1씩 늘고 COUNT_MAX에서 멈춘다.
   // 새 펄스가 증가보다 우선한다 (펄스 에지에 0).
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : period_count_proc
      if (rst) begin
         period_count <= '0;
         have_edge    <= 1'b0;
      end
      else begin
         if (have_edge && period_count != COUNT_MAX) begin
            period_count <= period_count + 1'b1;
         end
         if (pulse) begin
            period_count <= '0;
            have_edge    <= 1'b1;
         end
      end
   end

   //---------------------------------------------------------
   // 데이터 경로 (저속) : 나눗셈 요청
   // 둘째 펄스부터, 나눗셈기가 쉬고 있으면 측정 주기로 나눗셈을 요청한다.
   //   측정 주기 = period_count + 1 = 앞 펄스 에지부터 이번 펄스 에지까지 클럭 수
   // 나눗셈 중에 온 펄스는 건너뛴다. divider_start는 요청한 에지 뒤 한 클럭만 '1'이다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : divider_request_proc
      divider_start <= 1'b0;
      if (rst) begin
         period_divisor <= SPEED_COUNT_W'(1);
      end
      else if (pulse && have_edge && !divider_busy) begin
         period_divisor <= period_count + 1'b1;
         divider_start  <= 1'b1;
      end
   end

   //---------------------------------------------------------
   // 데이터 경로 (저속) : 저속 값과 1/4 필터
   // 리셋 우선. 나눗셈이 끝난 클럭(divider_done)에 저속 값을 바꾼다.
   //   첫 값(period_valid '0')은 그대로, 이후는 1/4 필터 : 앞 값 ± filter_step
   // 시간 초과면 0이고, 나눗셈 끝과 같은 클럭이면 시간 초과가 이긴다.
   // 타이밍 : 펄스 에지 P     : 나눗셈 요청 (divider_start '1')
   //          에지 P + 1      : 나눗셈기가 start를 받음
   //          에지 P + 33     : 나눗셈 결과 생성 (divider_quotient 바뀜, divider_done '1')
   //          에지 P + 34     : period_speed 레지스터에 반영
   //          에지 P + 35 이후 tick부터 1단계 저장 값에 새 저속 값이 들어간다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : period_speed_proc
      if (rst) begin
         period_valid <= 1'b0;
         period_speed <= '0;
      end
      else begin
         if (divider_done) begin
            if (!period_valid) begin
               period_speed <= reciprocal_speed;
            end
            else if (reciprocal_speed >= period_speed) begin
               period_speed <= period_speed + SPEED_W'(filter_step_up);
            end
            else begin
               period_speed <= period_speed - SPEED_W'(filter_step_down);
            end
            period_valid <= 1'b1;
         end
         if (have_edge && period_timeout) begin
            period_valid <= 1'b0;
            period_speed <= '0;
         end
      end
   end

   //---------------------------------------------------------
   // 데이터 경로 (고속) : 창 펄스 수
   // 리셋 우선. 펄스마다 1씩 늘고 COUNT_MAX에서 멈춘다.
   // tick이 펄스보다 우선해 0이 된다 (tick 클럭의 펄스는 window_total로 이번 창에 들어감).
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : window_count_proc
      if (rst) begin
         window_count <= '0;
      end
      else begin
         if (pulse && window_count != COUNT_MAX) begin
            window_count <= window_count + 1'b1;
         end
         if (sample_tick) begin
            window_count <= '0;
         end
      end
   end


   //---------------------------------------------------------
   // 제어 경로 : 1단계 저장
   // 리셋 우선. sample_tick 클럭에 2단계 판단에 쓸 값을 모두 저장하고 speed_calc_pending을 '1'로 한다.
   // pending은 한 클럭만 '1'이다. tick이 연속 두 클럭이면 둘째 tick 클럭에 pending이 '0'이 되어
   // 둘째 tick의 2단계는 없다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : speed_snapshot_proc
      if (rst) begin
         window_total_snap    <= '0;
         window_product_reg   <= '0;
         period_valid_snap    <= 1'b0;
         period_timeout_snap  <= 1'b0;
         high_speed_mode_snap <= 1'b0;
         period_speed_snap    <= '0;
         speed_calc_pending   <= 1'b0;
      end
      else begin
         if (sample_tick) begin
            window_total_snap    <= window_total;
            window_product_reg   <= window_product;
            period_valid_snap    <= period_valid;
            period_timeout_snap  <= period_timeout;
            high_speed_mode_snap <= high_speed_mode;
            period_speed_snap    <= period_speed;
            speed_calc_pending   <= 1'b1;
         end
         if (speed_calc_pending) begin
            speed_calc_pending <= 1'b0;
         end
      end
   end


   //---------------------------------------------------------
   // 출력 처리 : 2단계 속도 선택
   // 리셋 우선. pending 클럭에 저장 값으로 속도를 고르고 speed_valid를 한 클럭 '1'로 한다.
   //   tick 에지 T → 에지 T + 1에 speed와 speed_valid
   // 선택 순서 : 저속 값 없음 또는 시간 초과        → 0
   //             창 펄스 수 ≥ HIGH_COUNT_THRESHOLD → 고속 (high_speed_mode '1')
   //             창 펄스 수 ≤ LOW_COUNT_THRESHOLD  → 저속 (high_speed_mode '0')
   //             그 사이                           → 직전 선택 유지
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : speed_output_proc
      speed_valid <= 1'b0;
      if (rst) begin
         speed           <= '0;
         high_speed_mode <= 1'b0;
      end
      else if (speed_calc_pending) begin
         if (!period_valid_snap || period_timeout_snap) begin
            speed           <= '0;
            high_speed_mode <= 1'b0;
         end
         else if (window_total_snap >= SPEED_WINDOW_W'(HIGH_COUNT_THRESHOLD)) begin
            speed           <= window_speed;
            high_speed_mode <= 1'b1;
         end
         else if (window_total_snap <= SPEED_WINDOW_W'(LOW_COUNT_THRESHOLD)) begin
            speed           <= period_speed_snap;
            high_speed_mode <= 1'b0;
         end
         else if (high_speed_mode_snap) begin
            speed <= window_speed;
         end
         else begin
            speed <= period_speed_snap;
         end
         speed_valid <= 1'b1;
      end
   end

endmodule : encoder_speed_hybrid
