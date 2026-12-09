//------------------------------------------------------------
// ppa_sys_top : 구현 비교용 감싸개 (core 하나 + IMEM 16 KiB + DMEM 16 KiB)
//------------------------------------------------------------
// 영역 : RV32I SoC PPA 비교 실험 (rv32i_soc/experiments/ppa/rtl)
// 구성 : "CPU + 지역 메모리"이고 SoC 전체가 아니다.
//        retire trace를 최상위 포트로 내보내 구현 단계가 datapath를 잘라 내지 못하게 한다.
// 선택 : PPA_CORE_M2를 정의하면 rv32_pipeline_core, 아니면 rv32_reference_core
//        바꿔 끼우는 core는 모듈 이름과 포트가 같아야 한다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module ppa_sys_top #(
   parameter int WORDS = 4096,                  // 메모리마다 32비트 워드 수 (16 KiB)
   parameter IMEM_INIT = "ppa_imem_init.mem"    // IMEM 초기값 파일
) (
   // 입력 신호
   input  logic        clk,                 // 클럭
   input  logic        reset,               // 동기 리셋 (active high : '1' = 리셋)
   // 출력 신호 : 상태와 retire trace
   output logic        halted,              // trap으로 멈춤
   output logic        trace_valid,         // 명령 하나 끝남
   output logic        trace_trap,          // 그 명령이 trap
   output logic [31:0] trace_pc,            // 명령 주소
   output logic [31:0] trace_instruction,   // 명령
   output logic [3:0]  trace_cause,         // trap 원인
   output logic [4:0]  trace_rd,            // 쓴 레지스터
   output logic [31:0] trace_rd_value,      // rd에 쓴 값
   output logic [31:0] trace_store_addr,    // store 주소
   output logic [31:0] trace_store_data,    // store 데이터
   output logic [3:0]  trace_store_mask     // store 바이트 마스크
);

   //---------------------------------------------------------
   // 내부 신호 : core ↔ 메모리 요청·응답
   //---------------------------------------------------------
   // 명령 버스 (core ↔ u_imem)
   logic        if_req_valid;
   logic        if_req_ready;
   logic        if_resp_valid;
   logic        if_resp_ready;
   logic        if_resp_error;
   logic [31:0] if_req_addr;
   logic [31:0] if_resp_data;
   // 데이터 버스 (core ↔ u_dmem)
   logic        data_req_valid;
   logic        data_req_ready;
   logic        data_resp_valid;
   logic        data_resp_ready;
   logic        data_resp_error;
   logic [31:0] data_req_addr;
   logic [31:0] data_req_wdata;
   logic [31:0] data_resp_data;
   logic [3:0]  data_req_wstrb;

   //---------------------------------------------------------
   // core (PPA_CORE_M2로 고른다)
   //---------------------------------------------------------
`ifdef PPA_CORE_M2
   rv32_pipeline_core u_core (
`else
   rv32_reference_core u_core (
`endif
      .clk               (clk),
      .reset             (reset),
      .if_req_valid      (if_req_valid),
      .if_req_ready      (if_req_ready),
      .if_req_addr       (if_req_addr),
      .if_resp_valid     (if_resp_valid),
      .if_resp_ready     (if_resp_ready),
      .if_resp_data      (if_resp_data),
      .if_resp_error     (if_resp_error),
      .data_req_valid    (data_req_valid),
      .data_req_ready    (data_req_ready),
      .data_req_addr     (data_req_addr),
      .data_req_wdata    (data_req_wdata),
      .data_req_wstrb    (data_req_wstrb),
      .data_resp_valid   (data_resp_valid),
      .data_resp_ready   (data_resp_ready),
      .data_resp_data    (data_resp_data),
      .data_resp_error   (data_resp_error),
      .halted            (halted),
      .trace_valid       (trace_valid),
      .trace_trap        (trace_trap),
      .trace_pc          (trace_pc),
      .trace_instruction (trace_instruction),
      .trace_cause       (trace_cause),
      .trace_rd          (trace_rd),
      .trace_rd_value    (trace_rd_value),
      .trace_store_addr  (trace_store_addr),
      .trace_store_data  (trace_store_data),
      .trace_store_mask  (trace_store_mask)
   );

   //---------------------------------------------------------
   // 메모리
   //---------------------------------------------------------
   // u_imem : 명령 메모리, 주소 0, 읽기만
   rv32_sync_bram #(
      .WORDS        (WORDS),
      .BASE_ADDRESS (32'h0000_0000),
      .INIT_FILE    (IMEM_INIT)
   ) u_imem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (if_req_valid),
      .req_ready  (if_req_ready),
      .req_addr   (if_req_addr),
      .req_wdata  (32'b0),
      .req_wstrb  (4'b0),
      .resp_valid (if_resp_valid),
      .resp_ready (if_resp_ready),
      .resp_rdata (if_resp_data),
      .resp_error (if_resp_error)
   );

   // u_dmem : 데이터 메모리, 주소 0x1000_0000
   rv32_sync_bram #(
      .WORDS        (WORDS),
      .BASE_ADDRESS (32'h1000_0000)
   ) u_dmem (
      .clk        (clk),
      .reset      (reset),
      .req_valid  (data_req_valid),
      .req_ready  (data_req_ready),
      .req_addr   (data_req_addr),
      .req_wdata  (data_req_wdata),
      .req_wstrb  (data_req_wstrb),
      .resp_valid (data_resp_valid),
      .resp_ready (data_resp_ready),
      .resp_rdata (data_resp_data),
      .resp_error (data_resp_error)
   );
endmodule
