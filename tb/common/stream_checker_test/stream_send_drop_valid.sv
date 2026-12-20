//------------------------------------------------------------
// stream_send_drop_valid : stream_checker 자체 시험용 송신 모듈 (S2 위반 : 멈춘 동안 valid를 내림)
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : 0부터 1씩 늘어나는 8비트 out_data를 보낸다. out_last는 out_data 아래 2비트가 11일 때 '1'.
// 결함 : 받는 쪽이 받지 않으면(out_ready '0') 기다리지 않고 out_valid를 한 클럭 내렸다가 같은 데이터를 다시 낸다.
//        out_data는 전송된 뒤에만 바뀌므로 멈춘 동안 그대로다. 그래서 S2의 valid 조건만 어긴다.
// 기대 : 검사기 S2 FAIL (valid 0 on the edge after a stall). S4, S5는 지킨다.
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_drop_valid (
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
         // 쉬는 중 : 지금 데이터를 (다시) 내보낸다
         out_valid <= 1'b1;
      end
      else if (!out_ready) begin
         // 결함 : 멈췄는데 기다리지 않고 out_valid를 내린다 (out_data는 그대로)
         out_valid <= 1'b0;
      end
      else begin
         // 보냄 : 다음 데이터를 바로 내보낸다
         out_valid <= 1'b1;
         out_data  <= out_data + 8'h01;
      end
   end


   //---------------------------------------------------------
   // 출력 : out_last는 out_data에서 바로 나온다
   //---------------------------------------------------------
   always_comb begin : last_proc
      out_last = (out_data[1:0] == 2'b11);
   end

endmodule : stream_send_drop_valid
