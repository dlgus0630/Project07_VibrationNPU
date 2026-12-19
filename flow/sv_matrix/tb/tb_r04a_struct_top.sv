//------------------------------------------------------------
// r04a_struct_top 모듈 단독 TB (SV 도구 호환 매트릭스 R04a)
//------------------------------------------------------------
// DUT  : v2/flow/sv_matrix/cases/r04a_struct_top.sv (안쪽 모듈 r04a_struct_stage.sv, 패키지 r04_struct_pkg.sv)
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (넷리스트에는 초깃값이 없음).
//        DUT 포트는 벡터 in_bits·out_bits다. 입력은 필드 값을 이어 붙인 12비트로 넣고,
//        출력은 out_bits를 sample_t로 본 out_sample의 필드 이름과 12비트 전체로 확인한다.
// 확인 : TC1 리셋 2클럭 → out_sample의 data·tag·valid 모두 0
//        TC2 in_bits {data 3C, tag 101, valid 1} → 한 클럭 뒤 data 3D, tag 010, valid 1
//        TC3 비트 배치 : TC2 출력 out_bits 12비트 = 12'h3D5 (첫 필드가 MSB)
//        TC4 in_bits {data FF, tag 000, valid 0} → data 00 (넘침 버림), tag 111, valid 0, out_bits 12'h00E
//        TC5 리셋 중 입력 {data 3C, tag 101, valid 1} → 출력 모두 0
// 근거 : v2/flow/sv_matrix/README.md 3절 R04·7절 결정 B, IEEE 1800-2017 7.2.1 (packed struct의 첫 필드가 MSB)
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언
module tb_r04a_struct_top;

   timeunit 1ns;
   timeprecision 1ps;

   import r04_struct_pkg::*;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // CLK : 10 ns
   localparam realtime CLK_P = 10ns;

   // GSR_CLOCKS : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //              그동안 플립플롭이 INIT 값에 묶인다. 100 ns / 10 ns = 10클럭을 기다린 뒤 리셋 2클럭을 준다.
   localparam int unsigned GSR_CLOCKS = 10;

   // 타이밍 : 입력은 하강 에지에서 바꾸고 출력은 다음 하강 에지에서 읽는다.
   //          그 사이 상승 에지 하나에 DUT가 입력을 받아 out_bits를 바꾼다 (한 클럭 지연).

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 (TB → DUT 입력)
   logic        clk     = 1'b0;  // 클럭
   logic        rst     = 1'b1;  // 동기 리셋 (active high : '1' = 리셋), 0 ns부터 '1'
   logic [11:0] in_bits = 12'h000; // 입력 표본 12비트 : [11:4] data, [3:1] tag, [0] valid

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic [11:0] out_bits;        // 출력 표본 12비트 (한 클럭 뒤)

   //---------------------------------------------------------
   // 필드 이름으로 읽는 보기 신호
   //---------------------------------------------------------
   sample_t     out_sample;      // out_bits를 sample_t로 본 값 (값은 out_bits와 같음)

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0; // FAIL 수


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = r04a_struct_top 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   r04a_struct_top dut (
      .clk      (clk),
      .rst      (rst),
      .in_bits  (in_bits),
      .out_bits (out_bits)
   );


   //---------------------------------------------------------
   // 보기 신호 : out_bits 12비트를 out_sample에 통째로 대입
   //---------------------------------------------------------
   always_comb begin : out_sample_proc
      out_sample = out_bits;
   end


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
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // TC1 : 리셋 값 확인
      //------------------------------------------------------
      // TC1 : 리셋 2클럭 → out_sample의 data·tag·valid 모두 0
      // rst는 0 ns부터 '1'이다. GSR 10클럭이 지난 뒤 리셋 2클럭을 더 주고 하강 에지에서 푼다.
      repeat (GSR_CLOCKS + 2) @(negedge clk);
      rst = 1'b0;
      assert (out_sample.data == 8'h00)
      else begin
         $error("TC1 FAIL : data %h after reset, expected 00", out_sample.data);
         error_count++;
      end
      assert (out_sample.tag == 3'b000)
      else begin
         $error("TC1 FAIL : tag %b after reset, expected 000", out_sample.tag);
         error_count++;
      end
      assert (out_sample.valid == 1'b0)
      else begin
         $error("TC1 FAIL : valid %b after reset, expected 0", out_sample.valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 필드별 변환 확인
      //------------------------------------------------------
      // TC2 : in_bits = {data 8'h3C, tag 3'b101, valid 1} → 한 클럭 뒤 data 8'h3D, tag 3'b010, valid 1
      // in_bits = {0011_1100, 101, 1} = 0011_1100_1011 = 12'h3CB
      // data 3C + 1 = 3D, tag 101의 비트 반전 = 010, valid는 그대로
      in_bits = {8'h3C, 3'b101, 1'b1};
      @(negedge clk);
      assert (out_sample.data == 8'h3D)
      else begin
         $error("TC2 FAIL : data %h, expected 3D", out_sample.data);
         error_count++;
      end
      assert (out_sample.tag == 3'b010)
      else begin
         $error("TC2 FAIL : tag %b, expected 010", out_sample.tag);
         error_count++;
      end
      assert (out_sample.valid == 1'b1)
      else begin
         $error("TC2 FAIL : valid %b, expected 1", out_sample.valid);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 비트 배치 확인
      //------------------------------------------------------
      // TC3 : TC2 출력 out_bits 12비트 → 12'h3D5 (같은 클럭, 기다리지 않음)
      // 최상위가 벡터와 구조체를 다른 순서로 이으면 필드 값이 맞아도 여기서 틀린다.
      //   첫 필드가 MSB : [11:4] data 8'h3D = 0011_1101, [3:1] tag 3'b010, [0] valid 1
      //   {0011_1101, 010, 1} = 0011_1101_0101 = 12'h3D5
      assert (out_bits == 12'h3D5)
      else begin
         $error("TC3 FAIL : out_bits %h, expected 3D5", out_bits);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : data 넘침 확인
      //------------------------------------------------------
      // TC4 : in_bits = {data 8'hFF, tag 3'b000, valid 0} → data 8'h00 (넘침), tag 3'b111, valid 0, out_bits 12'h00E
      // in_bits = {1111_1111, 000, 0} = 1111_1111_0000 = 12'hFF0
      // data FF + 1 = 100에서 9번째 비트를 버려 00, tag 000의 비트 반전 = 111
      //   전체 : {0000_0000, 111, 0} = 0000_0000_1110 = 12'h00E
      in_bits = {8'hFF, 3'b000, 1'b0};
      @(negedge clk);
      assert (out_sample.data == 8'h00)
      else begin
         $error("TC4 FAIL : data %h, expected 00 (overflow dropped)", out_sample.data);
         error_count++;
      end
      assert (out_sample.tag == 3'b111)
      else begin
         $error("TC4 FAIL : tag %b, expected 111", out_sample.tag);
         error_count++;
      end
      assert (out_sample.valid == 1'b0)
      else begin
         $error("TC4 FAIL : valid %b, expected 0", out_sample.valid);
         error_count++;
      end
      assert (out_bits == 12'h00E)
      else begin
         $error("TC4 FAIL : out_bits %h, expected 00E", out_bits);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 리셋 우선 확인
      //------------------------------------------------------
      // TC5 : 리셋 중 입력이 있어도 출력 0 : in_bits = TC2 값, rst '1' 한 클럭 → data·tag·valid 모두 0
      // 리셋 전 출력은 TC4의 12'h00E다. 리셋이 입력보다 늦게 처리되면 12'h3D5가 나온다.
      in_bits = {8'h3C, 3'b101, 1'b1};
      rst     = 1'b1;
      @(negedge clk);
      assert (out_sample.data == 8'h00)
      else begin
         $error("TC5 FAIL : data %h during reset, expected 00", out_sample.data);
         error_count++;
      end
      assert (out_sample.tag == 3'b000)
      else begin
         $error("TC5 FAIL : tag %b during reset, expected 000", out_sample.tag);
         error_count++;
      end
      assert (out_sample.valid == 1'b0)
      else begin
         $error("TC5 FAIL : valid %b during reset, expected 0", out_sample.valid);
         error_count++;
      end
      rst = 1'b0;

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_r04a_struct_top TC1-TC5 (reset, fields, bit layout, overflow, reset priority)");
      end
      else begin
         $display("TEST FAIL tb_r04a_struct_top errors %0d", error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_r04a_struct_top
