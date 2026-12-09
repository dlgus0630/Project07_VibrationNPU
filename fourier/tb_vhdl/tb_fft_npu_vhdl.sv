//------------------------------------------------------------
// fft64_features · npu_2pe VHDL판 TB
//------------------------------------------------------------
// DUT  : fft64_features (VHDL, fourier/vhdl/fft64_features_fsm.vhd)
//        npu_2pe        (VHDL, fourier/vhdl/npu_2pe_fsm.vhd)
//        tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 확인 : TC1 → Golden 20개(산술 경계 네 경우 포함)의 특징·은닉·logits·class 기준값
//        TC2 → NPU 18클럭 계약
//        원래 Verilog 시험은 내부 복소 bin도 확인하지만, 이 혼합 언어 시험은 외부에 보이는 특징과
//        NPU 각 층 값을 확인한다.
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 통과하면 "TEST PASS tb_fft_npu_vhdl …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_fft_npu_vhdl;

   //---------------------------------------------------------
   // DUT 연결용 신호 (→ TB가 넣는 선, ← DUT가 내는 선)
   //---------------------------------------------------------
   reg clk = 0;                         // → 클럭
   reg rst = 1;                         // → 동기 리셋
   reg start = 0;                       // → FFT 시작
   reg npu_start = 0;                   // → NPU 시작
   wire sample_enable;                  // ← FFT 표본 읽기
   wire busy;                           // ← FFT 처리 중
   wire done;                           // ← FFT 끝
   wire npu_busy;                       // ← NPU 처리 중
   wire npu_done;                       // ← NPU 끝
   wire class_id;                       // ← 분류 결과
   wire [5:0] sample_address;           // ← 표본 주소
   reg signed [15:0] sample_data = 0;   // → 표본 (표본 공급이 넣음)
   wire [31:0] features;                // ← FFT 특징 → NPU 입력
   wire [31:0] hidden;                  // ← NPU 은닉층
   wire [31:0] npu_cycles;              // ← NPU 클럭 수
   wire [15:0] logits;                  // ← NPU logits

   //---------------------------------------------------------
   // Golden 자료와 판정용 변수
   //---------------------------------------------------------
   reg [15:0] samples[0:1279];
   reg [7:0] expected_features[0:79];
   reg [7:0] expected_hidden[0:79];
   reg [7:0] expected_logits[0:39];
   reg [7:0] expected_classes[0:19];
   integer case_index, element_index;


   //---------------------------------------------------------
   // DUT 인스턴스 : FFT 특징 → NPU
   // 왼쪽 = DUT 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   fft64_features fft (
      .clk         (clk),
      .rst         (rst),
      .start       (start),
      .sample_en   (sample_enable),
      .sample_addr (sample_address),
      .sample_data (sample_data),
      .busy        (busy),
      .done        (done),
      .features    (features)
   );
   npu_2pe npu (
      .clk      (clk),
      .rst      (rst),
      .start    (npu_start),
      .features (features),
      .busy     (npu_busy),
      .done     (npu_done),
      .hidden   (hidden),
      .logits   (logits),
      .class_id (class_id),
      .cycles   (npu_cycles)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 표본 공급 : sample_enable이면 다음 클럭에 이번 case의 표본을 낸다
   //---------------------------------------------------------
   always begin : sample_source_proc
      @(posedge clk) if (sample_enable) begin
         sample_data <= samples[case_index * 64 + sample_address];
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // Golden 자료 읽기 (입력이 빠지면 끝냄)
      $readmemh("samples.mem", samples);
      $readmemh("features.mem", expected_features);
      $readmemh("hidden.mem", expected_hidden);
      $readmemh("logits.mem", expected_logits);
      $readmemh("class.mem", expected_classes);
      for (element_index = 0; element_index < 1280; element_index = element_index + 1) begin
         if ((^samples[element_index]) === 1'bx) begin
            $fatal(1, "missing input frame");
         end
      end
      case_index = 0;
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;

      // TC1, TC2 : case마다 FFT → 특징 확인 → NPU → 은닉·logits·class·클럭 수 확인
      for (case_index = 0; case_index < 20; case_index = case_index + 1) begin
         @(negedge clk);
         start = 1;
         @(negedge clk);
         start = 0;
         wait (done);
         @(negedge clk);
         for (element_index = 0; element_index < 4; element_index = element_index + 1) begin
            if (features[element_index * 8 +: 8] !== expected_features[case_index * 4 + element_index]) begin
               $fatal(1, "features case %0d channel %0d got %h expected %h", case_index, element_index,
                      features[element_index * 8 +: 8], expected_features[case_index * 4 + element_index]);
            end
         end
         npu_start = 1;
         @(negedge clk);
         npu_start = 0;
         wait (npu_done);
         @(negedge clk);
         for (element_index = 0; element_index < 4; element_index = element_index + 1) begin
            if (hidden[element_index * 8 +: 8] !== expected_hidden[case_index * 4 + element_index]) begin
               $fatal(1, "hidden case %0d channel %0d got %h expected %h", case_index, element_index,
                      hidden[element_index * 8 +: 8], expected_hidden[case_index * 4 + element_index]);
            end
         end
         if (logits !== {expected_logits[case_index * 2 + 1], expected_logits[case_index * 2]}
             || class_id !== expected_classes[case_index][0] || npu_cycles !== 18) begin
            $fatal(1, "output case %0d logits %h class %b cycles %0d", case_index, logits, class_id, npu_cycles);
         end
      end
      $display("TEST PASS tb_fft_npu_vhdl: 20 Golden feature/hidden/logit/class cases and NPU 18 cycles");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 1 ms 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #1000000;
      $fatal(1, "timeout");
   end
endmodule
