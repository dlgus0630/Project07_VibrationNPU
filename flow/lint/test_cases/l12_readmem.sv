//------------------------------------------------------------
// l12_readmem : $readmemh·$readmemb로 ROM 초기화 (L12에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (flow/lint/test_cases)
// 목적 : L12가 $readmemh, $readmemb 두 곳을 잡는지 본다. 같은 조각에서 ROM 배열은 L17,
//        initial은 L08에도 걸린다.
// 구성 : 포트 → 내부 신호(ROM) → 초기화 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module l12_readmem (
   input  logic       clk,        // 클럭
   input  logic [3:0] addr,       // 읽을 주소
   output logic [7:0] rdata       // rom[addr] (한 클럭 뒤)
);

   logic [7:0] rom [16];          // ROM

   initial begin : load_proc
      $readmemh("l12_weights.hex", rom);
      $readmemb("l12_weights.bin", rom);
   end

   always_ff @(posedge clk) begin : read_proc
      rdata <= rom[addr];
   end

endmodule : l12_readmem
