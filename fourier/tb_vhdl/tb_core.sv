//------------------------------------------------------------
// vibration_core VHDL판 단독 TB
//------------------------------------------------------------
// DUT  : vibration_core (VHDL, fourier/vhdl/vibration_core_fsm.vhd)
//        tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 구성 : TB의 BRAM 모델이 입력 64샘플을 주고 결과 11워드(256~266번지)를 받는다.
//        기대값은 features.mem · hidden.mem · logits.mem · class.mem에서 읽는다.
// 확인 : TC1 → 20개 입력, BRAM 결과 11개/입력 보존/busy
//        TC2 → 연산 도중 reset 중단
// 판정 : 처음 FAIL에서 "TEST FAIL …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_core …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_core;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   reg clk = 0;
   reg rst = 1;
   reg start = 0;

   // 읽는 선 (DUT 출력 → TB)
   wire busy;
   wire done;
   wire class_id;
   wire bram_enable;
   wire [31:0] cycles;
   wire [31:0] npu_cycles;
   wire [31:0] features;
   wire [31:0] hidden;
   wire [31:0] bram_write_data;
   wire [15:0] logits;
   wire [3:0] bram_write_strobes;
   wire [9:0] bram_address;

   // BRAM 모델 (읽기 데이터 → DUT)
   reg [31:0] bram_read_data = 0;
   reg [31:0] bram_memory[0:1023];

   //---------------------------------------------------------
   // 시험 데이터·기대값
   //---------------------------------------------------------
   // 입력 20개 × 64샘플, 입력마다 특징 4 · 은닉 4 · logit 2 · 분류 1
   reg [15:0] samples[0:1279];
   reg [7:0] expected_features[0:79];
   reg [7:0] expected_hidden[0:79];
   reg [7:0] expected_logits[0:39];
   reg [7:0] expected_classes[0:19];

   //---------------------------------------------------------
   // 판정·감시용 변수
   //---------------------------------------------------------
   // writes   : 입력 하나에서 BRAM에 쓴 횟수
   // launched : start 뒤 done 전까지 1 (busy 공백 감시 구간)
   integer case_index, element_index, writes;
   reg launched = 0;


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
      .bram_en    (bram_enable),
      .bram_we    (bram_write_strobes),
      .bram_addr  (bram_address),
      .bram_wdata (bram_write_data),
      .bram_rdata (bram_read_data)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 연속 감시
   //---------------------------------------------------------
   // BRAM 모델 : 쓰기는 256~266번지 전체 워드만, 읽기는 we = 0일 때만 허용한다
   // 우선순위 : 전체 쓰기(we = 4'hf) → 읽기(we = 0) → 그 밖의 byte enable은 FAIL
   always begin : bram_model_proc
      @(posedge clk) if (bram_enable) begin
         if (bram_write_strobes == 4'hf) begin
            if (bram_address < 256 || bram_address > 266) begin
               $display("TEST FAIL illegal write");
               $finish;
            end
            bram_memory[bram_address] <= bram_write_data;
            writes = writes + 1;
         end
         else if (bram_write_strobes == 0) begin
            bram_read_data <= bram_memory[bram_address];
         end
         else begin
            $display("TEST FAIL byte enable");
            $finish;
         end
      end
   end

   // busy 공백 감시 : start 뒤 done 전까지 busy가 끊기면 FAIL
   always begin : busy_check_proc
      @(negedge clk) if (launched && !rst && !busy && !done) begin
         $display("TEST FAIL busy gap");
         $finish;
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      // 입력·기대값 파일 확인 : X가 남은 값이 있으면 FAIL
      writes = 0;
      $readmemh("samples.mem", samples);
      $readmemh("features.mem", expected_features);
      $readmemh("hidden.mem", expected_hidden);
      $readmemh("logits.mem", expected_logits);
      $readmemh("class.mem", expected_classes);
      for (element_index = 0; element_index < 1280; element_index = element_index + 1) begin
         if ((^samples[element_index]) === 1'bx) begin
            $display("TEST FAIL missing input");
            $finish;
         end
      end
      for (element_index = 0; element_index < 80; element_index = element_index + 1) begin
         if ((^{expected_features[element_index], expected_hidden[element_index]}) === 1'bx) begin
            $display("TEST FAIL missing tensor");
            $finish;
         end
      end
      for (element_index = 0; element_index < 40; element_index = element_index + 1) begin
         if ((^expected_logits[element_index]) === 1'bx) begin
            $display("TEST FAIL missing logit");
            $finish;
         end
      end
      for (element_index = 0; element_index < 20; element_index = element_index + 1) begin
         if ((^expected_classes[element_index]) === 1'bx) begin
            $display("TEST FAIL missing class");
            $finish;
         end
      end
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;

      // TC1 : 입력 20개 처리. 쓰기 11번, 결과 11워드, 입력 64샘플 보존 확인
      for (case_index = 0; case_index < 20; case_index = case_index + 1) begin
         for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
            bram_memory[element_index] = {16'd0, samples[case_index * 64 + element_index]};
         end
         for (element_index = 256; element_index <= 266; element_index = element_index + 1) begin
            bram_memory[element_index] = 32'hdeadbeef;
         end
         writes = 0;
         @(negedge clk);
         start = 1;
         @(negedge clk);
         start = 0;
         launched = 1;
         wait (done);
         launched = 0;
         @(negedge clk);
         if (writes != 11 || busy !== 0 || npu_cycles !== 18) begin
            $display("TEST FAIL completion contract");
            $finish;
         end
         for (element_index = 0; element_index < 4; element_index = element_index + 1) begin
            if (bram_memory[256 + element_index] !== {24'd0, expected_features[case_index * 4 + element_index]}
                || bram_memory[260 + element_index] !== {24'd0, expected_hidden[case_index * 4 + element_index]}) begin
               $display("TEST FAIL BRAM tensor");
               $finish;
            end
         end
         if (bram_memory[264] !== {{24{expected_logits[case_index * 2][7]}}, expected_logits[case_index * 2]}
             || bram_memory[265] !== {{24{expected_logits[case_index * 2 + 1][7]}}, expected_logits[case_index * 2 + 1]}
             || bram_memory[266] !== {31'd0, expected_classes[case_index][0]}) begin
            $display("TEST FAIL BRAM results");
            $finish;
         end
         for (element_index = 0; element_index < 64; element_index = element_index + 1) begin
            if (bram_memory[element_index][15:0] !== samples[case_index * 64 + element_index]) begin
               $display("TEST FAIL input modified");
               $finish;
            end
         end
      end

      // TC2 : 연산 40클럭 뒤 reset. 2클럭 안에 busy와 bram_en이 0
      @(negedge clk);
      start = 1;
      @(negedge clk);
      start = 0;
      repeat (40) begin
         @(negedge clk);
      end
      rst = 1;
      repeat (2) begin
         @(negedge clk);
      end
      if (busy !== 0 || bram_enable !== 0) begin
         $display("TEST FAIL reset abort");
         $finish;
      end
      $display("TEST PASS tb_core 20 windows, BRAM ownership, continuous busy, reset abort");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 1 ms 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #1000000;
      $display("TEST FAIL timeout tb_core");
      $finish;
   end
endmodule
