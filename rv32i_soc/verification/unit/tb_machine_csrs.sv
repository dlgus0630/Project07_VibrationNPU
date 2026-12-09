//------------------------------------------------------------
// rv32_machine_csrs 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/machine/rv32_machine_csrs.sv
// 확인 : 리셋 값(mstatus, misa), mie 쓸 수 있는 비트, 외부 인터럽트 우선, vectored trap 주소,
//        trap 저장(mepc·mcause·mstatus), mip 읽기 전용, mret 복귀, mepc·mtvec 쓰기 제한,
//        mhartid 읽기 0, 읽기 전용·없는 CSR 쓰기 → csr_illegal
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_machine_csrs"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_machine_csrs;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ DUT = 넣는 선, ← DUT = 읽는 선)
   //---------------------------------------------------------
   logic        clk = 0;                // → DUT : 클럭 (10 ns)
   logic        reset = 1;              // → DUT : 동기 리셋 (active high : '1' = 리셋)
   logic        timer_irq = 0;          // → DUT : 타이머 인터럽트 수준
   logic        external_irq = 0;       // → DUT : 외부 인터럽트 수준
   logic [11:0] csr_address = 0;        // → DUT : CSR 번호
   logic [1:0]  csr_operation = 1;      // → DUT : 01 쓰기, 10 비트 켜기, 11 비트 끄기
   logic [31:0] csr_operand = 0;        // → DUT : 쓸 값
   logic [31:0] csr_read_data;          // ← DUT : 읽은 CSR 값
   logic        csr_write_intent = 0;   // → DUT : CSR를 쓰려는 명령
   logic        csr_commit = 0;         // → DUT : 명령 확정 (이 클럭에 씀)
   logic        csr_illegal;            // ← DUT : 없는 CSR 또는 읽기 전용 쓰기
   logic        trap_enter = 0;         // → DUT : trap 진입
   logic        trap_interrupt = 0;     // → DUT : trap이 인터럽트
   logic        mret = 0;               // → DUT : mret 실행
   logic [3:0]  trap_cause = 0;         // → DUT : 원인 번호
   logic [3:0]  irq_cause;              // ← DUT : 받을 인터럽트 원인
   logic [31:0] trap_pc = 0;            // → DUT : trap 명령 주소
   logic [31:0] trap_value = 0;         // → DUT : mtval 값
   logic [31:0] trap_vector;            // ← DUT : trap 진입 주소
   logic [31:0] return_pc;              // ← DUT : mret 복귀 주소
   logic        irq_eligible;           // ← DUT : 받을 인터럽트가 있음


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_machine_csrs 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_machine_csrs dut (
      .clk              (clk),
      .reset            (reset),
      .timer_irq        (timer_irq),
      .external_irq     (external_irq),
      .csr_address      (csr_address),
      .csr_operation    (csr_operation),
      .csr_operand      (csr_operand),
      .csr_write_intent (csr_write_intent),
      .csr_commit       (csr_commit),
      .csr_read_data    (csr_read_data),
      .csr_illegal      (csr_illegal),
      .trap_enter       (trap_enter),
      .trap_interrupt   (trap_interrupt),
      .mret             (mret),
      .trap_cause       (trap_cause),
      .trap_pc          (trap_pc),
      .trap_value       (trap_value),
      .irq_eligible     (irq_eligible),
      .irq_cause        (irq_cause),
      .trap_vector      (trap_vector),
      .return_pc        (return_pc)
   );

   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // CSR 쓰기 : 하강 에지에서 쓰기 명령을 한 클럭 확정한다 (operation 기본 01 = 쓰기).
   task automatic write_csr(input logic [11:0] address, input logic [31:0] value,
                            input logic [1:0] operation = 1);
      csr_address = address;
      csr_operation = operation;
      csr_operand = value;
      csr_write_intent = 1;
      csr_commit = 1;
      @(negedge clk);
      csr_commit = 0;
      csr_write_intent = 0;
   endtask

   // CSR 읽기 : 주소를 넣고 1 ns 뒤 값과 csr_illegal '0'을 본 다음 하강 에지까지 기다린다.
   task automatic read_csr(input logic [11:0] address, input logic [31:0] expected);
      csr_address = address;
      #1;
      if (csr_illegal || csr_read_data !== expected) begin
         $fatal(1, "CSR %h expected %h got %h", address, expected, csr_read_data);
      end
      @(negedge clk);
   endtask


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      // 리셋 값 : mstatus.MPP = 11, misa = RV32 + I + M
      repeat (2) @(negedge clk);
      reset = 0;
      read_csr(12'h300, 32'h1800);
      read_csr(12'h301, 32'h40001100);

      // mtvec = 0x100 vectored, mie는 MEIE·MTIE만 남는다, mstatus.MIE 켜기 (비트 켜기 연산)
      write_csr(12'h305, 32'h101);
      write_csr(12'h304, '1);
      read_csr(12'h304, 32'h880);
      write_csr(12'h300, 8, 2);

      // 외부·타이머가 함께 오면 외부(11)가 먼저다.
      external_irq = 1;
      timer_irq = 1;
      #1;
      if (!irq_eligible || irq_cause != 11) begin
         $fatal(1, "External priority");
      end

      // 외부 인터럽트 trap → 진입 주소 0x100 + 11 × 4 = 0x12c
      @(negedge clk);
      trap_pc = 32'h48;
      trap_interrupt = 1;
      trap_cause = 11;
      trap_enter = 1;
      #1;
      if (trap_vector != 32'h12c) begin
         $fatal(1, "Vectored trap address");
      end
      @(negedge clk);
      trap_enter = 0;

      // trap 저장 : mepc, mcause(인터럽트 비트 + 11), mstatus MPIE '1'·MIE '0', mip 두 pending
      read_csr(12'h341, 32'h48);
      read_csr(12'h342, 32'h8000000b);
      read_csr(12'h300, 32'h1880);
      read_csr(12'h344, 32'h880);

      // mip는 쓰기로 바뀌지 않는다.
      write_csr(12'h344, 0);
      read_csr(12'h344, 32'h880);

      // mret : 복귀 주소 mepc, MIE 되살림 → 남은 타이머(7)를 받을 수 있다.
      external_irq = 0;
      mret = 1;
      @(negedge clk);
      mret = 0;
      if (return_pc != 32'h48 || !irq_eligible || irq_cause != 7) begin
         $fatal(1, "MRET state or timer pending");
      end
      timer_irq = 0;
      read_csr(12'h300, 32'h1888);

      // mepc 아래 2비트는 0, mtvec mode 11은 받지 않아 direct(0)
      write_csr(12'h341, 32'h4b);
      read_csr(12'h341, 32'h48);
      write_csr(12'h305, 32'h103);
      read_csr(12'h305, 32'h100);

      // mhartid는 읽기 0, 쓰려 하면 csr_illegal. 없는 CSR 0x777도 csr_illegal
      read_csr(12'hf14, 0);
      csr_write_intent = 1;
      #1;
      if (!csr_illegal) begin
         $fatal(1, "Read-only CSR write accepted");
      end
      csr_write_intent = 0;
      csr_address = 12'h777;
      #1;
      if (!csr_illegal) begin
         $fatal(1, "Unknown CSR accepted");
      end
      $display("PASS tb_machine_csrs");
      $finish;
   end
endmodule
