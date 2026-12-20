//------------------------------------------------------------
// stream_send_valid_from_ready : stream_checker 자체 시험용 송신 모듈 (S3 위반 : valid가 같은 클럭의 ready에 의존)
//------------------------------------------------------------
// 영역 : v2 공통 검증 자체 시험 (tb/common/stream_checker_test)
// 하는 일 : 리셋을 푼 다음 클럭부터 보낼 데이터가 있다. out_data는 전송될 때마다 1씩 늘고, out_last는 out_data
//          아래 2비트가 11일 때 '1'.
// 결함 : "받을 수 있을 때만 보낸다"고 out_valid = 데이터 있음 && out_ready로 만든다. out_valid가 같은 클럭의
//        out_ready에 조합으로 의존하므로 S3을 어긴다. 받는 쪽 ready가 valid에 의존하면 조합 루프가 생긴다.
//        out_ready '0'인 클럭에는 out_valid도 '0'이라 멈춤이 생기지 않아, 에지 값만 보는 검사기에는 보이지 않는다.
// 기대 : 검사기는 FAIL 없음 (xsim, Verilator, sby 모두 PASS). Yosys 구조 검사(tb/common/README.md 3.4절)만 잡는다.
//------------------------------------------------------------

`timescale 1ns/1ps

module stream_send_valid_from_ready (
   input  logic       clk,         // 클럭
   input  logic       rst,         // 동기 리셋 (active high)
   input  logic       out_ready,   // 받는 쪽 : '1' = 받을 수 있음
   output logic       out_valid,   // '1' = out_data 있음
   output logic [7:0] out_data,    // 보내는 데이터 (보낼 때마다 1씩 늘어남)
   output logic       out_last     // 부가 신호 : '1' = 묶음의 끝 (4개마다)
);

   //---------------------------------------------------------
   // 내부 신호
   //---------------------------------------------------------
   logic have_data;   // '1' = 보낼 데이터가 있음 (리셋을 푼 다음 클럭부터)


   //---------------------------------------------------------
   // 데이터 : 전송될 때마다 다음 값
   //---------------------------------------------------------
   always_ff @(posedge clk) begin : data_proc
      if (rst) begin
         have_data <= 1'b0;
         out_data  <= 8'h00;
      end
      else if (out_valid) begin
         // 보냄 (out_valid '1'이면 out_ready도 '1') : 다음 데이터
         have_data <= 1'b1;
         out_data  <= out_data + 8'h01;
      end
      else begin
         // 리셋을 푼 첫 클럭이거나 받는 쪽이 받지 않음 : 데이터를 준비해 둔다
         have_data <= 1'b1;
      end
   end


   //---------------------------------------------------------
   // 출력 : out_valid, out_last
   //---------------------------------------------------------
   always_comb begin : valid_proc
      // 결함 : out_valid가 같은 클럭의 out_ready에 조합으로 의존한다 (S3)
      out_valid = have_data && out_ready;
   end

   always_comb begin : last_proc
      out_last = (out_data[1:0] == 2'b11);
   end

endmodule : stream_send_valid_from_ready
