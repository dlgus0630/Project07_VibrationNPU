//------------------------------------------------------------
// df_checker : 비교 실험 DF 전용 load 직접 우회 SVA와 coverage (tb_pipeline 옆 두 번째 최상위, 관찰만)
//------------------------------------------------------------
// 영역 : RV32I SoC 비교 실험 alt_direct_fwd (rv32i_soc/experiments/alt_direct_fwd/verification)
// 동작 : 의존 관계를 파이프라인 레지스터에서 다시 구하므로 load_use_stall을 믿지 않는다.
// 확인 : SVA DF-1 ~ DF-7 (매 상승 에지, 리셋 중 제외)
//          DF-1 새 우회 값은 오류 없이 받은 load 응답이고 실행 단계가 실제로 의존할 때만 고른다.
//          DF-2 아직 EX/MEM에 있는 load의 값은 그 응답 클럭에만 실행 단계가 쓴다.
//          DF-3 쓴 피연산자는 정렬·확장한 응답 워드다 (rs1, rs2 각각).
//          DF-4 실행 단계와 WB 단계가 한 응답에서 같은 값을 받는다 (rs1, rs2 각각).
//          DF-5 쓸 수 있는 응답이 있으면 실행 단계가 기다리지 않는다 (이 실험의 목적).
//          DF-6 오류 응답은 쓰지도 우회하지도 않는다.
//          DF-7 쓸 수 있는 응답이 없으면 load 우회를 고르지 않는다 (기다리는 명령은 기본 피연산자를 본다).
// 출력 : halted를 처음 본 에지에 "DFCHECK" 줄 (coverage 14개, 아래 측정 값 순서)
//------------------------------------------------------------

