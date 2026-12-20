//------------------------------------------------------------
// async_fifo_checker : async_fifo에 bind로 붙이는 형식 검증 검사 모듈
//------------------------------------------------------------
// 영역 : v2 0-2 흐름 시험 형식 검증 (formal/async_fifo)
// 목적 : 작업자 RTL rtl/common/async_fifo.sv를 고치지 않고 밖에서 붙여, 두 클럭이 서로 무관하게 움직일 때
//        아래 성질이 언제나 맞는지 증명한다 (sby multiclock on, abc pdr). 붙이는 문장은 async_fifo_bind.sv에 있다.
// 가정 : A1 시작 상태에서 wr_rst·rd_rst가 '1'
//        A2 각 리셋은, 반대 도메인이 리셋 중 상승 에지를 하나 받은 뒤 자기 도메인이 리셋 중 상승 에지를 2개 더 받기 전에는
//           풀리지 않는다 (반대 도메인 포인터가 정해진 뒤 동기화 2단이 그 값으로 채워질 때까지)
//        A3 한 번 풀린 리셋은 다시 걸리지 않는다
// 속성 : P1 넘침 없음    : 받아들인 쓰기 수 - 꺼낸 수 ≤ 2**ADDR_W (가득 찼을 때 쓰기가 막힘)
//        P2 빈 읽기 없음 : 받아들인 쓰기 수 - 꺼낸 수 ≥ 0 (비었을 때 꺼내기가 막힘)
//        P3 그레이 1비트 : wr_ptr_gray·rd_ptr_gray는 자기 클럭 에지마다 최대 1비트 바뀜 (리셋 에지 제외)
//        P4 순서와 값    : 증명기가 고른 순번 chosen번째로 쓴 데이터가 chosen번째로 꺼낼 때 rd_data로 나옴
// cover : C1 wr_full '1' 도달, C2 가득 찬 뒤 모두 꺼내 rd_empty '1', C3 chosen번째 데이터를 꺼냄 (P4가 헛돌지 않음)
//         C4 깊이만큼 받아들임, C5 가득 찬 것을 본 뒤 다시 쓰기를 받아들임
//         C6 쓰기 쪽 그레이 포인터가 바뀜, C7 읽기 쪽 그레이 포인터가 바뀜 (P3의 전제에서 실제로 비트가 바뀜) (C1 ~ C7)
// 형식 검증 전용. 파일 내용 전체가 `ifdef FORMAL 안에 있어 합성·시뮬레이션에서는 빠진다.
//------------------------------------------------------------
`ifdef FORMAL

`timescale 1ns/1ps

