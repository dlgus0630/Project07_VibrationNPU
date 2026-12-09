//------------------------------------------------------------
// rv32_sync_bram : 요청·응답 포트 하나짜리 동기 BRAM
//------------------------------------------------------------
// 영역 : RV32I SoC 메모리 (rv32i_soc/rtl/memory). CPU 명령 읽기와 데이터는 따로 인스턴스를 둔다.
// 동작 : 응답이 나가 있는 동안(resp_valid) 새 요청을 받지 않는다 (요청 하나씩).
//        받은 클럭에 메모리를 읽거나 쓰고, 다음 클럭부터 resp_valid를 resp_ready까지 유지한다.
//        주소는 BASE_ADDRESS 기준 바이트 주소다. 4의 배수가 아니거나 범위 밖이면 resp_error이고
//        메모리를 건드리지 않는다. 쓰기는 strobe로 고른 바이트만 바꾸고 응답 데이터는 0이다.
// 합성 : memory는 ram_style = "block"으로 BRAM에 두고, 메모리와 읽기 데이터에는 리셋을 두지 않는다.
//------------------------------------------------------------

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module rv32_sync_bram #(
   parameter int          WORDS        = 4096,           // 32비트 워드 수
   parameter logic [31:0] BASE_ADDRESS = 32'h0000_0000,  // 첫 워드의 바이트 주소
   parameter              INIT_FILE    = ""              // 초기값 파일 ($readmemh, 비면 초기화 안 함)
) (
   // 입력 신호
   input  logic        clk,          // 클럭
   input  logic        reset,        // 동기 리셋 (active high : '1' = 리셋, 응답 제어만)

   // 요청 채널
   input  logic        req_valid,    // 요청 유효
   output logic        req_ready,    // 요청 받음
   input  logic [31:0] req_addr,     // 바이트 주소
   input  logic [31:0] req_wdata,    // 쓰기 데이터
   input  logic [3:0]  req_wstrb,    // 바이트 쓰기 허가 (0이면 읽기)
   // 응답 채널
   output logic        resp_valid,   // 응답 유효
   input  logic        resp_ready,   // 응답 받음
   output logic [31:0] resp_rdata,   // 읽은 데이터 (쓰기·오류면 0)
   output logic        resp_error    // 정렬 오류 또는 범위 밖
);

   //---------------------------------------------------------
   // 내부 상수
   //---------------------------------------------------------
   localparam int INDEX_WIDTH = (WORDS < 2) ? 1 : $clog2(WORDS);   // 워드 번호 폭

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   (* ram_style = "block" *) logic [31:0] memory [0:WORDS-1];
   logic [31:0] offset;                  // req_addr - BASE_ADDRESS
   logic [31:0] read_data;               // 메모리에서 읽은 워드
   logic [INDEX_WIDTH-1:0] word_index;   // 워드 번호
   logic address_ok;                     // 정렬되고 범위 안
   logic accepted;                       // 이번 클럭에 요청을 받음
   logic read_response;                  // 이번 응답이 정상 읽기 (read_data를 내보냄)

   //---------------------------------------------------------
   // 초기값
   //---------------------------------------------------------
   initial begin : initialize_memory
      if (INIT_FILE != "") begin
         $readmemh(INIT_FILE, memory);
      end
   end

   //---------------------------------------------------------
   // 조합 논리 : 주소 검사와 요청 받기
   //---------------------------------------------------------
   assign offset = req_addr - BASE_ADDRESS;
   assign word_index = offset[2 +: INDEX_WIDTH];
   assign address_ok = req_addr >= BASE_ADDRESS && offset[1:0] == 0 &&
                       offset[31:2] < WORDS;
   assign req_ready = !reset && !resp_valid;
   assign accepted = req_ready && req_valid;
   assign resp_rdata = read_response ? read_data : 32'b0;

   //---------------------------------------------------------
   // 순차 논리 : 메모리 읽기·쓰기 (리셋 없음, 응답 레지스터가 보일지를 정한다)
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : memory_access_proc
      if (accepted && address_ok) begin
         if (req_wstrb == 0) begin
            read_data <= memory[word_index];
         end
         else begin
            for (int lane = 0; lane < 4; lane++) begin
               if (req_wstrb[lane]) begin
                  memory[word_index][lane*8 +: 8] <= req_wdata[lane*8 +: 8];
               end
            end
         end
      end
   end

   //---------------------------------------------------------
   // 순차 논리 : 응답
   // 우선순위 : reset → 요청 받음(다음 클럭부터 resp_valid) → resp_ready로 내림
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : response_proc
      if (reset) begin
         resp_valid <= 1'b0;
         resp_error <= 1'b0;
         read_response <= 1'b0;
      end
      else if (accepted) begin
         resp_valid <= 1'b1;
         resp_error <= !address_ok;
         read_response <= address_ok && req_wstrb == 0;
      end
      else if (resp_ready) begin
         resp_valid <= 1'b0;
      end
   end
endmodule
