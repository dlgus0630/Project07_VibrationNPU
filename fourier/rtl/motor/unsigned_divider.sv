//------------------------------------------------------------
// unsigned_divider : 부호 없는 정수 나눗셈 (한 클럭에 몫 한 비트)
//------------------------------------------------------------
// 영역 : 모터 (fourier/rtl/motor). encoder_speed_hybrid의 주기 역수 계산에 쓴다.
// 목적 : 나눗셈 연산자 없이 시프트와 뺄셈으로 몫을 MSB부터 한 비트씩 구한다.
// 동작 : start는 busy가 '0'일 때만 받고, 그 클럭에 피제수·제수를 저장한다.
//          제수가 0이면 busy 없이 다음 클럭에 done, 몫은 모두 '1'이다.
//          아니면 받은 뒤 WIDTH클럭 동안 busy이고, WIDTH번째 클럭에 몫이 바뀌며 done이 한 클럭 '1'이다.
//        몫은 다음 done까지 유지한다. 처리 중 start는 무시한다.
// 범위 : WIDTH는 2 ~ 64 (몫 비트 번호가 6비트, Verilog 참조와 같음).
// 기준 : reference/verilog_2026-09/rtl/unsigned_divider.v와 포트 동작이 클럭 단위로 같다.
// 구성 : parameter·포트 → 내부 신호 → 조합 논리(이번 클럭의 몫 비트) → 순차 논리(나눗셈 제어)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module unsigned_divider
   import divider_pkg::*;
#(
   parameter int unsigned WIDTH = DIVIDER_DEFAULT_WIDTH   // 피제수·제수·몫 폭 (2 ~ 64)
) (
   // 입력 신호
   input  logic             clk,        // 클럭
   input  logic             rst,        // 동기 리셋 (active high : '1' = 리셋)
   input  logic             start,      // 나눗셈 시작 (busy '0'일 때만 받음)
   input  logic [WIDTH-1:0] dividend,   // 피제수 (start를 받은 클럭에 저장)
   input  logic [WIDTH-1:0] divisor,    // 제수 (start를 받은 클럭에 저장)

   // 출력 신호
   output logic             busy,       // 나눗셈 중
   output logic             done,       // 몫이 바뀐 클럭 (한 클럭 '1')
   output logic [WIDTH-1:0] quotient    // 몫 (다음 done까지 유지)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [WIDTH-1:0]           dividend_shift;      // 아직 내리지 않은 피제수 비트 (MSB부터)
   logic [WIDTH-1:0]           divisor_hold;        // 저장한 제수
   logic [WIDTH-1:0]           quotient_work;       // 지금까지 구한 몫 비트
   logic [WIDTH:0]             remainder;           // 나머지 (WIDTH + 1비트)
   logic [DIVIDER_COUNT_W-1:0] count;               // 이번 클럭에 구하는 몫 비트 번호 (0부터)
   logic [WIDTH:0]             shifted_remainder;   // 나머지에 피제수 다음 비트를 붙인 값
   logic                       subtract;            // 이번 몫 비트 (뺄 수 있으면 '1')
   logic [WIDTH:0]             next_remainder;      // 이번 클럭 뒤 나머지
   logic [WIDTH-1:0]           next_quotient;       // 이번 몫 비트를 붙인 몫
   logic                       start_accepted;      // 이번 클럭에 start를 받음
   logic                       last_bit;            // 마지막 몫 비트를 구하는 클럭


   //---------------------------------------------------------
   // 조합 논리 : 이번 클럭의 몫 비트
   // shifted_remainder = {나머지, 피제수 다음 비트}
   // shifted_remainder ≥ 제수이면 빼고 몫 비트 '1', 아니면 그대로 두고 몫 비트 '0'
   //---------------------------------------------------------
   always_comb begin : step_proc
      shifted_remainder = {remainder[WIDTH-1:0], dividend_shift[WIDTH-1]};
      subtract          = (shifted_remainder >= {1'b0, divisor_hold});
      next_remainder    = subtract ? (shifted_remainder - {1'b0, divisor_hold}) : shifted_remainder;
      next_quotient     = {quotient_work[WIDTH-2:0], subtract};
      start_accepted    = start && !busy;
      last_bit          = (count == DIVIDER_COUNT_W'(WIDTH - 1));
   end


   //---------------------------------------------------------
   // 순차 논리 : 나눗셈 제어와 몫 저장
   // done은 매 클럭 '0'이 기본이다. 우선순위 rst → start 받음 → busy
   //   start 받음 : 제수가 0이면 몫을 모두 '1'(최댓값)로 하고 done '1' (busy 없음)
   //                아니면 피제수·제수를 저장하고 작업 값을 0으로, busy '1'
   //   busy       : 매 클럭 피제수를 한 비트 밀고 나머지·몫 비트를 갱신한다.
   //                마지막 비트(count = WIDTH − 1) 클럭에 몫 저장, busy '0', done '1'
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : divide_proc
      done <= 1'b0;
      if (rst) begin
         busy           <= 1'b0;
         quotient       <= '0;
         dividend_shift <= '0;
         divisor_hold   <= '0;
         quotient_work  <= '0;
         remainder      <= '0;
         count          <= '0;
      end
      else if (start_accepted) begin
         if (divisor == '0) begin
            quotient <= '1;
            done     <= 1'b1;
         end
         else begin
            busy           <= 1'b1;
            dividend_shift <= dividend;
            divisor_hold   <= divisor;
            quotient_work  <= '0;
            remainder      <= '0;
            count          <= '0;
         end
      end
      else if (busy) begin
         dividend_shift <= {dividend_shift[WIDTH-2:0], 1'b0};
         remainder      <= next_remainder;
         quotient_work  <= next_quotient;
         if (last_bit) begin
            quotient <= next_quotient;
            busy     <= 1'b0;
            done     <= 1'b1;
         end
         else begin
            count <= count + 1'b1;
         end
      end
   end

endmodule : unsigned_divider
