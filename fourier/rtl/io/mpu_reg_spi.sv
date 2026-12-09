//------------------------------------------------------------
// mpu_reg_spi : MPU 센서 레지스터 SPI mode 0 엔진
//------------------------------------------------------------
// 영역 : 입출력 (fourier/rtl/io). 기준 구성 코드다.
// 목적 : 센서 레지스터 하나를 읽거나 쓰고, 2바이트를 한 frame으로 이어서 읽는다.
// frame : 16비트 {rd, addr[6:0], data[7:0]}   레지스터 하나 읽기·쓰기
//         24비트 {rd, addr[6:0], 16비트 응답} 2바이트 연속 읽기 (한 번에 같은 시점의 값)
// 동작 : SCLK는 '0'에서 시작하고, 상승 에지에서 MISO를 받고 하강 에지에서 MOSI를 바꾼다 (mode 0).
//        SCLK 반주기는 HALF_DIV클럭이다.
//        start는 busy가 '0'일 때만 받는다. done은 한 클럭이며 그 클럭에 busy '0', cs_n '1'이 된다.
// 기준 : reference/verilog_2026-09/rtl/mpu_reg_spi.v와 포트 동작이 클럭 단위로 같다.
// 구성 : parameter·포트 → 내부 상수 → 내부 신호 → 조합 논리(시작 조건, 반주기 끝) → 순차 논리(전송)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module mpu_reg_spi
   import spi_pkg::*;
#(
   parameter int unsigned CLK_HZ = SPI_DEFAULT_CLK_HZ,   // 클럭 주파수 (Hz)
   parameter int unsigned SPI_HZ = SPI_DEFAULT_HZ        // SCLK 최대 주파수 (Hz)
) (
   // 명령 입력
   input  logic                  clk,        // 클럭
   input  logic                  rst,        // 동기 리셋 (active high : '1' = 리셋)
   input  logic                  start,      // 전송 시작 (busy '0'일 때만 받음)
   input  logic                  rd,         // '1' = 읽기, '0' = 쓰기 (frame 첫 비트)
   input  logic                  read_two,   // '1'이면 24비트 frame으로 2바이트 읽기
   input  logic [SPI_ADDR_W-1:0] addr,       // 센서 레지스터 주소 (7비트)
   input  logic [SPI_BYTE_W-1:0] wdata,      // 쓸 값 (16비트 frame의 마지막 바이트)

   // 결과 출력
   output logic [SPI_BYTE_W-1:0] rdata,      // 읽은 마지막 1바이트 (done 클럭에 저장)
   output logic [SPI_WORD_W-1:0] rdata16,    // 2바이트 읽기 값 (24비트 frame의 done 클럭에 저장)
   output logic                  busy,       // 전송 중
   output logic                  done,       // 전송 끝 (한 클럭 '1')

   // SPI 핀 (센서 연결)
   output logic                  sclk,       // SPI 클럭
   output logic                  mosi,       // 센서로 보내는 데이터
   input  logic                  miso,       // 센서에서 받는 데이터
   output logic                  cs_n        // 칩 선택 (active low)
);

   //---------------------------------------------------------
   // 내부 상수
   //---------------------------------------------------------
   // HALF_DIV : SCLK 반주기 클럭 수 = (CLK_HZ + (2 × SPI_HZ) − 1) / (2 × SPI_HZ), 최소 1
   //            올림으로 계산해 SCLK가 SPI_HZ를 넘지 않는다.
   localparam int unsigned HALF_DIV = spi_half_div(CLK_HZ, SPI_HZ);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [SPI_DIV_W-1:0]   divcnt;           // 반주기 안의 클럭 번호
   logic [SPI_BIT_W-1:0]   bitcnt;           // 아직 보낼 비트 번호 (마지막 비트가 0)
   logic [SPI_FRAME_W-1:0] tx;               // 보낼 frame (MSB부터 bitcnt 위치를 내보냄)
   logic [SPI_FRAME_W-1:0] rx;               // 받은 비트 (상승 에지마다 왼쪽으로 밀어 넣음)
   logic                   transaction_24;   // 2바이트 읽기 frame
   logic                   start_accepted;   // 이번 클럭에 start를 받음
   logic                   half_period_end;  // 반주기의 마지막 클럭


   //---------------------------------------------------------
   // 조합 논리 : 시작 조건과 반주기 끝
   //---------------------------------------------------------
   always_comb begin : frame_proc
      start_accepted  = start && !busy;
      half_period_end = (divcnt == SPI_DIV_W'(HALF_DIV - 1));
   end


   //---------------------------------------------------------
   // 순차 논리 : 전송
   // done은 매 클럭 '0'이 기본이다. 우선순위 rst → start 받음 → busy
   //   start 받음 : cs_n '0', SCLK '0'. 첫 비트(rd)는 첫 상승 에지 전에 MOSI로 내보낸다.
   //                read_two면 24비트 frame, 아니면 16비트 frame을 tx에 싣는다.
   //   busy       : divcnt로 HALF_DIV클럭마다 SCLK를 뒤집는다.
   //                상승 에지 : MISO를 rx에 밀어 넣는다.
   //                하강 에지 : 마지막 비트(bitcnt 0)면 끝낸다 (busy '0', cs_n '1', done '1').
   //                            rdata = rx 아래 8비트, 24비트 frame이면 rdata16 = rx 아래 16비트
   //                            아니면 bitcnt를 줄이고 다음 비트를 MOSI로 내보낸다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : transfer_proc
      done <= 1'b0;
      if (rst) begin
         busy           <= 1'b0;
         sclk           <= 1'b0;
         mosi           <= 1'b0;
         cs_n           <= 1'b1;
         divcnt         <= '0;
         bitcnt         <= '0;
         tx             <= '0;
         rx             <= '0;
         rdata          <= '0;
         rdata16        <= '0;
         transaction_24 <= 1'b0;
      end
      else if (start_accepted) begin
         busy   <= 1'b1;
         cs_n   <= 1'b0;
         sclk   <= 1'b0;
         divcnt <= '0;
         rx     <= '0;
         mosi   <= rd;
         if (read_two) begin
            transaction_24 <= 1'b1;
            bitcnt         <= SPI_BIT_W'(SPI_LONG_BITS - 1);
            tx             <= {rd, addr, {SPI_WORD_W{1'b0}}};
         end
         else begin
            transaction_24 <= 1'b0;
            bitcnt         <= SPI_BIT_W'(SPI_SHORT_BITS - 1);
            tx             <= {{(SPI_FRAME_W - SPI_SHORT_BITS){1'b0}}, rd, addr, wdata};
         end
      end
      else if (busy) begin
         if (half_period_end) begin
            divcnt <= '0;
            if (sclk == 1'b0) begin
               // 상승 에지 : MISO를 받는다
               sclk <= 1'b1;
               rx   <= {rx[SPI_FRAME_W-2:0], miso};
            end
            else begin
               // 하강 에지 : 마지막 비트면 끝내고, 아니면 다음 비트를 내보낸다
               sclk <= 1'b0;
               if (bitcnt == '0) begin
                  busy  <= 1'b0;
                  cs_n  <= 1'b1;
                  done  <= 1'b1;
                  rdata <= rx[SPI_BYTE_W-1:0];
                  if (transaction_24) begin
                     rdata16 <= rx[SPI_WORD_W-1:0];
                  end
               end
               else begin
                  bitcnt <= bitcnt - 1'b1;
                  mosi   <= tx[bitcnt - 1'b1];
               end
            end
         end
         else begin
            divcnt <= divcnt + 1'b1;
         end
      end
   end

endmodule : mpu_reg_spi
