//------------------------------------------------------------
// mpu_reg_spi VHDL판 단독 TB
//------------------------------------------------------------
// DUT  : mpu_reg_spi (VHDL, fourier/vhdl/mpu_spi_fsm.vhd), 100 MHz / 5 MHz.
//        tools/run_vhdl_validation.py가 혼합 언어로 컴파일한다.
// 확인 : TC1 → 1바이트 읽기·쓰기
//        TC2 → 2바이트 순서
//        TC3 → 리셋으로 전송 중단
// 센서 모델 : chip select 하강에서 상태를 지우고, SCLK 상승에서 MOSI를 받고,
//             SCLK 하강에서 header 뒤 응답 비트를 MISO로 낸다.
// 판정 : 처음 FAIL에서 "TEST FAIL …"를 출력하고 끝낸다. 모두 통과하면 "TEST PASS tb_spi …"
//------------------------------------------------------------
`timescale 1ns/1ps

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_spi;

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB·센서 모델 → DUT 입력)
   reg clk = 0;
   reg rst = 1;
   reg start = 0;
   reg rd = 0;
   reg read_two = 0;
   reg miso = 0;
   reg [6:0] register_address = 0;
   reg [7:0] write_data = 0;

   // 읽는 선 (DUT 출력 → TB·센서 모델)
   wire [7:0] read_byte;
   wire [15:0] read_word;
   wire busy;
   wire done;
   wire sclk;
   wire mosi;
   wire chip_select_n;

   //---------------------------------------------------------
   // 센서 모델 상태와 판정용 변수
   //---------------------------------------------------------
   reg [23:0] transmitted_bits;               // 받은 MOSI 비트
   reg [15:0] sensor_reply = 16'h81fe;        // 읽기 응답
   integer bit_count, transfer_bits;          // 받은 비트 수, 이번 전송 비트 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = mpu_reg_spi 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   mpu_reg_spi #(
      .CLK_HZ (100000000),
      .SPI_HZ (5000000)
   ) dut (
      .clk      (clk),
      .rst      (rst),
      .start    (start),
      .rd       (rd),
      .read_two (read_two),
      .addr     (register_address),
      .wdata    (write_data),
      .rdata    (read_byte),
      .rdata16  (read_word),
      .busy     (busy),
      .done     (done),
      .sclk     (sclk),
      .mosi     (mosi),
      .miso     (miso),
      .cs_n     (chip_select_n)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 반 주기 5 ns. 다른 자극과 독립적으로 동작한다.
   //---------------------------------------------------------
   always begin : clock_gen_proc
      #5 clk = ~clk;
   end


   //---------------------------------------------------------
   // 센서 모델
   //---------------------------------------------------------
   always begin : chip_select_proc
      @(negedge chip_select_n) begin
         bit_count = 0;
         transmitted_bits = 0;
         miso = 0;
      end
   end

   always begin : mosi_capture_proc
      @(posedge sclk) if (!chip_select_n) begin
         transmitted_bits = {transmitted_bits[22:0], mosi};
         bit_count = bit_count + 1;
      end
   end

   always begin : miso_reply_proc
      @(negedge sclk) if (!chip_select_n) begin
         if (bit_count >= 8 && bit_count < transfer_bits) begin
            miso = sensor_reply[transfer_bits - 1 - bit_count];
         end
         else begin
            miso = 0;
         end
      end
   end


   //---------------------------------------------------------
   // 공통 task : 전송 한 번과 frame·읽은 값 확인
   //---------------------------------------------------------
   task transfer;
      input read_op, input_two;
      input [6:0] address;
      input [7:0] byte_data;
      begin
         @(negedge clk);
         rd = read_op;
         read_two = input_two;
         register_address = address;
         write_data = byte_data;
         transfer_bits = input_two ? 24 : 16;
         start = 1;
         @(negedge clk);
         start = 0;
         wait (done);
         @(negedge clk);
         if (bit_count != transfer_bits || chip_select_n !== 1 || sclk !== 0) begin
            $display("TEST FAIL SPI framing");
            $finish;
         end
         if (input_two) begin
            if (transmitted_bits !== {read_op, address, 16'd0} || read_word !== sensor_reply) begin
               $display("TEST FAIL SPI two-byte order");
               $finish;
            end
         end
         else if (transmitted_bits[15:0] !== {read_op, address, byte_data}
                  || read_byte !== sensor_reply[7:0]) begin
            $display("TEST FAIL SPI single byte");
            $finish;
         end
      end
   endtask


   //---------------------------------------------------------
   // 시험 순서
   //---------------------------------------------------------
   initial begin : stim_proc
      transfer_bits = 16;
      repeat (4) begin
         @(negedge clk);
      end
      rst = 0;

      // TC1, TC2 : 1바이트 읽기, 쓰기, 2바이트 읽기
      transfer(1, 0, 7'h75, 0);
      transfer(0, 0, 7'h6b, 8'h01);
      transfer(1, 1, 7'h3b, 0);

      // TC3 : 전송 중 리셋
      @(negedge clk);
      start = 1;
      @(negedge clk);
      start = 0;
      repeat (15) begin
         @(negedge clk);
      end
      rst = 1;
      repeat (2) begin
         @(negedge clk);
      end
      if (chip_select_n !== 1 || busy !== 0 || sclk !== 0) begin
         $display("TEST FAIL SPI abort");
         $finish;
      end
      $display("TEST PASS tb_spi read/write, atomic signed sample, reset abort");
      $finish;
   end


   //---------------------------------------------------------
   // 시간 제한 : 100 us 안에 끝나지 않으면 FAIL
   //---------------------------------------------------------
   initial begin : timeout_proc
      #100000;
      $display("TEST FAIL timeout tb_spi");
      $finish;
   end
endmodule
