//------------------------------------------------------------
// vibration_types_pkg : 진동 가속기 공통 정수 형
//------------------------------------------------------------
// 근거 : DESIGN.md "수치 형식" (signed INT8 weight·logits, signed INT16 샘플·FFT, signed INT32 누산·bias)
// 주소와 빌드 상수는 config/constants.json에서 생성하는 constants_pkg(generated/constants_pkg.sv)에 있다.
//------------------------------------------------------------
`timescale 1ns/1ps
package vibration_types_pkg;

   // 정수 폭
   localparam int unsigned INT8_W  = 8;
   localparam int unsigned INT16_W = 16;
   localparam int unsigned INT32_W = 32;

   // 부호 있는 정수의 범위 : INT8 -128 ~ 127, INT16 -32768 ~ 32767
   localparam int INT8_MAX = 2 ** (INT8_W - 1) - 1;
   localparam int INT8_MIN = -(2 ** (INT8_W - 1));
   localparam int INT16_MAX = 2 ** (INT16_W - 1) - 1;
   localparam int INT16_MIN = -(2 ** (INT16_W - 1));

   typedef logic signed [INT8_W-1:0]  int8_t;
   typedef logic signed [INT16_W-1:0] int16_t;
   typedef logic signed [INT32_W-1:0] int32_t;

endpackage : vibration_types_pkg
