//------------------------------------------------------------
// vibration_core 모듈 단독 TB
//------------------------------------------------------------
// DUT  : fourier/rtl/accel/vibration_core.sv
// 확인 : TC1 리셋 → 리셋 뒤 출력 0, 쉬는 동안 BRAM 포트 사용 없음
//        TC2 Golden → samples.mem 20개 창 → BRAM 결과 11 word (feature·hidden 0 확장, logit 부호 확장, class),
//                     출력 포트(features, hidden, logits, class_id), 입력 word 0 ~ 63 보존, npu_cycles 18,
//                     정확히 833클럭째 done과 cycles 833, 읽기 주소 0 ~ 63 순서, 쓰기 주소 256 ~ 266 순서
//        TC3 처리 중 start → 무시
//        TC4 연속 처리 → start 유지
//        TC5 단계별 리셋 → FFT 입력, FFT 계산, NPU, 결과 기록 중 리셋 뒤 멈추고 다시 처리
//        A1 ~ A5 (SVA) done 한 클럭, done이면 busy 0, busy 833클럭 유지, 쓰기는 bram_en과 함께 4바이트 모두,
//                      busy 중 끊김 없음 (옛 busy gap 검사)
// BRAM 모델 : 포트 B. 4바이트 쓰기는 word 256 ~ 266만, 부분 쓰기는 금지. sample 읽기는 다음 클럭에 데이터.
// 근거 : 원래 위치 fourier/tb_vhdl/tb_core.sv, reference/verilog_2026-09/tb/tb_core.v. 대응은 docs/tb_migration_map.md
// 판정 : 처음 FAIL에서 "TEST FAIL tb_vibration_core …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_vibration_core;
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
   import npu_pkg::*;
   import core_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_HALF : 반 주기 (주기 10 ns), TIMEOUT : 이 시간 안에 끝나지 않으면 FAIL
   localparam realtime     CLK_HALF     = 5ns;
   localparam realtime     TIMEOUT      = 50ms;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned GOLDEN_CASES = 20;
   localparam int unsigned RESET_CYCLES = 4;
   localparam int unsigned BRAM_WORDS   = 2 ** BRAM_ADDR_W;
   localparam logic [BRAM_DATA_W-1:0] POISON = 32'hDEAD_BEEF;   // 처리 전 결과 word에 넣는 값
   localparam int unsigned BUSY_START_AT = 400;                 // TC3 : start를 넣는 처리 중 클럭
   localparam int unsigned IDLE_CHECK    = 900;                 // TC5 : 리셋 뒤 멈췄는지 보는 클럭 수
   localparam int unsigned MIN_DONES     = 2;                   // SVA 앞 조건이 참이어야 하는 최소 횟수
   // TC5 리셋 시점 : FFT 입력 중, FFT 계산 중, NPU 중, 결과 기록 중 (start 수락 뒤 클럭)
   localparam int unsigned RESET_POINTS [4] = '{40, 500, 1 + FFT_LATENCY + 1 + 1 + 5, CORE_LATENCY - 3};

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic                     clk        = 1'b0;   // 클럭
   logic                     rst        = 1'b1;   // 동기 리셋 (active high : '1' = 리셋)
   logic                     start      = 1'b0;   // 처리 시작

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic                     busy;                // 처리 중
   logic                     done;                // 처리 끝 (한 클럭)
   logic [CORE_CYCLES_W-1:0] cycles;              // 전체 처리 클럭 수
   logic [NPU_CYCLES_W-1:0]  npu_cycles;          // NPU 처리 클럭 수
   logic [FEATURE_W-1:0]     features;            // 대역 특징 4바이트
   logic [NPU_HIDDEN_W-1:0]  hidden;              // 은닉층 4바이트
   logic [NPU_LOGITS_W-1:0]  logits;              // 로짓 2바이트
   logic                     class_id;            // 분류 결과
   logic                     bram_en;             // BRAM 포트 B 사용
   logic [BRAM_WE_W-1:0]     bram_we;             // BRAM 바이트 쓰기
   logic [BRAM_ADDR_W-1:0]   bram_addr;           // BRAM word 주소
   logic [BRAM_DATA_W-1:0]   bram_wdata;          // BRAM 쓰기 값

   // BRAM 모델이 넣는 선
   logic [BRAM_DATA_W-1:0]   bram_rdata = '0;     // BRAM 읽기 값 (bram_model_proc)

   //---------------------------------------------------------
   // BRAM 모델 메모리와 Golden 자료
   //---------------------------------------------------------
   logic [BRAM_DATA_W-1:0] bram_memory [BRAM_WORDS];
   logic [INT16_W-1:0]     golden_samples  [GOLDEN_CASES * FFT_POINTS];
   logic [INT8_W-1:0]      golden_features [GOLDEN_CASES * FEATURE_BANDS];
   logic [INT8_W-1:0]      golden_hidden   [GOLDEN_CASES * NPU_HIDDEN];
   logic [INT8_W-1:0]      golden_logits   [GOLDEN_CASES * NPU_OUTPUTS];
   logic [INT8_W-1:0]      golden_class    [GOLDEN_CASES];

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   int unsigned reads        = 0;         // 이번 처리의 BRAM 읽기 수
   int unsigned writes       = 0;         // 이번 처리의 BRAM 쓰기 수
   int unsigned dones        = 0;         // done 클럭 수 (SVA A1, A2 실행 확인)
   int unsigned busy_runs    = 0;         // busy 상승 수 (SVA A3 실행 확인)
   logic        launched     = 1'b0;      // start를 낸 뒤 done까지 '1' (SVA A5)


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = vibration_core 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   vibration_core dut (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .busy       (busy),
      .done       (done),
      .cycles     (cycles),
      .npu_cycles (npu_cycles),
      .features   (features),
      .hidden     (hidden),
      .logits     (logits),
      .class_id   (class_id),
      .bram_en    (bram_en),
      .bram_we    (bram_we),
      .bram_addr  (bram_addr),
      .bram_wdata (bram_wdata),
      .bram_rdata (bram_rdata)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task
   //---------------------------------------------------------
   // FAIL : 메시지와 시각을 출력하고 시뮬레이션을 끝낸다.
   task automatic fail(input string message);
      $display("TEST FAIL tb_vibration_core %s at %0t ps", message, $realtime);
      $finish;
   endtask


   //---------------------------------------------------------
   // BRAM 포트 B 모델과 주소 순서 확인
   // 4바이트 쓰기 : 결과 word(RESULT_BASE ~ RESULT_BASE + RESULT_LAST)만 차례로
   // 읽기 : 입력 word 0 ~ 63을 차례로, 다음 클럭에 bram_rdata. 부분 쓰기는 FAIL
   //---------------------------------------------------------
   always @(posedge clk) begin : bram_model_proc
      if (bram_en) begin
         if (bram_we == '1) begin
            if (bram_addr < RESULT_BASE || bram_addr > RESULT_BASE + RESULT_LAST) begin
               fail("illegal write");
            end
            if (bram_addr !== BRAM_ADDR_W'(RESULT_BASE + writes)) begin
               fail($sformatf("write order: %0d at write %0d", bram_addr, writes));
            end
            bram_memory[bram_addr] <= bram_wdata;
            writes++;
         end
         else if (bram_we == '0) begin
            if (bram_addr !== BRAM_ADDR_W'(reads) || reads >= FFT_POINTS) begin
               fail($sformatf("read order: %0d at read %0d", bram_addr, reads));
            end
            bram_rdata <= bram_memory[bram_addr];
            reads++;
         end
         else begin
            fail("byte enable");
         end
      end
   end


   //---------------------------------------------------------
   // 연속 감시 : SVA와 실행 횟수
   //---------------------------------------------------------
   a_done_pulse : assert property (@(posedge clk) done |=> !done)
      else fail("A1 done longer than one clock");
   a_done_idle : assert property (@(posedge clk) done |-> !busy && cycles == CORE_LATENCY)
      else fail("A2 done while busy or cycles not 833");
   a_busy_length : assert property (@(posedge clk) disable iff (rst)
                                    $rose(busy) |-> busy [*CORE_LATENCY] ##1 !busy)
      else fail("A3 busy length");
   a_write_full : assert property (@(posedge clk) bram_we != '0 |-> bram_en && bram_we == '1)
      else fail("A4 partial or disabled write");
   a_no_busy_gap : assert property (@(posedge clk) disable iff (rst) launched |-> busy || done)
      else fail("A5 busy gap");

   always @(posedge clk) begin : assertion_count_proc
      dones     += done;
      busy_runs += $rose(busy);
   end


   //---------------------------------------------------------
   // 공통 task : 창 싣기, 한 번 처리, 결과 확인
   //---------------------------------------------------------
   // Golden 창 하나를 입력 word에 싣고 결과 word를 POISON으로 채운다
   task automatic load_window(input int unsigned case_id);
      for (int unsigned k = 0; k < FFT_POINTS; k++) begin
         bram_memory[k] = BRAM_DATA_W'(golden_samples[case_id * FFT_POINTS + k]);
      end
      for (int unsigned k = 0; k < RESULT_WORDS; k++) begin
         bram_memory[RESULT_BASE + k] = POISON;
      end
   endtask

   // 한 번 처리 : start 한 클럭, 정확히 CORE_LATENCY 클럭째 done
   task automatic run_once(input string label);
      reads  = 0;
      writes = 0;
      start  = 1'b1;
      @(negedge clk);
      start    = 1'b0;
      launched = 1'b1;
      if (busy !== 1'b1) begin
         fail($sformatf("%s start not accepted", label));
      end
      for (int unsigned clock = 1; clock < CORE_LATENCY; clock++) begin
         @(negedge clk);
         if (done !== 1'b0) begin
            fail($sformatf("%s done too early at clock %0d", label, clock));
         end
      end
      @(negedge clk);
      launched = 1'b0;
      if (done !== 1'b1) begin
         fail($sformatf("%s done not at clock %0d", label, CORE_LATENCY));
      end
      if (busy !== 1'b0 || cycles !== CORE_LATENCY || npu_cycles !== NPU_LATENCY) begin
         fail($sformatf("%s completion contract (cycles %0d, npu_cycles %0d)", label, cycles, npu_cycles));
      end
      if (reads != FFT_POINTS || writes != RESULT_WORDS) begin
         fail($sformatf("%s reads %0d writes %0d", label, reads, writes));
      end
   endtask

   // 결과 word, 출력 포트, 입력 word 보존을 Golden과 비교한다
   task automatic check_window(input int unsigned case_id, input string label);
      logic [FEATURE_W-1:0]    expected_features;
      logic [NPU_HIDDEN_W-1:0] expected_hidden;
      logic [NPU_LOGITS_W-1:0] expected_logits;
      for (int unsigned k = 0; k < FEATURE_BANDS; k++) begin
         expected_features[k * INT8_W +: INT8_W] = golden_features[case_id * FEATURE_BANDS + k];
         if (bram_memory[RESULT_BASE + RESULT_FEATURE + k]
             !== BRAM_DATA_W'(golden_features[case_id * FEATURE_BANDS + k])) begin
            fail($sformatf("%s BRAM feature %0d", label, k));
         end
      end
      for (int unsigned k = 0; k < NPU_HIDDEN; k++) begin
         expected_hidden[k * INT8_W +: INT8_W] = golden_hidden[case_id * NPU_HIDDEN + k];
         if (bram_memory[RESULT_BASE + RESULT_HIDDEN + k]
             !== BRAM_DATA_W'(golden_hidden[case_id * NPU_HIDDEN + k])) begin
            fail($sformatf("%s BRAM hidden %0d", label, k));
         end
      end
      for (int unsigned k = 0; k < NPU_OUTPUTS; k++) begin
         expected_logits[k * INT8_W +: INT8_W] = golden_logits[case_id * NPU_OUTPUTS + k];
         if (bram_memory[RESULT_BASE + RESULT_LOGIT + k]
             !== BRAM_DATA_W'(int8_t'(golden_logits[case_id * NPU_OUTPUTS + k]))) begin
            fail($sformatf("%s BRAM logit %0d", label, k));
         end
      end
      if (bram_memory[RESULT_BASE + RESULT_CLASS] !== BRAM_DATA_W'(golden_class[case_id][0])) begin
         fail($sformatf("%s BRAM class", label));
      end
      if (features !== expected_features || hidden !== expected_hidden || logits !== expected_logits ||
          class_id !== golden_class[case_id][0]) begin
         fail($sformatf("%s output ports", label));
      end
      for (int unsigned k = 0; k < FFT_POINTS; k++) begin
         if (bram_memory[k] !== BRAM_DATA_W'(golden_samples[case_id * FFT_POINTS + k])) begin
            fail($sformatf("%s input word %0d modified", label, k));
         end
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   // 입력은 하강 에지에서 바꾸고 출력도 하강 에지에서 읽는다.
   //---------------------------------------------------------
   initial begin : stim_proc
      // Golden 자료 읽기 (값이 빠지면 FAIL)
      $readmemh("samples.mem", golden_samples);
      $readmemh("features.mem", golden_features);
      $readmemh("hidden.mem", golden_hidden);
      $readmemh("logits.mem", golden_logits);
      $readmemh("class.mem", golden_class);
      foreach (golden_samples[k]) begin
         if ($isunknown(golden_samples[k])) begin
            fail("missing input");
         end
      end
      foreach (golden_features[k]) begin
         if ($isunknown({golden_features[k], golden_hidden[k]})) begin
            fail("missing tensor");
         end
      end
      foreach (golden_logits[k]) begin
         if ($isunknown(golden_logits[k])) begin
            fail("missing logit");
         end
      end
      foreach (golden_class[k]) begin
         if ($isunknown(golden_class[k])) begin
            fail("missing class");
         end
      end

      // TC1 : 리셋 뒤 출력 0, 쉬는 동안 BRAM 포트 사용 없음
      repeat (RESET_CYCLES) @(negedge clk);
      if ({busy, done, cycles, npu_cycles, features, hidden, logits, class_id} !== '0) begin
         fail("TC1 outputs after reset");
      end
      rst = 1'b0;
      @(negedge clk);
      if (bram_en !== 1'b0 || bram_we !== '0) begin
         fail("TC1 BRAM port active while idle");
      end

      // TC2 : Golden 20개 창
      for (int unsigned case_id = 0; case_id < GOLDEN_CASES; case_id++) begin
         load_window(case_id);
         run_once($sformatf("TC2 case %0d", case_id));
         check_window(case_id, $sformatf("TC2 case %0d", case_id));
      end

      // TC3 : 처리 중 start (BUSY_START_AT번째 클럭)
      load_window(0);
      reads  = 0;
      writes = 0;
      start  = 1'b1;
      @(negedge clk);
      start    = 1'b0;
      launched = 1'b1;
      repeat (BUSY_START_AT - 1) @(negedge clk);
      start = 1'b1;
      @(negedge clk);
      start = 1'b0;
      repeat (CORE_LATENCY - BUSY_START_AT - 1) @(negedge clk);
      if (done !== 1'b0) begin
         fail("TC3 done too early");
      end
      @(negedge clk);
      launched = 1'b0;
      if (done !== 1'b1 || cycles !== CORE_LATENCY) begin
         fail("TC3 start during busy restarted the core");
      end
      check_window(0, "TC3");

      // TC4 : start를 계속 '1'로 둔 연속 처리
      load_window(1);
      reads  = 0;
      writes = 0;
      start  = 1'b1;
      @(negedge clk);
      repeat (CORE_LATENCY) @(negedge clk);
      if (done !== 1'b1) begin
         fail("TC4 first done");
      end
      check_window(1, "TC4 first");
      load_window(2);
      reads  = 0;
      writes = 0;
      @(negedge clk);
      if (busy !== 1'b1 || done !== 1'b0 || cycles !== '0) begin
         fail("TC4 next run did not start after done");
      end
      start = 1'b0;
      repeat (CORE_LATENCY) @(negedge clk);
      if (done !== 1'b1) begin
         fail("TC4 second done");
      end
      check_window(2, "TC4 second");

      // TC5 : 단계별 리셋 (RESET_POINTS), 리셋 뒤 멈췄는지 보고 다시 처리
      foreach (RESET_POINTS[point]) begin
         load_window(3);
         reads  = 0;
         writes = 0;
         start  = 1'b1;
         @(negedge clk);
         start = 1'b0;
         repeat (RESET_POINTS[point] - 1) @(negedge clk);
         rst = 1'b1;
         @(negedge clk);
         rst = 1'b0;
         if ({busy, done, cycles, features, hidden, logits, class_id, bram_en, bram_we} !== '0) begin
            fail($sformatf("TC5 outputs after reset at clock %0d", RESET_POINTS[point]));
         end
         repeat (IDLE_CHECK) begin
            @(negedge clk);
            if (busy !== 1'b0 || done !== 1'b0 || bram_en !== 1'b0) begin
               fail($sformatf("TC5 core continued after reset at clock %0d", RESET_POINTS[point]));
            end
         end
         load_window(4);
         run_once($sformatf("TC5 restart after reset at clock %0d", RESET_POINTS[point]));
         check_window(4, "TC5 restart");
      end

      if (dones < MIN_DONES || busy_runs < MIN_DONES) begin
         fail("SVA was not exercised");
      end
      $display("TEST PASS tb_vibration_core reset, 20 Golden windows (BRAM results, output ports, input preserved), %0d cycles, BRAM read/write order and ownership, start during busy, back-to-back, reset in FFT load/FFT/NPU/store; SVA done %0d busy runs %0d",
               CORE_LATENCY, dones, busy_runs);
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : TIMEOUT 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #TIMEOUT;
      fail("timeout");
   end

endmodule : tb_vibration_core
