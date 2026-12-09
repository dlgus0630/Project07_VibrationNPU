//------------------------------------------------------------
// encoder_quadrature : A/B 직교 엔코더의 방향, 위치와 신뢰성 오류
//------------------------------------------------------------
// 영역 : 모터 (fourier/rtl/motor). 기준 구성 코드다.
// 목적 : 관측 전용이다. 출력은 AXI로만 읽고 PI 제어나 안전 감시에 들어가지 않는다.
// 동작 : A·B는 각각 2단 동기화 뒤 위상 {A, B}로 비교한다. 위상이 바뀐 클럭에
//          한 비트 정방향 변화 → 위치 +1, 방향 '0'
//          한 비트 역방향 변화 → 위치 −1, 방향 '1'
//          두 비트 변화       → 잘못된 전이 오류, 전이 수 +1 (0xFFFF에서 멈춤), 위치·방향 그대로
//        구동 중(enabled, duty ≠ 0) 위상 변화 없이 TIMEOUT_MS가 지나면 시간 초과 오류다.
//        위치 쓰기(position_wr_en)는 같은 클럭의 이동보다 우선하고, 넘침 검사는 쓰기 전 위치로 한다.
//        clear는 오류 세 개를 지우고 전이 수는 지우지 않는다. 같은 클럭에 새 오류가 생기면 새 오류가 남는다.
// 기준 : reference/verilog_2026-09/rtl/encoder_quadrature.v와 포트 동작이 클럭 단위로 같다.
// 구성 : parameter·포트 → 내부 상수 → 내부 신호 → 조합 논리(이번 클럭의 판정) → 순차 논리
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module encoder_quadrature
   import encoder_pkg::*;
