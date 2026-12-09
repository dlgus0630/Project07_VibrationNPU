//------------------------------------------------------------
// divider_pkg : 한 클럭에 몫 한 비트를 구하는 부호 없는 나눗셈기의 폭
//------------------------------------------------------------
// 근거 : reference/verilog_2026-09/rtl/unsigned_divider.v
//------------------------------------------------------------
`timescale 1ns/1ps
package divider_pkg;
   localparam int unsigned DIVIDER_DEFAULT_WIDTH = 32;   // 피제수·제수·몫 폭 (Verilog 참조 기본값)
   localparam int unsigned DIVIDER_COUNT_W       = 6;    // 몫 비트 번호 폭 (Verilog 참조와 같음, WIDTH 64까지)
endpackage : divider_pkg
