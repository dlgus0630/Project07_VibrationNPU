//------------------------------------------------------------
// vibration_core 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : vibration_core     (SV, fourier/rtl/core/vibration_core.sv)
//        vibration_core_ref (Verilog 참조, reference/verilog_2026-09/rtl/vibration_core.v)
//        vibration_core_vhd (VHDL, fourier/vhdl/vibration_core_fsm.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 확인 : 세 판에 같은 입력을 넣고 출력 12개(busy, done, cycles, npu_cycles, features, hidden, logits, class_id,
//        bram_en, bram_we, bram_addr, bram_wdata)를 신호마다 따로 비교한다(check_signal 한 줄에 신호 하나).
//        1단계 리셋 전 → SystemVerilog와 Verilog 참조는 bram_wdata를 뺀 모든 출력을 비교한다.
//                        VHDL은 상태가 integer라 리셋 전에도 IDLE이어서 BRAM 포트 출력(bram_en, bram_we,
//                        bram_addr, bram_wdata)이 X가 아닌 값이다. 리셋 전에는 이 넷을 빼고 비교하고 기록한다.
//        2단계 무작위 → 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 출력을 세 판 모두 비교한다(매 클럭).
//                       bram_rdata는 처리를 시작할 때 고른 방식(무작위, 하위 16비트 ±최대, 작은 진폭, 상수)으로
//                       매 클럭 바꾼다. 상위 16비트도 무작위로 넣어 세 판 모두 무시하는지 본다.
//                       리셋은 FFT 구간에서는 드물게, NPU·결과 기록 구간에서는 자주 넣어
//                       단계마다 처리 중 리셋을 만든다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_vibration_core_equivalence …"를 출력하고 끝낸다.
//        모두 같고 조합이 모두 나오면 "TEST PASS tb_vibration_core_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_vibration_core_equivalence;
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;
   import npu_pkg::*;
   import core_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned CYCLES          = 400_000;
   localparam int unsigned SEED            = 20261207;
   localparam int unsigned RESET_CYCLES    = 2;
   localparam int unsigned RST_RANGE_FFT   = 8192;
   localparam int unsigned RST_RANGE_LATE  = 48;     // NPU·결과 기록 구간
   localparam int unsigned START_RANGE     = 8;
   localparam int unsigned HOLD_RANGE      = 4;
   localparam int unsigned HOLD_MAX        = 1000;
   localparam int unsigned MODES           = 4;
   localparam int unsigned SMALL_RANGE     = 256;
   // 시간 상수 : CLK_HALF는 반 주기 (주기 10 ns), PRE_RESET은 첫 상승 에지 전 비교 시각
   localparam realtime     CLK_HALF        = 5ns;
   localparam realtime     PRE_RESET       = 1ns;
   localparam int unsigned VALUE_W         = INT32_W;  // 비교 task의 값 폭 (가장 넓은 출력이 32비트)

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 세 판 공통 입력)
   logic                     clk        = 1'b0;
   logic                     rst        = 1'b1;
   logic                     start      = 1'b0;
   logic [BRAM_DATA_W-1:0]   bram_rdata = '0;

   // 읽는 선 : SystemVerilog판 출력
   logic                     busy_sv;
   logic                     done_sv;
   logic [CORE_CYCLES_W-1:0] cycles_sv;
   logic [NPU_CYCLES_W-1:0]  npu_cycles_sv;
   logic [FEATURE_W-1:0]     features_sv;
   logic [NPU_HIDDEN_W-1:0]  hidden_sv;
   logic [NPU_LOGITS_W-1:0]  logits_sv;
   logic                     class_sv;
   logic                     bram_en_sv;
   logic [BRAM_WE_W-1:0]     bram_we_sv;
   logic [BRAM_ADDR_W-1:0]   bram_addr_sv;
   logic [BRAM_DATA_W-1:0]   bram_wdata_sv;

   // 읽는 선 : Verilog 참조 출력
   logic                     busy_ref;
   logic                     done_ref;
   logic [CORE_CYCLES_W-1:0] cycles_ref;
   logic [NPU_CYCLES_W-1:0]  npu_cycles_ref;
   logic [FEATURE_W-1:0]     features_ref;
   logic [NPU_HIDDEN_W-1:0]  hidden_ref;
   logic [NPU_LOGITS_W-1:0]  logits_ref;
   logic                     class_ref;
   logic                     bram_en_ref;
   logic [BRAM_WE_W-1:0]     bram_we_ref;
   logic [BRAM_ADDR_W-1:0]   bram_addr_ref;
   logic [BRAM_DATA_W-1:0]   bram_wdata_ref;

   // 읽는 선 : VHDL 출력
   logic                     busy_vhd;
   logic                     done_vhd;
   logic [CORE_CYCLES_W-1:0] cycles_vhd;
   logic [NPU_CYCLES_W-1:0]  npu_cycles_vhd;
   logic [FEATURE_W-1:0]     features_vhd;
   logic [NPU_HIDDEN_W-1:0]  hidden_vhd;
   logic [NPU_LOGITS_W-1:0]  logits_vhd;
   logic                     class_vhd;
   logic                     bram_en_vhd;
   logic [BRAM_WE_W-1:0]     bram_we_vhd;
   logic [BRAM_ADDR_W-1:0]   bram_addr_vhd;
   logic [BRAM_DATA_W-1:0]   bram_wdata_vhd;

   //---------------------------------------------------------
   // 판정·감시용 변수 : 난수 시드, 입력 방식, start 유지 길이, 조합별 실행 횟수
   //---------------------------------------------------------
   int          seed = SEED;
   int unsigned mode            = 0;
   logic [BRAM_DATA_W-1:0] constant_word = '0;
   int unsigned hold_left       = 0;
   int unsigned checks          = 0;
   int unsigned resets          = 0;
   int unsigned resets_fft      = 0;
   int unsigned resets_npu      = 0;
   int unsigned resets_store    = 0;
   int unsigned starts_accepted = 0;
   int unsigned starts_ignored  = 0;
   int unsigned back_to_back    = 0;
   int unsigned dones           = 0;
   int unsigned result_writes   = 0;
   int unsigned class_one       = 0;
   int unsigned mode_runs [MODES];


   //---------------------------------------------------------
   // 재현 가능한 난수
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = vibration_core 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   vibration_core u_sv (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .busy       (busy_sv),
      .done       (done_sv),
      .cycles     (cycles_sv),
      .npu_cycles (npu_cycles_sv),
      .features   (features_sv),
      .hidden     (hidden_sv),
      .logits     (logits_sv),
      .class_id   (class_sv),
      .bram_en    (bram_en_sv),
      .bram_we    (bram_we_sv),
      .bram_addr  (bram_addr_sv),
      .bram_wdata (bram_wdata_sv),
      .bram_rdata (bram_rdata)
   );

   vibration_core_ref u_ref (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .busy       (busy_ref),
      .done       (done_ref),
      .cycles     (cycles_ref),
      .npu_cycles (npu_cycles_ref),
      .features   (features_ref),
      .hidden     (hidden_ref),
      .logits     (logits_ref),
      .class_id   (class_ref),
      .bram_en    (bram_en_ref),
      .bram_we    (bram_we_ref),
      .bram_addr  (bram_addr_ref),
      .bram_wdata (bram_wdata_ref),
      .bram_rdata (bram_rdata)
   );

   vibration_core_vhd u_vhd (
      .clk        (clk),
      .rst        (rst),
      .start      (start),
      .busy       (busy_vhd),
      .done       (done_vhd),
      .cycles     (cycles_vhd),
      .npu_cycles (npu_cycles_vhd),
      .features   (features_vhd),
      .hidden     (hidden_vhd),
      .logits     (logits_vhd),
      .class_id   (class_vhd),
      .bram_en    (bram_en_vhd),
      .bram_we    (bram_we_vhd),
      .bram_addr  (bram_addr_vhd),
      .bram_wdata (bram_wdata_vhd),
      .bram_rdata (bram_rdata)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 0에서 시작해 반 주기마다 뒤집는다
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #CLK_HALF clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task : 비교
   //---------------------------------------------------------
   // 신호 하나를 세 판에서 비교한다. 다르면 신호 이름과 세 값을 보이고 멈춘다.
   task automatic check_signal(input string              name,
                               input int unsigned        cycle,
                               input logic [VALUE_W-1:0] value_sv,
                               input logic [VALUE_W-1:0] value_ref,
                               input logic [VALUE_W-1:0] value_vhd);
      if (value_sv !== value_ref || value_sv !== value_vhd) begin
         $display("TEST FAIL tb_vibration_core_equivalence %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                  name, cycle, $realtime, value_sv, value_ref, value_vhd);
         $finish;
      end
   endtask

   // 리셋 전 비교용 : 두 판만 비교한다.
   task automatic check_pair(input string              name,
                             input string              other,
                             input logic [VALUE_W-1:0] value_sv,
                             input logic [VALUE_W-1:0] value_other);
      if (value_sv !== value_other) begin
         $display("TEST FAIL tb_vibration_core_equivalence %s before reset (SystemVerilog vs %s) at %0t ps: sv=%h %s=%h",
                  name, other, $realtime, value_sv, other, value_other);
         $finish;
      end
   endtask

   task automatic compare(input int unsigned cycle);
      checks++;
      check_signal("busy",       cycle, busy_sv,       busy_ref,       busy_vhd);
      check_signal("done",       cycle, done_sv,       done_ref,       done_vhd);
      check_signal("cycles",     cycle, cycles_sv,     cycles_ref,     cycles_vhd);
      check_signal("npu_cycles", cycle, npu_cycles_sv, npu_cycles_ref, npu_cycles_vhd);
      check_signal("features",   cycle, features_sv,   features_ref,   features_vhd);
      check_signal("hidden",     cycle, hidden_sv,     hidden_ref,     hidden_vhd);
      check_signal("logits",     cycle, logits_sv,     logits_ref,     logits_vhd);
      check_signal("class_id",   cycle, class_sv,      class_ref,      class_vhd);
      check_signal("bram_en",    cycle, bram_en_sv,    bram_en_ref,    bram_en_vhd);
      check_signal("bram_we",    cycle, bram_we_sv,    bram_we_ref,    bram_we_vhd);
      check_signal("bram_addr",  cycle, bram_addr_sv,  bram_addr_ref,  bram_addr_vhd);
      check_signal("bram_wdata", cycle, bram_wdata_sv, bram_wdata_ref, bram_wdata_vhd);
   endtask

   // 리셋 전 비교.
   // Verilog 참조의 bram_wdata는 always @(*)라 입력이 바뀌기 전에는 한 번도 계산되지 않아 32비트 모두 X다.
   // SystemVerilog always_comb는 시각 0에 한 번 계산되므로(IEEE 1800-2017 9.2.2.2.2) else 갈래 값 0000000X가 된다.
   // 시뮬레이터의 시각 0 평가 차이일 뿐이므로 리셋 전에는 bram_wdata를 빼고,
   // VHDL과는 BRAM 포트 넷 네 개를 빼고 비교한다.
   task automatic check_before_reset();
      checks++;
      // SystemVerilog와 Verilog 참조 : bram_wdata만 뺀다.
      check_pair("busy",       "ref", busy_sv,       busy_ref);
      check_pair("done",       "ref", done_sv,       done_ref);
      check_pair("cycles",     "ref", cycles_sv,     cycles_ref);
      check_pair("npu_cycles", "ref", npu_cycles_sv, npu_cycles_ref);
      check_pair("features",   "ref", features_sv,   features_ref);
      check_pair("hidden",     "ref", hidden_sv,     hidden_ref);
      check_pair("logits",     "ref", logits_sv,     logits_ref);
      check_pair("class_id",   "ref", class_sv,      class_ref);
      check_pair("bram_en",    "ref", bram_en_sv,    bram_en_ref);
      check_pair("bram_we",    "ref", bram_we_sv,    bram_we_ref);
      check_pair("bram_addr",  "ref", bram_addr_sv,  bram_addr_ref);
      // SystemVerilog와 VHDL : BRAM 포트 넷(bram_en, bram_we, bram_addr, bram_wdata)을 뺀다.
      check_pair("busy",       "vhd", busy_sv,       busy_vhd);
      check_pair("done",       "vhd", done_sv,       done_vhd);
      check_pair("cycles",     "vhd", cycles_sv,     cycles_vhd);
      check_pair("npu_cycles", "vhd", npu_cycles_sv, npu_cycles_vhd);
      check_pair("features",   "vhd", features_sv,   features_vhd);
      check_pair("hidden",     "vhd", hidden_sv,     hidden_vhd);
      check_pair("logits",     "vhd", logits_sv,     logits_vhd);
      check_pair("class_id",   "vhd", class_sv,      class_vhd);
      $display("tb_vibration_core_equivalence before first reset: bram_wdata sv=%h ref=%h (always_comb evaluates at time 0, always @(*) does not); BRAM port en/we/addr/wdata sv=%b/%h/%h/%h ref=%b/%h/%h/%h vhd=%b/%h/%h/%h (VHDL integer state starts at IDLE); other outputs all equal",
               bram_wdata_sv, bram_wdata_ref,
               bram_en_sv,  bram_we_sv,  bram_addr_sv,  bram_wdata_sv,
               bram_en_ref, bram_we_ref, bram_addr_ref, bram_wdata_ref,
               bram_en_vhd, bram_we_vhd, bram_addr_vhd, bram_wdata_vhd);
   endtask


   //---------------------------------------------------------
   // BRAM 읽기 word : 처리를 시작할 때 고른 방식(mode)으로 매 클럭 만든다
   // 상위 16비트는 언제나 무작위
   //---------------------------------------------------------
   function automatic logic [BRAM_DATA_W-1:0] next_word();
      logic [INT16_W-1:0] upper;
      upper = INT16_W'($random(seed));
      case (mode)
         0:       return {upper, INT16_W'($random(seed))};
         1:       return {upper, ($random(seed) & 1) ? INT16_W'(INT16_MAX) : INT16_W'(INT16_MIN)};
         2:       return {upper, INT16_W'(int'(random_below(SMALL_RANGE)) - int'(SMALL_RANGE / 2))};
         default: return constant_word;
      endcase
   endfunction


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      logic late_phase;

      foreach (mode_runs[k]) begin
         mode_runs[k] = 0;
      end

      // 1단계 : 리셋 전
      #PRE_RESET;
      check_before_reset();

      repeat (RESET_CYCLES) @(negedge clk);
      compare(0);

      // 2단계 : 무작위
      for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
         late_phase = (u_sv.state == CORE_NSTART || u_sv.state == CORE_NWAIT || u_sv.state == CORE_STORE);
         rst = (random_below(late_phase ? RST_RANGE_LATE : RST_RANGE_FFT) == 0);
         if (hold_left > 0) begin
            start = 1'b1;
            hold_left--;
         end
         else if (random_below(START_RANGE) == 0) begin
            start = 1'b1;
            if (random_below(HOLD_RANGE) == 0) begin
               hold_left = random_below(HOLD_MAX);
            end
         end
         else begin
            start = 1'b0;
         end

         resets += rst;
         if (rst && busy_sv) begin
            if (u_sv.state == CORE_STORE) begin
               resets_store++;
            end
            else if (late_phase) begin
               resets_npu++;
            end
            else begin
               resets_fft++;
            end
         end
         if (!rst && start) begin
            if (busy_sv) begin
               starts_ignored++;
            end
            else begin
               starts_accepted++;
               back_to_back += done_sv;
               mode = random_below(MODES);
               constant_word = $random(seed);
               mode_runs[mode]++;
            end
         end
         bram_rdata = next_word();
         @(negedge clk);
         compare(cycle);
         result_writes += (bram_we_sv == '1);
         if (done_sv) begin
            dones++;
            class_one += class_sv;
         end
      end

      if (resets_fft == 0 || resets_npu == 0 || resets_store == 0 || starts_ignored == 0 || back_to_back == 0 ||
          class_one == 0 || class_one == dones ||
          mode_runs[0] == 0 || mode_runs[1] == 0 || mode_runs[2] == 0 || mode_runs[3] == 0) begin
         $display("TEST FAIL tb_vibration_core_equivalence coverage: resets FFT %0d NPU %0d store %0d, ignored start %0d, back-to-back %0d, class 1 %0d of %0d, modes %0d %0d %0d %0d",
                  resets_fft, resets_npu, resets_store, starts_ignored, back_to_back, class_one, dones,
                  mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3]);
         $finish;
      end
      $display("TEST PASS tb_vibration_core_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles); %0d starts (modes %0d/%0d/%0d/%0d), %0d done, %0d result writes, %0d back-to-back, %0d ignored starts, %0d resets (during FFT %0d, NPU %0d, store %0d), class 1 %0d",
               checks, CYCLES, starts_accepted, mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3],
               dones, result_writes, back_to_back, starts_ignored, resets, resets_fft, resets_npu, resets_store,
               class_one);
      $finish;
   end

endmodule : tb_vibration_core_equivalence
