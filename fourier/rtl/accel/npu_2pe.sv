//------------------------------------------------------------
// npu_2pe : 2-PE INT8 NPU (4입력 → 4은닉 ReLU → 2출력)
//------------------------------------------------------------
// 영역 : 데이터 (fourier/rtl/accel). 기준 구성 코드다.
// 목적 : FFT 특징 4바이트를 작은 신경망으로 분류한다. MAC PE 두 개가 뉴런 두 개씩 계산한다.
// 순서 : IDLE → (INIT → MAC × 4 → PACK) × 3 group → IDLE. start를 받은 클럭부터 done까지 18클럭.
//        group 0·1은 은닉층 두 뉴런씩(ReLU), group 2는 출력층 두 logit이다.
// 양자화 : 누산값을 layer shift만큼 산술 시프트한 뒤 INT8로 포화한다.
// 기준 : reference/verilog_2026-09/rtl/npu_2pe.v와 포트 동작이 클럭 단위로 같다.
// 구성 : 포트 → 상태·입력 저장 → 가중치 ROM → 데이터 경로 신호 → 양자화 함수
//        → 조합 논리(선택과 양자화) → 하위 모듈(PE 2개) → FSM
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module npu_2pe
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import npu_pkg::*;
(
   // 입력 신호
   input  logic                     clk,        // 클럭
   input  logic                     rst,        // 동기 리셋 (active high : '1' = 리셋)
   input  logic                     start,      // 처리 시작 (NPU_IDLE에서만 받음)
   input  logic [NPU_FEATURE_W-1:0] features,   // 입력 특징 4바이트 (start 클럭에 저장)

   // 출력 신호
   output logic                     busy,       // 처리 중
   output logic                     done,       // 처리 끝 (한 클럭 '1')
   output logic [NPU_HIDDEN_W-1:0]  hidden,     // 은닉층 4바이트 (ReLU 뒤 INT8)
   output logic [NPU_LOGITS_W-1:0]  logits,     // 출력층 2바이트 (INT8)
   output logic                     class_id,   // 분류 결과 (logit 1 > logit 0이면 '1')
   output logic [NPU_CYCLES_W-1:0]  cycles      // 처리 클럭 수 (busy 동안 셈)
);

   //---------------------------------------------------------
   // 내부 신호 : 상태와 입력 저장
   //---------------------------------------------------------
   // FSM 상태 (npu_pkg::npu_state_t)
   //   NPU_IDLE : start를 기다린다. start면 features 저장, hidden·cycles 0, busy '1', group 0
   //   NPU_INIT : 두 PE 누산기에 bias를 싣는다 (clear_mac). 입력 번호 0
   //   NPU_MAC  : 입력 하나씩 곱해 더한다 (enable_mac). NPU_INPUTS(4)번
   //   NPU_PACK : 두 PE 값을 양자화해 저장한다.
   //              은닉층이면 다음 group의 INIT로, 출력층이면 logits·class_id 저장, done, IDLE로
   // 시간 : group마다 INIT 1 + MAC 4 + PACK 1 = 6클럭, 3 group이면 18클럭
   npu_state_t               state;            // FSM 상태
   npu_group_t               group_id;         // 계산 중인 group (0 ~ 2)
   npu_index_t               input_index;      // 이번 MAC 클럭의 입력 번호 (0 ~ 3)
   logic [NPU_FEATURE_W-1:0] input_features;   // start 클럭에 저장한 입력 특징

   //---------------------------------------------------------
   // 가중치 ROM
   // 합성에서는 초기값, 시뮬레이션에서는 실행 폴더의 .mem 파일이다.
   //---------------------------------------------------------
   int8_t      weight_pe0   [NPU_WEIGHT_DEPTH];   // PE 0 가중치 (group × 입력)
   int8_t      weight_pe1   [NPU_WEIGHT_DEPTH];   // PE 1 가중치 (group × 입력)
   int32_t     biases       [NPU_BIAS_DEPTH];     // group × PE bias
   npu_shift_t layer_shifts [NPU_SHIFT_DEPTH];    // 은닉층·출력층 shift

   initial begin : rom_load_proc
      $readmemh(NPU_W0_FILE, weight_pe0);
      $readmemh(NPU_W1_FILE, weight_pe1);
      $readmemh(NPU_BIAS_FILE, biases);
      $readmemh(NPU_SHIFT_FILE, layer_shifts);
   end

   //---------------------------------------------------------
   // 내부 신호 : 데이터 경로
   //---------------------------------------------------------
   logic       output_layer;   // 출력층 group이면 '1'
   logic       clear_mac;      // PE 누산기에 bias 싣기 (NPU_INIT)
   logic       enable_mac;     // PE 누산 (NPU_MAC)
   int8_t      input_value;    // 이번 입력 (출력층이면 hidden, 아니면 input_features)
   int8_t      pe0_weight;     // PE 0의 이번 가중치
   int8_t      pe1_weight;     // PE 1의 이번 가중치
   int32_t     pe0_bias;       // PE 0의 이번 group bias
   int32_t     pe1_bias;       // PE 1의 이번 group bias
   int32_t     pe0_acc;        // PE 0 누산 값
   int32_t     pe1_acc;        // PE 1 누산 값
   npu_shift_t layer_shift;    // 이번 층의 shift
   int8_t      quantized0;     // PE 0 양자화 값
   int8_t      quantized1;     // PE 1 양자화 값

   //---------------------------------------------------------
   // 함수 : 양자화
   // 산술 시프트 뒤 INT8 포화. 은닉층은 ReLU로 음수를 0으로 만든다.
   // 비교 순서는 Verilog 참조와 같다 : INT8_MAX 초과 → ReLU 음수 → INT8_MIN 미만 → 그대로
   //---------------------------------------------------------
   function automatic int8_t quantize(input int32_t value, input npu_shift_t shift, input logic relu);
      int32_t scaled;
      scaled = value >>> shift;
      if (scaled > INT8_MAX) begin
         return int8_t'(INT8_MAX);
      end
      else if (relu && scaled < 0) begin
         return '0;
      end
      else if (scaled < INT8_MIN) begin
         return int8_t'(INT8_MIN);
      end
      else begin
         return scaled[INT8_W-1:0];
      end
   endfunction


   //---------------------------------------------------------
   // 조합 논리 : 입력·가중치·bias 선택과 양자화
   // 가중치 주소 = (group_id × NPU_INPUTS) + input_index, bias 주소 = (group_id × NPU_PE_COUNT) + PE 번호
   // 선택은 Verilog 참조와 같은 ?: 로 써서 X 전파도 같게 한다.
   //---------------------------------------------------------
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


   //---------------------------------------------------------
   // 하위 모듈 : MAC PE 0 (group의 첫 뉴런)
   //---------------------------------------------------------
   mac_pe u_pe0 (
      // 입력 신호
      .clk    (clk),
      .rst    (rst),
      .clear  (clear_mac),
      .enable (enable_mac),
      .x      (input_value),
      .weight (pe0_weight),
      .bias   (pe0_bias),

      // 출력 신호
      .acc    (pe0_acc)
   );

   //---------------------------------------------------------
   // 하위 모듈 : MAC PE 1 (group의 둘째 뉴런)
   //---------------------------------------------------------
   mac_pe u_pe1 (
      // 입력 신호
      .clk    (clk),
      .rst    (rst),
      .clear  (clear_mac),
      .enable (enable_mac),
      .x      (input_value),
      .weight (pe1_weight),
      .bias   (pe1_bias),

      // 출력 신호
      .acc    (pe1_acc)
   );


   //---------------------------------------------------------
   // 제어 경로 : FSM과 결과 레지스터
   // done은 매 클럭 '0'이고 마지막 PACK에서만 한 클럭 '1'이다. 리셋 우선.
   // busy 동안 cycles를 매 클럭 1씩 센다 (start를 받은 클럭에 0).
   // 은닉층 PACK : hidden의 group 자리 2바이트 = {quantized1, quantized0}
   // 출력층 PACK : logits = {quantized1, quantized0}, class_id = (quantized1 > quantized0)
   //---------------------------------------------------------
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
      end
      else begin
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
               end
               else begin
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
               end
               else begin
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