module df_checker;
   import rv32_pkg::*;

   //---------------------------------------------------------
   // 관찰 신호 (tb_pipeline 계층에서 읽음)
   //---------------------------------------------------------
   logic       pending_load;       // EX/MEM에 레지스터를 쓰는, 유효하고 trap 아닌 load가 있음 (x0 제외)
   logic       dep_a;              // 실행 단계 rs1이 그 load 결과에 의존
   logic       dep_b;              // 실행 단계 rs2가 그 load 결과에 의존
   logic       dep;                // dep_a || dep_b
   logic       resp_ok;            // 이 클럭에 load 응답을 오류 없이 받음
   logic       resp_err;           // 이 클럭에 오류 응답을 받음
   logic       issue;              // 실행 단계가 명령을 냄
   logic [4:0] mem_rd;             // EX/MEM 명령의 rd

   //---------------------------------------------------------
   // coverage 값 (실행 단계가 load 값을 바로 쓴 경우를 종류별로 셈)
   //---------------------------------------------------------
   int         forwards;           // load 값을 바로 쓴 수
   int         alu;                // 그중 ALU 명령
   int         branch_taken;       // 그중 taken 분기
   int         branch_not_taken;   // 그중 not taken 분기
   int         jalr;               // 그중 JALR
   int         load_base;          // 그중 load 주소
   int         store_base;         // 그중 store 주소 (rs1)
   int         store_data;         // 그중 store 데이터 (rs2)
   int         redirects;          // 그중 redirect가 난 경우
   int         ex_traps;           // 그중 실행 단계 trap
   int         both_operands;      // 그중 두 피연산자 모두 같은 load
   int         older_wb_same_rd;   // 기다리는 동안 같은 rd를 쓰는 더 오래된 명령이 WB를 지난 클럭
   int         error_with_dep;     // 의존하는 load의 오류 응답
   int         waited_forwards;    // 한 클럭 이상 기다린 뒤 바로 쓴 수
   int         wait_age;           // 의존하는 실행 단계 명령이 이 load를 기다린 클럭 수
   bit         reported;           // DFCHECK 줄을 냈음

   assign mem_rd = tb_pipeline.dut.ex_mem.instruction[11:7];
   assign pending_load = tb_pipeline.dut.ex_mem.valid && !tb_pipeline.dut.ex_mem.trap &&
                         tb_pipeline.dut.ex_mem.load && tb_pipeline.dut.ex_mem.rd_write && mem_rd != 0;
   assign dep_a = tb_pipeline.dut.id_ex.valid && pending_load &&
                  tb_pipeline.dut.id_ex.use_rs1 && tb_pipeline.dut.id_ex.rs1 == mem_rd;
   assign dep_b = tb_pipeline.dut.id_ex.valid && pending_load &&
                  tb_pipeline.dut.id_ex.use_rs2 && tb_pipeline.dut.id_ex.rs2 == mem_rd;
   assign dep = dep_a || dep_b;
   assign resp_ok = tb_pipeline.dut.mem_complete && !tb_pipeline.dut.mem_trap;
   assign resp_err = tb_pipeline.dut.data_resp_valid && tb_pipeline.dut.data_resp_ready &&
                     tb_pipeline.dut.data_resp_error;
   assign issue = tb_pipeline.dut.ex_issue;


   //---------------------------------------------------------
   // SVA (리셋 중 제외)
   //---------------------------------------------------------
   // DF-1 : 새 우회 값은 오류 없이 받은 load 응답이고, 유효한 실행 단계 명령이 실제로 의존할 때만 고른다
   //        (x0은 pending_load에서 뺐다).
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      tb_pipeline.dut.forward_load |-> tb_pipeline.dut.load_data_valid && dep &&
      tb_pipeline.dut.data_resp_valid && tb_pipeline.dut.data_resp_ready &&
      !tb_pipeline.dut.data_resp_error && tb_pipeline.dut.ex_mem.load)
   else $fatal(1, "DF forwarded without an accepted load response");

   // DF-2 : 아직 EX/MEM에 있는 load의 값은 그 응답 클럭에만 실행 단계가 쓴다.
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      dep && issue |-> resp_ok && tb_pipeline.dut.forward_load)
   else $fatal(1, "EX consumed an EX/MEM load before its response");

   // DF-3 : 쓴 피연산자는 정렬·확장한 응답 워드다.
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      dep_a && issue |-> tb_pipeline.dut.operand_a == tb_pipeline.dut.mem_load_value)
   else $fatal(1, "Forwarded rs1 differs from the load response");
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      dep_b && issue |-> tb_pipeline.dut.operand_b == tb_pipeline.dut.mem_load_value)
   else $fatal(1, "Forwarded rs2 differs from the load response");

   // DF-4 : 실행 단계와 WB 단계가 한 응답에서 같은 값을 받는다.
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      dep_a && issue |=> tb_pipeline.dut.mem_wb.valid && !tb_pipeline.dut.mem_wb.trap &&
      tb_pipeline.dut.mem_wb.value == $past(tb_pipeline.dut.operand_a))
   else $fatal(1, "WB value differs from the rs1 value forwarded to EX");
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      dep_b && issue |=> tb_pipeline.dut.mem_wb.valid && !tb_pipeline.dut.mem_wb.trap &&
      tb_pipeline.dut.mem_wb.value == $past(tb_pipeline.dut.operand_b))
   else $fatal(1, "WB value differs from the rs2 value forwarded to EX");

   // DF-5 : 이 실험의 목적. 쓸 수 있는 응답이 있으면 실행 단계가 기다리지 않는다.
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      dep && resp_ok |-> issue)
   else $fatal(1, "Load-use bubble in the DF variant");

   // DF-6 : 오류 응답은 쓰지도 우회하지도 않는다.
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      resp_err |-> !issue && !tb_pipeline.dut.forward_load)
   else $fatal(1, "Error load response reached EX");

   // DF-7 : 쓸 수 있는 응답이 없으면 피연산자 경로가 기본 선택과 같다.
   //        그래서 기다리는 실행 단계 명령은 기본 피연산자를 그대로 본다.
   assert property (@(posedge tb_pipeline.clk) disable iff (tb_pipeline.reset)
      !tb_pipeline.dut.load_data_valid |-> !tb_pipeline.dut.forward_load)
   else $fatal(1, "Load source selected outside a response cycle");


   //---------------------------------------------------------
   // coverage 세기 (상승 에지, 블로킹 대입, halted를 처음 본 에지까지)
   //---------------------------------------------------------
   always @(posedge tb_pipeline.clk) begin : coverage_proc
      if (tb_pipeline.reset) begin
         forwards = 0;
         waited_forwards = 0;
         alu = 0;
         branch_taken = 0;
         branch_not_taken = 0;
         jalr = 0;
         load_base = 0;
         store_base = 0;
         store_data = 0;
         redirects = 0;
         ex_traps = 0;
         both_operands = 0;
         older_wb_same_rd = 0;
         error_with_dep = 0;
         wait_age = 0;
         reported = 0;
      end
      else if (!reported) begin
         if (resp_err && dep) begin
            error_with_dep++;
         end
         // 실행 단계가 더 어린 load를 기다리는 동안 같은 레지스터를 쓰는 더 오래된 명령이 retire한다.
         if (dep && !issue && tb_pipeline.dut.wb_write && tb_pipeline.dut.wb_rd == mem_rd) begin
            older_wb_same_rd++;
         end
         if (dep && issue) begin
            forwards++;
            if (wait_age > 0) begin
               waited_forwards++;
            end
            if (dep_a && dep_b) begin
               both_operands++;
            end
            if (tb_pipeline.dut.pipeline_redirect) begin
               redirects++;
            end
            if (tb_pipeline.dut.ex_trap) begin
               ex_traps++;
            end
            case (tb_pipeline.dut.id_ex.kind)
               OP_ALU: alu++;
               OP_BRANCH: begin
                  if (tb_pipeline.dut.ex_redirect) begin
                     branch_taken++;
                  end
                  else begin
                     branch_not_taken++;
                  end
               end
               OP_JALR: jalr++;
               OP_LOAD: load_base++;
               OP_STORE: begin
                  if (dep_a) begin
                     store_base++;
                  end
                  if (dep_b) begin
                     store_data++;
                  end
               end
               default: ;
            endcase
         end
         // 의존하는 실행 단계 명령이 이 load를 이미 기다린 클럭 수
         wait_age = (dep && !issue) ? wait_age + 1 : 0;
         if (tb_pipeline.dut.halted) begin
            reported = 1;
            $display("DFCHECK %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                     forwards, waited_forwards, alu, branch_taken, branch_not_taken, jalr,
                     load_base, store_base, store_data, redirects, ex_traps, both_operands,
                     older_wb_same_rd, error_with_dep);
         end
      end
   end
endmodule
