//------------------------------------------------------------
// r06_delay_line : parameter로 폭과 단 수를 정하는 지연선 (단마다 읽기 가능)
//------------------------------------------------------------
// 영역 : v2 0-1 SV 도구 호환 매트릭스 (v2/flow/sv_matrix/cases)
// 목적 : R06 : generate for·if, $clog2, parameter int를 쓸 때 도구마다 같은 회로가 나오는지 확인한다.
//        이 파일에는 R06의 문법과 앞 행(R01 ~ R05)의 문법만 쓴다 (README 7절 시험 방법).
// 동작 : 상승 에지마다 (리셋 우선, 리셋이면 모든 단 0)
//          stage_data[0]       ← in_data
//          stage_data[n] (n≥1) ← stage_data[n-1]
//        out_data : stage_data[DEPTH-1] (DEPTH클럭 지연, 가장 오래된 값)
//        tap_data : stage_data[tap_sel] (조합 출력, tap_sel 0이 가장 새 값)
//        tap_sel 폭은 $clog2(DEPTH)비트다 (DEPTH 5 → 3비트). 2비트로 잘못 계산되면 tap 4에 닿지 못한다.
//        DEPTH 이상의 tap_sel(DEPTH 5이면 5 ~ 7)은 쓰지 않는 값이고 TB도 쓰지 않는다.
// 구성 : parameter·포트 → 내부 신호 → 데이터 경로(generate 지연선) → 출력 처리(tap 선택, 마지막 단)
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// Parameter와 입출력 포트
//------------------------------------------------------------
module r06_delay_line #(
   parameter int unsigned WIDTH = 8,                  // 데이터 폭
   parameter int unsigned DEPTH = 5                   // 지연 단 수 (2 이상)
) (
   // 입력 신호
   input  logic                     clk,              // 클럭
   input  logic                     rst,              // 동기 리셋 (active high : '1' = 리셋)
   input  logic [WIDTH-1:0]         in_data,          // 입력 데이터
   input  logic [$clog2(DEPTH)-1:0] tap_sel,          // 읽을 단 번호 0 ~ DEPTH-1 ($clog2(DEPTH)비트)

   // 출력 신호
   output logic [WIDTH-1:0]         out_data,         // 마지막 단 (DEPTH클럭 지연)
   output logic [WIDTH-1:0]         tap_data          // tap_sel 단 (조합 출력)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic [DEPTH-1:0][WIDTH-1:0] stage_data;           // 단마다 저장 값 ([0]이 가장 새 값)


   //---------------------------------------------------------
   // 데이터 경로 : 지연선 (단마다 레지스터 하나)
   // gen_stage[0]은 gen_first(in_data 저장), gen_stage[1] ~ [DEPTH-1]은 gen_next(앞 단 저장)를 만든다.
   // 리셋 우선. 리셋이면 그 단을 0으로 한다.
   //---------------------------------------------------------
   generate
      for (genvar stage = 0; stage < DEPTH; stage++) begin : gen_stage
         if (stage == 0) begin : gen_first
            always_ff @(posedge clk) begin : first_stage_proc
               if (rst) begin
                  stage_data[stage] <= {WIDTH{1'b0}};
               end
               else begin
                  stage_data[stage] <= in_data;
               end
            end
         end
         else begin : gen_next
            always_ff @(posedge clk) begin : next_stage_proc
               if (rst) begin
                  stage_data[stage] <= {WIDTH{1'b0}};
               end
               else begin
                  stage_data[stage] <= stage_data[stage-1];
               end
            end
         end
      end
   endgenerate


   //---------------------------------------------------------
   // 출력 처리 : tap 선택과 마지막 단
   // tap_data : stage_data[tap_sel] (tap_sel 0 = 가장 새 값, DEPTH-1 = out_data와 같은 값)
   // out_data : stage_data[DEPTH-1]
   //---------------------------------------------------------
   always_comb begin : tap_data_proc
      tap_data = stage_data[tap_sel];
   end

   always_comb begin : out_data_proc
      out_data = stage_data[DEPTH-1];
   end

endmodule : r06_delay_line
