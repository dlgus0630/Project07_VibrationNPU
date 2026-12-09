//------------------------------------------------------------
// rv32_immediate : 명령어에서 즉시값을 꺼내 32비트로 만든다
//------------------------------------------------------------
// 영역 : RV32I SoC CPU (rv32i_soc/rtl/cpu). 조합 논리만 있다.
// 동작 : format에 따라 RISC-V 즉시값 비트를 모은다.
//        I : instruction[31:20]
//        S : instruction[31:25], instruction[11:7]
//        B : instruction[31], [7], [30:25], [11:8], 0 (2바이트 단위 분기 오프셋)
//        U : instruction[31:12] 뒤에 0 12개
//        J : instruction[31], [19:12], [20], [30:21], 0
//        I·S·B·J는 instruction[31]로 부호 확장한다. IMM_NONE과 그 밖의 값은 0이다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_immediate (
   // 입력 신호
   input  logic [31:0]        instruction,   // 명령어
   input  rv32_pkg::imm_fmt_t format,        // 즉시값 형식 (rv32_decoder)

   // 출력 신호
   output logic [31:0]        immediate      // 32비트 즉시값
);
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 조합 논리 : 형식별로 즉시값 비트를 모은다
   //---------------------------------------------------------
   always_comb begin : unpack_immediate_comb
      case (format)
         IMM_I:   immediate = {{20{instruction[31]}}, instruction[31:20]};
         IMM_S:   immediate = {{20{instruction[31]}}, instruction[31:25], instruction[11:7]};
         IMM_B:   immediate = {{19{instruction[31]}}, instruction[31], instruction[7],
                               instruction[30:25], instruction[11:8], 1'b0};
         IMM_U:   immediate = {instruction[31:12], 12'b0};
         IMM_J:   immediate = {{11{instruction[31]}}, instruction[31], instruction[19:12],
                               instruction[20], instruction[30:21], 1'b0};
         default: immediate = 32'b0;
      endcase
   end
endmodule
