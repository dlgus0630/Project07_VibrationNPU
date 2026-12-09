//------------------------------------------------------------
// vibration_core : 가속기 순서 제어 (FFT → NPU → BRAM 결과 11개 기록)
//------------------------------------------------------------
// 영역 : 데이터 (fourier/rtl/accel). 기준 구성 코드다.
// 목적 : BRAM의 진동 샘플 64개로 FFT 특징을 구하고, NPU로 분류한 뒤 결과를 BRAM에 쓴다.
// BRAM : START부터 마지막 결과 기록까지 포트 B를 쓴다 (PS는 포트 A).
//        FFT가 word 0 ~ 63을 읽고, 코어가 word 256 ~ 266에 결과를 쓴다. 쓰기는 마지막 11클럭에 4바이트 모두.
// 시간 : start를 받은 클럭부터 done까지 833클럭이고 cycles도 833이다.
//        npu_cycles는 NPU 계수기를 그대로 낸다.
// 기준 : reference/verilog_2026-09/rtl/vibration_core.v와 포트 동작이 클럭 단위로 같다.
// 구성 : 포트 → 내부 신호 → 하위 모듈(FFT, NPU) → 조합 논리(BRAM 포트 B, 결과 word) → FSM
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module vibration_core
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
   import npu_pkg::*;
   import core_pkg::*;
