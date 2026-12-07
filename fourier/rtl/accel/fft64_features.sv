//------------------------------------------------------------
// fft64_features : 64점 radix-2 DIT FFT와 네 대역 특징
// 영역 : 데이터 (accel). 기준 구성 코드다.
// 기준 : reference/verilog_2026-09/rtl/fft64_features.v와 포트 동작이 클럭 단위로 같다.
// 순서 : IDLE → 입력 64개(LREQ → LWAIT → LSTORE, bit-reverse 자리에 저장)
//        → butterfly 6단 × 32개(READ → MULT → WRITE) → 특징 누적(FACC, bin 1 .. 31) → FINISH
// 수치 : butterfly마다 /2(산술 시프트 뒤 INT16 포화), 최종 결과는 FFT(x)/64.
//        특징은 대역별 |re| + |im| 합을 >> 5 하고 127에서 포화한다.
// 입력 샘플은 외부 BRAM에서 읽는다 : sample_en 다음 클럭에 sample_data가 오고, 그다음 클럭(LSTORE)에 저장한다.
//------------------------------------------------------------
`timescale 1ns/1ps
module fft64_features
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import fft_pkg::*;
(
    input  logic                  clk,
    input  logic                  rst,
    input  logic                  start,
    output logic                  sample_en,
    output logic [FFT_ADDR_W-1:0] sample_addr,
    input  int16_t                sample_data,
    output logic                  busy,
    output logic                  done,
    output logic [FEATURE_W-1:0]  features
);

    fft_state_t              state;
    logic [FFT_ADDR_W-1:0]   load_index;
    logic [FFT_ADDR_W-1:0]   group_base;
    logic [FFT_ADDR_W-1:0]   pair_index;
    logic [FFT_ADDR_W-1:0]   freq_bin;
    logic [FFT_STAGE_W-1:0]  stage;

    // 작업 메모리 (리셋 없음) : 입력을 bit-reverse 자리에 싣고, 같은 자리에서 butterfly를 계산한다
    int16_t bin_re [FFT_POINTS];
    int16_t bin_im [FFT_POINTS];

    // twiddle ROM (Q1.15) : 합성에서는 초기값, 시뮬레이션에서는 실행 폴더의 .mem 파일
    int16_t twiddle_re [FFT_TWIDDLES];
    int16_t twiddle_im [FFT_TWIDDLES];

    initial begin : rom_load_proc
        $readmemh(FFT_TW_RE_FILE, twiddle_re);
        $readmemh(FFT_TW_IM_FILE, twiddle_im);
    end

    // butterfly 레지스터 : 위 입력 a, 아래 입력 b, twiddle w, 회전값 t = b × w
    int16_t                          upper_re;
    int16_t                          upper_im;
    int16_t                          lower_re;
    int16_t                          lower_im;
    int16_t                          tw_re;
    int16_t                          tw_im;
    logic signed [FFT_ROTATED_W-1:0] rotated_re;
    logic signed [FFT_ROTATED_W-1:0] rotated_im;
    logic [INT32_W-1:0]              band_sum [FEATURE_BANDS];

    // 조합 신호
    logic [FFT_SPAN_W-1:0]           span;
    logic [FFT_ADDR_W-1:0]           half;
    logic [FFT_ADDR_W-1:0]           upper_addr;
    logic [FFT_ADDR_W-1:0]           lower_addr;
    logic [FFT_ADDR_W-1:0]           twiddle_addr;
    logic signed [FFT_PRODUCT_W-1:0] product_rr;
    logic signed [FFT_PRODUCT_W-1:0] product_ii;
    logic signed [FFT_PRODUCT_W-1:0] product_ri;
    logic signed [FFT_PRODUCT_W-1:0] product_ir;
    logic signed [FFT_ROTATED_W-1:0] real_product;
    logic signed [FFT_ROTATED_W-1:0] imag_product;
    logic signed [FFT_SUM_W-1:0]     upper_re_ext;
    logic signed [FFT_SUM_W-1:0]     upper_im_ext;
    logic signed [FFT_SUM_W-1:0]     rotated_re_ext;
    logic signed [FFT_SUM_W-1:0]     rotated_im_ext;
    logic signed [FFT_ABS_W-1:0]     bin_re_ext;
    logic signed [FFT_ABS_W-1:0]     bin_im_ext;
    logic [FFT_ABS_W-1:0]            abs_re;
    logic [FFT_ABS_W-1:0]            abs_im;
    logic [FFT_MAG_W-1:0]            magnitude;
    logic [FEATURE_BAND_W-1:0]       band;

    // 주소 0 .. 63의 비트 순서를 뒤집는다 (입력 bit-reverse 저장)
    function automatic logic [FFT_ADDR_W-1:0] reverse_bits(input logic [FFT_ADDR_W-1:0] value);
        logic [FFT_ADDR_W-1:0] reversed;
        for (int bit_id = 0; bit_id < FFT_ADDR_W; bit_id++) begin
            reversed[bit_id] = value[FFT_ADDR_W - 1 - bit_id];
        end
        return reversed;
    endfunction

    // butterfly의 /2 : 1비트 산술 시프트 뒤 INT16 포화
    function automatic int16_t saturate_half(input logic signed [FFT_SUM_W-1:0] value);
        logic signed [FFT_SUM_W-1:0] halved;
        halved = value >>> 1;
        if (halved > INT16_MAX) begin
            return int16_t'(INT16_MAX);
        end else if (halved < INT16_MIN) begin
            return int16_t'(INT16_MIN);
        end else begin
            return halved[INT16_W-1:0];
        end
    endfunction

    // 대역 합 → 특징 한 바이트 : >> FEATURE_SHIFT 뒤 127에서 포화
    function automatic logic [INT8_W-1:0] quantize_feature(input logic [INT32_W-1:0] value);
        if ((value >> FEATURE_SHIFT) > INT8_MAX) begin
            return INT8_W'(INT8_MAX);
        end else begin
            return value[FEATURE_SHIFT +: INT8_W];
        end
    endfunction

    // 주소·곱·부호 확장·크기. 폭과 부호가 결과에 영향을 주는 식은 Verilog 참조와 같은 모양으로 쓴다.
    always_comb begin : butterfly_comb_proc
        span           = FFT_SPAN_W'(1) << stage;
        half           = span[FFT_SPAN_W-1:1];
        upper_addr     = group_base + pair_index;                 // 6비트에서 wrap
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
        end else begin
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
                    end else begin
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
                            end else begin
                                stage <= stage + 1'b1;
                                state <= FFT_READ;
                            end
                        end else begin
                            group_base <= group_base + span;
                            state      <= FFT_READ;
                        end
                    end else begin
                        pair_index <= pair_index + 1'b1;
                        state      <= FFT_READ;
                    end
                end
                FFT_FACC: begin
                    band_sum[band] <= band_sum[band] + magnitude;
                    if (freq_bin == FEATURE_LAST_BIN) begin
                        state <= FFT_FINISH;
                    end else begin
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
