//------------------------------------------------------------
// l17_memory_array : 메모리 배열 선언 (L17에 걸리는 조각, 허용 목록 시험에도 씀)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L17이 세 곳을 잡는지 본다. 기본 형 배열, 사용자 형 배열, generate 이름표 뒤의 배열.
//        배열 원소에 쓰는 줄(mem[addr] <= …)은 선언이 아니라 걸리지 않는다.
//        이 파일을 허용 목록에 넣으면(l17_allow.cfg) 위반이 0이어야 한다.
// 구성 : 포트 → 형 → 내부 신호(메모리) → 쓰기·읽기 → generate
//------------------------------------------------------------
`timescale 1ns/1ps

module l17_memory_array (
   input  logic       clk,        // 클럭
   input  logic       we,         // '1' = 상승 에지에 addr 주소에 wdata를 씀
   input  logic [2:0] addr,       // 주소
   input  logic [7:0] wdata,      // 쓸 데이터
   output logic [7:0] rdata       // mem[addr] ^ shadow[addr] (한 클럭 뒤)
);

   typedef logic [7:0] l17_byte_t;

   logic [7:0] mem [8];           // 메모리
   l17_byte_t  shadow [8];        // 같은 내용의 둘째 메모리

   always_ff @(posedge clk) begin : write_proc
      if (we) begin
         mem[addr]    <= wdata;
         shadow[addr] <= wdata;
      end
      rdata <= mem[addr] ^ shadow[addr];
   end

   generate
      if (1) begin : g_extra
         logic [3:0] scratch [2];  // generate 안의 배열 (쓰지 않음)
      end
   endgenerate

endmodule : l17_memory_array
