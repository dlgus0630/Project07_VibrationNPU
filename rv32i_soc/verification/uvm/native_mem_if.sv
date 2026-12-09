//------------------------------------------------------------
// native_mem_if : 요청·응답 메모리 포트 interface (UVM 검증용)
//------------------------------------------------------------
// 영역 : RV32I SoC UVM 검증 (rv32i_soc/verification/uvm)
// 신호 : rv32_sync_bram의 요청·응답 포트와 같다.
// 감시 : SVA 두 개 (리셋 중 제외, 매 상승 에지)
//        요청 유효인데 받지 않으면 다음 클럭에도 요청 유효이고 주소·데이터·strobe가 그대로다.
//        응답 유효인데 받지 않으면 다음 클럭에도 응답 유효이고 데이터·오류가 그대로다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
interface native_mem_if (input logic clk);   // 클럭 (TB)

   //---------------------------------------------------------
   // 버스 신호
   //---------------------------------------------------------
   logic        reset;        // 동기 리셋 (active high : '1' = 리셋, TB가 구동)
   logic        req_valid;    // 요청 유효
   logic        req_ready;    // 요청 받음
   logic        resp_valid;   // 응답 유효
   logic        resp_ready;   // 응답 받음
   logic        resp_error;   // 정렬 오류 또는 범위 밖
   logic [31:0] req_addr;     // 바이트 주소
   logic [31:0] req_wdata;    // 쓰기 데이터
   logic [31:0] resp_rdata;   // 읽은 데이터
   logic [3:0]  req_wstrb;    // 바이트 쓰기 허가 (0이면 읽기)


   //---------------------------------------------------------
   // SVA : 받지 않은 요청·응답은 그대로 유지한다.
   //---------------------------------------------------------
   assert property (@(posedge clk) disable iff (reset)
      req_valid && !req_ready |=> req_valid && $stable({req_addr, req_wdata, req_wstrb}))
   else $fatal(1, "Native memory request changed under backpressure");

   assert property (@(posedge clk) disable iff (reset)
      resp_valid && !resp_ready |=> resp_valid && $stable({resp_rdata, resp_error}))
   else $fatal(1, "Native memory response changed under backpressure");
endinterface
