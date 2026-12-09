//------------------------------------------------------------
// load_use_probe : load-use 대기 측정 (tb_pipeline 옆 두 번째 최상위, 관찰만)
//------------------------------------------------------------
// 영역 : RV32I SoC 비교 실험 alt_direct_fwd (rv32i_soc/experiments/alt_direct_fwd/verification)
// 동작 : 기본 core와 비교 실험 DF에 같은 뜻으로 있는 신호만 계층 이름으로 읽어, 두 빌드를 같은 정의로 잰다.
//        아무것도 구동하지 않는다.
// 정의 : dep      실행 단계의 유효한 명령이, EX/MEM 단계의 유효하고 trap이 아닌 load가 쓰는 레지스터를 읽는다
//                 (x0 제외). 파이프라인 레지스터로만 구하며 load_use_stall과 무관하다.
//        resp_ok  이 클럭에 EX/MEM 단계 load 응답을 오류 없이 받는다.
// 출력 : PROBE <cycles> <trace> <dep_wait> <dep_at_response> <dep_bubble> <dep_issue>
//          cycles           리셋을 푼 뒤 halted를 본 상승 에지까지의 상승 에지 수
//          trace            그 에지까지 본 retire 수
//          dep_wait         dep && !ex_issue (실행 단계가 load를 기다린 모든 클럭)
//          dep_at_response  dep && resp_ok (응답까지 간 load-use 쌍마다 하나)
//          dep_bubble       dep && resp_ok && !ex_issue (응답이 있는데도 실행 단계가 기다림)
//          dep_issue        dep && ex_issue (아직 EX/MEM에 있는 load의 값을 실행 단계가 씀)
//------------------------------------------------------------

module load_use_probe;

   //---------------------------------------------------------
   // 관찰 신호 (tb_pipeline 계층에서 읽음)
   //---------------------------------------------------------
   logic       reset;              // TB 리셋
   logic       halted;             // core 정지
   logic       trace_valid;        // retire 한 건
   logic       ex_issue;           // 실행 단계가 명령을 냄
   logic       id_valid;           // ID/EX 명령 유효
   logic       resp_ok;            // load 응답을 오류 없이 받음
   logic       pending_load;       // EX/MEM에 레지스터를 쓰는 load가 있음
   logic       dep;                // 실행 단계 명령이 그 load 결과를 읽음
   logic [4:0] mem_rd;             // EX/MEM 명령의 rd

   //---------------------------------------------------------
   // 측정 값
   //---------------------------------------------------------
   int         cycles;             // 리셋 해제 뒤 상승 에지 수
   int         trace;              // retire 수
   int         dep_wait;           // 위 정의 참고
   int         dep_at_response;
   int         dep_bubble;
   int         dep_issue;
   bit         reported;           // PROBE 줄을 냈음

   assign reset = tb_pipeline.reset;
   assign halted = tb_pipeline.dut.halted;
   assign trace_valid = tb_pipeline.dut.trace_valid;
   assign ex_issue = tb_pipeline.dut.ex_issue;
   assign id_valid = tb_pipeline.dut.id_ex.valid;
   assign mem_rd = tb_pipeline.dut.ex_mem.instruction[11:7];
   assign pending_load = tb_pipeline.dut.ex_mem.valid && !tb_pipeline.dut.ex_mem.trap &&
                         tb_pipeline.dut.ex_mem.load && tb_pipeline.dut.ex_mem.rd_write && mem_rd != 0;
   assign dep = id_valid && pending_load &&
                ((tb_pipeline.dut.id_ex.use_rs1 && tb_pipeline.dut.id_ex.rs1 == mem_rd) ||
                 (tb_pipeline.dut.id_ex.use_rs2 && tb_pipeline.dut.id_ex.rs2 == mem_rd));
   assign resp_ok = tb_pipeline.dut.mem_complete && !tb_pipeline.dut.mem_trap;

   //---------------------------------------------------------
   // 측정 : 매 상승 에지
   // 블로킹 대입을 쓴다. 카운터는 이 probe만 쓰고, halted를 처음 본 에지까지 보고에 넣는다.
   //---------------------------------------------------------
   always @(posedge tb_pipeline.clk) begin : probe_proc
      if (reset) begin
         cycles = 0;
         trace = 0;
         dep_wait = 0;
         dep_at_response = 0;
         dep_bubble = 0;
         dep_issue = 0;
         reported = 0;
      end
      else if (!reported) begin
         cycles++;
         if (dep && !ex_issue) begin
            dep_wait++;
         end
         if (dep && resp_ok) begin
            dep_at_response++;
         end
         if (dep && resp_ok && !ex_issue) begin
            dep_bubble++;
         end
         if (dep && ex_issue) begin
            dep_issue++;
         end
         if (trace_valid) begin
            trace++;
         end
         if (halted) begin
            reported = 1;
            $display("PROBE %0d %0d %0d %0d %0d %0d", cycles, trace,
                     dep_wait, dep_at_response, dep_bubble, dep_issue);
         end
      end
   end
endmodule
