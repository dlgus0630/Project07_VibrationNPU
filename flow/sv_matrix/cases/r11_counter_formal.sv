//------------------------------------------------------------
// r11_counter_formal : enable로 세는 4비트 카운터와 형식 검증 속성
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R11 : `ifdef FORMAL 구역 안의 즉시 assert와 $past를 증명기(sby)가 받는지 확인한다.
//        카운터 부분은 r01_counter.sv와 같다 (모듈 이름만 다름). 다른 열은 FORMAL 없이 돌리므로 R01과 같은 회로다.
// 동작 : 상승 에지마다
//          rst '1'          → count = 0 (리셋 우선)
//          아니고 enable '1' → count + 1 (15 다음은 0으로 돌아감)
//          둘 다 '0'         → count 유지
//        at_max : count 레지스터가 15이면 '1' (조합 출력, count와 같은 클럭에 바뀜)
// 속성 : P1 앞 에지에 rst '1'                → count 0
//        P2 앞 에지에 rst '0', enable '1'     → count = 앞 count + 1 (15 다음 0 포함)
//        P3 앞 에지에 rst '0', enable '0'     → count = 앞 count
//        P4 언제나                           → at_max = (count == 15)
// 구성 : 포트 → 내부 신호 → 조합 논리(다음 값, 최댓값 표시) → 출력 처리(카운터 레지스터) → 형식 검증 구역
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module r11_counter_formal (
   // 입력 신호
   input  logic       clk,       // 클럭
   input  logic       rst,       // 동기 리셋 (active high : '1' = 리셋)
   input  logic       enable,    // 세기 허용 ('1' = 상승 에지마다 1 증가)

   // 출력 신호
   output logic [3:0] count,     // 카운터 값 0 ~ 15
   output logic       at_max     // count가 15일 때 '1' (조합 출력)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [3:0] next_count;       // 다음 상승 에지에 count로 옮길 값


   //---------------------------------------------------------
   // 조합 논리 : 다음 값
   // enable '1' : count + 1, 4비트 넘침은 버린다 (4'd15 + 4'd1 → 4'd0)
   // enable '0' : count 그대로
   //---------------------------------------------------------
   always_comb begin : next_count_proc
      if (enable) begin
         next_count = count + 4'd1;
      end
      else begin
         next_count = count;
      end
   end

   //---------------------------------------------------------
   // 조합 논리 : 최댓값 표시
   // at_max : count 레지스터가 4'd15이면 '1', 아니면 '0'
   //---------------------------------------------------------
   always_comb begin : at_max_proc
      at_max = (count == 4'd15);
   end


   //---------------------------------------------------------
   // 출력 처리 : 카운터 레지스터
   // 리셋 우선. 리셋이면 0, 아니면 상승 에지마다 next_count를 옮긴다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : count_proc
      if (rst) begin
         count <= 4'd0;
      end
      else begin
         count <= next_count;
      end
   end


   //---------------------------------------------------------
   // 형식 검증 구역
   // 형식 검증 전용. 합성·시뮬레이션에서는 FORMAL이 정의되지 않아 빠진다.
   // 증명기는 read_slang -D FORMAL로 읽어 이 구역을 넣는다.
   // 상승 에지의 assert는 그 에지에서 바뀌기 전 count를 본다. 그 count는 앞 에지에서 정해진 값이다.
   // $past(x)는 앞 에지에서 본 x다.
   //---------------------------------------------------------
`ifdef FORMAL

   // past_valid : 첫 상승 에지가 지나면 '1'. 그 전에는 $past 값이 없으므로 P1 ~ P3을 보지 않는다.
   // initial은 이 구역 안에서만 쓴다 (증명기의 시작 상태를 정하는 용도). 합성하는 RTL에는 initial을 쓰지 않는다.
   // always_ff가 아니라 always를 쓰는 까닭 : always_ff가 쓰는 변수는 다른 프로세스(여기서는 initial)가 쓰면 안 된다
   //   (IEEE 1800 9.2.2.4). always_ff로 쓰면 FORMAL을 정의했을 때 xelab은 VRFC 10-3818 오류를 내고
   //   린트에서도 MULTIDRIVEN 경고가 난다.
   // 주석 줄을 낱말 "verilator"로 시작하지 않는다 : Verilator가 지시 주석으로 읽어 BADVLTPRAGMA 오류를 낸다.
   logic past_valid;             // '1' = $past 값을 믿을 수 있음

   initial past_valid = 1'b0;

   always @(posedge clk) begin : past_valid_proc
      past_valid <= 1'b1;
   end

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

`endif

endmodule : r11_counter_formal
