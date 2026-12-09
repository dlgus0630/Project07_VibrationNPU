//------------------------------------------------------------
// rv32_machine_csrs : M 모드 CSR (trap·인터럽트·mret)
//------------------------------------------------------------
// 영역 : RV32I SoC machine 확장 (rv32i_soc/rtl/machine)
// 동작 : 구현한 특권 수준은 M 하나다. 인터럽트 입력은 동기화된 수준 신호다.
//        CSR       mstatus(0x300) misa(0x301) mie(0x304) mtvec(0x305) mscratch(0x340)
//                  mepc(0x341) mcause(0x342) mtval(0x343) mip(0x344) mhartid(0xf14, 읽기 전용 0)
//                  그 밖의 주소와 mhartid 쓰기는 csr_illegal이다.
//        인터럽트  타이머 = 7번 비트(MTIP), 외부 = 11번 비트(MEIP). 둘 다면 외부가 먼저다.
//                  irq_eligible = mstatus.MIE이고 mie로 허가한 pending이 있을 때
//        trap      mepc·mcause·mtval을 저장하고 MPIE ← MIE, MIE ← 0
//        mret      MIE ← MPIE, MPIE ← 1
//        mtvec     mode 01(vectored)이고 인터럽트면 base + 원인 × 4, 그 밖에는 base
//        우선순위 : reset → trap → mret → CSR 쓰기 (csr_commit일 때만)
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_machine_csrs (
   // 입력 신호
   input  logic        clk,                // 클럭
   input  logic        reset,              // 동기 리셋 (active high : '1' = 리셋)
   input  logic        timer_irq,          // 타이머 인터럽트 수준
   input  logic        external_irq,       // 외부 인터럽트 수준

   // CSR 명령
   input  logic [11:0] csr_address,        // CSR 번호
   input  logic [1:0]  csr_operation,      // funct3[1:0] : 01 쓰기, 10 비트 켜기, 11 비트 끄기
   input  logic [31:0] csr_operand,        // rs1 값 또는 즉시값
   input  logic        csr_write_intent,   // CSR를 쓰려는 명령
   input  logic        csr_commit,         // 명령이 확정됨 (이 클럭에 씀)
   output logic [31:0] csr_read_data,      // 읽은 CSR 값
   output logic        csr_illegal,        // 없는 CSR 또는 읽기 전용 쓰기

   // trap·mret
   input  logic        trap_enter,         // trap 진입
   input  logic        trap_interrupt,     // trap이 인터럽트
   input  logic        mret,               // mret 실행
   input  logic [3:0]  trap_cause,         // 예외·인터럽트 원인 번호
   input  logic [31:0] trap_pc,            // trap을 일으킨 명령 주소 → mepc
   input  logic [31:0] trap_value,         // → mtval

   // 출력 신호
   output logic        irq_eligible,       // 받을 인터럽트가 있음
   output logic [3:0]  irq_cause,          // 받을 인터럽트 원인 (11 외부, 7 타이머)
   output logic [31:0] trap_vector,        // trap 진입 주소
   output logic [31:0] return_pc           // mret 복귀 주소 (mepc)
);

   //---------------------------------------------------------
   // 내부 상수
   //---------------------------------------------------------
   localparam logic [31:0] IRQ_MASK = 32'h0000_0880;       // mie·mip에서 구현한 비트 : 11(MEIP), 7(MTIP)
   localparam logic [31:0] M_STATUS_MPP = 32'h0000_1800;   // mstatus.MPP = 3 (M 모드 고정)

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic mie_global;              // mstatus.MIE (3번 비트)
   logic previous_mie;            // mstatus.MPIE (7번 비트)
   logic [31:0] mie;              // 인터럽트 허가
   logic [31:0] mtvec;            // trap 주소와 mode
   logic [31:0] mscratch;
   logic [31:0] mepc;             // trap 명령 주소 (4바이트 정렬)
   logic [31:0] mcause;           // {인터럽트, 원인}
   logic [31:0] mtval;
   logic [31:0] pending;          // mip : 하드웨어가 정하는 pending 비트
   logic [31:0] active;           // 허가한 pending
   logic [31:0] csr_write_data;   // csr_operation을 적용한 쓰기 값
   logic [31:0] vector_base;      // mtvec의 base (아래 2비트 0)

   assign pending = {20'b0, external_irq, 3'b0, timer_irq, 7'b0};
   assign active = mie & pending;
   assign irq_eligible = mie_global && active != 0;
   assign irq_cause = active[11] ? 4'd11 : 4'd7;
   assign vector_base = {mtvec[31:2], 2'b00};
   assign trap_vector = (mtvec[0] && trap_interrupt) ? vector_base + {26'b0, trap_cause, 2'b00} :
                                                       vector_base;
   assign return_pc = mepc;

   //---------------------------------------------------------
   // 조합 논리 : CSR 읽기와 illegal 판단
   //---------------------------------------------------------
   always_comb begin : csr_read_comb
      csr_illegal = 0;
      csr_read_data = '0;
      case (csr_address)
         12'h300: csr_read_data = M_STATUS_MPP | {24'b0, previous_mie, 3'b0, mie_global, 3'b0};
         12'h301: csr_read_data = 32'h4000_1100;   // misa : RV32, I·M 확장. 쓰기를 무시하는 상수 (WARL)
         12'h304: csr_read_data = mie;
         12'h305: csr_read_data = mtvec;
         12'h340: csr_read_data = mscratch;
         12'h341: csr_read_data = mepc;
         12'h342: csr_read_data = mcause;
         12'h343: csr_read_data = mtval;
         12'h344: csr_read_data = pending;         // mip : 구현한 비트는 하드웨어가 정한다
         12'hf14: csr_illegal = csr_write_intent;  // mhartid : 읽기 전용 (읽으면 0)
         default: csr_illegal = 1;
      endcase
   end

   //---------------------------------------------------------
   // 조합 논리 : 쓰기 값 (CSRRW 그대로, CSRRS 비트 켜기, CSRRC 비트 끄기)
   //---------------------------------------------------------
   always_comb begin : csr_operation_comb
      case (csr_operation)
         2'b10:   csr_write_data = csr_read_data | csr_operand;
         2'b11:   csr_write_data = csr_read_data & ~csr_operand;
         default: csr_write_data = csr_operand;
      endcase
   end

   //---------------------------------------------------------
   // 순차 논리 : CSR 갱신
   // 우선순위 : reset → trap 진입 → mret → CSR 쓰기
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : architectural_csrs_proc
      if (reset) begin
         mie_global <= 0;
         previous_mie <= 0;
         mie <= 0;
         mtvec <= 0;
         mscratch <= 0;
         mepc <= 0;
         mcause <= 0;
         mtval <= 0;
      end
      else if (trap_enter) begin
         mepc <= {trap_pc[31:2], 2'b00};
         mcause <= {trap_interrupt, 27'b0, trap_cause};
         mtval <= trap_value;
         previous_mie <= mie_global;
         mie_global <= 0;
      end
      else if (mret) begin
         mie_global <= previous_mie;
         previous_mie <= 1;
      end
      else if (csr_commit && csr_write_intent && !csr_illegal) begin
         case (csr_address)
            12'h300: begin
               mie_global <= csr_write_data[3];
               previous_mie <= csr_write_data[7];
            end
            12'h304: mie <= csr_write_data & IRQ_MASK;
            12'h305: mtvec <= {csr_write_data[31:2], 1'b0, csr_write_data[1:0] == 2'b01};
            12'h340: mscratch <= csr_write_data;
            12'h341: mepc <= {csr_write_data[31:2], 2'b00};
            12'h342: mcause <= csr_write_data;
            12'h343: mtval <= csr_write_data;
            default: ;   // misa와 하드웨어 pending 비트는 쓰기를 무시한다
         endcase
      end
   end
endmodule
