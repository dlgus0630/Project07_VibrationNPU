//------------------------------------------------------------
// rv32_fetch : 명령 읽기 단계 (요청 하나씩, 응답을 받은 뒤 다음 요청)
//------------------------------------------------------------
// 영역 : RV32I SoC 파이프라인 (rv32i_soc/rtl/pipeline)
// 동작 : IDLE     요청 없음. stop을 받지 않았고 flush가 없으면 next_pc로 REQUEST
//        REQUEST  req_valid로 request_pc를 낸다. req_ready를 받으면 RESPONSE
//                 목적지가 4의 배수가 아니면 요청을 내지 않고 정렬 오류 item을 낸다.
//        RESPONSE 응답(resp_valid)을 item으로 바로 넘긴다. item_ready로 받으면 다음 주소를 요청한다.
//        flush (redirect 또는 stop) :
//                 BRAM이 이미 본 요청은 끝까지 받아서 버린다(killed). 버린 응답은 item으로 나가지 않는다.
//                 redirect면 next_pc를 redirect_pc로 바꾸고, stop이면 다음 요청을 내지 않는다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_fetch #(
   parameter logic [31:0] RESET_PC = 32'h0000_0000   // 리셋 뒤 첫 명령 주소
) (
   // 입력 신호 : 제어
   input  logic                  clk,                // 클럭
   input  logic                  reset,              // 동기 리셋 (active high : '1' = 리셋)
   input  logic                  redirect,           // 분기·점프·trap으로 주소 바꿈
   input  logic                  stop,               // 더 읽지 않음 (정지)
   input  logic [31:0]           redirect_pc,        // 바꿀 주소

   // 명령 메모리 요청 채널
   output logic                  req_valid,          // 요청 유효
   input  logic                  req_ready,          // 요청 받음
   output logic [31:0]           req_addr,           // 요청 주소
   // 명령 메모리 응답 채널
   input  logic                  resp_valid,         // 응답 유효
   output logic                  resp_ready,         // 응답 받음
   input  logic [31:0]           resp_data,          // 읽은 명령
   input  logic                  resp_error,         // 접근 오류

   // 다음 단계로 넘기는 명령 (item)
   output logic                  item_valid,         // item 유효
   input  logic                  item_ready,         // 다음 단계가 받음
   output logic [31:0]           item_pc,            // 명령 주소
   output logic [31:0]           item_instruction,   // 명령 (오류면 0)
   output logic                  item_fault,         // 정렬 오류 또는 접근 오류
   output rv32_pkg::trap_cause_t item_cause,         // 오류 원인
   output logic                  discarding          // 버리는 응답을 받는 클럭
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // FSM 상태
   //---------------------------------------------------------
   typedef enum logic [1:0] {
      IDLE,       // 요청 없음
      REQUEST,    // 요청을 내는 중
      RESPONSE    // 응답을 기다리는 중
   } state_t;

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   state_t state;
   logic [31:0] next_pc;      // 다음에 요청할 주소
   logic [31:0] request_pc;   // 지금 요청·응답 중인 주소
   logic killed;              // 지금 요청은 flush된 경로라 응답을 버린다
   logic stopped;             // stop을 받음 (리셋까지 유지)
   logic flush;               // redirect 또는 stop
   logic aligned;             // request_pc가 4의 배수

   //---------------------------------------------------------
   // 조합 논리 : 요청·응답·item
   //---------------------------------------------------------
   assign aligned = request_pc[1:0] == 0;
   assign flush = redirect || stop;
   assign req_valid = !reset && state == REQUEST && aligned;
   assign req_addr = request_pc;
   assign resp_ready = !reset && state == RESPONSE && (killed || flush || item_ready);
   assign item_valid = !reset && !killed && !flush &&
                       ((state == RESPONSE && resp_valid) || (state == REQUEST && !aligned));
   assign item_pc = request_pc;
   assign item_fault = !aligned || resp_error;
   assign item_cause = aligned ? CAUSE_FETCH_ACCESS : CAUSE_TARGET_ALIGN;
   assign item_instruction = item_fault ? 32'b0 : resp_data;
   assign discarding = state == RESPONSE && resp_valid && resp_ready && (killed || flush);

   //---------------------------------------------------------
   // 순차 논리 : 읽기 FSM
   // redirect와 stop은 상태와 상관없이 그 클럭에 next_pc·stopped에 반영한다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : fetch_state_proc
      if (reset) begin
         state <= IDLE;
         next_pc <= RESET_PC;
         request_pc <= RESET_PC;
         killed <= 1'b0;
         stopped <= 1'b0;
      end
      else begin
         if (redirect) begin
            next_pc <= redirect_pc;
         end
         if (stop) begin
            stopped <= 1'b1;
         end

         case (state)
            IDLE: begin
               if (!stopped && !flush) begin
                  request_pc <= next_pc;
                  next_pc <= next_pc + 32'd4;
                  killed <= 1'b0;
                  state <= REQUEST;
               end
            end
            REQUEST: begin
               if (flush) begin
                  killed <= 1'b1;
               end
               if (aligned && req_ready) begin
                  state <= RESPONSE;
               end
               // 정렬 오류 item은 다음 단계가 받거나 flush되면 끝난다
               if (!aligned && (flush || item_ready)) begin
                  state <= IDLE;
               end
            end
            RESPONSE: begin
               if (flush) begin
                  killed <= 1'b1;
               end
               // 응답을 받은 클럭 : 계속 읽을 수 있으면 바로 다음 주소를 요청한다
               if (resp_valid && resp_ready) begin
                  if (!flush && !stopped) begin
                     request_pc <= next_pc;
                     next_pc <= next_pc + 32'd4;
                     killed <= 1'b0;
                     state <= REQUEST;
                  end
                  else begin
                     state <= IDLE;
                  end
               end
            end
            default: state <= IDLE;
         endcase
      end
   end
endmodule
