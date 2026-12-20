//------------------------------------------------------------
// stream_send_change_last : stream_checker 자체 시험용 송신 모듈 (S5 위반 : 멈춘 동안 last를 바꿈)
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : 0부터 1씩 늘어나는 8비트 out_data를 보낸다. out_valid·out_data는 규칙대로 멈춘 동안 그대로다.
// 결함 : out_last를 out_data와 따로 클럭마다 뒤집는다. 멈춘 동안에도 바뀌므로 S5를 어긴다.
// 기대 : 검사기 S5 FAIL (side on the edge after a stall). S2, S4는 지킨다.
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_change_last (
   input  logic       clk,         // 클럭
   input  logic       rst,         // 동기 리셋 (active high)
   input  logic       out_ready,   // 받는 쪽 : '1' = 받을 수 있음
   output logic       out_valid,   // '1' = out_data 있음
   output logic [7:0] out_data,    // 보내는 데이터 (보낼 때마다 1씩 늘어남)
   output logic       out_last     // 부가 신호 : 클럭마다 뒤집힘 (결함)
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
         // 리셋을 푼 첫 클럭 : 다음 클럭부터 내보낸다
         out_valid <= 1'b1;
      end
      else if (!out_ready) begin
         // 멈춤 : out_valid·out_data를 그대로 둔다 (S2)
         out_valid <= 1'b1;
      end
      else begin
         // 보냄 : 다음 데이터를 바로 내보낸다
         out_valid <= 1'b1;
         out_data  <= out_data + 8'h01;
      end
   end


   //---------------------------------------------------------
   // 출력 : out_last
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : last_proc
      if (rst) begin
         out_last <= 1'b0;
      end
      else begin
         // 결함 : out_data와 상관없이 클럭마다 뒤집는다 (멈춘 동안에도 바뀜)
         out_last <= !out_last;
      end
   end

endmodule : stream_send_change_last
