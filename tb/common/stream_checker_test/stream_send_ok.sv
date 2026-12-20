//------------------------------------------------------------
// stream_send_ok : stream_checker 자체 시험용 송신 모듈 (규칙을 지킴)
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : 0부터 1씩 늘어나는 8비트 out_data를 valid-ready로 보낸다. out_last는 out_data 아래 2비트가 11일 때 '1'
//          (4개마다 묶음의 끝). out_last가 '1'인 데이터를 보낸 다음 클럭은 쉰다(out_valid '0').
// 규칙 : 멈추면(out_valid '1', out_ready '0') out_valid·out_data를 그대로 둔다 (S2). out_last는 out_data에서
//        나오므로 함께 그대로다 (S5). 리셋 중과 리셋을 푼 첫 클럭에 out_valid '0' (S4).
//        out_valid는 레지스터라 out_ready에 조합으로 의존하지 않는다 (S3).
// 기대 : 검사기 FAIL 없음 (xsim, Verilator, sby 모두 PASS)
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_ok (
   input  logic       clk,         // 클럭
   input  logic       rst,         // 동기 리셋 (active high)
   input  logic       out_ready,   // 받는 쪽 : '1' = 받을 수 있음
   output logic       out_valid,   // '1' = out_data 있음
   output logic [7:0] out_data,    // 보내는 데이터 (보낼 때마다 1씩 늘어남)
   output logic       out_last     // 부가 신호 : '1' = 묶음의 끝 (4개마다)
);

   //---------------------------------------------------------
   // 보내기 : 경우마다 다음 상태를 정한다
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : send_proc
      if (rst) begin
         out_valid <= 1'b0;
         out_data  <= 8'h00;
      end
      else if (!out_valid) begin
         // 쉬는 중 : 준비한 데이터를 내보낸다
         out_valid <= 1'b1;
      end
      else if (!out_ready) begin
         // 멈춤 : out_valid·out_data를 그대로 둔다 (S2)
         out_valid <= 1'b1;
      end
      else if (out_last) begin
         // 묶음의 끝을 보냄 : 다음 데이터를 준비하고 한 클럭 쉰다
         out_valid <= 1'b0;
         out_data  <= out_data + 8'h01;
      end
      else begin
         // 보냄 : 다음 데이터를 바로 내보낸다
         out_valid <= 1'b1;
         out_data  <= out_data + 8'h01;
      end
   end


   //---------------------------------------------------------
   // 출력 : out_last는 out_data에서 바로 나온다 (멈춘 동안 out_data와 함께 그대로)
   //---------------------------------------------------------
   always_comb begin : last_proc
      out_last = (out_data[1:0] == 2'b11);
   end

endmodule : stream_send_ok