//------------------------------------------------------------
// 입출력 포트 : 모두 입력 (검사 모듈은 설계에 값을 내보내지 않는다)
//------------------------------------------------------------
module async_fifo_checker #(
   parameter int unsigned DATA_W = 8,    // 데이터 폭
   parameter int unsigned ADDR_W = 3     // 깊이 = 2**ADDR_W
) (
   // 쓰기 도메인 (async_fifo 포트)
   input  logic              wr_clk,     // 쓰기 클럭
   input  logic              wr_rst,     // 쓰기 도메인 동기 리셋
   input  logic              wr_en,      // 쓰기 요청
   input  logic [DATA_W-1:0] wr_data,    // 쓸 데이터
   input  logic              wr_full,    // 가득 참

   // 읽기 도메인 (async_fifo 포트)
   input  logic              rd_clk,     // 읽기 클럭
   input  logic              rd_rst,     // 읽기 도메인 동기 리셋
   input  logic              rd_en,      // 꺼냄 요청
   input  logic [DATA_W-1:0] rd_data,    // 맨 앞 데이터 (show-ahead)
   input  logic              rd_empty,   // 비어 있음

   // 검증용 내부 신호 (설계 문서 4.2)
   input  logic [ADDR_W:0]   wr_ptr_gray, // 쓰기 도메인 레지스터, 읽기 도메인으로 넘기는 쓰기 포인터 (그레이)
   input  logic [ADDR_W:0]   rd_ptr_gray  // 읽기 도메인 레지스터, 쓰기 도메인으로 넘기는 읽기 포인터 (그레이)
);

   //---------------------------------------------------------
   // 상수
   //---------------------------------------------------------
   // COUNT_W : 받아들인 쓰기 수·꺼낸 수 카운터의 폭 = ADDR_W + 2
   //   두 카운터의 차(모듈로 2**COUNT_W)를 맨 위 비트가 부호인 2의 보수로 읽는다 (범위 -2·깊이 ~ 2·깊이 - 1).
   //   정상 범위 0 ~ 깊이에 ADDR_W + 1비트가 필요하고, 부호 비트 하나를 더해 음수(빈 읽기)와 넘침(깊이 + 1)을 구별한다.
   //   전역 단계마다 차는 많아야 1 바뀌므로(쓰기 +1, 꺼냄 -1), 범위를 처음 벗어나는 값은 깊이 + 1 또는 -1이고
   //   둘 다 이 폭에서 정상 범위와 구별된다.
   localparam int unsigned COUNT_W = ADDR_W + 2;

   // DEPTH_COUNT : 깊이 2**ADDR_W를 COUNT_W비트로 쓴 값 (위 2비트 01, 아래 ADDR_W비트 0)
   localparam logic [COUNT_W-1:0] DEPTH_COUNT = {2'b01, {ADDR_W{1'b0}}};

   // COUNT_ONE : 카운터에 더하는 1 (COUNT_W비트)
   localparam logic [COUNT_W-1:0] COUNT_ONE = {{(COUNT_W-1){1'b0}}, 1'b1};


   //---------------------------------------------------------
   // 리셋 가정 (A1 ~ A3)
   // 시작값은 initial로 준다 (형식 검증 구역이라 허용, R11). initial이 쓰는 변수는 always_ff가 아니라 always로 바꾼다.
   // 주석 줄을 낱말 "verilator"로 시작하지 않는다 (BADVLTPRAGMA).
   //---------------------------------------------------------
   logic       wr_reset_seen;    // '1' = 쓰기 도메인이 리셋 중 상승 에지를 받음 → wr_ptr_gray 등 쓰기 쪽 레지스터가 정해짐
   logic       rd_reset_seen;    // '1' = 읽기 도메인이 리셋 중 상승 에지를 받음 → rd_ptr_gray 등 읽기 쪽 레지스터가 정해짐
   logic [1:0] wr_reset_edges;   // rd_reset_seen 뒤 쓰기 도메인이 리셋 중 받은 상승 에지 수 (2에서 멈춤)
   logic [1:0] rd_reset_edges;   // wr_reset_seen 뒤 읽기 도메인이 리셋 중 받은 상승 에지 수 (2에서 멈춤)
   logic       wr_released;      // '1' = 쓰기 도메인 상승 에지가 wr_rst '0'을 받음 (리셋이 풀림)
   logic       rd_released;      // '1' = 읽기 도메인 상승 에지가 rd_rst '0'을 받음

   initial wr_reset_seen  = 1'b0;
   initial rd_reset_seen  = 1'b0;
   initial wr_reset_edges = 2'd0;
   initial rd_reset_edges = 2'd0;
   initial wr_released    = 1'b0;
   initial rd_released    = 1'b0;

   always @(posedge wr_clk) begin : wr_reset_track_proc
      if (wr_rst) begin
         wr_reset_seen <= 1'b1;
         if (rd_reset_seen && wr_reset_edges != 2'd2) begin
            wr_reset_edges <= wr_reset_edges + 2'd1;
         end
      end
      else begin
         wr_released <= 1'b1;
      end
   end

   always @(posedge rd_clk) begin : rd_reset_track_proc
      if (rd_rst) begin
         rd_reset_seen <= 1'b1;
         if (wr_reset_seen && rd_reset_edges != 2'd2) begin
            rd_reset_edges <= rd_reset_edges + 2'd1;
         end
      end
      else begin
         rd_released <= 1'b1;
      end
   end

   // 가정은 전역 단계마다 본다 (두 클럭과 모든 입력은 증명기가 단계마다 자유롭게 고른다)
   always_comb begin : reset_assume_proc
      // A1, A2 : 에지 2개를 채우기 전에는 리셋 '1' (시작 상태에서는 두 카운터가 0이라 A1도 이것으로 된다)
      if (wr_reset_edges != 2'd2) begin
         assume (wr_rst == 1'b1);
      end
      if (rd_reset_edges != 2'd2) begin
         assume (rd_rst == 1'b1);
      end
      // A3 : 풀린 뒤에는 '0'
      if (wr_released) begin
         assume (wr_rst == 1'b0);
      end
      if (rd_released) begin
         assume (rd_rst == 1'b0);
      end
   end


   //---------------------------------------------------------
   // 받아들인 쓰기 수와 꺼낸 수 (P1, P2, P4)
   //---------------------------------------------------------
   logic               wr_accept;     // '1' = 이번 wr_clk 상승 에지에 쓰기가 받아들여짐 (리셋 아님, wr_en '1', wr_full '0')
   logic               rd_accept;     // '1' = 이번 rd_clk 상승 에지에 꺼내짐 (리셋 아님, rd_en '1', rd_empty '0')
   logic [COUNT_W-1:0] wr_accepted;   // 쓰기 도메인 : 받아들인 쓰기 수 (2**COUNT_W에서 되돌아감). 다음 쓰기의 순번이기도 하다
   logic [COUNT_W-1:0] rd_accepted;   // 읽기 도메인 : 꺼낸 수 (되돌아감). 다음 꺼냄의 순번이기도 하다
   logic [COUNT_W-1:0] fifo_count;    // wr_accepted - rd_accepted (모듈로). 맨 위 비트 '1'이면 음수

   always_comb begin : accept_proc
      wr_accept = !wr_rst && wr_en && !wr_full;
      rd_accept = !rd_rst && rd_en && !rd_empty;
   end

   initial wr_accepted = '0;
   initial rd_accepted = '0;

   always @(posedge wr_clk) begin : wr_accepted_proc
      if (wr_accept) begin
         wr_accepted <= wr_accepted + COUNT_ONE;
      end
   end

   always @(posedge rd_clk) begin : rd_accepted_proc
      if (rd_accept) begin
         rd_accepted <= rd_accepted + COUNT_ONE;
      end
   end

   always_comb begin : fifo_count_proc
      fifo_count = wr_accepted - rd_accepted;
   end

   // P1, P2 : 전역 단계마다 본다 (조합 속성)
   always_comb begin : p1_p2_count_proc
      // P2 : 빈 읽기 없음 → 받아들인 쓰기 수 - 꺼낸 수가 음수가 아님 (맨 위 비트 '0')
      assert (fifo_count[COUNT_W-1] == 1'b0);
      // P1 : 넘침 없음 → 음수가 아니면 깊이 이하
      if (fifo_count[COUNT_W-1] == 1'b0) begin
         assert (fifo_count <= DEPTH_COUNT);
      end
   end


   //---------------------------------------------------------
   // P3 : 그레이 포인터는 자기 클럭 에지마다 최대 1비트 바뀜
   // 상승 에지의 assert는 그 에지에서 바뀌기 전 값을 본다. $past(x)는 앞 에지에서 본 x다.
   // gray_last : 앞 에지에서 본 그레이 포인터 ($past(포인터)와 같은 값). 바뀐 비트를 조합 중간 변수로 두려고 레지스터로 적었다
   //             (클럭 블록 안에서 블로킹 대입으로 만들면 린트가 BLKSEQ 경고를 낸다).
   // gray_diff : 지금 값 ^ gray_last = 앞 에지에서 바뀐 비트. 앞 에지가 리셋 에지였으면 보지 않는다
   //             (리셋은 정해지지 않은 시작값을 0으로 바꾸므로 여러 비트가 바뀔 수 있다).
   //---------------------------------------------------------
   logic            wr_past_valid;   // '1' = 쓰기 도메인 앞 에지 값을 믿을 수 있음 (첫 wr_clk 상승 에지 뒤)
   logic            rd_past_valid;   // '1' = 읽기 도메인 앞 에지 값을 믿을 수 있음 (첫 rd_clk 상승 에지 뒤)
   logic [ADDR_W:0] wr_gray_last;    // 앞 wr_clk 에지에서 본 wr_ptr_gray
   logic [ADDR_W:0] rd_gray_last;    // 앞 rd_clk 에지에서 본 rd_ptr_gray
   logic [ADDR_W:0] wr_gray_diff;    // 앞 wr_clk 에지에서 wr_ptr_gray가 바뀐 비트 ('1' = 바뀜)
   logic [ADDR_W:0] rd_gray_diff;    // 앞 rd_clk 에지에서 rd_ptr_gray가 바뀐 비트 ('1' = 바뀜)

   initial wr_past_valid = 1'b0;
   initial rd_past_valid = 1'b0;

   always @(posedge wr_clk) begin : wr_past_valid_proc
      wr_past_valid <= 1'b1;
   end

   always @(posedge rd_clk) begin : rd_past_valid_proc
      rd_past_valid <= 1'b1;
   end

   always_ff @(posedge wr_clk) begin : wr_gray_last_proc
      wr_gray_last <= wr_ptr_gray;
   end

   always_ff @(posedge rd_clk) begin : rd_gray_last_proc
      rd_gray_last <= rd_ptr_gray;
   end

   always_comb begin : gray_diff_proc
      wr_gray_diff = wr_ptr_gray ^ wr_gray_last;
      rd_gray_diff = rd_ptr_gray ^ rd_gray_last;
   end

   // P3 : 바뀐 비트가 0개 또는 1개 ($onehot0)
   always_ff @(posedge wr_clk) begin : p3_wr_gray_proc
      if (wr_past_valid && !$past(wr_rst)) begin
         assert ($onehot0(wr_gray_diff));
      end
   end

   always_ff @(posedge rd_clk) begin : p3_rd_gray_proc
      if (rd_past_valid && !$past(rd_rst)) begin
         assert ($onehot0(rd_gray_diff));
      end
   end


   //---------------------------------------------------------
   // P4 : 순서와 값
   // chosen : 증명기가 고르는 순번 하나. 리셋도 initial도 없이 자기 값을 유지하는 레지스터라
   //          시작값은 증명기가 자유롭게 고르고 그 뒤 바뀌지 않는다. 증명은 chosen의 모든 값에서 성립해야 하므로
   //          모든 순번의 쓰기·꺼냄 쌍을 본 것과 같다.
   //          (* anyconst *) 속성은 slang 앞단에서 상수가 되지 않아(단계마다 바뀌는 자유 입력이 됨) 쓰지 않는다
   //          (2026-12-13 저장소 밖 사전 확인).
   // 순번은 COUNT_W비트로 되돌아간다. 같은 순번이 다시 오기 전(2**COUNT_W번 뒤)에 그 데이터는 이미 꺼내졌다 (P1 : 깊이 이하).
   //---------------------------------------------------------
   logic [COUNT_W-1:0] chosen;            // 고른 순번 (0부터 셈)
   logic [DATA_W-1:0]  chosen_data;       // chosen번째로 쓴 데이터
   logic               chosen_written;    // '1' = chosen번째 쓰기가 일어남

   always_ff @(posedge wr_clk) begin : chosen_hold_proc
      chosen <= chosen;
   end

   initial chosen_written = 1'b0;

   always @(posedge wr_clk) begin : chosen_record_proc
      if (wr_accept && wr_accepted == chosen) begin
         chosen_data    <= wr_data;
         chosen_written <= 1'b1;
      end
   end

   // P4 : chosen번째로 꺼내는 에지에서 rd_data(꺼내기 전 맨 앞 데이터)가 chosen번째로 쓴 데이터와 같음
   always_ff @(posedge rd_clk) begin : p4_order_proc
      if (rd_accept && rd_accepted == chosen && chosen_written) begin
         assert (rd_data == chosen_data);
      end
   end


   //---------------------------------------------------------
   // cover : 속성이 헛돌지 않는지 (도달 확인, cover 모드에서 본다)
   //---------------------------------------------------------
   logic full_seen;                  // '1' = 리셋이 풀린 뒤 wr_full '1'을 본 적 있음 (쓰기 도메인)

   initial full_seen = 1'b0;

   always @(posedge wr_clk) begin : full_seen_proc
      if (wr_released && wr_full) begin
         full_seen <= 1'b1;
      end
   end

   always_comb begin : c1_c2_cover_proc
      // C1 : 리셋이 풀린 뒤 wr_full '1' 도달
      cover (wr_released && wr_full);
      // C2 : 가득 찬 적이 있고, 받아들인 쓰기를 모두 꺼내 rd_empty '1'
      cover (full_seen && rd_released && fifo_count == '0 && rd_empty);
      // C4 : 깊이만큼 받아들임 (일찍 가득 차는 결함이면 닿지 않는다)
      cover (wr_released && fifo_count == DEPTH_COUNT);
      // C5 : 가득 찬 것을 본 뒤 다시 쓰기를 받아들임 (wr_full이 풀리지 않는 결함이면 닿지 않는다)
      cover (full_seen && wr_accept);
   end

   // C3 : chosen번째 데이터를 꺼냄 (P4의 조건이 실제로 일어남)
   always_ff @(posedge rd_clk) begin : c3_chosen_read_proc
      cover (rd_accept && rd_accepted == chosen && chosen_written);
   end

   // C6 : 쓰기 쪽 그레이 포인터가 리셋 에지가 아닌 앞 에지에서 바뀜 (P3 쓰기 쪽의 전제 아래 바뀐 비트가 있음)
   //      쓰기 쪽 그레이가 멈춘 설계는 P3을 늘 지키지만 이 cover에 닿지 않는다.
   always_ff @(posedge wr_clk) begin : c6_wr_gray_change_proc
      if (wr_past_valid && !$past(wr_rst)) begin
         cover (wr_gray_diff != '0);
      end
   end

   // C7 : 읽기 쪽 그레이 포인터가 리셋 에지가 아닌 앞 에지에서 바뀜 (P3 읽기 쪽의 전제 아래 바뀐 비트가 있음)
   always_ff @(posedge rd_clk) begin : c7_rd_gray_change_proc
      if (rd_past_valid && !$past(rd_rst)) begin
         cover (rd_gray_diff != '0);
      end
   end

endmodule : async_fifo_checker

`endif
