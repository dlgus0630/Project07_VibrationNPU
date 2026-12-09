//------------------------------------------------------------
// axi_regs_pkg : AXI4-Lite 제어 레지스터 블록(axi_vibration_top)의 포트 폭과 바이트 lane
//------------------------------------------------------------
// 근거 : reference/verilog_2026-09/rtl/axi_vibration_top.v
// 레지스터 주소·비트·필드와 리셋 값은 constants_pkg(config/constants.json에서 생성)에 있다.
//------------------------------------------------------------
`timescale 1ns/1ps
package axi_regs_pkg;
   import vibration_types_pkg::*;
   import constants_pkg::*;

   // 버스와 동기화
   localparam int unsigned AXI_PROT_W         = 3;                       // AxPROT (쓰지 않음)
   localparam int unsigned M_BRAM_ADDR_W      = AXI_DATA_W;              // BRAM controller 모드 byte 주소
   localparam int unsigned BRAM_BYTE_OFFSET_W = $clog2(BRAM_WE_W);       // word 주소 → byte 주소 (× 4)
   localparam int unsigned MISO_SYNC_STAGES   = 2;                       // MISO 2단 동기화

   // 모터·엔코더 상태 입력 폭 (레지스터 필드와 같은 폭)
   localparam int unsigned SPEED_W            = DUTY_VALUE_W;            // 속도·duty 13비트
   localparam int unsigned FAULT_CAUSE_W      = SAFETY_CAUSE_W;
   localparam int unsigned FAULT_CONSEC_W     = SAFETY_CONSEC_W;
   localparam int unsigned ABNORMAL_COUNT_W   = SAFETY_ABNORMAL_COUNT_W;
   localparam int unsigned ILLEGAL_COUNT_W    = QUAD_ILLEGAL_COUNT_W;
   localparam int unsigned COUNTER_W          = INT32_W;                 // watchdog 카운터, 엔코더 위치, PI 적분

   // 쓰기 strobe의 바이트 lane : 비트 번호가 들어 있는 바이트 (비트 번호 / 8)
   function automatic int unsigned byte_lane(input int unsigned bit_index);
      return bit_index / INT8_W;
   endfunction
endpackage : axi_regs_pkg
