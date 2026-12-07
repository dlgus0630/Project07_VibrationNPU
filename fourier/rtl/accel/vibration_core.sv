//------------------------------------------------------------
// vibration_core : 가속기 순서 제어 (FFT → NPU → BRAM 결과 11개 기록)
// 영역 : 데이터 (accel). 기준 구성 코드다.
// 기준 : reference/verilog_2026-09/rtl/vibration_core.v와 포트 동작이 클럭 단위로 같다.
// BRAM : START부터 마지막 결과 기록까지 포트 B를 쓴다(PS는 포트 A). FFT가 word 0..63을 읽고,
//        코어가 word 256..266에 결과를 쓴다. 쓰기는 마지막 11클럭에 4바이트 모두.
// 처리 시간 : start 수락부터 done까지 833클럭, cycles도 833. npu_cycles는 NPU 계수기를 그대로 낸다.
//------------------------------------------------------------
`timescale 1ns/1ps
module vibration_core
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import fft_pkg::*;
    import npu_pkg::*;
    import core_pkg::*;
(
    input  logic                     clk,
    input  logic                     rst,
    input  logic                     start,
    output logic                     busy,
    output logic                     done,
    output logic [CORE_CYCLES_W-1:0] cycles,
    output logic [NPU_CYCLES_W-1:0]  npu_cycles,
    output logic [FEATURE_W-1:0]     features,
    output logic [NPU_HIDDEN_W-1:0]  hidden,
    output logic [NPU_LOGITS_W-1:0]  logits,
    output logic                     class_id,
    output logic                     bram_en,
    output logic [BRAM_WE_W-1:0]     bram_we,
    output logic [BRAM_ADDR_W-1:0]   bram_addr,
    output logic [BRAM_DATA_W-1:0]   bram_wdata,
    input  logic [BRAM_DATA_W-1:0]   bram_rdata
);

    core_state_t               state;
    logic [RESULT_INDEX_W-1:0] result_index;

    logic                      fft_start;
    logic                      fft_sample_en;
    logic [FFT_ADDR_W-1:0]     fft_sample_addr;
    int16_t                    fft_sample_data;
    logic                      fft_busy;
    logic                      fft_done;
    logic [FEATURE_W-1:0]      fft_features;
    logic                      npu_start;
    logic                      npu_busy;
    logic                      npu_done;
    logic [NPU_HIDDEN_W-1:0]   npu_hidden;
    logic [NPU_LOGITS_W-1:0]   npu_logits;
    logic                      npu_class;

    fft64_features u_fft (
        .clk         (clk),
        .rst         (rst),
        .start       (fft_start),
        .sample_en   (fft_sample_en),
        .sample_addr (fft_sample_addr),
        .sample_data (fft_sample_data),
        .busy        (fft_busy),
        .done        (fft_done),
        .features    (fft_features)
    );

    // NPU 입력은 FFT가 끝날 때 저장한 features 레지스터다
    npu_2pe u_npu (
        .clk      (clk),
        .rst      (rst),
        .start    (npu_start),
        .features (features),
        .busy     (npu_busy),
        .done     (npu_done),
        .hidden   (npu_hidden),
        .logits   (npu_logits),
        .class_id (npu_class),
        .cycles   (npu_cycles)
    );

    // 시작 펄스, BRAM 포트 B 선택. 선택식은 Verilog 참조와 같은 연산자로 써서 X 전파도 같게 한다.
    always_comb begin : bram_port_proc
        fft_start       = (state == CORE_FSTART);
        npu_start       = (state == CORE_NSTART);
        fft_sample_data = bram_rdata[INT16_W-1:0];
        bram_en         = (state == CORE_STORE) || fft_sample_en;
        bram_we         = (state == CORE_STORE) ? {BRAM_WE_W{1'b1}} : {BRAM_WE_W{1'b0}};
        bram_addr       = (state == CORE_STORE) ? BRAM_ADDR_W'(RESULT_BASE) + result_index
                                                : BRAM_ADDR_W'(fft_sample_addr);
    end

    // 결과 word : feature·hidden은 0 확장, logit은 부호 확장, class는 bit 0
    always_comb begin : result_data_proc
        bram_wdata = '0;
        if (result_index < RESULT_HIDDEN) begin
            bram_wdata = BRAM_DATA_W'(features[result_index*INT8_W +: INT8_W]);
        end else if (result_index < RESULT_LOGIT) begin
            bram_wdata = BRAM_DATA_W'(hidden[(result_index - RESULT_HIDDEN)*INT8_W +: INT8_W]);
        end else if (result_index < RESULT_CLASS) begin
            bram_wdata = BRAM_DATA_W'(int8_t'(logits[(result_index - RESULT_LOGIT)*INT8_W +: INT8_W]));
        end else begin
            bram_wdata = BRAM_DATA_W'(class_id);
        end
    end

    always_ff @(posedge clk) begin : control_proc
        done <= 1'b0;
        if (rst) begin
            state        <= CORE_IDLE;
            busy         <= 1'b0;
            cycles       <= '0;
            features     <= '0;
            hidden       <= '0;
            logits       <= '0;
            class_id     <= 1'b0;
            result_index <= '0;
        end else begin
            if (busy) begin
                cycles <= cycles + 1'b1;
            end
            case (state)
                CORE_IDLE: begin
                    if (start) begin
                        busy   <= 1'b1;
                        cycles <= '0;
                        state  <= CORE_FSTART;
                    end
                end
                CORE_FSTART: begin
                    state <= CORE_FWAIT;
                end
                CORE_FWAIT: begin
                    if (fft_done) begin
                        features <= fft_features;
                        state    <= CORE_NSTART;
                    end
                end
                CORE_NSTART: begin
                    state <= CORE_NWAIT;
                end
                CORE_NWAIT: begin
                    if (npu_done) begin
                        hidden       <= npu_hidden;
                        logits       <= npu_logits;
                        class_id     <= npu_class;
                        result_index <= '0;
                        state        <= CORE_STORE;
                    end
                end
                CORE_STORE: begin
                    if (result_index == RESULT_LAST) begin
                        busy  <= 1'b0;
                        done  <= 1'b1;
                        state <= CORE_IDLE;
                    end else begin
                        result_index <= result_index + 1'b1;
                    end
                end
                default: begin
                    state <= CORE_IDLE;
                    busy  <= 1'b0;
                end
            endcase
        end
    end

endmodule : vibration_core
