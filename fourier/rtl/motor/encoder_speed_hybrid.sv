//------------------------------------------------------------
// encoder_speed_hybrid : 엔코더 A 채널로 속도를 추정한다 (저속은 펄스 주기의 역수, 고속은 창 안의 펄스 수)
// 영역 : 모터 (motor). 기준 구성 코드다.
// 속도 단위 : 4096 = 최대 속도(COUNTS_FULL_SCALE 펄스 / 샘플 창). 출력은 0 .. 4096.
// 펄스 : A를 2단 동기화한 뒤 상승 에지 한 클럭(pulse 출력).
// 저속 경로 : 펄스 사이 클럭 수 P로 SPEED_NUMERATOR / P를 나눗셈기로 구하고(4096에서 자름),
//             1/4 필터로 period_speed에 반영한다(첫 값은 그대로). 펄스 뒤 TIMEOUT_MS 동안 새 펄스가 없으면 0.
// 고속 경로 : 샘플 창(sample_tick 사이)의 펄스 수 N으로 min(N, COUNTS_FULL_SCALE) × RECIP_Q12 >> 12 (N이 full scale 이상이면 4096).
// 선택 : N ≥ HIGH_COUNT_THRESHOLD면 고속, N ≤ LOW_COUNT_THRESHOLD면 저속, 그 사이는 직전 선택 유지.
//        저속 값이 없거나(첫 나눗셈 전) 시간 초과면 0.
// 두 단계 : sample_tick 클럭에 판단에 쓸 값을 모두 저장하고(1단계), 다음 클럭에 선택해 speed를 바꾸며
//           speed_valid를 한 클럭 1로 한다(2단계). tick 클럭의 펄스는 그 창에 들어간다.
// 알려진 동작(Verilog 참조와 같음) : tick이 연속 두 클럭이면 두 번째 tick의 2단계는 없다.
//   펄스 간격이 2^32클럭 이상이면 측정 주기가 0으로 넘쳐 나눗셈 몫이 최댓값(속도 4096)이 된다.
// 기준 : reference/verilog_2026-09/rtl/encoder_speed_hybrid.v와 포트 동작이 클럭 단위로 같다.
// 읽기 : parameter·포트 → 상수 → 신호 → 조합 프로세스(창 계산, 역수 제한, 필터 증분) → 레지스터 프로세스
//------------------------------------------------------------
`timescale 1ns/1ps
module encoder_speed_hybrid
    import encoder_pkg::*;
#(
    parameter int unsigned CLK_HZ               = SPEED_DEFAULT_CLK_HZ,
    parameter int unsigned SAMPLE_HZ            = SPEED_DEFAULT_SAMPLE_HZ,
    parameter int unsigned COUNTS_FULL_SCALE    = SPEED_DEFAULT_COUNTS_FULL_SCALE,
    parameter int unsigned HIGH_COUNT_THRESHOLD = SPEED_DEFAULT_HIGH_COUNT,
    parameter int unsigned LOW_COUNT_THRESHOLD  = SPEED_DEFAULT_LOW_COUNT,
    parameter int unsigned TIMEOUT_MS           = SPEED_DEFAULT_TIMEOUT_MS
) (
    input  logic               clk,
    input  logic               rst,
    input  logic               sample_tick,
    input  logic               encoder_a,
    output logic [SPEED_W-1:0] speed,
    output logic               pulse,
    output logic               speed_valid
);

    localparam int unsigned                 RECIP_Q12       = speed_recip_q12(COUNTS_FULL_SCALE);
    localparam logic [SPEED_COUNT_W-1:0]    SPEED_NUMERATOR = speed_numerator(CLK_HZ, COUNTS_FULL_SCALE, SAMPLE_HZ);
    localparam int unsigned                 TIMEOUT_CLOCKS  = encoder_timeout_clocks(CLK_HZ, TIMEOUT_MS);
    localparam logic [SPEED_COUNT_W-1:0]    TIMEOUT_LAST    = SPEED_COUNT_W'(TIMEOUT_CLOCKS - 1);
    localparam logic [SPEED_COUNT_W-1:0]    COUNT_MAX       = '1;
    localparam logic [SPEED_W-1:0]          FULL_SCALE      = SPEED_W'(SPEED_FULL_SCALE);

    (* ASYNC_REG = "TRUE" *) logic [ENCODER_SYNC_STAGES-1:0] sync;

    // 펄스와 저속 경로
    logic                           previous;            // 지난 클럭의 동기화된 A
    logic                           have_edge;           // 리셋 뒤 펄스를 하나 이상 받음
    logic [SPEED_COUNT_W-1:0]       period_count;        // 마지막 펄스 뒤 클럭 수 (최댓값에서 멈춤)
    logic [SPEED_COUNT_W-1:0]       period_divisor;      // 나눗셈기에 넘긴 측정 주기
    logic                           divider_start;
    logic                           divider_busy;
    logic                           divider_done;
    logic [SPEED_COUNT_W-1:0]       divider_quotient;
    logic                           period_valid;        // 저속 값이 있음
    logic [SPEED_W-1:0]             period_speed;        // 1/4 필터를 거친 저속 값
    logic [SPEED_W-1:0]             reciprocal_speed;    // 이번 나눗셈 몫을 4096에서 자른 값
    logic [SPEED_COUNT_W-1:0]       filter_step_up;      // 필터 증분 (올라갈 때)
    logic [SPEED_COUNT_W-1:0]       filter_step_down;    // 필터 증분 (내려갈 때)
    logic                           period_timeout;      // 마지막 펄스 뒤 시간 초과

    // 고속 경로
    logic [SPEED_COUNT_W-1:0]       window_count;        // 이번 창의 펄스 수 (이번 클럭 펄스 제외)
    logic [SPEED_WINDOW_W-1:0]      window_total;        // 이번 클럭 펄스까지 더한 창 펄스 수
    logic [SPEED_W-1:0]             bounded_count;       // full scale에서 자른 펄스 수
    logic [SPEED_PRODUCT_W-1:0]     window_product;      // bounded_count × RECIP_Q12
    logic                           high_speed_mode;     // 지난 선택이 고속

    // 1단계 저장 값
    logic [SPEED_WINDOW_W-1:0]      window_total_snap;
    logic [SPEED_PRODUCT_W-1:0]     window_product_reg;
    logic                           period_valid_snap;
    logic                           period_timeout_snap;
    logic                           high_speed_mode_snap;
    logic [SPEED_W-1:0]             period_speed_snap;
    logic                           speed_calc_pending;  // 다음 클럭에 2단계
    logic [SPEED_W-1:0]             window_speed;        // 저장 값으로 계산한 고속 값

    always_comb begin : pulse_proc
        pulse          = sync[ENCODER_SYNC_STAGES-1] && !previous;
        period_timeout = (period_count >= TIMEOUT_LAST);
    end

    // 창 펄스 수와 고속 값. 이번 tick과 같은 클럭의 펄스도 창에 넣는다.
    always_comb begin : window_proc
        window_total   = SPEED_WINDOW_W'(window_count) + SPEED_WINDOW_W'(pulse);
        bounded_count  = (window_total >= SPEED_WINDOW_W'(COUNTS_FULL_SCALE)) ? SPEED_W'(COUNTS_FULL_SCALE)
                                                                            : window_total[SPEED_W-1:0];
        window_product = SPEED_PRODUCT_W'(bounded_count) * SPEED_PRODUCT_W'(RECIP_Q12);
        window_speed   = (window_total_snap >= SPEED_WINDOW_W'(COUNTS_FULL_SCALE)) ? FULL_SCALE
                                                                                   : window_product_reg[SPEED_Q_SHIFT +: SPEED_W];
    end

    // 나눗셈 몫을 4096에서 자르고 1/4 필터 증분을 32비트로 계산한다(Verilog 참조의 식 폭과 같음).
    always_comb begin : period_filter_proc
        reciprocal_speed = (divider_quotient >= SPEED_COUNT_W'(SPEED_FULL_SCALE)) ? FULL_SCALE
                                                                                 : divider_quotient[SPEED_W-1:0];
        filter_step_up   = (SPEED_COUNT_W'(reciprocal_speed) - SPEED_COUNT_W'(period_speed) + SPEED_COUNT_W'(2)) >> 2;
        filter_step_down = (SPEED_COUNT_W'(period_speed) - SPEED_COUNT_W'(reciprocal_speed) + SPEED_COUNT_W'(2)) >> 2;
    end

    unsigned_divider #(
        .WIDTH (SPEED_COUNT_W)
    ) u_divider (
        .clk      (clk),
        .rst      (rst),
        .start    (divider_start),
        .dividend (SPEED_NUMERATOR),
        .divisor  (period_divisor),
        .busy     (divider_busy),
        .done     (divider_done),
        .quotient (divider_quotient)
    );

    // A 입력 동기화와 지난 값
    always_ff @(posedge clk) begin : input_sync_proc
        if (rst) begin
            sync     <= '0;
            previous <= 1'b0;
        end else begin
            sync     <= {sync[ENCODER_SYNC_STAGES-2:0], encoder_a};
            previous <= sync[ENCODER_SYNC_STAGES-1];
        end
    end

    // 마지막 펄스 뒤 클럭 수. 새 펄스가 증가보다 우선한다.
    always_ff @(posedge clk) begin : period_count_proc
        if (rst) begin
            period_count <= '0;
            have_edge    <= 1'b0;
        end else begin
            if (have_edge && period_count != COUNT_MAX) begin
                period_count <= period_count + 1'b1;
            end
            if (pulse) begin
                period_count <= '0;
                have_edge    <= 1'b1;
            end
        end
    end

    // 창 펄스 수. tick이 펄스보다 우선한다(tick 클럭의 펄스는 window_total로 이번 창에 들어감).
    always_ff @(posedge clk) begin : window_count_proc
        if (rst) begin
            window_count <= '0;
        end else begin
            if (pulse && window_count != COUNT_MAX) begin
                window_count <= window_count + 1'b1;
            end
            if (sample_tick) begin
                window_count <= '0;
            end
        end
    end

    // 두 번째 펄스부터, 나눗셈기가 쉬고 있으면 측정 주기(period_count + 1)로 나눗셈을 요청한다.
    always_ff @(posedge clk) begin : divider_request_proc
        divider_start <= 1'b0;
        if (rst) begin
            period_divisor <= SPEED_COUNT_W'(1);
        end else if (pulse && have_edge && !divider_busy) begin
            period_divisor <= period_count + 1'b1;
            divider_start  <= 1'b1;
        end
    end

    // 저속 값 : 나눗셈이 끝나면 1/4 필터로 반영하고, 시간 초과면 0(같은 클럭이면 시간 초과가 이김).
    always_ff @(posedge clk) begin : period_speed_proc
        if (rst) begin
            period_valid <= 1'b0;
            period_speed <= '0;
        end else begin
            if (divider_done) begin
                if (!period_valid) begin
                    period_speed <= reciprocal_speed;
                end else if (reciprocal_speed >= period_speed) begin
                    period_speed <= period_speed + SPEED_W'(filter_step_up);
                end else begin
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

    // 1단계 : tick 클럭에 판단에 쓸 값을 모두 저장한다. 2단계와 같은 클럭이면 pending은 0이 된다.
    always_ff @(posedge clk) begin : speed_snapshot_proc
        if (rst) begin
            window_total_snap    <= '0;
            window_product_reg   <= '0;
            period_valid_snap    <= 1'b0;
            period_timeout_snap  <= 1'b0;
            high_speed_mode_snap <= 1'b0;
            period_speed_snap    <= '0;
            speed_calc_pending   <= 1'b0;
        end else begin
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

    // 2단계 : 저장 값으로 속도를 고르고 speed_valid를 한 클럭 1로 한다.
    always_ff @(posedge clk) begin : speed_output_proc
        speed_valid <= 1'b0;
        if (rst) begin
            speed           <= '0;
            high_speed_mode <= 1'b0;
        end else if (speed_calc_pending) begin
            if (!period_valid_snap || period_timeout_snap) begin
                speed           <= '0;
                high_speed_mode <= 1'b0;
            end else if (window_total_snap >= SPEED_WINDOW_W'(HIGH_COUNT_THRESHOLD)) begin
                speed           <= window_speed;
                high_speed_mode <= 1'b1;
            end else if (window_total_snap <= SPEED_WINDOW_W'(LOW_COUNT_THRESHOLD)) begin
                speed           <= period_speed_snap;
                high_speed_mode <= 1'b0;
            end else if (high_speed_mode_snap) begin
                speed <= window_speed;
            end else begin
                speed <= period_speed_snap;
            end
            speed_valid <= 1'b1;
        end
    end

endmodule : encoder_speed_hybrid
