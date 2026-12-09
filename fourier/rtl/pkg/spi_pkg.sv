//------------------------------------------------------------
// spi_pkg : MPU 센서 SPI mode 0 엔진의 frame 구조와 분주 계산
//------------------------------------------------------------
// 근거 : reference/verilog_2026-09/rtl/mpu_reg_spi.v
// frame : 16비트 {rd, addr[6:0], data[7:0]}, 2바이트 읽기 24비트 {rd, addr[6:0], 16비트 응답}
// 주소·데이터·응답 폭은 AXI 레지스터 필드(constants_pkg의 SPI_COMMAND_*, SPI_STATUS_*)와 같은 계약이다.
//------------------------------------------------------------
`timescale 1ns/1ps
package spi_pkg;
   import constants_pkg::*;

   // frame 구조
   localparam int unsigned SPI_ADDR_W     = SPI_COMMAND_ADDR_W;              // 센서 레지스터 주소 7비트
   localparam int unsigned SPI_BYTE_W     = SPI_COMMAND_DATA_W;              // 쓰기·읽기 1바이트
   localparam int unsigned SPI_WORD_W     = SPI_STATUS_DATA_W;               // 2바이트 읽기 16비트
   localparam int unsigned SPI_HEADER_W   = 1 + SPI_ADDR_W;                  // rd + 주소
   localparam int unsigned SPI_SHORT_BITS = SPI_HEADER_W + SPI_BYTE_W;       // 16비트 frame
   localparam int unsigned SPI_LONG_BITS  = SPI_HEADER_W + SPI_WORD_W;       // 24비트 frame
   localparam int unsigned SPI_FRAME_W    = SPI_LONG_BITS;                   // 송수신 shift register 폭
   localparam int unsigned SPI_BIT_W      = $clog2(SPI_FRAME_W);             // 남은 비트 번호 0 .. 23
   localparam int unsigned SPI_DIV_W      = 32;                              // 분주 카운터 폭 (Verilog 참조와 같음)

   // 모듈 parameter 기본값 : Verilog 참조와 같다(V3.1 보드 125 MHz, 센서 1 MHz).
   // 최상위는 실제 PL 클럭 constants_pkg::CLK_HZ를 넘긴다.
   localparam int unsigned SPI_DEFAULT_CLK_HZ = 125_000_000;
   localparam int unsigned SPI_DEFAULT_HZ     = 1_000_000;

   // SCLK 반주기 클럭 수 : ceil(clk_hz / (2 × spi_hz)), 최소 1
   // 올림으로 계산해 SCLK가 spi_hz를 넘지 않게 한다.
   function automatic int unsigned spi_half_div(input int unsigned clk_hz, input int unsigned spi_hz);
      int unsigned calc;
      calc = (clk_hz + 2 * spi_hz - 1) / (2 * spi_hz);
      return (calc < 1) ? 1 : calc;
   endfunction
endpackage : spi_pkg
