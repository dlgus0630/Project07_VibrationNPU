//------------------------------------------------------------
// rv32_machine_timer : 하트 하나용 mtime·mtimecmp 타이머
//------------------------------------------------------------
// 영역 : RV32I SoC machine 확장 (rv32i_soc/rtl/machine)
// 동작 : mtime은 tick마다 1 오른다. timer_irq = (mtime ≥ mtimecmp) 수준 신호다.
//        요청·응답은 rv32_sync_bram과 같은 규약이다. 응답이 나가 있는 동안(resp_valid) 새 요청을 받지 않고,
//        받은 다음 클럭에 resp_valid를 낸다. 쓰기 응답의 데이터는 0, 없는 주소는 resp_error다.
//        주소 : mtimecmp 0x0200_4000(아래)·0x0200_4004(위), mtime 0x0200_bff8(아래)·0x0200_bffc(위)
//        쓰기는 바이트 strobe로 고른 바이트만 바꾼다. mtime 쓰기는 같은 클럭의 tick보다 우선한다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_machine_timer (
   // 입력 신호
   input  logic        clk,          // 클럭
   input  logic        reset,        // 동기 리셋 (active high : '1' = 리셋)
   input  logic        tick,         // mtime 증가 (한 클럭 '1')

   // 요청 채널
   input  logic        req_valid,    // 요청 유효
   output logic        req_ready,    // 요청 받음
   input  logic [31:0] req_addr,     // 바이트 주소
   input  logic [31:0] req_wdata,    // 쓰기 데이터
   input  logic [3:0]  req_wstrb,    // 바이트 쓰기 허가 (0이면 읽기)
   // 응답 채널
   output logic        resp_valid,   // 응답 유효
   input  logic        resp_ready,   // 응답 받음
   output logic [31:0] resp_rdata,   // 읽은 데이터
   output logic        resp_error,   // 없는 주소

   // 출력 신호
   output logic        timer_irq     // 타이머 인터럽트 (mtime ≥ mtimecmp)
);

   //---------------------------------------------------------
   // 내부 상수 : 레지스터 주소
   //---------------------------------------------------------
   localparam logic [31:0] COMPARE_LOW  = 32'h0200_4000;
   localparam logic [31:0] COMPARE_HIGH = 32'h0200_4004;
   localparam logic [31:0] TIME_LOW     = 32'h0200_bff8;
   localparam logic [31:0] TIME_HIGH    = 32'h0200_bffc;

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [63:0] mtime;            // 현재 시각
   logic [63:0] mtimecmp;         // 비교 값 (리셋 값 모두 '1' : 인터럽트 없음)
   logic accepted;                // 이번 클럭에 요청을 받음
   logic address_match;           // 레지스터 주소와 맞음
   logic write_request;           // strobe가 하나라도 켜진 쓰기
   logic [31:0] selected_word;    // 주소가 고른 레지스터 32비트
   logic [31:0] merged_word;      // selected_word에 쓰기 바이트를 덮은 값

   assign timer_irq = mtime >= mtimecmp;
   assign req_ready = !reset && !resp_valid;
   assign accepted = req_valid && req_ready;
   assign write_request = req_wstrb != 0;

   //---------------------------------------------------------
   // 조합 논리 : 주소 해독과 바이트 쓰기 합치기
   //---------------------------------------------------------
   always_comb begin : register_select_comb
      address_match = 1;
      case (req_addr)
         COMPARE_LOW:  selected_word = mtimecmp[31:0];
         COMPARE_HIGH: selected_word = mtimecmp[63:32];
         TIME_LOW:     selected_word = mtime[31:0];
         TIME_HIGH:    selected_word = mtime[63:32];
         default: begin
            address_match = 0;
            selected_word = '0;
         end
      endcase
      merged_word = selected_word;
      for (int lane = 0; lane < 4; lane++) begin
         if (req_wstrb[lane]) begin
            merged_word[lane*8 +: 8] = req_wdata[lane*8 +: 8];
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : mtime, mtimecmp, 응답
   // mtime 우선순위 : 아래 32비트 쓰기 → 위 32비트 쓰기 → tick 증가
   // 응답 : 요청을 받은 클럭에 저장해 다음 클럭부터 resp_valid, resp_ready로 내린다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : timer_registers_proc
      if (reset) begin
         mtime <= 0;
         mtimecmp <= '1;
         resp_valid <= 0;
         resp_rdata <= 0;
         resp_error <= 0;
      end
      else begin
         if (accepted && write_request && req_addr == TIME_LOW) begin
            mtime <= {mtime[63:32], merged_word};
         end
         else if (accepted && write_request && req_addr == TIME_HIGH) begin
            mtime <= {merged_word, mtime[31:0]};
         end
         else if (tick) begin
            mtime <= mtime + 1'b1;
         end

         if (accepted) begin
            resp_valid <= 1;
            resp_error <= !address_match;
            resp_rdata <= write_request ? 32'b0 : selected_word;
            if (write_request && req_addr == COMPARE_LOW) begin
               mtimecmp[31:0] <= merged_word;
            end
            if (write_request && req_addr == COMPARE_HIGH) begin
               mtimecmp[63:32] <= merged_word;
            end
         end
         else if (resp_ready) begin
            resp_valid <= 0;
         end
      end
   end
endmodule
