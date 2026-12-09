//------------------------------------------------------------
// ppa_wait_gate : core 포트 하나와 rv32_sync_bram 포트 하나 사이의 정해진 대기 넣기
//------------------------------------------------------------
// 영역 : RV32I SoC PPA 비교 실험 (rv32i_soc/experiments/ppa/tb)
// 동작 : 기존 TB와 같은 창 방식이다.
//        요청은 cycle % req_period == 0인 클럭에만 받고, 응답은 cycle % resp_period == 0인 클럭에만 보인다.
//        주기 0이면 창을 쓰지 않는다 (BRAM 그대로).
//        한 번 보인 응답은 core가 받을 때까지 계속 보이므로, 메모리 쪽 규약(응답 유효·내용 유지)을 지킨다.
//        두 core 모두 같은 주기와, 리셋 해제에서 다시 시작하는 같은 cycle 카운터로 이 모듈을 본다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module ppa_wait_gate (
   // 입력 신호
   input  logic clk,              // 클럭
   input  logic reset,            // 동기 리셋 (active high : '1' = 리셋)
   input  int   cycle,            // 리셋 해제 뒤 클럭 수
   input  int   req_period,       // 요청 창 주기 (0이면 창 없음)
   input  int   resp_period,      // 응답 창 주기 (0이면 창 없음)
   // core 쪽
   input  logic cpu_req_valid,    // 요청 유효
   output logic cpu_req_ready,    // 요청 받음
   output logic cpu_resp_valid,   // 응답 유효
   input  logic cpu_resp_ready,   // 응답 받음
   // 메모리 쪽
   output logic ram_req_valid,    // 요청 유효
   input  logic ram_req_ready,    // 요청 받음
   input  logic ram_resp_valid,   // 응답 유효
   output logic ram_resp_ready    // 응답 받음
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic req_window;    // 요청이 오갈 수 있는 클럭
   logic resp_window;   // 응답이 오갈 수 있는 클럭
   logic resp_seen;     // 보인 응답을 core가 아직 받지 않음

   assign req_window = req_period == 0 || cycle % req_period == 0;
   assign resp_window = resp_period == 0 || cycle % resp_period == 0 || resp_seen;
   assign ram_req_valid = cpu_req_valid && req_window;
   assign cpu_req_ready = ram_req_ready && req_window;
   assign cpu_resp_valid = ram_resp_valid && resp_window;
   assign ram_resp_ready = cpu_resp_ready && resp_window;

   //---------------------------------------------------------
   // 순차 논리 : 보인 응답 유지
   // 우선순위 : reset → 응답이 보이는 클럭에 받지 않았으면 '1', 받았으면 '0'
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : hold_visible_response_proc
      if (reset) begin
         resp_seen <= 1'b0;
      end
      else if (cpu_resp_valid) begin
         resp_seen <= !cpu_resp_ready;
      end
   end
endmodule