#(
   parameter int unsigned CLK_HZ     = QUAD_DEFAULT_CLK_HZ,       // 클럭 주파수 (Hz)
   parameter int unsigned TIMEOUT_MS = QUAD_DEFAULT_TIMEOUT_MS    // 구동 중 위상 변화 없음 시간 초과 (ms)
) (
   // 제어 입력
   input  logic                              clk,                        // 클럭
   input  logic                              rst,                        // 동기 리셋 (active high)
   input  logic                              clear,                      // 오류 세 개 지우기
   input  logic                              enabled,                    // 모터 구동 허용
   input  logic        [ENCODER_DUTY_W-1:0]  duty,                       // 구동 duty (0이면 구동 안 함)

   // 엔코더 입력 (비동기, 안에서 2단 동기화)
   input  logic                              encoder_a,                  // A 채널
   input  logic                              encoder_b,                  // B 채널

   // 위치 쓰기
   input  logic                              position_wr_en,             // '1'이면 위치를 쓴다
   input  logic signed [QUAD_POSITION_W-1:0] position_wr_value,          // 쓸 위치

   // 방향과 위치 출력
   output logic                              direction,                  // '0' 정방향, '1' 역방향
   output logic signed [QUAD_POSITION_W-1:0] position,                   // signed 위치

   // 오류 출력
   output logic                              illegal_transition_fault,   // 두 비트가 함께 바뀜
   output logic        [QUAD_COUNT_W-1:0]    illegal_transition_count,   // 잘못된 전이 수 (최댓값에서 멈춤)
   output logic                              timeout_fault,              // 구동 중 시간 초과
   output logic                              overflow_fault              // 위치 넘침
);

   //---------------------------------------------------------
   // 내부 상수
   //---------------------------------------------------------
   // TIMEOUT_CLOCKS : 시간 초과 클럭 수 (CLK_HZ / 1000) × TIMEOUT_MS
   // TIMEOUT_LAST   : timeout_count가 이 값 이상이면 시간 초과
   // COUNT_MAX      : 잘못된 전이 수의 최댓값 (여기서 멈춤)
   localparam int unsigned               TIMEOUT_CLOCKS = encoder_timeout_clocks(CLK_HZ, TIMEOUT_MS);
   localparam logic [QUAD_TIMEOUT_W-1:0] TIMEOUT_LAST   = QUAD_TIMEOUT_W'(TIMEOUT_CLOCKS - 1);
   localparam logic [QUAD_COUNT_W-1:0]   COUNT_MAX      = '1;

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   // 입력 동기화 : ASYNC_REG로 동기화 플립플롭임을 표시한다.
   (* ASYNC_REG = "TRUE" *) logic [ENCODER_SYNC_STAGES-1:0] a_sync;   // A 동기화 단
   (* ASYNC_REG = "TRUE" *) logic [ENCODER_SYNC_STAGES-1:0] b_sync;   // B 동기화 단

   // 위상 판정과 위치 계산
   quad_phase_t                       phase;            // 마지막으로 받아들인 위상
   quad_phase_t                       phase_now;        // 이번 클럭의 동기화된 위상
   logic        [QUAD_TIMEOUT_W-1:0]  timeout_count;    // 구동 중 위상 변화가 없던 클럭 수
   logic                              moved;            // 위상이 바뀜
   logic                              valid_forward;    // 한 비트 정방향 변화
   logic                              valid_backward;   // 한 비트 역방향 변화
   logic                              driving;          // 구동 중 (enabled, duty ≠ 0)
   logic                              timeout_reached;  // 이번 클럭에 시간 초과
   logic signed [QUAD_POSITION_W-1:0] position_fwd;     // 위치 + 1
   logic signed [QUAD_POSITION_W-1:0] position_bwd;     // 위치 − 1
   logic                              overflow_fwd;     // +1에서 부호가 양수 → 음수
   logic                              overflow_bwd;     // −1에서 부호가 음수 → 양수


   //---------------------------------------------------------
   // 조합 논리 : 이번 클럭의 위상 판정
   // 정방향 : 00 → 10 → 11 → 01 → 00, 역방향 : 그 반대 (encoder_pkg 위상 설명)
   // case의 default : 위상이 그대로이거나 두 비트가 함께 바뀜 (정방향·역방향 모두 '0')
   // 넘침 : 부호 비트가 +1에서 0 → 1, −1에서 1 → 0으로 바뀌면 넘침
   //---------------------------------------------------------
   always_comb begin : phase_decode_proc
      phase_now      = quad_phase_t'({a_sync[ENCODER_SYNC_STAGES-1], b_sync[ENCODER_SYNC_STAGES-1]});
      moved          = (phase_now != phase);
      valid_forward  = 1'b0;
      valid_backward = 1'b0;
      case ({phase, phase_now})
         {PHASE_00, PHASE_10},
         {PHASE_10, PHASE_11},
         {PHASE_11, PHASE_01},
         {PHASE_01, PHASE_00}: valid_forward = 1'b1;
         {PHASE_00, PHASE_01},
         {PHASE_01, PHASE_11},
         {PHASE_11, PHASE_10},
         {PHASE_10, PHASE_00}: valid_backward = 1'b1;
         default: ;
      endcase
      driving         = enabled && (duty != '0);
      timeout_reached = (timeout_count >= TIMEOUT_LAST);
      position_fwd    = position + 1;
      position_bwd    = position - 1;
      overflow_fwd    = !position[QUAD_POSITION_W-1] &&  position_fwd[QUAD_POSITION_W-1];
      overflow_bwd    =  position[QUAD_POSITION_W-1] && !position_bwd[QUAD_POSITION_W-1];
   end


   //---------------------------------------------------------
   // 순차 논리 : A·B 입력 동기화
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : input_sync_proc
      if (rst) begin
         a_sync <= '0;
         b_sync <= '0;
      end
      else begin
         a_sync <= {a_sync[ENCODER_SYNC_STAGES-2:0], encoder_a};
         b_sync <= {b_sync[ENCODER_SYNC_STAGES-2:0], encoder_b};
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : 다음 클럭에 비교할 위상
   // 위상이 바뀐 클럭에만 새 위상을 받아들인다 (두 비트 변화도 받아들임).
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : phase_proc
      if (rst) begin
         phase <= PHASE_00;
      end
      else if (moved) begin
         phase <= phase_now;
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : 시간 초과 계수
   // 리셋이나 이동이 있으면 0. 구동 중이면 1씩 늘고 시간 초과 값(TIMEOUT_LAST)에서 멈춘다.
   // 구동을 멈추면 0.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : timeout_count_proc
      if (rst || moved) begin
         timeout_count <= '0;
      end
      else if (driving) begin
         if (!timeout_reached) begin
            timeout_count <= timeout_count + 1'b1;
         end
      end
      else begin
         timeout_count <= '0;
      end
   end

   //---------------------------------------------------------
   // 출력 처리 : 방향
   // 한 비트 변화에서만 방향을 바꾼다 (두 비트 변화에서는 그대로).
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : direction_proc
      if (rst) begin
         direction <= 1'b0;
      end
      else if (moved) begin
         if (valid_forward) begin
            direction <= 1'b0;
         end
         else if (valid_backward) begin
            direction <= 1'b1;
         end
      end
   end

   //---------------------------------------------------------
   // 출력 처리 : 위치
   // 우선순위 rst → 위치 쓰기 → 정방향 +1 → 역방향 −1
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : position_proc
      if (rst) begin
         position <= '0;
      end
      else if (position_wr_en) begin
         position <= position_wr_value;
      end
      else if (moved && valid_forward) begin
         position <= position_fwd;
      end
      else if (moved && valid_backward) begin
         position <= position_bwd;
      end
   end

   //---------------------------------------------------------
   // 출력 처리 : 오류 세 개와 잘못된 전이 수
   // clear를 먼저 적용하고 새 오류를 나중에 적용한다 (같은 클럭이면 새 오류가 남음).
   //   이동 : 한 비트 변화면 넘침 검사, 두 비트 변화면 잘못된 전이 오류와 전이 수 +1
   //   이동 없음 : 구동 중 시간 초과면 시간 초과 오류
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : fault_proc
      if (rst) begin
         illegal_transition_fault <= 1'b0;
         illegal_transition_count <= '0;
         timeout_fault            <= 1'b0;
         overflow_fault           <= 1'b0;
      end
      else begin
         if (clear) begin
            illegal_transition_fault <= 1'b0;
            timeout_fault            <= 1'b0;
            overflow_fault           <= 1'b0;
         end
         if (moved) begin
            if (valid_forward) begin
               if (overflow_fwd) begin
                  overflow_fault <= 1'b1;
               end
            end
            else if (valid_backward) begin
               if (overflow_bwd) begin
                  overflow_fault <= 1'b1;
               end
            end
            else begin
               illegal_transition_fault <= 1'b1;
               if (illegal_transition_count != COUNT_MAX) begin
                  illegal_transition_count <= illegal_transition_count + 1'b1;
               end
            end
         end
         else if (driving && timeout_reached) begin
            timeout_fault <= 1'b1;
         end
      end
   end

endmodule : encoder_quadrature
