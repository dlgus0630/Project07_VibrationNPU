//------------------------------------------------------------
// stream_send_valid_at_release : stream_checker 자체 시험용 송신 모듈 (S4 위반 : 리셋을 푼 첫 클럭에 valid '1')
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : 리셋이 아닌 동안 out_valid '1'로 늘 보낼 것이 있는 송신이다. out_data는 전송될 때마다 1씩 늘고
//          멈춘 동안 그대로다. out_last는 out_data 아래 2비트가 11일 때 '1'.
// 결함 : out_valid를 리셋 입력에서 바로 만든다(!rst). 리셋 중에는 '0'이지만 리셋을 푼 그 클럭부터 '1'이라 S4를 어긴다.
// 기대 : 검사기 S4 FAIL (valid 1 on the first edge after reset). S2, S5는 지킨다.
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_valid_at_release (
   input  logic       clk,         // 클럭
   input  logic       rst,         // 동기 리셋 (active high)
   input  logic       out_ready,   // 받는 쪽 : '1' = 받을 수 있음
   output logic       out_valid,   // '1' = out_data 있음
   output logic [7:0] out_data,    // 보내는 데이터 (보낼 때마다 1씩 늘어남)
   output logic       out_last     // 부가 신호 : '1' = 묶음의 끝 (4개마다)
);

   //---------------------------------------------------------
   // 데이터 : 전송될 때마다 다음 값
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : data_proc
      if (rst) begin
         out_data <= 8'h00;
      end
      else if (out_valid && out_ready) begin
         // 보냄 : 다음 데이터
         out_data <= out_data + 8'h01;
      end
      else begin
         // 멈춤 : 그대로 둔다 (S2)
         out_data <= out_data;
      end
   end


   //---------------------------------------------------------
   // 출력 : out_valid, out_last
   //---------------------------------------------------------
   always_comb begin : valid_proc
      // 결함 : 리셋을 푼 그 클럭부터 바로 '1' (리셋을 푼 첫 클럭에는 '0'이어야 한다, S4)
      out_valid = !rst;
   end

   always_comb begin : last_proc
      out_last = (out_data[1:0] == 2'b11);
   end

endmodule : stream_send_valid_at_release