(
   // 제어 입력
   input  logic                     clk,          // 클럭
   input  logic                     rst,          // 동기 리셋 (active high : '1' = 리셋)
   input  logic                     start,        // 처리 시작 (CORE_IDLE에서만 받음)

   // 상태와 결과 출력
   output logic                     busy,         // 처리 중
   output logic                     done,         // 처리 끝 (한 클럭 '1')
   output logic [CORE_CYCLES_W-1:0] cycles,       // 처리 클럭 수 (busy 동안 셈)
   output logic [NPU_CYCLES_W-1:0]  npu_cycles,   // NPU 처리 클럭 수
   output logic [FEATURE_W-1:0]     features,     // FFT 특징 4바이트 (FFT 끝에 저장)
   output logic [NPU_HIDDEN_W-1:0]  hidden,       // NPU 은닉층 4바이트 (NPU 끝에 저장)
   output logic [NPU_LOGITS_W-1:0]  logits,       // NPU 출력 logit 2바이트
   output logic                     class_id,     // 분류 결과

   // BRAM 포트 B
   output logic                     bram_en,      // 읽기·쓰기 enable
   output logic [BRAM_WE_W-1:0]     bram_we,      // 바이트 쓰기 enable
   output logic [BRAM_ADDR_W-1:0]   bram_addr,    // word 주소
   output logic [BRAM_DATA_W-1:0]   bram_wdata,   // 쓸 word
   input  logic [BRAM_DATA_W-1:0]   bram_rdata    // 읽은 word (FFT 샘플)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   // FSM 상태 (core_pkg::core_state_t)
   //   CORE_IDLE   : start를 기다린다. start면 busy '1', cycles 0
   //   CORE_FSTART : FFT 시작 펄스 (fft_start '1', 한 클럭)
   //   CORE_FWAIT  : fft_done을 기다려 features를 저장한다
   //   CORE_NSTART : NPU 시작 펄스 (npu_start '1', 한 클럭)
   //   CORE_NWAIT  : npu_done을 기다려 hidden·logits·class_id를 저장한다
   //   CORE_STORE  : 결과 word 11개를 한 클럭에 하나씩 쓴다 (result_index 0 ~ 10). 마지막에 done
   core_state_t               state;          // FSM 상태
   logic [RESULT_INDEX_W-1:0] result_index;   // 결과 기록 순서 번호

   // FFT와 NPU 연결
   logic                      fft_start;        // FFT 시작 (한 클럭)
   logic                      fft_sample_en;    // FFT의 샘플 읽기 enable
   logic [FFT_ADDR_W-1:0]     fft_sample_addr;  // FFT가 읽는 샘플 주소
   int16_t                    fft_sample_data;  // 읽은 샘플 (BRAM word 아래 16비트)
   logic                      fft_busy;         // FFT 처리 중
   logic                      fft_done;         // FFT 끝 (한 클럭)
   logic [FEATURE_W-1:0]      fft_features;     // FFT 특징
   logic                      npu_start;        // NPU 시작 (한 클럭)
   logic                      npu_busy;         // NPU 처리 중
   logic                      npu_done;         // NPU 끝 (한 클럭)
   logic [NPU_HIDDEN_W-1:0]   npu_hidden;       // NPU 은닉층
   logic [NPU_LOGITS_W-1:0]   npu_logits;       // NPU 출력 logit
   logic                      npu_class;        // NPU 분류 결과


   //---------------------------------------------------------
   // 하위 모듈 : FFT 특징 추출
   //---------------------------------------------------------
   fft64_features u_fft (
      // 입력 신호
      .clk         (clk),
      .rst         (rst),
      .start       (fft_start),

      // BRAM 샘플 읽기
      .sample_en   (fft_sample_en),
      .sample_addr (fft_sample_addr),
      .sample_data (fft_sample_data),

      // 출력 신호
      .busy        (fft_busy),
      .done        (fft_done),
      .features    (fft_features)
   );

   //---------------------------------------------------------
   // 하위 모듈 : NPU
   // NPU 입력은 FFT가 끝날 때 저장한 features 레지스터다.
   //---------------------------------------------------------
   npu_2pe u_npu (
      // 입력 신호
      .clk      (clk),
      .rst      (rst),
      .start    (npu_start),
      .features (features),

      // 출력 신호
      .busy     (npu_busy),
      .done     (npu_done),
      .hidden   (npu_hidden),
      .logits   (npu_logits),
      .class_id (npu_class),
      .cycles   (npu_cycles)
   );


   //---------------------------------------------------------
   // 조합 논리 : 시작 펄스와 BRAM 포트 B 선택
   // CORE_STORE이면 결과 쓰기 (word RESULT_BASE + result_index, 4바이트 모두)
   // 아니면 FFT 샘플 읽기 (FFT가 주는 주소)
   // 선택식은 Verilog 참조와 같은 연산자로 써서 X 전파도 같게 한다.
   //---------------------------------------------------------
   always_comb begin : bram_port_proc
      fft_start       = (state == CORE_FSTART);
      npu_start       = (state == CORE_NSTART);
      fft_sample_data = bram_rdata[INT16_W-1:0];
      bram_en         = (state == CORE_STORE) || fft_sample_en;
      bram_we         = (state == CORE_STORE) ? {BRAM_WE_W{1'b1}} : {BRAM_WE_W{1'b0}};
      bram_addr       = (state == CORE_STORE) ? BRAM_ADDR_W'(RESULT_BASE) + result_index
                                              : BRAM_ADDR_W'(fft_sample_addr);
   end

   //---------------------------------------------------------
   // 조합 논리 : 결과 word
   // result_index 순서 : feature 4 → hidden 4 → logit 2 → class 1
   // feature·hidden은 0 확장, logit은 부호 확장, class는 bit 0
   //---------------------------------------------------------
   always_comb begin : result_data_proc
      bram_wdata = '0;
      if (result_index < RESULT_HIDDEN) begin
         bram_wdata = BRAM_DATA_W'(features[result_index*INT8_W +: INT8_W]);
      end
      else if (result_index < RESULT_LOGIT) begin
         bram_wdata = BRAM_DATA_W'(hidden[(result_index - RESULT_HIDDEN)*INT8_W +: INT8_W]);
      end
      else if (result_index < RESULT_CLASS) begin
         bram_wdata = BRAM_DATA_W'(int8_t'(logits[(result_index - RESULT_LOGIT)*INT8_W +: INT8_W]));
      end
      else begin
         bram_wdata = BRAM_DATA_W'(class_id);
      end
   end


   //---------------------------------------------------------
   // 제어 경로 : FSM과 결과 레지스터
   // done은 매 클럭 '0'이 기본이다. 리셋 우선.
   // busy 동안 cycles를 매 클럭 1씩 센다 (start를 받은 클럭에 0).
   // 정의되지 않은 상태는 CORE_IDLE로 돌아가고 busy '0'
   //---------------------------------------------------------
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
      end
      else begin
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
               end
               else begin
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
