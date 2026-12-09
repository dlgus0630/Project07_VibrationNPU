//------------------------------------------------------------
// mac_pe : signed INT8 곱셈-누산기 하나 (NPU PE)
//------------------------------------------------------------
// 영역 : 데이터 (fourier/rtl/accel). 기준 구성 코드다.
// 목적 : NPU의 PE 하나. INT8 입력과 가중치의 곱을 INT32 누산기에 더한다.
// 동작 : 우선순위 rst → clear → enable
//          rst    : acc = 0
//          clear  : acc = bias
//          enable : acc = acc + (x × weight). 곱은 INT16이고 더할 때 INT32로 부호 확장한다.
//        INT32 범위를 넘으면 wrap한다 (포화 없음).
// 리셋 : 데이터 영역이지만 기준 구성의 동작을 지키기 위해 acc 리셋을 그대로 둔다.
// 기준 : reference/verilog_2026-09/rtl/mac_pe.v와 포트 동작이 클럭 단위로 같다.
//------------------------------------------------------------
`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module mac_pe
   import vibration_types_pkg::*;
(
   // 입력 신호
   input  logic   clk,      // 클럭
   input  logic   rst,      // 동기 리셋 (active high : '1' = 리셋)
   input  logic   clear,    // '1'이면 acc에 bias를 싣는다
   input  logic   enable,   // '1'이면 곱을 더한다
   input  int8_t  x,        // 입력 (signed INT8)
   input  int8_t  weight,   // 가중치 (signed INT8)
   input  int32_t bias,     // clear 때 싣는 값 (signed INT32)

   // 출력 신호
   output int32_t acc       // 누산 값 (signed INT32)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   int16_t product;   // x × weight (INT8 × INT8는 INT16 안에 들어감)


   //---------------------------------------------------------
   // 조합 논리 : 곱셈
   //---------------------------------------------------------
   always_comb begin : product_proc
      product = x * weight;
   end


   //---------------------------------------------------------
   // 순차 논리 : 누산
   // 우선순위 rst → clear → enable. 셋 다 '0'이면 acc를 유지한다.
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : acc_proc
      if (rst) begin
         acc <= '0;
      end
      else if (clear) begin
         acc <= bias;
      end
      else if (enable) begin
         acc <= acc + int32_t'(product);
      end
   end

endmodule : mac_pe
