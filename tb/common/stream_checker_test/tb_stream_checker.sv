//------------------------------------------------------------
// stream_checker 자체 시험 TB (시뮬레이션 : xsim, Verilator)
//------------------------------------------------------------
// DUT  : tb/common/stream_checker.sv. 시험용 송신 모듈 하나의 출력 스트림에 검사기를 두 번 붙인다.
//        u_stream_checker : bind로 붙인 보내는 쪽 검증 (CHECK_MODE 0, assert). stream_checker_test_bind.sv
//        u_assume_checker : TB가 직접 둔 받는 쪽 검증 (CHECK_MODE 1, assume). 시뮬레이션에서 assume도 FAIL을 알리는지 본다.
//        송신 모듈은 stream_send_select가 TB parameter SENDER로 고른다.
// 송신 : SENDER 0 stream_send_ok               → FAIL 없음 → TEST PASS
//        SENDER 1 stream_send_drop_valid       → S2 FAIL (멈춘 동안 valid를 내림) → TEST FAIL
//        SENDER 2 stream_send_change_data      → S2 FAIL (멈춘 동안 data를 바꿈) → TEST FAIL
//        SENDER 3 stream_send_change_last      → S5 FAIL (멈춘 동안 last를 바꿈) → TEST FAIL
//        SENDER 4 stream_send_valid_at_release → S4 FAIL (리셋을 푼 첫 클럭에 valid '1') → TEST FAIL
//        SENDER 5 stream_send_valid_from_ready → FAIL 없음 → TEST PASS (S3 위반은 에지 값으로 보이지 않는다)
// 확인 : TC1 rst '1'로 상승 에지 4개 → out_ready '1'로 둔 채 푼다 (리셋 중과 리셋을 푼 첫 클럭의 valid, S4)
//        TC2 out_ready를 정해진 순서로 바꿔 1 ~ 3클럭 멈춤과 전송을 섞는다 (멈춘 다음 에지의 valid·data·last, S2·S5)
//        TC3 out_ready '0'으로 멈춘 채 rst를 다시 건다 → 리셋이 걸린 에지는 S2를 보지 않고, 리셋 중과
//            리셋을 푼 첫 클럭(out_ready '0')은 S4를 본다
//        TC4 TC2와 같은 out_ready 순서를 한 번 더
//        판정은 TC마다 하지 않는다. 두 검사기가 상승 에지마다 하고, 끝에서 두 검사기의 규칙별 FAIL 수를 더해
//        0이면 TEST PASS를 찍는다. TB 자신은 송신 데이터 값을 판정하지 않는다.
// 근거 : docs/interface_protocol.md 2절 S2 ~ S5, tb/common/README.md 3절
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언. parameter만 받는다.
module tb_stream_checker #(
   parameter int unsigned SENDER = 0   // 시험용 송신 모듈 번호 (0 ~ 5, 머리말)
);

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK_P : 클럭 주기. 검사기는 상승 에지의 순서만 보므로 값은 판정과 무관하다.
   localparam realtime CLK_P = 10ns;

   // RESET_CLOCKS : 리셋을 유지하는 동안 받는 상승 에지 수. 2개 이상이면 리셋이 걸린 첫 에지 다음의
   //                "리셋 중" 에지가 생겨 S4를 리셋 중에도 본다.
   localparam int unsigned RESET_CLOCKS = 4;

   // STALL_WAIT_LIMIT : TC3에서 out_valid '1'(멈춤)을 기다리는 하강 에지 수의 한도.
   //   out_valid가 끝내 '1'이 되지 않는 송신(SENDER 5는 out_ready '0'이면 out_valid도 '0')에서도 TB가 끝나게 한다.
   localparam int unsigned STALL_WAIT_LIMIT = 8;

   // 타이밍 : 입력(rst, out_ready)은 하강 에지에서 바꾸고, 송신 모듈과 검사기는 상승 에지에서 본다.
   //          모든 기다림이 정해진 클럭 수이거나 한도(STALL_WAIT_LIMIT)가 있어 TB는 송신 모듈과 상관없이 끝까지 돈다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 송신 모듈 입력)
   logic       clk       = 1'b0;   // 클럭
   logic       rst       = 1'b1;   // 동기 리셋 (active high), 0 ns부터 '1'
   logic       out_ready = 1'b0;   // 받는 쪽 : '1' = 받을 수 있음

   // 읽는 선 (송신 모듈 출력 → TB, 검사기), 값은 송신 모듈이 정함
   logic       out_valid;          // '1' = out_data 있음
   logic [7:0] out_data;           // 보내는 데이터
   logic       out_last;           // 부가 신호 : 묶음의 끝

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;   // 두 검사기의 FAIL 수 합 (끝에서 더함)
   int unsigned stall_wait  = 0;   // TC3 : out_valid '1'을 기다린 하강 에지 수

   // 감시 블록이 쓰는 변수는 초깃값 없이 2값 형으로 두어 0에서 시작한다.
   int unsigned stall_edges;       // 멈춘 상승 에지 수 (rst '0', out_valid '1', out_ready '0'). 판정이 아니라 기록
   int unsigned transfer_edges;    // 전송한 상승 에지 수 (rst '0', out_valid '1', out_ready '1'). 판정이 아니라 기록


   //---------------------------------------------------------
   // DUT 인스턴스 : 시험용 송신 모듈 (검사기 u_stream_checker는 bind로 안에 들어간다)
   // 왼쪽 = stream_send_select 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   stream_send_select #(
      .SENDER (SENDER)
   ) dut (
      // 입력 신호
      .clk       (clk),
      .rst       (rst),
      .out_ready (out_ready),
      // 출력 신호
      .out_valid (out_valid),
      .out_data  (out_data),
      .out_last  (out_last)
   );

   //---------------------------------------------------------
   // 받는 쪽 검증 검사기 : 같은 스트림을 assume 모드로 본다
   // 왼쪽 = stream_checker 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   stream_checker #(
      .DATA_W     (8),
      .SIDE_W     (1),
      .CHECK_MODE (1)
   ) u_assume_checker (
      .clk   (clk),
      .rst   (rst),
      .valid (out_valid),
      .ready (out_ready),
      .data  (out_data),
      .side  (out_last)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 지금 '0', 반 주기 뒤 '1', 반 주기 대기 후 반복
   //---------------------------------------------------------
   always begin : clock_gen_proc
      clk = 1'b0;
      #(CLK_P/2);
      clk = 1'b1;
      #(CLK_P/2);
   end


   //---------------------------------------------------------
   // 감시 : 자극이 멈춤과 전송을 실제로 만들었는지 센다 (끝 줄에 적는 기록, 판정에 쓰지 않음)
   //---------------------------------------------------------
   always @(posedge clk) begin : stream_count_proc
      if (!rst && out_valid && !out_ready) begin
         stall_edges <= stall_edges + 32'd1;
      end
      if (!rst && out_valid && out_ready) begin
         transfer_edges <= transfer_edges + 32'd1;
      end
   end


   //---------------------------------------------------------
   // 자극 + 끝 판정 (위에서 아래로 한 번만 실행)
   // $error·$display 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // 송신 번호 범위 : 밖이면 바로 멈춘다 (TEST PASS를 찍지 않음)
      //------------------------------------------------------
      assert (SENDER <= 5)
      else begin
         $fatal(1, "SENDER %0d out of range, expected 0 to 5", SENDER);
      end

      //------------------------------------------------------
      // TC1 : 리셋과 리셋 해제 (S4)
      //------------------------------------------------------
      // TC1 : rst '1'로 상승 에지 RESET_CLOCKS개 → out_ready '1'로 둔 채 하강 에지에서 푼다
      //       리셋을 푼 첫 상승 에지에 out_valid '0'이어야 한다. out_ready '1'이라 그 에지의 out_valid '1'은 전송으로 보인다.
      out_ready = 1'b1;
      repeat (RESET_CLOCKS) @(negedge clk);
      rst = 1'b0;

      //------------------------------------------------------
      // TC2 : 멈춤과 전송을 섞음 (S2, S5)
      //------------------------------------------------------
      // TC2 : out_ready 1 세 클럭 → 0 세 클럭 → 1 한 클럭 → 0 한 클럭 → 1 두 클럭 → 0 두 클럭 → 1 네 클럭
      //       → 0 한 클럭 → 1 두 클럭
      //       멈춤 길이가 1 ~ 3클럭이고, 송신 모듈의 쉬는 클럭과 겹치는 곳도 있어 멈춤이 여러 위치에서 생긴다.
      repeat (3) @(negedge clk);
      out_ready = 1'b0;
      repeat (3) @(negedge clk);
      out_ready = 1'b1;
      @(negedge clk);
      out_ready = 1'b0;
      @(negedge clk);
      out_ready = 1'b1;
      repeat (2) @(negedge clk);
      out_ready = 1'b0;
      repeat (2) @(negedge clk);
      out_ready = 1'b1;
      repeat (4) @(negedge clk);
      out_ready = 1'b0;
      @(negedge clk);
      out_ready = 1'b1;
      repeat (2) @(negedge clk);

      //------------------------------------------------------
      // TC3 : 멈춘 채로 다시 리셋 (S2보다 리셋이 앞섬, S4)
      //------------------------------------------------------
      // TC3 : out_ready '0'으로 두고 out_valid '1'을 본 하강 에지(한도 STALL_WAIT_LIMIT)에서 rst '1'
      //       → 상승 에지 RESET_CLOCKS개 뒤 out_ready '0'인 채로 푼다
      // 리셋이 걸린 에지에서 멈춘 데이터는 버려지므로 S2를 보지 않는다. 그 다음 에지부터 리셋을 푼 첫 에지까지 S4를 본다.
      out_ready = 1'b0;
      @(negedge clk);
      stall_wait = 1;
      while (out_valid == 1'b0 && stall_wait < STALL_WAIT_LIMIT) begin
         @(negedge clk);
         stall_wait++;
      end
      rst = 1'b1;
      repeat (RESET_CLOCKS) @(negedge clk);
      rst = 1'b0;

      //------------------------------------------------------
      // TC4 : TC2와 같은 순서를 한 번 더 (리셋 뒤에도 S2, S5)
      //------------------------------------------------------
      // TC4 : out_ready 1 세 클럭 → 0 세 클럭 → 1 한 클럭 → 0 한 클럭 → 1 두 클럭 → 0 두 클럭 → 1 네 클럭
      //       → 0 한 클럭 → 1 두 클럭
      out_ready = 1'b1;
      repeat (3) @(negedge clk);
      out_ready = 1'b0;
      repeat (3) @(negedge clk);
      out_ready = 1'b1;
      @(negedge clk);
      out_ready = 1'b0;
      @(negedge clk);
      out_ready = 1'b1;
      repeat (2) @(negedge clk);
      out_ready = 1'b0;
      repeat (2) @(negedge clk);
      out_ready = 1'b1;
      repeat (4) @(negedge clk);
      out_ready = 1'b0;
      @(negedge clk);
      out_ready = 1'b1;
      repeat (2) @(negedge clk);

      //------------------------------------------------------
      // 결과 출력과 끝 : 두 검사기의 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      // 검사기의 FAIL 수는 상승 에지의 비블로킹 대입으로 늘어나므로, 마지막 상승 에지 뒤 하강 에지에서 읽는다.
      error_count = dut.u_stream_checker.s2_fail_count + dut.u_stream_checker.s4_fail_count
                  + dut.u_stream_checker.s5_fail_count + u_assume_checker.s2_fail_count
                  + u_assume_checker.s4_fail_count + u_assume_checker.s5_fail_count;
      if (error_count == 0) begin
         $display("TEST PASS tb_stream_checker SENDER %0d stall edges %0d transfers %0d",
                  SENDER, stall_edges, transfer_edges);
      end
      else begin
         $display("TEST FAIL tb_stream_checker SENDER %0d errors %0d : assert S2 %0d S4 %0d S5 %0d, assume S2 %0d S4 %0d S5 %0d",
                  SENDER, error_count,
                  dut.u_stream_checker.s2_fail_count, dut.u_stream_checker.s4_fail_count,
                  dut.u_stream_checker.s5_fail_count, u_assume_checker.s2_fail_count,
                  u_assume_checker.s4_fail_count, u_assume_checker.s5_fail_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_stream_checker
