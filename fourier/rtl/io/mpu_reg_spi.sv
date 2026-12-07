//------------------------------------------------------------
// mpu_reg_spi : MPU 센서 레지스터 SPI mode 0 엔진
// 영역 : 입출력 (io). 기준 구성 코드다.
// 16비트 frame : 레지스터 하나 읽기·쓰기. 24비트 frame : 2바이트 연속 읽기(한 번에 같은 시점의 값)
// SCLK는 0에서 시작하고, 상승 에지에서 MISO를 받고 하강 에지에서 MOSI를 바꾼다.
// start는 busy가 0일 때만 받는다. done은 한 클럭이며 그 클럭에 busy가 0, cs_n이 1이 된다.
// 기준 : reference/verilog_2026-09/rtl/mpu_reg_spi.v와 포트 동작이 클럭 단위로 같다.
// 읽기 : parameter·포트 → 신호 → frame_proc(시작 조건, 반주기 신호) → transfer_proc
//------------------------------------------------------------
`timescale 1ns/1ps
module mpu_reg_spi
    import spi_pkg::*;
#(
    parameter int unsigned CLK_HZ = SPI_DEFAULT_CLK_HZ,
    parameter int unsigned SPI_HZ = SPI_DEFAULT_HZ
) (
    input  logic                  clk,
    input  logic                  rst,
    input  logic                  start,
    input  logic                  rd,
    input  logic                  read_two,
    input  logic [SPI_ADDR_W-1:0] addr,
    input  logic [SPI_BYTE_W-1:0] wdata,
    output logic [SPI_BYTE_W-1:0] rdata,
    output logic [SPI_WORD_W-1:0] rdata16,
    output logic                  busy,
    output logic                  done,
    output logic                  sclk,
    output logic                  mosi,
    input  logic                  miso,
    output logic                  cs_n
);

    localparam int unsigned HALF_DIV = spi_half_div(CLK_HZ, SPI_HZ);

    logic [SPI_DIV_W-1:0]   divcnt;           // 반주기 안의 클럭 번호
    logic [SPI_BIT_W-1:0]   bitcnt;           // 아직 보낼 비트 번호 (마지막 비트가 0)
    logic [SPI_FRAME_W-1:0] tx;
    logic [SPI_FRAME_W-1:0] rx;
    logic                   transaction_24;   // 2바이트 읽기 frame
    logic                   start_accepted;
    logic                   half_period_end;

    always_comb begin : frame_proc
        start_accepted  = start && !busy;
        half_period_end = (divcnt == SPI_DIV_W'(HALF_DIV - 1));
    end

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
        end else if (start_accepted) begin
            busy   <= 1'b1;
            cs_n   <= 1'b0;
            sclk   <= 1'b0;
            divcnt <= '0;
            rx     <= '0;
            mosi   <= rd;                   // 첫 비트는 첫 상승 에지 전에 내보낸다
            if (read_two) begin
                transaction_24 <= 1'b1;
                bitcnt         <= SPI_BIT_W'(SPI_LONG_BITS - 1);
                tx             <= {rd, addr, {SPI_WORD_W{1'b0}}};
            end else begin
                transaction_24 <= 1'b0;
                bitcnt         <= SPI_BIT_W'(SPI_SHORT_BITS - 1);
                tx             <= {{(SPI_FRAME_W - SPI_SHORT_BITS){1'b0}}, rd, addr, wdata};
            end
        end else if (busy) begin
            if (half_period_end) begin
                divcnt <= '0;
                if (sclk == 1'b0) begin
                    // 상승 에지 : MISO를 받는다
                    sclk <= 1'b1;
                    rx   <= {rx[SPI_FRAME_W-2:0], miso};
                end else begin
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
                    end else begin
                        bitcnt <= bitcnt - 1'b1;
                        mosi   <= tx[bitcnt - 1'b1];
                    end
                end
            end else begin
                divcnt <= divcnt + 1'b1;
            end
        end
    end

endmodule : mpu_reg_spi
