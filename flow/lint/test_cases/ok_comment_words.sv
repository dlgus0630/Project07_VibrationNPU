//------------------------------------------------------------
// ok_comment_words : 주석 안의 금지어 (모든 글자 규칙의 예외, 위반 0)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : 주석에만 있는 금지어가 걸리지 않는지 본다. 낱말 verilator도 주석의 맨 앞이 아니면 괜찮다.
// 구성 : 포트 → 출력 처리 (주석 안에 금지어)
//------------------------------------------------------------
`timescale 1ns/1ps

// 한 줄 주석의 금지어 : initial always always_latch unique case priority case unique0 'x 8'hxx #1 #(2)
// interface modport class string real shortreal import "DPI-C" $readmemh $readmemb |-> |=> ##2
// (* use_dsp = "yes" *) RAMB36E1 u_ram (); FDRE u_ff (); xpm_memory_spram `default_nettype none
// $signed(a) $unsigned(b) input logic [7:0] values [4], logic [7:0] mem [8]; assign g = clk & en;
/* 여러 줄 주석의 금지어 : initial unique priority 'x #5 always @(posedge clk)
   logic [7:0] values [4]; (* ASYNC_REG *) BUFG u_buf (); assign c = clk;
   class string real |-> ## $signed( */

module ok_comment_words (
   input  logic a,                // 입력 (initial, 'x, #1 같은 말이 주석에만 있다)
   output logic y                 // a를 그대로 /* unique case, $signed( */
);

   assign y = a;                  // always_latch, interface, xpm_cdc_single u_sync ();

endmodule : ok_comment_words
