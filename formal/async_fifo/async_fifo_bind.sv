//------------------------------------------------------------
// async_fifo_bind : async_fifo에 async_fifo_checker를 붙이는 bind 문
//------------------------------------------------------------
// 영역 : v2 0-2 흐름 시험 형식 검증 (v2/flow/formal/async_fifo)
// 목적 : v2/rtl/common/async_fifo.sv를 고치지 않고, async_fifo의 모든 인스턴스 안에 검사 모듈 u_checker를 넣는다 (R13 방식).
// 연결 : 왼쪽 = async_fifo_checker 포트·parameter, 오른쪽 = async_fifo 안의 이름
//        parameter는 async_fifo의 값을 그대로 넘긴다 (증명은 sby에서 ADDR_W를 줄여 읽는다).
//        wr_ptr_gray·rd_ptr_gray는 포트가 아니라 async_fifo 안의 레지스터 이름이다 (설계 문서 4.2).
// 형식 검증 전용. 파일 내용 전체가 `ifdef FORMAL 안에 있어 합성·시뮬레이션에서는 빠진다.
//------------------------------------------------------------
`ifdef FORMAL

bind async_fifo async_fifo_checker #(
   .DATA_W (DATA_W),
   .ADDR_W (ADDR_W)
) u_checker (
   .wr_clk      (wr_clk),
   .wr_rst      (wr_rst),
   .wr_en       (wr_en),
   .wr_data     (wr_data),
   .wr_full     (wr_full),
   .rd_clk      (rd_clk),
   .rd_rst      (rd_rst),
   .rd_en       (rd_en),
   .rd_data     (rd_data),
   .rd_empty    (rd_empty),
   .wr_ptr_gray (wr_ptr_gray),
   .rd_ptr_gray (rd_ptr_gray)
);

`endif
