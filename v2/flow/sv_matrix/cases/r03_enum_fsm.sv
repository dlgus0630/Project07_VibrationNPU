//------------------------------------------------------------
// r03_enum_fsm : typedef enum 상태로 만든 3상태 FSM
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R03 : 패키지 안 typedef enum(state_t)을 상태 레지스터에 쓸 때 도구마다 같은 회로가 나오는지 확인한다.
//        합성 도구가 상태 인코딩을 바꾸더라도 state_code 출력은 패키지에 적은 값이어야 한다.
//        이 파일에는 R03의 문법과 앞 행(R01, R02)의 문법만 쓴다.
// 동작 : 상승 에지마다 (rst '1'이면 ST_IDLE, 리셋 우선)
//          ST_IDLE : start '1'이면 ST_RUN, 아니면 유지
//          ST_RUN  : stop '1'이면 ST_DONE, 아니면 유지
//          ST_DONE : 다음 클럭에 ST_IDLE
//        state_code : 지금 상태의 값 (ST_IDLE 00, ST_RUN 01, ST_DONE 10)
//        busy       : 지금 상태가 ST_RUN이면 '1'
// 구성 : 포트 → 내부 신호 → 조합 논리(다음 상태) → 순차 논리(상태 레지스터) → 출력 처리(상태 코드, busy)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r03_enum_fsm
   import r03_fsm_pkg::*;
(
   // 입력 신호
   input  logic       clk,          // 클럭
   input  logic       rst,          // 동기 리셋 (active high : '1' = 리셋)
   input  logic       start,        // 시작 ('1' = ST_IDLE에서 ST_RUN으로)
   input  logic       stop,         // 멈춤 ('1' = ST_RUN에서 ST_DONE으로)

   // 출력 신호
   output logic [1:0] state_code,   // 지금 상태의 값 (ST_IDLE 00, ST_RUN 01, ST_DONE 10)
   output logic       busy          // ST_RUN일 때 '1'
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   state_t state;                   // 지금 상태 (상태 레지스터)
   state_t next_state;              // 다음 상승 에지에 state로 옮길 상태


   //---------------------------------------------------------
   // 조합 논리 : 다음 상태
   // ST_IDLE : start '1' → ST_RUN, 아니면 ST_IDLE
   // ST_RUN  : stop '1'  → ST_DONE, 아니면 ST_RUN
   // ST_DONE : ST_IDLE
   // default : 쓰지 않는 값(2'b11)이면 ST_IDLE
   //---------------------------------------------------------
   always_comb begin : next_state_proc
      case (state)
         ST_IDLE : begin
            if (start) begin
               next_state = ST_RUN;
            end
            else begin
               next_state = ST_IDLE;
            end
         end
         ST_RUN : begin
            if (stop) begin
               next_state = ST_DONE;
            end
            else begin
               next_state = ST_RUN;
            end
         end
         ST_DONE : begin
            next_state = ST_IDLE;
         end
         default : begin
            next_state = ST_IDLE;
         end
      endcase
   end


   //---------------------------------------------------------
   // 순차 논리 : 상태 레지스터
   // 리셋 우선. 리셋이면 ST_IDLE, 아니면 상승 에지마다 next_state를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : state_proc
      if (rst) begin
         state <= ST_IDLE;
      end
      else begin
         state <= next_state;
      end
   end


   //---------------------------------------------------------
   // 출력 처리 : 상태 코드와 busy
   // state_code : state의 값 그대로 (enum 값 → 2비트)
   // busy       : state가 ST_RUN이면 '1', 아니면 '0'
   //---------------------------------------------------------
   always_comb begin : output_proc
      state_code = state;
      busy       = (state == ST_RUN);
   end

endmodule : r03_enum_fsm
