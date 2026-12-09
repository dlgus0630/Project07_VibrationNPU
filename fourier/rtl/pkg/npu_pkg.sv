//------------------------------------------------------------
// npu_pkg : 2-PE INT8 NPU의 구조 상수, 상태 형, 가중치 파일 이름
//------------------------------------------------------------
// 근거 : DESIGN.md "수치 형식"(4→4 ReLU→2, MAC PE 2개), reference/verilog_2026-09/rtl/npu_2pe.v
// 가중치·bias·shift 값은 data/*.mem에 있고, 합성과 시뮬레이션 모두 $readmemh로 읽는다.
//------------------------------------------------------------
`timescale 1ns/1ps
package npu_pkg;
   import vibration_types_pkg::*;
   import constants_pkg::*;

   // 신경망 구조(NPU_INPUTS, NPU_HIDDEN, NPU_OUTPUTS, NPU_PE_COUNT)와 처리 시간 NPU_LATENCY는
   // 펌웨어·Python과 같은 계약이라 constants_pkg(config/constants.json에서 생성)에 있다.

   // 계산 순서 : group 0·1은 은닉층 두 뉴런씩, 마지막 group은 출력층
   localparam int unsigned NPU_GROUPS       = (NPU_HIDDEN + NPU_OUTPUTS) / NPU_PE_COUNT;
   localparam int unsigned NPU_OUTPUT_GROUP = NPU_GROUPS - 1;
   localparam int unsigned NPU_LAST_INDEX   = NPU_INPUTS - 1;
   localparam int unsigned NPU_GROUP_W      = $clog2(NPU_GROUPS);
   localparam int unsigned NPU_INDEX_W      = $clog2(NPU_INPUTS);

   // 처리 시간 계약 NPU_LATENCY(constants_pkg) = NPU_GROUPS × (INIT 1 + MAC NPU_INPUTS + PACK 1) = 18클럭

   // 가중치 ROM 크기와 shift 선택
   localparam int unsigned NPU_WEIGHT_DEPTH = NPU_GROUPS * NPU_INPUTS;     // PE마다
   localparam int unsigned NPU_BIAS_DEPTH   = NPU_GROUPS * NPU_PE_COUNT;
   localparam int unsigned NPU_SHIFT_DEPTH  = 2;
   localparam int unsigned NPU_HIDDEN_SHIFT = 0;
   localparam int unsigned NPU_OUTPUT_SHIFT = 1;
   localparam int unsigned NPU_SHIFT_W      = 8;

   // 포트 폭
   localparam int unsigned NPU_FEATURE_W    = NPU_INPUTS * INT8_W;
   localparam int unsigned NPU_HIDDEN_W     = NPU_HIDDEN * INT8_W;
   localparam int unsigned NPU_PAIR_W       = NPU_PE_COUNT * INT8_W;
   localparam int unsigned NPU_LOGITS_W     = NPU_OUTPUTS * INT8_W;
   localparam int unsigned NPU_CYCLES_W     = INT32_W;

   // 가중치 파일 (실행 폴더 기준 이름)
   localparam string NPU_W0_FILE    = "w0.mem";
   localparam string NPU_W1_FILE    = "w1.mem";
   localparam string NPU_BIAS_FILE  = "bias.mem";
   localparam string NPU_SHIFT_FILE = "shift.mem";

   typedef logic [NPU_GROUP_W-1:0] npu_group_t;
   typedef logic [NPU_INDEX_W-1:0] npu_index_t;
   typedef logic [NPU_SHIFT_W-1:0] npu_shift_t;

   // NPU 상태
   typedef enum logic [1:0] {
      NPU_IDLE = 2'd0,   // start 기다림
      NPU_INIT = 2'd1,   // 누산기에 bias 넣기
      NPU_MAC  = 2'd2,   // 입력 NPU_INPUTS개 곱셈 누산
      NPU_PACK = 2'd3    // shift·포화(·ReLU)해 결과 저장
   } npu_state_t;

endpackage : npu_pkg
