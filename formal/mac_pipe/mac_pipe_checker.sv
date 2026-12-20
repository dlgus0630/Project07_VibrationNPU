//------------------------------------------------------------
// mac_pipe_checker : mac_pipe에 bind로 붙이는 형식 검증 검사 모듈
//------------------------------------------------------------
// 영역 : v2 0-2 흐름 시험 형식 검증 (formal/mac_pipe)
// 목적 : 작업자 RTL rtl/core/mac_pipe.sv를 고치지 않고 밖에서 붙여, 모든 입력 순서와 모든 a·b 값에서
//        아래 성질이 언제나 맞는지 증명한다 (sby, smtbmc k-귀납). 붙이는 문장은 mac_pipe_bind.sv에 있다.
// 지연 : LATENCY = MUL_STAGES + 2. 클럭 c에 in_valid '1'로 들어온 입력의 결과는 클럭 c + LATENCY의
//        acc_out·acc_valid로 보인다 (설계 문서 3.4 타이밍 표의 c0 → c3).
// 가정 : A1 시작 상태에서 rst '1' (첫 상승 에지가 리셋 에지). 그 뒤 rst와 모든 입력은 증명기가 클럭마다 자유롭게 고른다.
// 속성 : P1 acc_valid 시점 : 클럭 c - LATENCY의 in_valid가 '1'이고, 그 클럭부터 c - 1까지 rst '1'이 없었을 때만 '1'
//        P2 acc_out 값     : acc_valid '1'인 클럭에서
//                            그 입력의 clear '1' → 그 입력의 a × b (26비트로 부호 확장)
//                            그 입력의 clear '0' → 앞 클럭 acc_out + 그 입력의 a × b (26비트 되돌아감, 포화 없음)
//        P3 acc_out 유지   : acc_valid '0'이고 앞 클럭이 리셋이 아니면 앞 클럭 값 그대로
// cover : C1 clear로 새로 시작한 결과, C2 두 클럭 연속 결과 중 누산한 결과, C3 파이프라인 안의 입력을 리셋이 지움 (TB TC9)
//         C4 결과가 나온 다음 클럭에 결과가 없음 (P3이 유지할 결과가 있는 채로 P3의 전제가 일어남)
// 리셋 : 리셋 직후 acc_out 값은 보지 않는다 (D6). P2는 앞 클럭 acc_out에 대한 식이라,
//        데이터 경로를 리셋하는 설계와 리셋하지 않는 설계 모두에 맞다.
// 형식 검증 전용. 파일 내용 전체가 `ifdef FORMAL 안에 있어 합성·시뮬레이션에서는 빠진다.
//------------------------------------------------------------
`ifdef FORMAL

`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트 : 모두 입력 (검사 모듈은 설계에 값을 내보내지 않는다)
//------------------------------------------------------------
module mac_pipe_checker #(
   parameter int unsigned MUL_STAGES = 1    // 곱 레지스터 수 (1 ~ 3), mac_pipe의 값을 그대로 받는다
) (
   input  logic               clk,          // 클럭
   input  logic               rst,          // 동기 리셋 (active high)
   input  logic               in_valid,     // '1' = 이번 클럭의 a_in·b_in이 유효
   input  logic               clear,        // in_valid와 함께 '1'이면 이번 곱으로 누산을 새로 시작
   input  logic signed [7:0]  a_in,         // 곱할 값 A
   input  logic signed [7:0]  b_in,         // 곱할 값 B
   input  logic signed [25:0] acc_out,      // 누산 값
   input  logic               acc_valid     // '1' = 이번 클럭에 acc_out이 바뀌었음
);

   //---------------------------------------------------------
   // 상수
   //---------------------------------------------------------
   // LATENCY : 입력에서 acc_out·acc_valid까지의 클럭 수 (입력 레지스터 1 + 곱 레지스터 MUL_STAGES + 누산 레지스터 1)
   localparam int unsigned LATENCY = MUL_STAGES + 2;


   //---------------------------------------------------------
   // 리셋 가정 (A1)
   // 시작값은 initial로 준다 (형식 검증 구역이라 허용, R11). initial이 쓰는 변수는 always_ff가 아니라 always로 쓴다.
   // 주석 줄을 낱말 "verilator"로 시작하지 않는다 (BADVLTPRAGMA).
   //---------------------------------------------------------
   logic reset_seen;   // '1' = 리셋 중 상승 에지를 받음 (그 뒤 mac_pipe의 제어 레지스터 값이 정해짐)

   initial reset_seen = 1'b0;

   always @(posedge clk) begin : reset_seen_proc
      if (rst) begin
         reset_seen <= 1'b1;
      end
   end

   // 리셋 에지를 받기 전에는 rst '1'. 그 뒤에는 rst를 언제 걸어도 된다 (리셋 우선도 함께 증명된다).
   always_comb begin : reset_assume_proc
      if (!reset_seen) begin
         assume (rst == 1'b1);
      end
   end


   //---------------------------------------------------------
   // 기대 acc_valid 줄 (P1)
   // valid_line[0]은 앞 상승 에지에 받은 in_valid, valid_line[k]는 k + 1 에지 전에 받은 in_valid다.
   // rst '1'인 에지에서 모두 0이 되므로, 줄을 지나는 동안 리셋이 있었던 입력은 지워진다.
   // valid_line[LATENCY-1]이 이번 클럭의 기대 acc_valid다.
   //---------------------------------------------------------
   logic [LATENCY-1:0] valid_line;

   always_ff @(posedge clk) begin : valid_line_proc
      if (rst) begin
         valid_line <= '0;
      end
      else begin
         valid_line <= {valid_line[LATENCY-2:0], in_valid};
      end
   end


   //---------------------------------------------------------
   // 입력 기록 줄 (P2)
   // clear_line[k], a_line[k], b_line[k]는 k + 1 에지 전에 받은 clear, a_in, b_in이다. 리셋하지 않는다.
   // [LATENCY-1]이 지금 결과로 나오는 입력이다. 반복 횟수 LATENCY - 1은 상수다 (R22).
   //---------------------------------------------------------
   logic               clear_line [LATENCY];
   logic signed [7:0]  a_line     [LATENCY];
   logic signed [7:0]  b_line     [LATENCY];

   always_ff @(posedge clk) begin : input_line_proc
      clear_line[0] <= clear;
      a_line[0]     <= a_in;
      b_line[0]     <= b_in;
      for (int i = 1; i < LATENCY; i++) begin
         clear_line[i] <= clear_line[i-1];
         a_line[i]     <= a_line[i-1];
         b_line[i]     <= b_line[i-1];
      end
   end


   //---------------------------------------------------------
   // 앞 클럭 acc_out (P2, P3)
   // 상승 에지의 assert는 그 에지에서 바뀌기 전 값(이번 클럭 값)을 본다. acc_last는 앞 클럭 값이다.
   //---------------------------------------------------------
   logic signed [25:0] acc_last;

   always_ff @(posedge clk) begin : acc_last_proc
      acc_last <= acc_out;
   end


   //---------------------------------------------------------
   // 기대 acc_out (P2)
   // product_then : 두 signed 8비트의 곱. 대입 대상이 signed 16비트라 signed 곱셈이다 (R15).
   // product_ext  : 크기 캐스트는 signed를 유지하므로 26비트로 부호 확장된다 (R15).
   // acc_expected : 26비트 signed 덧셈, 넘치면 되돌아간다 (7절 M4).
   //---------------------------------------------------------
   logic signed [15:0] product_then;
   logic signed [25:0] product_ext;
   logic signed [25:0] acc_expected;

   always_comb begin : acc_expected_proc
      product_then = a_line[LATENCY-1] * b_line[LATENCY-1];
      product_ext  = 26'(product_then);
      if (clear_line[LATENCY-1]) begin
         acc_expected = product_ext;
      end
      else begin
         acc_expected = acc_last + product_ext;
      end
   end


   //---------------------------------------------------------
   // P1 ~ P3 : 리셋 에지를 받은 뒤 클럭마다 본다
   // $past(rst)는 앞 클럭의 rst다. 리셋 에지 뒤 첫 클럭은 P3에서 빼므로, 데이터 경로를 리셋하는 설계도 맞다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : p1_p3_proc
      if (reset_seen) begin
         // P1 : acc_valid 시점
         assert (acc_valid == valid_line[LATENCY-1]);
         // P2 : 결과가 나오는 클럭의 acc_out 값
         if (valid_line[LATENCY-1]) begin
            assert (acc_out == acc_expected);
         end
         // P3 : 결과가 없는 클럭에는 acc_out 유지
         if (!valid_line[LATENCY-1] && !$past(rst)) begin
            assert (acc_out == acc_last);
         end
      end
   end


   //---------------------------------------------------------
   // cover : 속성이 헛돌지 않는지 (도달 확인, cover 모드에서 본다)
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : cover_proc
      if (reset_seen) begin
         // C1 : clear로 새로 시작한 결과
         cover (acc_valid && clear_line[LATENCY-1]);
         // C2 : 두 클럭 연속 결과이고 둘째는 누산 (TB TC5·TC6처럼 연속 입력)
         cover (acc_valid && !clear_line[LATENCY-1] && $past(acc_valid));
         // C3 : 파이프라인 안에 입력이 있는 클럭에 rst '1' (TB TC9의 리셋 우선)
         cover (rst && valid_line != '0);
         // C4 : 앞 클럭에 결과가 나왔고 이번 클럭에는 결과가 없음, 앞 클럭은 리셋이 아님 (P3의 전제)
         //      P1이 acc_valid와 valid_line[LATENCY-1]이 같다고 증명하므로, 이번 클럭은 P3이 acc_out 유지를 보는 클럭이다.
         //      결과 뒤 acc_valid가 내려가지 않는 설계면 닿지 않는다.
         cover (!acc_valid && $past(acc_valid) && !$past(rst));
      end
   end

endmodule : mac_pipe_checker

`endif
