//------------------------------------------------------------
// unsigned_divider : 부호 없는 정수 나눗셈, 한 클럭에 몫 한 비트 (나눗셈 연산자 없음)
// 영역 : 모터 (motor). encoder_speed_hybrid의 주기 역수 계산에 쓴다.
// start는 busy가 0일 때만 받고, 그 클럭에 피제수·제수를 저장한다.
//   제수가 0이면 busy 없이 다음 클럭에 done, 몫은 모두 1이다.
//   아니면 받은 뒤 WIDTH클럭 동안 busy이고, WIDTH번째 클럭에 몫이 바뀌며 done이 한 클럭 1이다.
// 몫은 다음 done까지 유지한다. 처리 중 start는 무시한다.
// WIDTH는 2 .. 64 (몫 비트 번호가 6비트, Verilog 참조와 같음).
// 기준 : reference/verilog_2026-09/rtl/unsigned_divider.v와 포트 동작이 클럭 단위로 같다.
// 읽기 : parameter·포트 → 신호 → step_proc(이번 클럭의 나머지·몫 비트) → divide_proc
//------------------------------------------------------------
`timescale 1ns/1ps
module unsigned_divider
    import divider_pkg::*;
#(
    parameter int unsigned WIDTH = DIVIDER_DEFAULT_WIDTH
) (
    input  logic             clk,
    input  logic             rst,
    input  logic             start,
    input  logic [WIDTH-1:0] dividend,
    input  logic [WIDTH-1:0] divisor,
    output logic             busy,
    output logic             done,
    output logic [WIDTH-1:0] quotient
);

    logic [WIDTH-1:0]           dividend_shift;      // 아직 내리지 않은 피제수 비트 (MSB부터)
    logic [WIDTH-1:0]           divisor_hold;
    logic [WIDTH-1:0]           quotient_work;       // 지금까지 구한 몫 비트
    logic [WIDTH:0]             remainder;
    logic [DIVIDER_COUNT_W-1:0] count;               // 이번 클럭에 구하는 몫 비트 번호 (0부터)
    logic [WIDTH:0]             shifted_remainder;   // 나머지에 피제수 다음 비트를 붙인 값
    logic                       subtract;            // 이번 몫 비트
    logic [WIDTH:0]             next_remainder;
    logic [WIDTH-1:0]           next_quotient;
    logic                       start_accepted;
    logic                       last_bit;

    always_comb begin : step_proc
        shifted_remainder = {remainder[WIDTH-1:0], dividend_shift[WIDTH-1]};
        subtract          = (shifted_remainder >= {1'b0, divisor_hold});
        next_remainder    = subtract ? (shifted_remainder - {1'b0, divisor_hold}) : shifted_remainder;
        next_quotient     = {quotient_work[WIDTH-2:0], subtract};
        start_accepted    = start && !busy;
        last_bit          = (count == DIVIDER_COUNT_W'(WIDTH - 1));
    end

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
        end else if (start_accepted) begin
            if (divisor == '0) begin
                quotient <= '1;                  // 0으로 나누면 몫은 최댓값
                done     <= 1'b1;
            end else begin
                busy           <= 1'b1;
                dividend_shift <= dividend;
                divisor_hold   <= divisor;
                quotient_work  <= '0;
                remainder      <= '0;
                count          <= '0;
            end
        end else if (busy) begin
            dividend_shift <= {dividend_shift[WIDTH-2:0], 1'b0};
            remainder      <= next_remainder;
            quotient_work  <= next_quotient;
            if (last_bit) begin
                quotient <= next_quotient;
                busy     <= 1'b0;
                done     <= 1'b1;
            end else begin
                count <= count + 1'b1;
            end
        end
    end

endmodule : unsigned_divider
