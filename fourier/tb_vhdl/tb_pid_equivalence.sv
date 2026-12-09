//------------------------------------------------------------
// pid_fixed 동등성 TB (VHDL · Verilog 참조)
//------------------------------------------------------------
// DUT  : pid_fixed     (VHDL, fourier/vhdl/pid_controller_fsm.vhd) → 출력 이름 끝 _v
//        pid_fixed_ref (Verilog 참조, reference/verilog_2026-09/rtl/pid_fixed.v) → 출력 이름 끝 _r
//        _ref 이름은 tools/run_vhdl_validation.py가 컴파일 사본을 만들 때 붙인다.
// 확인 : 원래 RTL과 VHDL을 매 클럭 비교한다(포화와 리셋 포함).
//        TC1 → 2,000회 이득·포화·anti-windup 입력 비교
//        TC2 → 중간 리셋, duty·적분·필터·busy·done 비교
// 판정 : 처음 불일치에서 $fatal로 끝낸다. 모두 같으면 "TEST PASS tb_pid_equivalence …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_pid_equivalence;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → 두 판 공통 입력)
   reg clk = 0;
   reg rst = 1;
   reg start = 0;
   reg anti_windup = 1;
   reg [12:0] reference = 0;
   reg [12:0] measured = 0;
   reg signed [17:0] kp = 18'sd58982;
   reg signed [17:0] ki = 18'sd3932;

   // 읽는 선 (_v : VHDL 출력, _r : Verilog 참조 출력)
   wire busy_v;
   wire done_v;
   wire busy_r;
   wire done_r;
   wire [12:0] duty_v;
   wire [12:0] duty_r;
   wire signed [31:0] integral_v;
   wire signed [31:0] integral_r;
   wire signed [17:0] derivative_v;
   wire signed [17:0] derivative_r;

   //---------------------------------------------------------
   // 판정·감시용 변수 : 거래 번호와 난수 시드
   //---------------------------------------------------------
   integer transaction_index, seed = 20261115;


   //---------------------------------------------------------
   // DUT 인스턴스 : VHDL판과 Verilog 참조
   // 왼쪽 = pid_fixed 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   pid_fixed dut (
      .clk                (clk),
      .rst                (rst),
      .start              (start),
      .reference          (reference),
      .measured           (measured),
      .kp_gain            (kp),
      .ki_gain            (ki),
      .anti_windup_enable (anti_windup),
      .busy               (busy_v),
      .done               (done_v),
      .duty               (duty_v),
      .integral           (integral_v),
      .derivative         (derivative_v)
   );
   pid_fixed_ref refdut (
      .clk                (clk),
      .rst                (rst),
      .start              (start),
      .reference          (reference),
      .measured           (measured),
      .kp_gain            (kp),
      .ki_gain            (ki),
      .anti_windup_enable (anti_windup),
      .busy               (busy_r),
      .done               (done_r),
      .duty               (duty_r),
      .integral           (integral_r),
      .derivative         (derivative_r)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 공통 task : 한 신호씩 비교해 불일치한 이름과 값을 즉시 출력한다.
   //---------------------------------------------------------
   task check_signal(input string signal_name, input [31:0] actual, input [31:0] expected);
      begin
         if (actual !== expected) begin
            $fatal(1, "%s mismatch at %0t: actual=%h expected=%h", signal_name, $time, actual, expected);
         end
      end
   endtask


   //---------------------------------------------------------
   // 연속 감시 : 리셋이 아니면 매 하강 에지에 다섯 출력을 비교한다
   //---------------------------------------------------------
   always begin : output_check_proc
      @(negedge clk);
      if (!rst) begin
         check_signal("busy", busy_v, busy_r);
         check_signal("done", done_v, done_r);
         check_signal("duty", duty_v, duty_r);
         check_signal("int", integral_v, integral_r);
         check_signal("deriv", derivative_v, derivative_r);
      end
   end


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;

      // TC1 : 거래마다 무작위 입력과 이득 다섯 가지 중 하나, TC2 : 107번째마다 리셋
      for (transaction_index = 0; transaction_index < 2000; transaction_index = transaction_index + 1) begin
         @(negedge clk);
         reference = $random(seed);
         measured = $random(seed);
         anti_windup = $random(seed);
         case (transaction_index % 5)
            0 : begin
               kp = 18'sd58982;
               ki = 18'sd3932;
            end
            1 : begin
               kp = 18'sd131071;
               ki = -18'sd131072;
            end
            2 : begin
               kp = -18'sd131072;
               ki = 18'sd131071;
            end
            default : begin
               kp = $random(seed);
               ki = $random(seed);
            end
         endcase
         start = 1;
         @(negedge clk);
         start = 0;
         repeat (13) begin
            @(negedge clk);
         end
         if (transaction_index % 107 == 0) begin
            rst = 1;
            @(negedge clk);
            rst = 0;
         end
      end
      $display("TEST PASS tb_pid_equivalence: 2000 transactions cycle-by-cycle");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 1 ms 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #1000000;
      $fatal(1, "PID timeout");
   end
endmodule
