//------------------------------------------------------------
// rv32_forwarding_df 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/experiments/alt_direct_fwd/rtl/rv32_forwarding_df.sv (조합 논리)
//        base : rv32i_soc/rtl/pipeline/rv32_forwarding.sv (같은 입력, 비교 기준)
// 확인 : 1. load_ready = 0이면 DF 출력이 기본 rv32_forwarding과 같다.
//        2. load_ready = 1이면 맞는 EX/MEM load가 load_value를 주고 stall을 끈다.
//           다른 우회 경로는 기본 우선순위를 그대로 따른다.
//        정해 둔 벡터 9개, 무작위 20,000번 (레지스터 번호 0 ~ 3, load_ready는 번갈아)
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "DF_UNIT <기본과 같음 수> <load 우회 수>"와
//        "PASS tb_forwarding_df". 두 수 가운데 하나라도 0이면 $fatal
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_forwarding_df;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 두 DUT 공통 입력)
   logic [4:0]  rs1;              // 읽는 레지스터 1
   logic [4:0]  rs2;              // 읽는 레지스터 2
   logic [4:0]  mem_rd;           // MEM 단계 명령의 rd
   logic [4:0]  wb_rd;            // WB 단계 명령의 rd
   logic        use_rs1;          // 실행 단계가 rs1을 씀
   logic        use_rs2;          // 실행 단계가 rs2를 씀
   logic        mem_write;        // MEM 단계 명령이 rd에 씀
   logic        mem_load;         // MEM 단계 명령이 load
   logic        wb_write;         // WB 단계 명령이 rd에 씀
   logic        load_ready;       // load 응답을 오류 없이 받음 (DF만)
   logic [31:0] latched_rs1;      // 읽어 둔 rs1 값
   logic [31:0] latched_rs2;      // 읽어 둔 rs2 값
   logic [31:0] mem_value;        // MEM 단계 결과
   logic [31:0] load_value;       // load 응답 값 (DF만)
   logic [31:0] wb_value;         // WB 단계 결과

   // 읽는 선 (DUT 출력 → TB)
   logic [31:0] operand_a;        // DF : 우회 반영한 rs1 값
   logic [31:0] operand_b;        // DF : 우회 반영한 rs2 값
   logic [31:0] base_a;           // base : 우회 반영한 rs1 값
   logic [31:0] base_b;           // base : 우회 반영한 rs2 값
   logic        load_use_stall;   // DF : load 값을 기다려야 함
   logic        forward_mem;      // DF : MEM 단계 값으로 우회
   logic        forward_wb;       // DF : WB 단계 값으로 우회
   logic        forward_load;     // DF : load 응답 값으로 바로 우회
   logic        base_stall;       // base : load_use_stall
   logic        base_mem;         // base : forward_mem
   logic        base_wb;          // base : forward_wb

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int          equal_checks;     // 무작위 중 load_ready = 0이라 base와 비교한 수
   int          direct_checks;    // 무작위 중 forward_load '1'이었던 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = 모듈 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // dut : 비교 실험 DF
   rv32_forwarding_df dut (
      .rs1            (rs1),
      .rs2            (rs2),
      .mem_rd         (mem_rd),
      .wb_rd          (wb_rd),
      .use_rs1        (use_rs1),
      .use_rs2        (use_rs2),
      .mem_write      (mem_write),
      .mem_load       (mem_load),
      .wb_write       (wb_write),
      .load_ready     (load_ready),
      .latched_rs1    (latched_rs1),
      .latched_rs2    (latched_rs2),
      .mem_value      (mem_value),
      .load_value     (load_value),
      .wb_value       (wb_value),
      .operand_a      (operand_a),
      .operand_b      (operand_b),
      .load_use_stall (load_use_stall),
      .forward_mem    (forward_mem),
      .forward_wb     (forward_wb),
      .forward_load   (forward_load)
   );

   // base : 기본 우회 장치
   rv32_forwarding base (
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
      .operand_a      (base_a),
      .operand_b      (base_b),
      .load_use_stall (base_stall),
      .forward_mem    (base_mem),
      .forward_wb     (base_wb)
   );


   //---------------------------------------------------------
   // 공통 task·함수
   //---------------------------------------------------------
   // 1 ns 뒤 DF의 두 피연산자와 stall·우회 표시를 기대값과 비교한다.
   task automatic check(logic [31:0] a, b, logic stall, from_mem, from_wb, from_load);
      #1;
      if ({operand_a, operand_b, load_use_stall, forward_mem, forward_wb, forward_load} !==
          {a, b, stall, from_mem, from_wb, from_load}) begin
         $fatal(1, "DF forwarding A=%h B=%h stall=%b MEM=%b WB=%b LOAD=%b",
                   operand_a, operand_b, load_use_stall, forward_mem, forward_wb, forward_load);
      end
   endtask

   // DF 우선순위의 독립 기준 : EX/MEM(ALU 또는 받은 load) > WB > 읽어 둔 값
   function automatic logic [31:0] expect_operand(logic use_rs, logic [4:0] rs, logic [31:0] latched);
      if (use_rs && rs != 0 && mem_write && mem_rd == rs) begin
         return mem_load ? (load_ready ? load_value : latched) : mem_value;
      end
      if (use_rs && rs != 0 && wb_write && wb_rd == rs) begin
         return wb_value;
      end
      return latched;
   endfunction


   //---------------------------------------------------------
   // 시험
   // check(operand_a, operand_b, stall, MEM 우회, WB 우회, load 우회)
   //---------------------------------------------------------
   initial begin : test_proc
      logic hit_a;   // rs1이 MEM 단계 rd와 같음
      logic hit_b;   // rs2가 MEM 단계 rd와 같음

      // 정해 둔 벡터 : 기본 단위 TB의 벡터에 load_ready = 0
      rs1 = 1;
      rs2 = 2;
      mem_rd = 1;
      wb_rd = 2;
      use_rs1 = 1;
      use_rs2 = 1;
      mem_write = 1;
      mem_load = 0;
      wb_write = 1;
      load_ready = 0;
      latched_rs1 = 10;
      latched_rs2 = 20;
      mem_value = 30;
      load_value = 50;
      wb_value = 40;
      check(30, 40, 0, 1, 1, 0);
      wb_rd = 1;
      check(30, 20, 0, 1, 0, 0);
      mem_load = 1;
      check(10, 20, 1, 0, 0, 0);     // 응답을 아직 받지 않음 : 기다리고, 더 오래된 WB 값은 가린다.
      load_ready = 1;
      check(50, 20, 0, 0, 0, 1);     // 응답을 받음 : 정렬한 load 값, stall 없음
      rs2 = 1;
      check(50, 50, 0, 0, 0, 1);     // 두 피연산자 모두 같은 load에서
      rs2 = 2;
      use_rs1 = 0;
      check(10, 20, 0, 0, 0, 0);     // rs1 자리가 즉시값 비트면 의존이 아니다.
      use_rs1 = 1;
      mem_write = 0;
      check(40, 20, 0, 0, 1, 0);     // EX/MEM이 trap이거나 쓰지 않음 : load 우회 없음
      rs1 = 0;
      wb_rd = 0;
      mem_rd = 0;
      mem_write = 1;
      check(10, 20, 0, 0, 0, 0);     // x0은 받은 load가 있어도 의존이 아니다.

      // 무작위 : base 모듈(load_ready = 0일 때)과 독립 기준 우선순위로 비교한다.
      for (int trial = 0; trial < 20000; trial++) begin
         rs1 = $urandom_range(0, 3);
         rs2 = $urandom_range(0, 3);
         mem_rd = $urandom_range(0, 3);
         wb_rd = $urandom_range(0, 3);
         {use_rs1, use_rs2, mem_write, mem_load, wb_write} = $urandom;
         load_ready = trial % 2;
         latched_rs1 = $urandom;
         latched_rs2 = $urandom;
         mem_value = $urandom;
         load_value = $urandom;
         wb_value = $urandom;
         #1;
         hit_a = use_rs1 && rs1 != 0 && mem_write && mem_rd == rs1;
         hit_b = use_rs2 && rs2 != 0 && mem_write && mem_rd == rs2;
         if (!load_ready) begin
            if ({operand_a, operand_b, load_use_stall, forward_mem, forward_wb, forward_load} !==
                {base_a, base_b, base_stall, base_mem, base_wb, 1'b0}) begin
               $fatal(1, "DF forwarding differs from base with no load response");
            end
            equal_checks++;
         end
         if (operand_a !== expect_operand(use_rs1, rs1, latched_rs1) ||
             operand_b !== expect_operand(use_rs2, rs2, latched_rs2) ||
             load_use_stall !== (mem_load && (hit_a || hit_b) && !load_ready) ||
             forward_load !== (mem_load && load_ready && (hit_a || hit_b)) ||
             forward_mem !== base_mem || forward_wb !== base_wb) begin
            $fatal(1, "DF forwarding priority mismatch");
         end
         if (forward_load) begin
            direct_checks++;
         end
      end
      if (equal_checks == 0 || direct_checks == 0) begin
         $fatal(1, "DF forwarding random bins empty");
      end
      $display("DF_UNIT %0d %0d", equal_checks, direct_checks);
      $display("PASS tb_forwarding_df");
      $finish;
   end
endmodule
