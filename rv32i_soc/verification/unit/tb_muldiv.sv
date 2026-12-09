//------------------------------------------------------------
// rv32_muldiv 모듈 단독 TB
//------------------------------------------------------------
// DUT  : rv32i_soc/rtl/machine/rv32_muldiv.sv 두 개
//        fast_unit  : parameter 기본값 (DSP 곱 1클럭, 나눗셈 한 클럭 1비트)
//        other_unit : SERIAL_MULTIPLY 1 (곱 32클럭), DIVIDE_STEPS 2 (나눗셈 한 클럭 2비트)
// 확인 : m_vectors.txt의 연산마다 두 장치 결과 = 기대값
//        기다린 클럭 수 : 곱셈 1 / 32, 나눗셈 32 / 16, 0으로 나누기·부호 넘침(DIV·REM) 0 / 0
//        consume 뒤 busy·valid 모두 '0', 나눗셈 중 리셋 → 연산 취소
//        SVA (매 클럭) : consume 전에는 valid와 result가 그대로다.
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "M_VECTORS <개수>"와 "PASS tb_muldiv"
//        1 ms 안에 끝나지 않으면 $fatal
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_muldiv;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 두 DUT 공통 입력)
   logic        clk = 0;        // 클럭 (10 ns)
   logic        reset = 1;      // 동기 리셋 (active high : '1' = 리셋)
   logic        start = 0;      // 연산 시작
   logic        consume = 0;    // 결과를 가져감
   logic [2:0]  operation;      // funct3 (0 ~ 3 곱셈, 4 ~ 7 나눗셈)
   logic [31:0] lhs;            // rs1
   logic [31:0] rhs;            // rs2

   // 읽는 선 (DUT 출력 → TB)
   logic        busy_fast;      // fast_unit 연산 중
   logic        valid_fast;     // fast_unit 결과 유효
   logic        busy_other;     // other_unit 연산 중
   logic        valid_other;    // other_unit 결과 유효
   logic [31:0] fast_result;    // fast_unit 결과
   logic [31:0] other_result;   // other_unit 결과

   //---------------------------------------------------------
   // 클럭 생성 : 5 ns마다 뒤집는다 (주기 10 ns)
   //---------------------------------------------------------
   always #5 clk = !clk;


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = rv32_muldiv 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   // fast_unit : parameter 기본값
   rv32_muldiv fast_unit (
      .clk       (clk),
      .reset     (reset),
      .start     (start),
      .consume   (consume),
      .operation (operation),
      .lhs       (lhs),
      .rhs       (rhs),
      .busy      (busy_fast),
      .valid     (valid_fast),
      .result    (fast_result)
   );

   // other_unit : 직렬 곱셈기, 한 클럭 2비트 나눗셈기
   rv32_muldiv #(
      .SERIAL_MULTIPLY (1),
      .DIVIDE_STEPS    (2)
   ) other_unit (
      .clk       (clk),
      .reset     (reset),
      .start     (start),
      .consume   (consume),
      .operation (operation),
      .lhs       (lhs),
      .rhs       (rhs),
      .busy      (busy_other),
      .valid     (valid_other),
      .result    (other_result)
   );


   //---------------------------------------------------------
   // SVA : 결과를 가져가기 전에는 valid와 result가 그대로다 (리셋 중 제외)
   //---------------------------------------------------------
   assert property (@(posedge clk) disable iff (reset)
      valid_fast && !consume |=> valid_fast && $stable(fast_result))
   else $fatal(1, "Fast M result changed before consumption");

   assert property (@(posedge clk) disable iff (reset)
      valid_other && !consume |=> valid_other && $stable(other_result))
   else $fatal(1, "Alternate M result changed before consumption");


   //---------------------------------------------------------
   // 시험
   //---------------------------------------------------------
   initial begin : test_proc
      int          descriptor;     // m_vectors.txt 파일 번호
      int          fields;         // 한 줄에서 읽은 값 수
      int          count;          // 확인한 연산 수
      int          fast_cycles;    // fast_unit이 valid까지 기다린 하강 에지 수
      int          other_cycles;   // other_unit이 valid까지 기다린 하강 에지 수
      logic [31:0] expected;       // 기대 결과
      logic        corner;         // 0으로 나누기 또는 부호 넘침 (바로 끝나는 나눗셈)
      count = 0;
      operation = 0;
      lhs = 0;
      rhs = 0;
      descriptor = $fopen("m_vectors.txt", "r");
      if (!descriptor) begin
         $fatal(1, "Cannot open math oracle vectors");
      end
      repeat (2) @(negedge clk);
      reset = 0;

      // 한 줄 = operation lhs rhs 기대값 (16진수)
      while (!$feof(descriptor)) begin
         fields = $fscanf(descriptor, "%h %h %h %h\n", operation, lhs, rhs, expected);
         if (fields != 4) begin
            $fatal(1, "Malformed math vector");
         end

         // 한 클럭 start 뒤 두 장치가 모두 valid일 때까지 장치마다 기다린 클럭을 센다.
         start = 1;
         @(negedge clk);
         start = 0;
         fast_cycles = 0;
         other_cycles = 0;
         while (!(valid_fast && valid_other)) begin
            if (!valid_fast) begin
               fast_cycles++;
            end
            if (!valid_other) begin
               other_cycles++;
            end
            if (fast_cycles > 32 || other_cycles > 32) begin
               $fatal(1, "M operation timeout");
            end
            @(negedge clk);
         end
         if (fast_result !== expected || other_result !== expected) begin
            $fatal(1, "M mismatch op=%h lhs=%h rhs=%h fast=%h other=%h expected=%h",
                   operation, lhs, rhs, fast_result, other_result, expected);
         end

         // 기다린 클럭 수 : 곱셈 1 / 32, 나눗셈 32 / 16, 바로 끝나는 나눗셈 0 / 0
         corner = rhs == 0 || (!operation[0] && lhs == 32'h80000000 && rhs == 32'hffffffff);
         if (operation < 4) begin
            if (fast_cycles != 1 || other_cycles != 32) begin
               $fatal(1, "Unexpected multiply latency");
            end
         end
         else if (fast_cycles != (corner ? 0 : 32) || other_cycles != (corner ? 0 : 16)) begin
            $fatal(1, "Unexpected divide latency");
         end

         // 두 클럭 붙잡은 뒤 consume 한 클럭 → 두 장치 모두 비어야 한다.
         repeat (2) @(negedge clk);
         consume = 1;
         @(negedge clk);
         consume = 0;
         if (busy_fast || valid_fast || busy_other || valid_other) begin
            $fatal(1, "Handshake left an unfinished command");
         end
         count++;
      end
      $fclose(descriptor);

      // 나눗셈 1234 / 3을 시작하고 다음 하강 에지에 리셋 → busy·valid 모두 '0'
      operation = 4;
      lhs = 1234;
      rhs = 3;
      start = 1;
      @(negedge clk);
      start = 0;
      if (!busy_fast || !busy_other) begin
         $fatal(1, "Reset stimulus did not reach a busy divide");
      end
      reset = 1;
      @(negedge clk);
      if (busy_fast || valid_fast || busy_other || valid_other) begin
         $fatal(1, "Reset did not abort divide");
      end
      $display("M_VECTORS %0d", count);
      $display("PASS tb_muldiv");
      $finish;
   end

   // 시간 제한 : 1 ms (1,000,000 ns)
   initial begin
      #1000000;
      $fatal(1, "M unit timeout");
   end
endmodule
