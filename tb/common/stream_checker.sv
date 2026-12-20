//------------------------------------------------------------
// stream_checker : valid-ready 스트림 한 갈래에 bind로 붙이는 규약 검사 모듈
//------------------------------------------------------------
// 영역 : v2 공통 검증 (tb/common)
// 목적 : 설계 파일을 고치지 않고 스트림 한 갈래(한 클럭 도메인)에 붙여, docs/interface_protocol.md의 규칙
//        S2, S4, S5를 상승 에지마다 본다. 같은 파일을 xsim, Verilator(시뮬레이션)와 sby(형식 검증)에서 쓴다.
// 모드 : CHECK_MODE 0 = 보내는 쪽 검증. 규칙을 assert로 본다. 붙인 곳이 valid·data·side를 내는 쪽일 때 쓴다.
//        CHECK_MODE 1 = 받는 쪽 검증. 규칙을 assume으로 둔다. 형식 검증에서 valid·data·side가 자유 입력일 때
//                       증명기가 규칙을 지키는 입력만 고르게 한다. 시뮬레이션에서는 assume도 assert처럼 실패를 알린다.
// 규칙 : S2 앞 에지에서 멈췄으면(rst '0', valid '1', ready '0') 이번 에지에 valid '1', data 그대로
//           (이번 에지에 rst '1'이면 보지 않는다. 리셋이 멈춘 데이터를 버린다)
//        S4 앞 에지에서 rst '1'이었으면 이번 에지에 valid '0' (리셋 중, 리셋을 푼 첫 클럭)
//           리셋이 걸린 첫 에지는 보지 않는다. 동기 리셋이라 그 에지에는 레지스터가 아직 리셋 전 값이다.
//        S5 S2와 같은 때 side 그대로 (last 같은 부가 신호를 이어 붙여 side에 잇는다)
//        S1(전송의 정의)은 멈춤·전송을 가르는 식으로만 쓰고, S3(valid가 ready에 조합으로 의존하지 않음)은
//        에지 값으로 보이지 않아 이 모듈이 보지 않는다 (규약 문서 3절).
// FAIL 수 : 시뮬레이션에서 규칙마다 FAIL을 낸 상승 에지 수를 s2_fail_count, s4_fail_count, s5_fail_count에 센다.
//        TB가 계층 이름으로 읽어 자기 판정에 넣는다 (tb/common/README.md 2절).
// cover : C1 전송, C2 멈춘 다음 에지에서 S2·S5를 봄, C3 리셋을 푼 첫 에지에서 S4를 봄
//         (형식 검증 cover 모드에서 본다. xsim이 cover를 받지 않아 `ifdef FORMAL 안에 둔다)
// 문법 : 세 도구가 모두 받는 것만 쓴다 (docs/sv_subset.md). 앞 에지 값은 $past 대신 레지스터에 담고,
//        즉시 assert·assume으로 본다. 합성하지 않는 검증 파일이라 시작값을 initial로 준다.
//------------------------------------------------------------

