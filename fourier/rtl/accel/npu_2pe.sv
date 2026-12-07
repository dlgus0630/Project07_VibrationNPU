//------------------------------------------------------------
// npu_2pe : 2-PE INT8 NPU (4입력 → 4은닉 ReLU → 2출력)
// 영역 : 데이터 (accel). 기준 구성 코드다.
// 기준 : reference/verilog_2026-09/rtl/npu_2pe.v와 포트 동작이 클럭 단위로 같다.
// 순서 : IDLE → (INIT → MAC × 4 → PACK) × 3 group → IDLE. start 수락부터 done까지 18클럭.
//        group 0·1은 은닉층 두 뉴런씩(ReLU), group 2는 출력층 두 logit이다.
// 양자화 : 누산값을 layer shift만큼 산술 시프트한 뒤 INT8로 포화한다.
//------------------------------------------------------------
`timescale 1ns/1ps
module npu_2pe
    import vibration_types_pkg::*;
    import constants_pkg::*;
    import npu_pkg::*;
(
    input  logic                     clk,
    input  logic                     rst,
    input  logic                     start,
    input  logic [NPU_FEATURE_W-1:0] features,
    output logic                     busy,
    output logic                     done,
    output logic [NPU_HIDDEN_W-1:0]  hidden,
    output logic [NPU_LOGITS_W-1:0]  logits,
    output logic                     class_id,
    output logic [NPU_CYCLES_W-1:0]  cycles
);

    npu_state_t               state;
    npu_group_t               group_id;
    npu_index_t               input_index;
    logic [NPU_FEATURE_W-1:0] input_features;

    // 가중치 ROM : 합성에서는 초기값, 시뮬레이션에서는 실행 폴더의 .mem 파일
    int8_t      weight_pe0   [NPU_WEIGHT_DEPTH];
    int8_t      weight_pe1   [NPU_WEIGHT_DEPTH];
    int32_t     biases       [NPU_BIAS_DEPTH];
    npu_shift_t layer_shifts [NPU_SHIFT_DEPTH];

    initial begin : rom_load_proc
        $readmemh(NPU_W0_FILE, weight_pe0);
        $readmemh(NPU_W1_FILE, weight_pe1);
        $readmemh(NPU_BIAS_FILE, biases);
        $readmemh(NPU_SHIFT_FILE, layer_shifts);
    end

    logic       output_layer;
    logic       clear_mac;
    logic       enable_mac;
    int8_t      input_value;
    int8_t      pe0_weight;
    int8_t      pe1_weight;
    int32_t     pe0_bias;
    int32_t     pe1_bias;
    int32_t     pe0_acc;
    int32_t     pe1_acc;
    npu_shift_t layer_shift;
    int8_t      quantized0;
    int8_t      quantized1;

    // 산술 시프트 뒤 INT8 포화. 은닉층은 ReLU로 음수를 0으로 만든다(비교 순서는 Verilog 참조와 같다).
    function automatic int8_t quantize(input int32_t value, input npu_shift_t shift, input logic relu);
        int32_t scaled;
        scaled = value >>> shift;
        if (scaled > INT8_MAX) begin
            return int8_t'(INT8_MAX);
        end else if (relu && scaled < 0) begin
            return '0;
        end else if (scaled < INT8_MIN) begin
            return int8_t'(INT8_MIN);
        end else begin
            return scaled[INT8_W-1:0];
        end
    endfunction

    // 입력·가중치·bias 선택과 양자화. 선택은 Verilog 참조와 같은 ?: 로 써서 X 전파도 같게 한다.
    always_comb begin : datapath_select_proc
        output_layer = (group_id == NPU_OUTPUT_GROUP);
        clear_mac    = (state == NPU_INIT);
        enable_mac   = (state == NPU_MAC);
        input_value  = output_layer ? hidden[input_index*INT8_W +: INT8_W]
                                    : input_features[input_index*INT8_W +: INT8_W];
        pe0_weight   = weight_pe0[group_id*NPU_INPUTS + input_index];
        pe1_weight   = weight_pe1[group_id*NPU_INPUTS + input_index];
        pe0_bias     = biases[group_id*NPU_PE_COUNT];
        pe1_bias     = biases[group_id*NPU_PE_COUNT + 1];
        layer_shift  = layer_shifts[output_layer ? NPU_OUTPUT_SHIFT : NPU_HIDDEN_SHIFT];
        quantized0   = quantize(pe0_acc, layer_shift, !output_layer);
        quantized1   = quantize(pe1_acc, layer_shift, !output_layer);
    end

    mac_pe u_pe0 (
        .clk    (clk),
        .rst    (rst),
        .clear  (clear_mac),
        .enable (enable_mac),
        .x      (input_value),
        .weight (pe0_weight),
        .bias   (pe0_bias),
        .acc    (pe0_acc)
    );

    mac_pe u_pe1 (
        .clk    (clk),
        .rst    (rst),
        .clear  (clear_mac),
        .enable (enable_mac),
        .x      (input_value),
        .weight (pe1_weight),
        .bias   (pe1_bias),
        .acc    (pe1_acc)
    );

    // FSM과 결과 레지스터. done은 매 클럭 0으로 두고 마지막 PACK에서만 한 클럭 1이다.
    always_ff @(posedge clk) begin : control_proc
        done <= 1'b0;
        if (rst) begin
            state          <= NPU_IDLE;
            busy           <= 1'b0;
            hidden         <= '0;
            logits         <= '0;
            class_id       <= 1'b0;
            cycles         <= '0;
            group_id       <= '0;
            input_index    <= '0;
            input_features <= '0;
        end else begin
            if (busy) begin
                cycles <= cycles + 1'b1;
            end
            case (state)
                NPU_IDLE: begin
                    if (start) begin
                        input_features <= features;
                        hidden         <= '0;
                        cycles         <= '0;
                        busy           <= 1'b1;
                        group_id       <= '0;
                        state          <= NPU_INIT;
                    end
                end
                NPU_INIT: begin
                    input_index <= '0;
                    state       <= NPU_MAC;
                end
                NPU_MAC: begin
                    if (input_index == NPU_LAST_INDEX) begin
                        state <= NPU_PACK;
                    end else begin
                        input_index <= input_index + 1'b1;
                    end
                end
                NPU_PACK: begin
                    if (output_layer) begin
                        logits   <= {quantized1, quantized0};
                        class_id <= (quantized1 > quantized0);
                        busy     <= 1'b0;
                        done     <= 1'b1;
                        state    <= NPU_IDLE;
                    end else begin
                        hidden[group_id*NPU_PAIR_W +: NPU_PAIR_W] <= {quantized1, quantized0};
                        group_id <= group_id + 1'b1;
                        state    <= NPU_INIT;
                    end
                end
                default: begin
                    state <= NPU_IDLE;
                    busy  <= 1'b0;
                end
            endcase
        end
    end

endmodule : npu_2pe
