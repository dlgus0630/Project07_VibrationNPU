//------------------------------------------------------------
// rv32_forwarding 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/pipeline/rv32_forwarding.sv (조합 논리)
// 확인 : MEM·WB 단계 값 우회, 두 단계가 같은 rd면 MEM(더 새 값) 우선, MEM load에 기대면 stall,
//        쓰지 않는 rs1은 의존 없음, x0은 의존 없음
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "PASS tb_forwarding"
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_forwarding;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic [4:0]  rs1;              // 읽는 레지스터 1
   logic [4:0]  rs2;              // 읽는 레지스터 2
   logic [4:0]  mem_rd;           // MEM 단계 명령의 rd
   logic [4:0]  wb_rd;            // WB 단계 명령의 rd
   logic        use_rs1;          // 실행 단계가 rs1을 씀
   logic        use_rs2;          // 실행 단계가 rs2를 씀
   logic        mem_write;        // MEM 단계 명령이 rd에 씀
   logic        mem_load;         // MEM 단계 명령이 아직 값이 없는 load
   logic        wb_write;         // WB 단계 명령이 rd에 씀
   logic [31:0] latched_rs1;      // 레지스터 파일에서 읽어 둔 rs1 값 (10)
   logic [31:0] latched_rs2;      // 레지스터 파일에서 읽어 둔 rs2 값 (20)
   logic [31:0] mem_value;        // MEM 단계 결과 (30)
   logic [31:0] wb_value;         // WB 단계 결과 (40)

   // 읽는 선 (DUT 출력 → TB)
   logic [31:0] operand_a;        // 우회 반영한 rs1 값
   logic [31:0] operand_b;        // 우회 반영한 rs2 값
   logic        load_use_stall;   // load 값을 기다려야 함
   logic        forward_mem;      // MEM 단계 값으로 우회함
   logic        forward_wb;       // WB 단계 값으로 우회함


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_forwarding 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   rv32_forwarding dut (
      .rs1            (rs1),
      .rs2            (rs2),
      .mem_rd         (mem_rd),
      .wb_rd          (wb_rd),
      .use_rs1        (use_rs1),
      .use_rs2        (use_rs2),
      .mem_write      (mem_write),
      .mem_load       (mem_load),
      .wb_write       (wb_write),
      .latched_rs1    (latched_rs1),
      .latched_rs2    (latched_rs2),
      .mem_value      (mem_value),
      .wb_value       (wb_value),
      .operand_a      (operand_a),
      .operand_b      (operand_b),
      .load_use_stall (load_use_stall),
      .forward_mem    (forward_mem),
      .forward_wb     (forward_wb)
   );


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // 1 ns 뒤 두 피연산자와 stall·우회 표시를 기대값과 비교한다.
   task automatic check(logic [31:0] a, b, logic stall, from_mem, from_wb);
      #1;
      if ({operand_a, operand_b, load_use_stall, forward_mem, forward_wb} !==
          {a, b, stall, from_mem, from_wb}) begin
         $fatal(1, "Forwarding A=%h B=%h stall=%b MEM=%b WB=%b",
                   operand_a, operand_b, load_use_stall, forward_mem, forward_wb);
      end
   endtask


   //---------------------------------------------------------
   // 시험
   // check(operand_a, operand_b, stall, MEM 우회, WB 우회)
   //---------------------------------------------------------
   initial begin : test_proc
      // rs1 = MEM rd, rs2 = WB rd → 두 피연산자 모두 우회
      rs1 = 1;
      rs2 = 2;
      mem_rd = 1;
      wb_rd = 2;
      use_rs1 = 1;
      use_rs2 = 1;
      mem_write = 1;
      mem_load = 0;
      wb_write = 1;
      latched_rs1 = 10;
      latched_rs2 = 20;
      mem_value = 30;
      wb_value = 40;
      check(30, 40, 0, 1, 1);
      wb_rd = 1;
      check(30, 20, 0, 1, 0);      // MEM·WB가 모두 x1에 쓰면 더 새 값(MEM)이 이긴다.
      mem_load = 1;
      check(10, 20, 1, 0, 0);      // MEM load를 기다린다. 더 오래된 WB 값은 쓰지 않는다.
      use_rs1 = 0;
      check(10, 20, 0, 0, 0);      // rs1 자리가 즉시값 비트면 의존이 아니다.
      use_rs1 = 1;
      mem_write = 0;
      check(40, 20, 0, 0, 1);      // MEM이 쓰지 않으면 WB 값
      rs1 = 0;
      wb_rd = 0;
      mem_rd = 0;
      mem_write = 1;
      check(10, 20, 0, 0, 0);      // x0은 의존이 아니다.
      $display("PASS tb_forwarding");
      $finish;
   end
endmodule