`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트 : 모두 입력 (검사 모듈은 설계에 값을 내보내지 않는다)
//------------------------------------------------------------
module stream_checker #(
   parameter int unsigned DATA_W     = 8,   // data 폭
   parameter int unsigned SIDE_W     = 1,   // 부가 신호를 이어 붙인 폭. 부가 신호가 없으면 1로 두고 1'b0을 잇는다
   parameter int unsigned CHECK_MODE = 0    // 0 = 보내는 쪽 검증 (assert), 1 = 받는 쪽 검증 (assume)
                                            // 다른 값이면 엘라보레이션에서 $fatal로 멈춘다
) (
   input  logic              clk,     // 스트림이 쓰는 클럭
   input  logic              rst,     // 그 도메인에 동기된 리셋 (active high)
   input  logic              valid,   // 보내는 쪽 → 받는 쪽 : '1' = 데이터 있음
   input  logic              ready,   // 받는 쪽 → 보내는 쪽 : '1' = 받을 수 있음
   input  logic [DATA_W-1:0] data,    // 데이터
   input  logic [SIDE_W-1:0] side     // 부가 신호 (last 등)
);

   //---------------------------------------------------------
   // 앞 에지 값 : $past 대신 레지스터에 담는다
   // past_valid는 initial로 시작값을 주므로 always_ff가 아니라 always로 바꾼다 (sv_subset R11 메모).
   // 나머지는 past_valid가 '1'일 때만 읽으므로 시작값이 없어도 된다.
   // 주석 줄을 낱말 "verilator"로 시작하지 않는다 (BADVLTPRAGMA).
   //---------------------------------------------------------
   logic              past_valid;   // '1' = 앞 에지 값을 믿을 수 있음 (첫 상승 에지 뒤)
   logic              rst_last;     // 앞 에지의 rst
   logic              stall_last;   // '1' = 앞 에지에서 멈춤 (rst '0', valid '1', ready '0')
   logic [DATA_W-1:0] data_last;    // 앞 에지의 data
   logic [SIDE_W-1:0] side_last;    // 앞 에지의 side

   initial past_valid = 1'b0;

   always @(posedge clk) begin : past_valid_proc
      past_valid <= 1'b1;
   end

   always_ff @(posedge clk) begin : last_proc
      rst_last   <= rst;
      stall_last <= !rst && valid && !ready;
      data_last  <= data;
      side_last  <= side;
   end


   //---------------------------------------------------------
   // 이번 에지에 볼 규칙
   //---------------------------------------------------------
   logic stall_check;   // '1' = 이번 에지에 S2·S5를 봄 (앞 에지 멈춤, 이번 에지 rst '0')
   logic reset_check;   // '1' = 이번 에지에 S4를 봄 (앞 에지 rst '1' : 리셋 중이거나 리셋을 푼 첫 클럭)

   always_comb begin : check_enable_proc
      stall_check = past_valid && stall_last && !rst;
      reset_check = past_valid && rst_last;
   end


   //---------------------------------------------------------
   // 규칙별 FAIL 수 (시뮬레이션 판정용)
   // 각 변수는 아래 규칙 블록 하나만 쓴다. 한 에지에 같은 규칙의 단언이 둘 다 틀려도 1만 늘어난다.
   // 형식 검증에서는 읽는 곳이 없어 회로에서 빠진다.
   //---------------------------------------------------------
   int unsigned s2_fail_count;   // S2 FAIL을 낸 상승 에지 수
   int unsigned s4_fail_count;   // S4 FAIL을 낸 상승 에지 수
   int unsigned s5_fail_count;   // S5 FAIL을 낸 상승 에지 수

   initial s2_fail_count = 0;
   initial s4_fail_count = 0;
   initial s5_fail_count = 0;


   //---------------------------------------------------------
   // 규칙 : CHECK_MODE로 assert와 assume을 고른다
   // 두 갈래는 단언 키워드만 다르고 조건과 메시지는 같다. initial이 쓰는 FAIL 수를 바꾸므로 always로 쓴다.
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   generate
      if (CHECK_MODE == 1) begin : g_assume

         // S2 : 멈춘 다음 에지에 valid '1', data 그대로 (받는 쪽 검증 : 보내는 쪽이 지킨다고 가정)
         always @(posedge clk) begin : s2_proc
            if (stall_check) begin
               assume (valid == 1'b1)
               else begin
                  $error("S2 FAIL : valid %b on the edge after a stall (valid 1, ready 0), expected 1", valid);
                  s2_fail_count <= s2_fail_count + 32'd1;
               end
               assume (data == data_last)
               else begin
                  $error("S2 FAIL : data %h on the edge after a stall, expected %h (held)", data, data_last);
                  s2_fail_count <= s2_fail_count + 32'd1;
               end
            end
         end

         // S4 : 리셋 중과 리셋을 푼 첫 클럭에 valid '0'
         always @(posedge clk) begin : s4_proc
            if (reset_check) begin
               assume (valid == 1'b0)
               else begin
                  $error("S4 FAIL : valid %b during reset or on the first edge after reset, expected 0", valid);
                  s4_fail_count <= s4_fail_count + 32'd1;
               end
            end
         end

         // S5 : 멈춘 다음 에지에 side 그대로
         always @(posedge clk) begin : s5_proc
            if (stall_check) begin
               assume (side == side_last)
               else begin
                  $error("S5 FAIL : side %h on the edge after a stall, expected %h (held)", side, side_last);
                  s5_fail_count <= s5_fail_count + 32'd1;
               end
            end
         end

      end
      else if (CHECK_MODE == 0) begin : g_assert

         // S2 : 멈춘 다음 에지에 valid '1', data 그대로 (보내는 쪽 검증)
         always @(posedge clk) begin : s2_proc
            if (stall_check) begin
               assert (valid == 1'b1)
               else begin
                  $error("S2 FAIL : valid %b on the edge after a stall (valid 1, ready 0), expected 1", valid);
                  s2_fail_count <= s2_fail_count + 32'd1;
               end
               assert (data == data_last)
               else begin
                  $error("S2 FAIL : data %h on the edge after a stall, expected %h (held)", data, data_last);
                  s2_fail_count <= s2_fail_count + 32'd1;
               end
            end
         end

         // S4 : 리셋 중과 리셋을 푼 첫 클럭에 valid '0'
         always @(posedge clk) begin : s4_proc
            if (reset_check) begin
               assert (valid == 1'b0)
               else begin
                  $error("S4 FAIL : valid %b during reset or on the first edge after reset, expected 0", valid);
                  s4_fail_count <= s4_fail_count + 32'd1;
               end
            end
         end

         // S5 : 멈춘 다음 에지에 side 그대로
         always @(posedge clk) begin : s5_proc
            if (stall_check) begin
               assert (side == side_last)
               else begin
                  $error("S5 FAIL : side %h on the edge after a stall, expected %h (held)", side, side_last);
                  s5_fail_count <= s5_fail_count + 32'd1;
               end
            end
         end

      end
      else begin : g_bad_mode

         // 0과 1 밖의 값 : 아무 규칙도 보지 않은 채 지나가지 않게 엘라보레이션에서 멈춘다
         $fatal(1, "CHECK_MODE %0d out of range, expected 0 or 1", CHECK_MODE);

      end
   endgenerate


   //---------------------------------------------------------
   // cover : 규칙 검사가 헛돌지 않는지 (형식 검증 cover 모드에서 본다)
   // xsim은 cover를 받지 않고 경고를 내므로(XSIM 43-4127) 형식 검증에서만 넣는다.
   //---------------------------------------------------------
`ifdef FORMAL
   always_ff @(posedge clk) begin : cover_proc
      // C1 : 전송 (S1 : rst '0', valid '1', ready '1')
      cover (past_valid && !rst && valid && ready);
      // C2 : 멈춘 다음 에지에서 S2·S5를 봄
      cover (stall_check);
      // C3 : 리셋을 푼 첫 에지에서 S4를 봄
      cover (reset_check && !rst);
   end
`endif

endmodule : stream_checker
