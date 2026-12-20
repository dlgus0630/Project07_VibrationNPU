//------------------------------------------------------------
// stream_send_change_data : stream_checker 자체 시험용 송신 모듈 (S2 위반 : 멈춘 동안 data를 바꿈)
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : 리셋을 푼 다음 클럭부터 out_valid를 '1'로 두고 8비트 out_data를 클럭마다 1씩 늘린다.
// 결함 : out_ready를 보지 않고 클럭마다 out_data를 바꾼다. 멈춘 동안에도 바뀌므로 S2의 data 조건을 어긴다.
//        out_valid는 멈춘 동안 '1'로 남는다. out_last는 쓰지 않아 '0'으로 둔다 (S5 위반과 섞이지 않게).
//        out_ready를 읽지 않는 것이 결함이라, 린트의 쓰지 않는 입력 경고(UNUSEDSIGNAL)는 그대로 둔다.
// 기대 : 검사기 S2 FAIL (data on the edge after a stall). S4, S5는 지킨다.
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_change_data (
   input  logic       clk,         // 클럭
   input  logic       rst,         // 동기 리셋 (active high)
   input  logic       out_ready,   // 받는 쪽 : '1' = 받을 수 있음 (이 모듈은 보지 않는다)
   output logic       out_valid,   // '1' = out_data 있음
   output logic [7:0] out_data,    // 보내는 데이터 (클럭마다 1씩 늘어남)
   output logic       out_last     // 부가 신호 : 늘 '0'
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
      else begin
         // 결함 : out_ready와 상관없이 다음 데이터로 바꾼다 (멈춘 동안에도 바뀜)
         out_valid <= 1'b1;
         out_data  <= out_data + 8'h01;
      end
   end


   //---------------------------------------------------------
   // 출력 : out_last는 쓰지 않는다
   //---------------------------------------------------------
   always_comb begin : last_proc
      out_last = 1'b0;
   end

endmodule : stream_send_change_data
