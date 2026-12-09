//------------------------------------------------------------
// fft64_features 동등성 TB (SV · Verilog 참조 · VHDL)
//------------------------------------------------------------
// DUT  : fft64_features     (SV, fourier/rtl/fft/fft64_features.sv)
//        fft64_features_ref (Verilog 참조, reference/verilog_2026-09/rtl/fft64_features.v)
//        fft64_features_vhd (VHDL, fourier/vhdl/fft64_features_fsm.vhd)
//        _ref, _vhd 이름은 tools/run_sv_regression.py가 컴파일 사본을 만들 때 붙인다.
// 확인 : 세 판에 같은 입력을 넣고 sample_en, sample_addr, busy, done, features를 신호마다 따로 비교한다
//        (check_signal 한 줄에 신호 하나).
//        1단계 리셋 전 → 첫 상승 에지 전에 한 번 비교한다. SystemVerilog와 Verilog 참조는 모든 출력을 비교한다.
//                        VHDL은 상태가 integer라 리셋 전에도 IDLE이어서 sample_en이 0이다(Verilog 참조는 X).
//                        그래서 리셋 전에는 VHDL의 sample_en만 빼고 비교하고 그 값을 기록한다.
//        2단계 무작위 → 입력은 하강 에지에서 바꾸고, 다음 하강 에지에서 모든 출력을 세 판 모두 비교한다(매 클럭).
//                       done마다 SystemVerilog와 Verilog 참조의 64개 bin(내부 작업 메모리)도 비교한다.
//                       sample_data는 처리를 시작할 때 고른 방식(무작위, ±최대, 작은 진폭, 상수)으로
//                       매 클럭 바꾼다.
//        3단계 함수 → butterfly 포화는 정상 입력으로 닿지 않으므로, 포화·특징 양자화·bit-reverse 함수를
//                     SystemVerilog와 Verilog 참조에서 각각 계층 이름으로 불러 무작위·경계값으로 비교한다.
// 판정 : 처음 불일치에서 "TEST FAIL tb_fft64_features_equivalence …"를 출력하고 끝낸다.
//        모두 같고 조합이 모두 나오면 "TEST PASS tb_fft64_features_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_fft64_features_equivalence;
   import vibration_types_pkg::*;
   import constants_pkg::*;
   import fft_pkg::*;

   //---------------------------------------------------------
   // 시험 상수
   //---------------------------------------------------------
   localparam int unsigned CYCLES       = 400_000;
   localparam int unsigned SEED         = 20261207;
   localparam int unsigned RESET_CYCLES = 2;
   localparam int unsigned RST_RANGE    = 4096;   // rst = 1 확률 1/4096 (처리 중 리셋 포함)
   localparam int unsigned START_RANGE  = 8;      // 새 start 확률 1/8
   localparam int unsigned HOLD_RANGE   = 4;      // start를 여러 클럭 유지할 확률 1/4
   localparam int unsigned HOLD_MAX     = 1000;   // 유지 길이 (처리 중 무시되는 start, 연속 처리)
   localparam int unsigned MODES        = 4;      // 0 무작위, 1 ±최대, 2 작은 진폭, 3 상수
   localparam int unsigned SMALL_RANGE  = 256;
   localparam int unsigned FUNCTION_CHECKS = 100_000;
   // 시간 상수 : CLK_HALF는 반 주기 (주기 10 ns), PRE_RESET은 첫 상승 에지 전 비교 시각
   localparam realtime     CLK_HALF     = 5ns;
   localparam realtime     PRE_RESET    = 1ns;
   localparam int unsigned VALUE_W      = INT32_W;  // 비교 task의 값 폭 (가장 넓은 출력 features 32비트)

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 세 판 공통 입력)
   logic                  clk         = 1'b0;
   logic                  rst         = 1'b1;
   logic                  start       = 1'b0;
   int16_t                sample_data = '0;

   // 읽는 선 : SystemVerilog판 출력
   logic                  sample_en_sv;
   logic [FFT_ADDR_W-1:0] sample_addr_sv;
   logic                  busy_sv;
   logic                  done_sv;
   logic [FEATURE_W-1:0]  features_sv;

   // 읽는 선 : Verilog 참조 출력
   logic                  sample_en_ref;
   logic [FFT_ADDR_W-1:0] sample_addr_ref;
   logic                  busy_ref;
   logic                  done_ref;
   logic [FEATURE_W-1:0]  features_ref;

   // 읽는 선 : VHDL 출력
   logic                  sample_en_vhd;
   logic [FFT_ADDR_W-1:0] sample_addr_vhd;
   logic                  busy_vhd;
   logic                  done_vhd;
   logic [FEATURE_W-1:0]  features_vhd;

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   // 난수 시드, 입력 방식, start 유지 길이, 조합별 실행 횟수
   int          seed = SEED;
   int unsigned mode           = 0;
   int16_t      constant_value = '0;
   int unsigned hold_left      = 0;
   int unsigned checks         = 0;
   int unsigned resets         = 0;
   int unsigned resets_busy    = 0;
   int unsigned starts_accepted = 0;
   int unsigned starts_ignored = 0;
   int unsigned back_to_back   = 0;
   int unsigned dones          = 0;
   int unsigned bin_checks     = 0;
   int unsigned bins_at_max    = 0;
   int unsigned bins_at_min    = 0;
   int unsigned features_at_max = 0;
   int unsigned mode_runs [MODES];
   int unsigned half_saturated  = 0;
   // 3단계 함수 입력
   logic signed [FFT_SUM_W-1:0] half_input;
   logic [INT32_W-1:0]          feature_input;


   //---------------------------------------------------------
   // 재현 가능한 난수
   //---------------------------------------------------------
   function automatic int unsigned random_below(input int unsigned limit);
      return $unsigned($random(seed)) % limit;
   endfunction


   //---------------------------------------------------------
   // DUT 인스턴스 : 세 판
   // 왼쪽 = fft64_features 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   fft64_features u_sv (
      .clk         (clk),
      .rst         (rst),
      .start       (start),
      .sample_en   (sample_en_sv),
      .sample_addr (sample_addr_sv),
      .sample_data (sample_data),
      .busy        (busy_sv),
      .done        (done_sv),
      .features    (features_sv)
   );

   fft64_features_ref u_ref (
      .clk         (clk),
      .rst         (rst),
      .start       (start),
      .sample_en   (sample_en_ref),
      .sample_addr (sample_addr_ref),
      .sample_data (sample_data),
      .busy        (busy_ref),
      .done        (done_ref),
      .features    (features_ref)
   );

   fft64_features_vhd u_vhd (
      .clk         (clk),
      .rst         (rst),
      .start       (start),
      .sample_en   (sample_en_vhd),
      .sample_addr (sample_addr_vhd),
      .sample_data (sample_data),
      .busy        (busy_vhd),
      .done        (done_vhd),
      .features    (features_vhd)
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
         $display("TEST FAIL tb_fft64_features_equivalence %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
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
         $display("TEST FAIL tb_fft64_features_equivalence %s before reset (SystemVerilog vs %s) at %0t ps: sv=%h %s=%h",
                  name, other, $realtime, value_sv, other, value_other);
         $finish;
      end
   endtask

   // 리셋 뒤 출력이 0인지 확인한다(SystemVerilog판, 세 판이 같은 것은 compare가 확인).
   task automatic check_reset_zero(input string name, input logic [VALUE_W-1:0] value_sv);
      if (value_sv !== '0) begin
         $display("TEST FAIL tb_fft64_features_equivalence %s not cleared by reset at %0t ps: %h", name, $realtime,
                  value_sv);
         $finish;
      end
   endtask

   task automatic compare(input int unsigned cycle);
      checks++;
      check_signal("sample_en",   cycle, sample_en_sv,   sample_en_ref,   sample_en_vhd);
      check_signal("sample_addr", cycle, sample_addr_sv, sample_addr_ref, sample_addr_vhd);
      check_signal("busy",        cycle, busy_sv,        busy_ref,        busy_vhd);
      check_signal("done",        cycle, done_sv,        done_ref,        done_vhd);
      check_signal("features",    cycle, features_sv,    features_ref,    features_vhd);
   endtask

   // 리셋 전 비교. VHDL은 상태가 integer라 리셋 전에도 IDLE이어서 sample_en이 0이다(Verilog 참조는 X).
   // 그래서 VHDL과는 sample_en만 빼고 비교하고 그 값을 기록한다.
   task automatic check_before_reset();
      checks++;
      // SystemVerilog와 Verilog 참조 : 모든 출력
      check_pair("sample_en",   "ref", sample_en_sv,   sample_en_ref);
      check_pair("sample_addr", "ref", sample_addr_sv, sample_addr_ref);
      check_pair("busy",        "ref", busy_sv,        busy_ref);
      check_pair("done",        "ref", done_sv,        done_ref);
      check_pair("features",    "ref", features_sv,    features_ref);
      // SystemVerilog와 VHDL : sample_en을 뺀다.
      check_pair("sample_addr", "vhd", sample_addr_sv, sample_addr_vhd);
      check_pair("busy",        "vhd", busy_sv,        busy_vhd);
      check_pair("done",        "vhd", done_sv,        done_vhd);
      check_pair("features",    "vhd", features_sv,    features_vhd);
      $display("tb_fft64_features_equivalence before first reset: sample_en sv=%b ref=%b vhd=%b (VHDL integer state starts at IDLE); sample_addr %h, busy %b, done %b, features %h in all three",
               sample_en_sv, sample_en_ref, sample_en_vhd, sample_addr_sv, busy_sv, done_sv, features_sv);
   endtask

   // done 때 내부 작업 메모리 64개 bin : SystemVerilog와 Verilog 참조
   task automatic compare_bins(input int unsigned cycle);
      for (int k = 0; k < FFT_POINTS; k++) begin
         bin_checks++;
         if (u_sv.bin_re[k] !== u_ref.re[k] || u_sv.bin_im[k] !== u_ref.im[k]) begin
            $display("TEST FAIL tb_fft64_features_equivalence internal bin %0d cycle %0d at %0t ps: sv %0d %0d ref %0d %0d",
                     k, cycle, $realtime, u_sv.bin_re[k], u_sv.bin_im[k], u_ref.re[k], u_ref.im[k]);
            $finish;
         end
         bins_at_max += (u_sv.bin_re[k] == int16_t'(INT16_MAX)) + (u_sv.bin_im[k] == int16_t'(INT16_MAX));
         bins_at_min += (u_sv.bin_re[k] == int16_t'(INT16_MIN)) + (u_sv.bin_im[k] == int16_t'(INT16_MIN));
      end
      for (int k = 0; k < FEATURE_BANDS; k++) begin
         features_at_max += (features_sv[k * INT8_W +: INT8_W] == INT8_W'(INT8_MAX));
      end
   endtask


   //---------------------------------------------------------
   // 입력 표본 : 처리를 시작할 때 고른 방식(mode)으로 매 클럭 만든다
   //---------------------------------------------------------
   function automatic int16_t next_sample();
      case (mode)
         0:       return int16_t'($random(seed));
         1:       return ($random(seed) & 1) ? int16_t'(INT16_MAX) : int16_t'(INT16_MIN);
         2:       return int16_t'(random_below(SMALL_RANGE)) - int16_t'(SMALL_RANGE / 2);
         default: return constant_value;
      endcase
   endfunction


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      foreach (mode_runs[k]) begin
         mode_runs[k] = 0;
      end

      // 1단계 : 리셋 전
      #PRE_RESET;
      check_before_reset();

      repeat (RESET_CYCLES) @(negedge clk);
      compare(0);
      check_reset_zero("sample_en",   sample_en_sv);
      check_reset_zero("sample_addr", sample_addr_sv);
      check_reset_zero("busy",        busy_sv);
      check_reset_zero("done",        done_sv);
      check_reset_zero("features",    features_sv);

      // 2단계 : 무작위
      for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
         rst = (random_below(RST_RANGE) == 0);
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

         resets      += rst;
         resets_busy += (rst && busy_sv);
         if (!rst && start) begin
            if (busy_sv) begin
               starts_ignored++;
            end
            else begin
               starts_accepted++;
               back_to_back += done_sv;
               mode = random_below(MODES);
               constant_value = int16_t'($random(seed));
               mode_runs[mode]++;
            end
         end
         sample_data = next_sample();
         @(negedge clk);
         compare(cycle);
         if (done_sv) begin
            dones++;
            compare_bins(cycle);
         end
      end

      // 3단계 : 함수 비교
      for (int unsigned n = 0; n < FUNCTION_CHECKS; n++) begin
         // 크기를 고르게 : 32비트 난수를 오른쪽(작은 값) 또는 왼쪽(34비트 끝까지)으로 시프트
         if (random_below(2) == 0) begin
            half_input = FFT_SUM_W'(longint'($random(seed)) >>> random_below(INT32_W));
         end
         else begin
            half_input = FFT_SUM_W'(longint'($random(seed)) <<< random_below(FFT_SUM_W - INT32_W + 1));
         end
         feature_input = $unsigned($random(seed)) >> random_below(INT32_W);
         if (u_sv.saturate_half(half_input) !== u_ref.sat16_half(half_input)) begin
            $display("TEST FAIL tb_fft64_features_equivalence saturate_half(%0d) sv %0d ref %0d",
                     $signed(half_input), $signed(u_sv.saturate_half(half_input)),
                     $signed(u_ref.sat16_half(half_input)));
            $finish;
         end
         if (u_sv.quantize_feature(feature_input) !== u_ref.feature_q(feature_input)) begin
            $display("TEST FAIL tb_fft64_features_equivalence quantize_feature(%0d)", feature_input);
            $finish;
         end
         half_saturated += (u_sv.saturate_half(half_input) == int16_t'(INT16_MAX)) ||
                           (u_sv.saturate_half(half_input) == int16_t'(INT16_MIN));
      end
      for (int unsigned address = 0; address < FFT_POINTS; address++) begin
         if (u_sv.reverse_bits(FFT_ADDR_W'(address)) !== u_ref.reverse6(FFT_ADDR_W'(address))) begin
            $display("TEST FAIL tb_fft64_features_equivalence reverse_bits(%0d)", address);
            $finish;
         end
      end

      if (resets_busy == 0 || starts_ignored == 0 || back_to_back == 0 || features_at_max == 0 ||
          half_saturated == 0 || half_saturated == FUNCTION_CHECKS ||
          mode_runs[0] == 0 || mode_runs[1] == 0 || mode_runs[2] == 0 || mode_runs[3] == 0) begin
         $display("TEST FAIL tb_fft64_features_equivalence coverage: reset in busy %0d, ignored start %0d, back-to-back %0d, features 127 %0d, saturated function inputs %0d of %0d, modes %0d %0d %0d %0d",
                  resets_busy, starts_ignored, back_to_back, features_at_max, half_saturated, FUNCTION_CHECKS,
                  mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3]);
         $finish;
      end
      $display("TEST PASS tb_fft64_features_equivalence: SV, Verilog reference and VHDL equal at %0d checks (before reset, every clock of %0d cycles), SV and Verilog reference bins equal at %0d bin checks, functions equal at %0d inputs (%0d saturated) and 64 bit-reverse addresses; %0d starts (modes %0d/%0d/%0d/%0d), %0d done, %0d back-to-back, %0d ignored starts, %0d resets (%0d during busy), bins at 32767 %0d / -32768 %0d, features 127 %0d",
               checks, CYCLES, bin_checks, FUNCTION_CHECKS, half_saturated, starts_accepted,
               mode_runs[0], mode_runs[1], mode_runs[2], mode_runs[3],
               dones, back_to_back, starts_ignored, resets, resets_busy, bins_at_max, bins_at_min,
               features_at_max);
      $finish;
   end

endmodule : tb_fft64_features_equivalence
