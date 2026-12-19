//------------------------------------------------------------
// r13_counter_checker : r01_counter에 bind로 붙이는 검사 모듈
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R13 : 설계 파일(r01_counter.sv)을 건드리지 않고 밖에서 검사 모듈을 붙이는 bind를
//        증명기(sby)가 받는지 확인한다. 붙이는 문장은 r13_bind.sv에 있다.
// 속성 : R11과 같다. 입력 포트로 받은 r01_counter의 신호를 본다.
//        P1 앞 에지에 rst '1'                → count 0
//        P2 앞 에지에 rst '0', enable '1'     → count = 앞 count + 1 (15 다음 0 포함)
//        P3 앞 에지에 rst '0', enable '0'     → count = 앞 count
//        P4 언제나                           → at_max = (count == 15)
// 형식 검증 전용. 파일 내용 전체가 `ifdef FORMAL 안에 있어 합성·시뮬레이션에서는 빠진다.
//------------------------------------------------------------
`ifdef FORMAL

`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트 : 모두 입력 (검사 모듈은 설계에 값을 내보내지 않는다)
//------------------------------------------------------------
module r13_counter_checker (
   input  logic       clk,       // 클럭
   input  logic       rst,       // 동기 리셋 (active high : '1' = 리셋)
   input  logic       enable,    // 세기 허용
   input  logic [3:0] count,     // r01_counter의 카운터 값
   input  logic       at_max     // r01_counter의 최댓값 표시
);

   //---------------------------------------------------------
   // past_valid : 첫 상승 에지가 지나면 '1'. 그 전에는 $past 값이 없으므로 P1 ~ P3을 보지 않는다.
   // initial은 형식 검증 구역 안에서만 쓴다 (증명기의 시작 상태를 정하는 용도).
   // always_ff가 아니라 always를 쓰는 까닭 : always_ff가 쓰는 변수는 다른 프로세스(여기서는 initial)가
   //   쓰면 안 된다 (IEEE 1800 9.2.2.4). R11과 같은 형식이다.
   //---------------------------------------------------------
   logic past_valid;             // '1' = $past 값을 믿을 수 있음

   initial past_valid = 1'b0;

   always @(posedge clk) begin : past_valid_proc
      past_valid <= 1'b1;
   end

   //---------------------------------------------------------
   // 속성
   // 상승 에지의 assert는 그 에지에서 바뀌기 전 count를 본다. $past(x)는 앞 에지에서 본 x다.
   //---------------------------------------------------------
   // P1 : 앞 에지에 rst '1'이었으면 count 0
   always_ff @(posedge clk) begin : p1_reset_proc
      if (past_valid && $past(rst)) begin
         assert (count == 4'd0);
      end
   end

   // P2 : 앞 에지에 rst '0', enable '1'이었으면 count = 앞 count + 1
   //      비교는 4비트로 하므로 앞 count 15이면 0이 맞다 (4비트 되돌아감 포함)
   always_ff @(posedge clk) begin : p2_count_up_proc
      if (past_valid && !$past(rst) && $past(enable)) begin
         assert (count == $past(count) + 4'd1);
      end
   end

   // P3 : 앞 에지에 rst '0', enable '0'이었으면 count = 앞 count
   always_ff @(posedge clk) begin : p3_hold_proc
      if (past_valid && !$past(rst) && !$past(enable)) begin
         assert (count == $past(count));
      end
   end

   // P4 : at_max는 count가 15일 때만 '1' (조합 속성)
   //      past_valid 뒤에만 본다. 시작 순간(0 ps)에는 count와 at_max가 아직 X라서,
   //      FORMAL을 정의한 xsim이 이 assert를 거짓으로 보고 한 번 경보를 낸다.
   always_comb begin : p4_at_max_proc
      if (past_valid) begin
         assert (at_max == (count == 4'd15));
      end
   end

endmodule : r13_counter_checker

`endif
