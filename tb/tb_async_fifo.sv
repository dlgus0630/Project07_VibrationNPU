//------------------------------------------------------------
// async_fifo 모듈 단독 TB (v2 0-2 흐름 시험)
//------------------------------------------------------------
// DUT  : rtl/common/async_fifo.sv (작업자 RTL), parameter DATA_W 8, ADDR_W 3 (깊이 8)
//        안에서 쓰는 동기화기 rtl/common/sync_2ff.sv도 함께 컴파일한다
//        두 클럭 주기는 TB parameter WR_PERIOD, RD_PERIOD (단위 ns, 기본 10, 13). 반대 조합(13, 10)으로도 돌린다.
//        같은 TB로 Vivado·Yosys가 만든 넷리스트도 시뮬레이션한다 (포트만 쓰고 내부 신호는 보지 않는다).
// 읽기 : show-ahead (7절 F3). rd_empty '0'이면 rd_data가 맨 앞 데이터이고, rd_en '1'이면 그 상승 에지에 꺼낸다.
// 리셋 : wr_rst·rd_rst를 0 ns부터 함께 걸고, GSR 100 ns(+ 1 ns) 뒤 두 도메인이 리셋 중 상승 에지를 4개 이상 받을 때까지
//        유지한 다음 각 도메인 클럭의 하강 에지에서 푼다 (7절 F4).
// 주기 범위 : 두 주기가 서로 3배 미만이어야 한다 (WR_PERIOD < 3 × RD_PERIOD, RD_PERIOD < 3 × WR_PERIOD). 밖이면 시작할 때 $fatal.
// 건너는 지연 : 받아들인 에지 뒤 반대 도메인 상승 에지 정확히 3개(0-2 4.4절, 7절 F7).
//        쓰기를 받아들인 wr_clk 상승 에지 뒤 rd_clk 상승 에지 3개째에 rd_empty '0', 꺼냄을 받아들인 rd_clk 상승 에지 뒤
//        wr_clk 상승 에지 3개째에 wr_full '0'. 자극과 따로 도는 감시 블록이 상승 에지 수를 센다 (아래 "건너는 지연 감시").
//        같은 도메인 안에서 바뀌는 깃발과 리셋을 푼 뒤의 깃발은 첫 하강 에지에서 본다.
// 확인 : TC1 리셋 뒤 rd_empty '1', wr_full '0'
//        TC2 A1 하나 쓰기 → 받아들인 에지 뒤 rd_clk 상승 에지 3개째에 rd_empty '0', rd_data A1, 꺼낸 직후 '1'
//        TC3 11, 22, …, 88 연속 쓰기 → 7번째 뒤 wr_full '0', 8번째 쓰기 에지 직후 wr_full '1'
//        TC4 가득 찬 채로 wr_en '1', EE를 3 wr_clk → wr_full '1' 유지
//        TC5 8개를 차례로 꺼내며 11 … 88 확인 → 8번째 뒤 rd_empty '1' (EE가 나오지 않음)
//        TC6 빈 채로 rd_en '1'을 3 rd_clk → rd_empty '1' 유지. 그 뒤 5A를 쓰면 상승 에지 3개째에 rd_empty '0',
//            rd_data 5A (포인터가 깨지지 않음)
//        TC7 01 … 08로 채움 → 01 하나 꺼냄 → 받아들인 에지 뒤 wr_clk 상승 에지 3개째에 wr_full '0' → 09 쓰기 → 02 … 09,
//            09로 다시 가득 찬 뒤 02를 꺼낸 에지 뒤에도 wr_clk 상승 에지 3개째에 wr_full '0' (다른 위상에서 한 번 더 잼)
//        TC8 쓰기·읽기 동시 흐름 : 8'h20부터 1씩 늘린 값 20개를 쓰고 같은 순서로 20개를 읽음
//            → 흐름이 끝난 뒤 첫 하강 에지에 rd_empty '1'이고 HOLD_CLOCKS 동안 '1'로 남는다 (33이 다시 나오지 않음), wr_full '0'
//        TC9 몇 개를 써 둔 채로 두 리셋을 다시 건다 (리셋 중 wr_en·rd_en '1', wr_data 바꿈)
//            → 해제 뒤 첫 하강 에지에 rd_empty '1'·wr_full '0'이고 HOLD_CLOCKS 동안 남음,
//              새로 쓴 9C가 상승 에지 3개째에 나온 뒤 비워짐
//        TC9b B1, B2, B3을 써 둔 채로 두 리셋을 다시 건다 (리셋 중 wr_en·rd_en '0')
//             → 해제 뒤 첫 하강 에지에 rd_empty '1'·wr_full '0'이고 HOLD_CLOCKS 동안 남음,
//               새로 쓴 BC가 상승 에지 3개째에 맨 앞으로 나온 뒤 비워짐
//        TC10 C5 하나만 든 채로 기다림 : 상승 에지 3개째에 rd_empty '0', HOLD_CLOCKS 동안 클럭마다 rd_empty '0'·rd_data C5,
//             그 뒤 꺼내면 비워짐
// 근거 : docs/0-2_flow_test_design.md 4절(4.2 인터페이스, 4.4 타이밍), 5절, 7절 F1 ~ F4, F7
//------------------------------------------------------------

// TB는 실제 핀이 없으므로 포트 없이 선언. parameter만 받는다.
module tb_async_fifo #(
   parameter int unsigned WR_PERIOD = 10,   // wr_clk 주기 (ns)
   parameter int unsigned RD_PERIOD = 13    // rd_clk 주기 (ns)
);

   timeunit 1ns;
   timeprecision 1ps;

   //---------------------------------------------------------
   // 시간 상수
   //---------------------------------------------------------
   // WR_CLK_P, RD_CLK_P : 두 클럭 주기. 10 ns와 13 ns는 서로 나누어지지 않아 두 클럭의 위상이 계속 바뀐다.
   localparam realtime WR_CLK_P = WR_PERIOD * 1ns;
   localparam realtime RD_CLK_P = RD_PERIOD * 1ns;

   // GSR_TIME : Vivado 넷리스트는 시작 뒤 100 ns 동안 glbl.GSR이 '1'이라 (glbl.v ROC_WIDTH = 100,000 ps)
   //            그동안 플립플롭이 INIT 값에 묶인다. 두 리셋을 '1'로 둔 채 100 ns를 먼저 기다린다.
   //            실제로는 GSR_TIME + 1 ns를 기다린다. 100 ns는 10 ns 클럭의 하강 에지와 같은 시각이라, 바로 뒤
   //            @(negedge …)가 그 에지를 셀지가 시뮬레이터 순서에 달린다. 1 ns를 더해 기본 두 조합의 클럭 에지와
   //            겹치지 않게 한다 (에지는 반 주기 5 ns와 6.5 ns의 배수에만 오고, 101 ns는 어느 쪽의 배수도 아니다).
   localparam realtime GSR_TIME = 100ns;

   // RESET_CLOCKS : GSR 뒤 리셋을 유지하는 동안 각 도메인이 받는 상승 에지 수 (F4 : 느린 클럭 기준 4클럭 이상)
   localparam int unsigned RESET_CLOCKS = 4;

   // CROSS_LIMIT : 건너는 지연 감시 블록이 반대 도메인 상승 에지를 세며 기다리는 안전 한도. 판정이 아니다.
   //   판정은 깃발이 바뀐 것을 처음 본 하강 에지까지 센 상승 에지 수가 정확히 3인지로 한다 (0-2 4.4절, 7절 F7).
   //   깃발이 끝내 바뀌지 않는 DUT에서도 TB가 끝나도록 3보다 넉넉히 둔다.
   localparam int unsigned CROSS_LIMIT = 6;

   // 건너는 지연을 세는 방법 (아래 "건너는 지연 감시" 블록) : 쓰기나 꺼냄을 받아들인 이쪽 상승 에지 시각을 T라 하자.
   //   감시 블록은 T 직후부터 반대 도메인의 하강 에지마다 깃발을 본다. 하강 에지마다 반 주기 앞에 상승 에지가 하나 있다.
   //   첫 하강 에지에서는 그 반 주기 앞 상승 에지가 T 뒤이면 1, T 앞이면 0으로 시작하고, 그 뒤 하강 에지마다 1을 더한다.
   //   그래서 두 주기의 비와 상관없이 깃발이 바뀐 것을 처음 본 하강 에지에서 T 뒤 반대 상승 에지 수가 정확히 나온다.
   //   이쪽 하강 에지를 먼저 기다리지 않는다. 이쪽 클럭이 느리면 반대 상승 에지 3개가 먼저 지나가 수가 틀어진다.
   //   반대 상승 에지가 T와 같은 시각이면 어느 쪽이 먼저인지 정해지지 않으므로 $fatal로 멈춘다.
   //   기본 두 조합에서는 겹치지 않는다 (상승 에지가 한쪽은 5 + 10k ns, 다른 쪽은 6.5 + 13m ns).

   // SAME_DOMAIN_LIMIT : 같은 도메인 안에서 바뀌는 깃발을 기다리는 하강 에지 수의 한도 (TC8-2)
   //   마지막 데이터를 꺼낸 읽기 에지 바로 뒤에 rd_empty '1'이어야 하므로(설계 문서 4.4 "걸리는 쪽은 늦으면 안 된다")
   //   첫 하강 에지에서 바로 본다.
   localparam int unsigned SAME_DOMAIN_LIMIT = 1;

   // RESET_FLAG_LIMIT : 리셋을 푼 뒤 rd_empty '1'·wr_full '0'을 기다리는 하강 에지 수의 한도 (TC9-2, TC9b-2)
   //   리셋 중에 이미 그 값이어야 하므로(F4) rd_empty는 rd_rst를 푼 하강 에지에서, wr_full은 그 뒤 첫 wr_clk 하강 에지에서
   //   바로 본다. 리셋 해제는 도메인을 건너는 일이 아니라 "정확히 3"을 쓰지 않는다.
   localparam int unsigned RESET_FLAG_LIMIT = 1;

   // SETTLE_CLOCKS : 다음 TC 전에 반대 도메인의 포인터가 넘어오도록 기다리는 클럭 수 (설계상 3 + 여유)
   //   이 상수와 아래 클럭 수 상수는 두 주기 비가 3 : 1 미만인 조합(기본 10/13, 13/10)에 맞춘 값이다.
   //   그래서 시작할 때 주기 범위를 확인한다. 이 범위를 넘기려면 상수를 느린 클럭 기준으로 다시 정한다.
   localparam int unsigned SETTLE_CLOCKS = 6;

   // HOLD_CLOCKS : 깃발이 한 번 정해진 뒤 그대로 남는지 지켜보는 클럭 수 (TC8·TC9·TC9b·TC10)
   localparam int unsigned HOLD_CLOCKS = 4;

   // FLOW_LIMIT : TC8 흐름 하나가 도는 클럭 수의 한도. 20개를 넘기기에 넉넉하고, 넘으면 그 흐름을 멈추고 개수로 판정한다.
   localparam int unsigned FLOW_LIMIT = 200;

   // 타이밍 : 쓰기 쪽 입력(wr_en, wr_data)은 wr_clk 하강 에지에서 바꾸고 wr_full도 wr_clk 하강 에지에서 읽는다.
   //          읽기 쪽 입력(rd_en)은 rd_clk 하강 에지에서 바꾸고 rd_empty·rd_data도 rd_clk 하강 에지에서 읽는다.
   //          모든 기다림이 정해진 클럭 수이거나 한도(CROSS_LIMIT, SAME_DOMAIN_LIMIT, RESET_FLAG_LIMIT, FLOW_LIMIT)가 있어
   //          TB는 DUT와 상관없이 끝까지 돈다.

   //---------------------------------------------------------
   // DUT 연결용 신호
   //---------------------------------------------------------
   // 넣는 선 : 쓰기 도메인 (TB → DUT 입력)
   logic       wr_clk  = 1'b0;     // 쓰기 클럭
   logic       wr_rst  = 1'b1;     // 쓰기 도메인 동기 리셋 (active high), 0 ns부터 '1'
   logic       wr_en   = 1'b0;     // '1' = 쓰기 요청 (wr_full이면 무시됨)
   logic [7:0] wr_data = 8'h00;    // 쓸 데이터

   // 넣는 선 : 읽기 도메인 (TB → DUT 입력)
   logic       rd_clk  = 1'b0;     // 읽기 클럭
   logic       rd_rst  = 1'b1;     // 읽기 도메인 동기 리셋 (active high), 0 ns부터 '1'
   logic       rd_en   = 1'b0;     // '1' = 맨 앞 데이터를 꺼냄 (rd_empty이면 무시됨)

   // 읽는 선 (DUT 출력 → TB), 값은 DUT가 정함
   logic       wr_full;            // 가득 참 (쓰기 도메인)
   logic [7:0] rd_data;            // 맨 앞 데이터 (show-ahead)
   logic       rd_empty;           // 비어 있음 (읽기 도메인)

   //---------------------------------------------------------
   // 판정용 변수
   //---------------------------------------------------------
   int unsigned error_count = 0;   // FAIL 수
   int unsigned wait_edges  = 0;   // 같은 도메인·리셋 해제 뒤 깃발을 기다린 하강 에지 수 (기다릴 때마다 1부터 센다)
   int unsigned hold_clock  = 0;   // 깃발이 그대로 남는지 지켜본 클럭 수 (구간마다 0부터 세고 메시지에 적는다)

   // 건너는 지연 측정 : 자극이 시작을 알리고, 감시 블록이 센 수를 남긴다 (아래 "건너는 지연 감시")
   // 변수마다 쓰는 쪽은 하나다. 감시 블록이 쓰는 변수는 초깃값 없이 2값 형으로 두어 0에서 시작한다.
   logic        write_cross_start = 1'b0;  // 자극 → 감시 : 다음 wr_clk 상승 에지가 받아들이는 쓰기 뒤 rd_empty를 잰다
   bit          write_cross_done;          // 감시 → 자극 : 잼이 끝남 (새로 잴 때 감시 블록이 '0'으로 되돌린다)
   int unsigned write_cross_edges;         // 쓰기를 받아들인 에지 뒤 rd_clk 상승 에지 수 (잼이 끝난 하강 에지까지)
   realtime     write_accept_time;         // 쓰기를 받아들인 wr_clk 상승 에지 시각 (ns)
   logic        read_cross_start  = 1'b0;  // 자극 → 감시 : 다음 rd_clk 상승 에지가 받아들이는 꺼냄 뒤 wr_full을 잰다
   bit          read_cross_done;           // 감시 → 자극 : 잼이 끝남 (새로 잴 때 감시 블록이 '0'으로 되돌린다)
   int unsigned read_cross_edges;          // 꺼냄을 받아들인 에지 뒤 wr_clk 상승 에지 수 (잼이 끝난 하강 에지까지)
   realtime     read_accept_time;          // 꺼냄을 받아들인 rd_clk 상승 에지 시각 (ns)

   // TC8 흐름 감시용 : 쓰기 흐름과 읽기 흐름이 각자 자기 변수만 쓴다
   int unsigned wr_count  = 0;     // 쓰기 흐름 : 받아들여진 쓰기 수
   int unsigned wr_clocks = 0;     // 쓰기 흐름 : 지난 wr_clk 수
   logic [7:0]  wr_value  = 8'h20; // 쓰기 흐름 : 다음에 쓸 값
   int unsigned rd_count  = 0;     // 읽기 흐름 : 꺼낸 수
   int unsigned rd_clocks = 0;     // 읽기 흐름 : 지난 rd_clk 수
   logic [7:0]  rd_expect = 8'h20; // 읽기 흐름 : 다음에 나와야 할 값


   //---------------------------------------------------------
   // DUT 인스턴스
   // 왼쪽 = async_fifo 포트, 오른쪽 = TB 신호
   //---------------------------------------------------------
   async_fifo #(
      .DATA_W (8),
      .ADDR_W (3)
   ) dut (
      .wr_clk   (wr_clk),
      .wr_rst   (wr_rst),
      .wr_en    (wr_en),
      .wr_data  (wr_data),
      .wr_full  (wr_full),
      .rd_clk   (rd_clk),
      .rd_rst   (rd_rst),
      .rd_en    (rd_en),
      .rd_data  (rd_data),
      .rd_empty (rd_empty)
   );


   //---------------------------------------------------------
   // 클럭 생성 : 지금 '0', 반 주기 뒤 '1', 반 주기 대기 후 반복 (두 클럭이 따로 돈다)
   //---------------------------------------------------------
   always begin : wr_clock_gen_proc
      wr_clk = 1'b0;
      #(WR_CLK_P/2);
      wr_clk = 1'b1;
      #(WR_CLK_P/2);
   end

   always begin : rd_clock_gen_proc
      rd_clk = 1'b0;
      #(RD_CLK_P/2);
      rd_clk = 1'b1;
      #(RD_CLK_P/2);
   end


   //---------------------------------------------------------
   // 건너는 지연 감시 : 자극 순서와 따로 돈다 (0-2 4.4절, 7절 F7, 위 "건너는 지연을 세는 방법")
   //---------------------------------------------------------
   // 쓰기 뒤 rd_empty : 자극이 wr_en '1'을 넣은 wr_clk 하강 에지에서 write_cross_start를 '1'로 두고, 다음 하강 에지에서 내린다.
   //   바로 다음 wr_clk 상승 에지가 쓰기를 받아들인 에지(T)다. T 뒤 rd_clk 하강 에지마다 rd_empty를 보고,
   //   '0'을 처음 본 하강 에지(또는 CROSS_LIMIT)에서 T 뒤 rd_clk 상승 에지 수를 write_cross_edges에 남긴다.
   always begin : rd_empty_fall_mon_proc
      wait (write_cross_start == 1'b1);
      write_cross_done = 1'b0;
      @(posedge wr_clk);
      write_accept_time = $realtime;
      @(negedge rd_clk);
      // 첫 rd_clk 하강 에지 : 반 주기 앞 rd_clk 상승 에지가 T와 같은 시각이면 수를 정할 수 없다
      assert (($realtime - RD_CLK_P/2) != write_accept_time)
      else begin
         $fatal(1, "rd_clk rising edge at %0.1f ns coincides with the wr_clk edge that accepted the write",
                write_accept_time);
      end
      if (($realtime - RD_CLK_P/2) > write_accept_time) begin
         write_cross_edges = 1;
      end
      else begin
         write_cross_edges = 0;
      end
      // rd_empty '0'을 볼 때까지 하강 에지마다 그 앞 상승 에지 하나를 더한다
      while (rd_empty == 1'b1 && write_cross_edges < CROSS_LIMIT) begin
         @(negedge rd_clk);
         write_cross_edges++;
      end
      write_cross_done = 1'b1;
      // 자극이 시작 신호를 내릴 때까지 기다린다 (쓰기 하나에 한 번만 잰다)
      wait (write_cross_start == 1'b0);
   end : rd_empty_fall_mon_proc

   // 꺼냄 뒤 wr_full : 자극이 rd_en '1'을 넣은 rd_clk 하강 에지에서 read_cross_start를 '1'로 두고, 다음 하강 에지에서 내린다.
   //   바로 다음 rd_clk 상승 에지가 꺼냄을 받아들인 에지(T)다. T 뒤 wr_clk 하강 에지마다 wr_full을 보고,
   //   '0'을 처음 본 하강 에지(또는 CROSS_LIMIT)에서 T 뒤 wr_clk 상승 에지 수를 read_cross_edges에 남긴다.
   always begin : wr_full_fall_mon_proc
      wait (read_cross_start == 1'b1);
      read_cross_done = 1'b0;
      @(posedge rd_clk);
      read_accept_time = $realtime;
      @(negedge wr_clk);
      // 첫 wr_clk 하강 에지 : 반 주기 앞 wr_clk 상승 에지가 T와 같은 시각이면 수를 정할 수 없다
      assert (($realtime - WR_CLK_P/2) != read_accept_time)
      else begin
         $fatal(1, "wr_clk rising edge at %0.1f ns coincides with the rd_clk edge that accepted the read",
                read_accept_time);
      end
      if (($realtime - WR_CLK_P/2) > read_accept_time) begin
         read_cross_edges = 1;
      end
      else begin
         read_cross_edges = 0;
      end
      // wr_full '0'을 볼 때까지 하강 에지마다 그 앞 상승 에지 하나를 더한다
      while (wr_full == 1'b1 && read_cross_edges < CROSS_LIMIT) begin
         @(negedge wr_clk);
         read_cross_edges++;
      end
      read_cross_done = 1'b1;
      // 자극이 시작 신호를 내릴 때까지 기다린다 (꺼냄 하나에 한 번만 잰다)
      wait (read_cross_start == 1'b0);
   end : wr_full_fall_mon_proc


   //---------------------------------------------------------
   // 자극 + 자동 판정 (위에서 아래로 한 번만 실행)
   // assert : 조건이 틀릴 때만 $error 메시지 출력과 error_count 증가, 시험은 끝까지 계속한다
   // $error 문자열은 영어로, 주석은 한글
   //---------------------------------------------------------
   initial begin : stim_proc

      //------------------------------------------------------
      // 주기 범위 : 밖이면 바로 멈춘다 (TEST PASS를 찍지 않음)
      //------------------------------------------------------
      // 기다리는 클럭 수 상수(SETTLE_CLOCKS 등)가 두 주기 비 3 : 1 미만을 전제로 한다 (위 SETTLE_CLOCKS 설명).
      assert (WR_PERIOD < 3 * RD_PERIOD && RD_PERIOD < 3 * WR_PERIOD)
      else begin
         $fatal(1, "WR_PERIOD %0d ns and RD_PERIOD %0d ns out of range, each period must be less than 3 times the other",
                WR_PERIOD, RD_PERIOD);
      end

      //------------------------------------------------------
      // 리셋 : 두 리셋을 함께 걸고 각 도메인 클럭에 맞춰 푼다 (F4)
      //------------------------------------------------------
      // GSR 100 ns + 1 ns 뒤 wr_clk 4개, 이어서 rd_clk 4개를 더 기다린다.
      // 그래서 두 도메인 모두 리셋 중 상승 에지를 4개 이상 받는다 (어느 쪽이 느린 클럭이어도 성립).
      #(GSR_TIME + 1ns);
      repeat (RESET_CLOCKS) @(negedge wr_clk);
      repeat (RESET_CLOCKS) @(negedge rd_clk);
      @(negedge wr_clk);
      wr_rst = 1'b0;
      @(negedge rd_clk);
      rd_rst = 1'b0;

      //------------------------------------------------------
      // TC1 : 리셋 뒤 상태
      //------------------------------------------------------
      // TC1 : 리셋을 푼 직후 rd_empty '1', wr_full '0'
      // 지금은 rd_rst를 푼 rd_clk 하강 에지다. wr_full은 다음 wr_clk 하강 에지에서 읽는다.
      assert (rd_empty == 1'b1)
      else begin
         $error("TC1 FAIL : rd_empty %b after reset, expected 1", rd_empty);
         error_count++;
      end
      @(negedge wr_clk);
      assert (wr_full == 1'b0)
      else begin
         $error("TC1 FAIL : wr_full %b after reset, expected 0", wr_full);
         error_count++;
      end

      //------------------------------------------------------
      // TC2 : 하나 쓰고 하나 읽기
      //------------------------------------------------------
      // TC2-1 : 8'hA1을 쓴다 → 쓰기를 받아들인 wr_clk 상승 에지 뒤 rd_clk 상승 에지 정확히 3개째에 rd_empty '0'
      // TC2-2 : rd_en 전 rd_data A1, 꺼낸 직후 rd_empty '1'
      // show-ahead라 rd_en 없이도 맨 앞 데이터가 보여야 한다. 꺼낸 뒤 비었다는 판정은 읽기 도메인 안에서 바로 나야 한다.
      // 3개는 동기화 2단 + empty 레지스터다. 동기화가 1단이면 2개째에, 그레이가 한 클럭 늦게 바뀌면 대개 4개째 이후에 내려간다(두 클럭의 위상에 따라 3개째로 셀 수 있어, 다른 TC에서도 잰다).
      wr_en   = 1'b1;
      wr_data = 8'hA1;
      write_cross_start = 1'b1;
      @(negedge wr_clk);
      wr_en   = 1'b0;
      write_cross_start = 1'b0;
      // 감시 블록이 rd_empty '0'을 처음 본 rd_clk 하강 에지에서 잼을 끝낸다. 자극도 그 하강 에지에서 이어 간다.
      wait (write_cross_done == 1'b1);
      assert (rd_empty == 1'b0)
      else begin
         $error("TC2 FAIL : rd_empty still 1 on rd_clk rising edge %0d after the write of a1, expected 0 on edge 3",
                write_cross_edges);
         error_count++;
      end
      // 내려갔다면 정확히 3번째 상승 에지여야 한다
      assert (rd_empty == 1'b1 || write_cross_edges == 3)
      else begin
         $error("TC2 FAIL : rd_empty fell on rd_clk rising edge %0d after the write of a1, expected 3", write_cross_edges);
         error_count++;
      end
      assert (rd_data == 8'hA1)
      else begin
         $error("TC2 FAIL : rd_data %h before rd_en, expected a1 (show-ahead)", rd_data);
         error_count++;
      end
      rd_en = 1'b1;
      @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC2 FAIL : rd_empty %b right after reading the only entry, expected 1", rd_empty);
         error_count++;
      end

      //------------------------------------------------------
      // TC3 : 8개를 채워 가득 참
      //------------------------------------------------------
      // TC3 : 11, 22, …, 88을 한 wr_clk씩 연속으로 쓴다 → 7번째 뒤 wr_full '0', 8번째 쓰기 에지 직후 wr_full '1'
      // TC2에서 꺼낸 읽기 포인터가 쓰기 도메인에 넘어오도록 SETTLE_CLOCKS만큼 먼저 기다린다.
      // (넘어오기 전에 쓰면 쓰기 쪽은 하나가 남아 있다고 보고 7번째에서 가득 찼다고 판정한다.)
      repeat (SETTLE_CLOCKS) @(negedge wr_clk);
      wr_en   = 1'b1;
      wr_data = 8'h11;
      @(negedge wr_clk);
      wr_data = 8'h22;
      @(negedge wr_clk);
      wr_data = 8'h33;
      @(negedge wr_clk);
      wr_data = 8'h44;
      @(negedge wr_clk);
      wr_data = 8'h55;
      @(negedge wr_clk);
      wr_data = 8'h66;
      @(negedge wr_clk);
      wr_data = 8'h77;
      @(negedge wr_clk);
      assert (wr_full == 1'b0)
      else begin
         $error("TC3 FAIL : wr_full %b after 7 writes, expected 0", wr_full);
         error_count++;
      end
      wr_data = 8'h88;
      @(negedge wr_clk);
      assert (wr_full == 1'b1)
      else begin
         $error("TC3 FAIL : wr_full %b right after the 8th write, expected 1", wr_full);
         error_count++;
      end

      //------------------------------------------------------
      // TC4 : 가득 찼을 때 쓰기는 무시
      //------------------------------------------------------
      // TC4 : 가득 찬 채로 wr_en '1', 8'hEE를 3 wr_clk → wr_full '1' 유지
      // 가득 찼을 때 쓰기를 막지 않으면 쓰기 포인터가 한 바퀴를 넘어 wr_full이 '0'이 되고, TC5에서 EE가 나오거나 순서가 깨진다.
      wr_data = 8'hEE;
      repeat (3) @(negedge wr_clk);
      wr_en = 1'b0;
      assert (wr_full == 1'b1)
      else begin
         $error("TC4 FAIL : wr_full %b after 3 writes of ee while full, expected 1", wr_full);
         error_count++;
      end

      //------------------------------------------------------
      // TC5 : 모두 꺼내 비움
      //------------------------------------------------------
      // TC5 : 8개를 차례로 꺼내며 11 … 88 확인 → 8번째 뒤 rd_empty '1' (EE가 나오지 않음)
      // 쓴 값이 모두 읽기 도메인에 넘어오도록 SETTLE_CLOCKS만큼 기다린 뒤 rd_en을 '1'로 둔다.
      // 하강 에지마다 맨 앞 값을 확인하고, 다음 상승 에지가 그 값을 꺼낸다.
      repeat (SETTLE_CLOCKS) @(negedge rd_clk);
      assert (rd_data == 8'h11)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 1, expected 11", rd_data);
         error_count++;
      end
      rd_en = 1'b1;
      @(negedge rd_clk);
      assert (rd_data == 8'h22)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 2, expected 22", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h33)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 3, expected 33", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h44)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 4, expected 44", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h55)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 5, expected 55", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h66)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 6, expected 66", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h77)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 7, expected 77", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h88)
      else begin
         $error("TC5 FAIL : rd_data %h for entry 8, expected 88", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC5 FAIL : rd_empty %b after reading 8 entries, expected 1 (ee must not be stored)", rd_empty);
         error_count++;
      end

      //------------------------------------------------------
      // TC6 : 비었을 때 꺼내기는 무시
      //------------------------------------------------------
      // TC6 : 빈 채로 rd_en '1'을 3 rd_clk → rd_empty '1' 유지
      //       그 뒤 8'h5A를 쓰면 받아들인 에지 뒤 rd_clk 상승 에지 정확히 3개째에 rd_empty '0', rd_data 5A
      // 비었을 때 꺼내기를 막지 않으면 읽기 포인터가 쓰기 포인터를 앞질러, 5A를 써도 비었다고 보거나 다른 값이 나온다.
      rd_en = 1'b1;
      repeat (3) @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC6 FAIL : rd_empty %b after 3 reads while empty, expected 1", rd_empty);
         error_count++;
      end
      @(negedge wr_clk);
      wr_en   = 1'b1;
      wr_data = 8'h5A;
      write_cross_start = 1'b1;
      @(negedge wr_clk);
      wr_en   = 1'b0;
      write_cross_start = 1'b0;
      wait (write_cross_done == 1'b1);
      assert (rd_empty == 1'b0)
      else begin
         $error("TC6 FAIL : rd_empty still 1 on rd_clk rising edge %0d after the write of 5a, expected 0 on edge 3",
                write_cross_edges);
         error_count++;
      end
      // 내려갔다면 정확히 3번째 상승 에지여야 한다
      assert (rd_empty == 1'b1 || write_cross_edges == 3)
      else begin
         $error("TC6 FAIL : rd_empty fell on rd_clk rising edge %0d after the write of 5a, expected 3", write_cross_edges);
         error_count++;
      end
      assert (rd_data == 8'h5A)
      else begin
         $error("TC6 FAIL : rd_data %h after reads while empty, expected 5a", rd_data);
         error_count++;
      end
      // 5A를 꺼내 비운다 (TC7을 빈 상태에서 시작)
      rd_en = 1'b1;
      @(negedge rd_clk);
      rd_en = 1'b0;

      //------------------------------------------------------
      // TC7 : 가득 참이 풀린 뒤 이어 쓰기
      //------------------------------------------------------
      // TC7-1 : 01 … 08로 채움 → 01 하나 꺼냄 → 꺼냄을 받아들인 rd_clk 상승 에지 뒤 wr_clk 상승 에지 정확히 3개째에
      //         wr_full '0' → 09 쓰기 → 02 … 09 차례로 확인
      // TC7-2 : 09를 써서 다시 가득 찬 뒤 02를 꺼냄 → 받아들인 rd_clk 상승 에지 뒤 wr_clk 상승 에지 정확히 3개째에 wr_full '0'
      // 꺼낸 읽기 포인터가 쓰기 도메인에 넘어와야 wr_full이 내려간다. 내려간 뒤 쓴 09가 맨 끝에 붙어야 한다.
      // TC7-2는 TC7-1과 같은 잼을 다른 위상에서 한 번 더 한다. 읽기 그레이가 한 클럭 늦게 바뀌면 지연이 rd_clk 한 주기만큼
      // 늘지만, 그 한 주기 안에 wr_clk 상승 에지가 없는 위상이면 센 수가 3 그대로다(rd_clk이 빠른 조합). 그래서 한 곳에서만
      // 재면 위상에 따라 지나간다. 감시 블록이 자극과 따로 재므로 02 … 09는 쉬지 않고 꺼내고, 센 수는 다 꺼낸 뒤 본다.
      // TC6에서 꺼낸 읽기 포인터가 쓰기 도메인에 넘어오도록 SETTLE_CLOCKS만큼 먼저 기다린다.
      repeat (SETTLE_CLOCKS) @(negedge wr_clk);
      wr_en   = 1'b1;
      wr_data = 8'h01;
      @(negedge wr_clk);
      wr_data = 8'h02;
      @(negedge wr_clk);
      wr_data = 8'h03;
      @(negedge wr_clk);
      wr_data = 8'h04;
      @(negedge wr_clk);
      wr_data = 8'h05;
      @(negedge wr_clk);
      wr_data = 8'h06;
      @(negedge wr_clk);
      wr_data = 8'h07;
      @(negedge wr_clk);
      wr_data = 8'h08;
      @(negedge wr_clk);
      wr_en = 1'b0;
      assert (wr_full == 1'b1)
      else begin
         $error("TC7 FAIL : wr_full %b after writing 01 to 08, expected 1", wr_full);
         error_count++;
      end
      // 읽기 도메인 : 01이 보이면 하나 꺼낸다
      repeat (SETTLE_CLOCKS) @(negedge rd_clk);
      assert (rd_data == 8'h01)
      else begin
         $error("TC7 FAIL : rd_data %h before the first read, expected 01", rd_data);
         error_count++;
      end
      rd_en = 1'b1;
      read_cross_start = 1'b1;
      @(negedge rd_clk);
      rd_en = 1'b0;
      read_cross_start = 1'b0;
      // 감시 블록이 wr_full '0'을 처음 본 wr_clk 하강 에지에서 잼을 끝낸다. 자극도 그 하강 에지에서 이어 간다.
      wait (read_cross_done == 1'b1);
      assert (wr_full == 1'b0)
      else begin
         $error("TC7 FAIL : wr_full still 1 on wr_clk rising edge %0d after the read of 01, expected 0 on edge 3",
                read_cross_edges);
         error_count++;
      end
      // 내려갔다면 정확히 3번째 상승 에지여야 한다
      assert (wr_full == 1'b1 || read_cross_edges == 3)
      else begin
         $error("TC7 FAIL : wr_full fell on wr_clk rising edge %0d after the read of 01, expected 3", read_cross_edges);
         error_count++;
      end
      wr_en   = 1'b1;
      wr_data = 8'h09;
      @(negedge wr_clk);
      wr_en = 1'b0;
      // 읽기 도메인 : 09까지 넘어오도록 기다린 뒤 02 … 09를 차례로 꺼낸다
      repeat (SETTLE_CLOCKS) @(negedge rd_clk);
      assert (rd_data == 8'h02)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 2, expected 02", rd_data);
         error_count++;
      end
      rd_en = 1'b1;
      read_cross_start = 1'b1;
      @(negedge rd_clk);
      read_cross_start = 1'b0;
      assert (rd_data == 8'h03)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 3, expected 03", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h04)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 4, expected 04", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h05)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 5, expected 05", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h06)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 6, expected 06", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h07)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 7, expected 07", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h08)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 8, expected 08", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      assert (rd_data == 8'h09)
      else begin
         $error("TC7 FAIL : rd_data %h for entry 9 (written after full released), expected 09", rd_data);
         error_count++;
      end
      @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC7 FAIL : rd_empty %b after reading 02 to 09, expected 1", rd_empty);
         error_count++;
      end
      // TC7-2 : 정상이면 감시 블록은 02 … 09를 꺼내는 동안 잼을 끝내 기다림이 늘지 않는다.
      //         wr_full이 CROSS_LIMIT까지 내려가지 않았으면 센 수가 CROSS_LIMIT다. 09를 쓴 뒤 가득 차지 않았으면 0이나 1이다.
      wait (read_cross_done == 1'b1);
      assert (read_cross_edges == 3)
      else begin
         $error("TC7 FAIL : wr_full fell on wr_clk rising edge %0d after the read of 02, expected 3 (%0d = still 1)",
                read_cross_edges, CROSS_LIMIT);
         error_count++;
      end

      //------------------------------------------------------
      // TC8 : 쓰기와 읽기를 동시에 흘림
      //------------------------------------------------------
      // TC8 : 쓰기 흐름 : wr_clk 하강 에지마다 wr_full이 아니면 8'h20부터 1씩 늘린 값을 쓴다 (20개)
      //       읽기 흐름 : rd_clk 하강 에지마다 rd_empty가 아니면 맨 앞 값을 8'h20부터 1씩 늘린 기대값과 비교하고 꺼낸다 (20개)
      //       → 쓴 수 20, 읽은 수 20, 값과 순서가 모두 맞음
      // 깊이 8보다 많은 20개를 흘리므로 포인터가 두 바퀴 넘게 돌고, 가득 참·빔 판정이 흐름 중간에 여러 번 바뀐다.
      // wr_full·rd_empty는 자기 클럭 상승 에지에서만 바뀌므로, 하강 에지에서 본 값이 다음 상승 에지의 판정과 같다.
      // TC7에서 꺼낸 읽기 포인터가 쓰기 도메인에 넘어오도록 SETTLE_CLOCKS만큼 먼저 기다린다.
      repeat (SETTLE_CLOCKS) @(negedge wr_clk);
      fork
         begin : wr_flow_proc
            @(negedge wr_clk);
            while (wr_count < 20 && wr_clocks < FLOW_LIMIT) begin
               if (wr_full == 1'b0) begin
                  wr_en    = 1'b1;
                  wr_data  = wr_value;
                  wr_value = wr_value + 8'h01;
                  wr_count++;
               end
               else begin
                  wr_en = 1'b0;
               end
               @(negedge wr_clk);
               wr_clocks++;
            end
            wr_en = 1'b0;
         end : wr_flow_proc
         begin : rd_flow_proc
            @(negedge rd_clk);
            while (rd_count < 20 && rd_clocks < FLOW_LIMIT) begin
               if (rd_empty == 1'b0) begin
                  assert (rd_data == rd_expect)
                  else begin
                     $error("TC8 FAIL : rd_data %h at read %0d, expected %h", rd_data, rd_count + 1, rd_expect);
                     error_count++;
                  end
                  rd_en     = 1'b1;
                  rd_expect = rd_expect + 8'h01;
                  rd_count++;
               end
               else begin
                  rd_en = 1'b0;
               end
               @(negedge rd_clk);
               rd_clocks++;
            end
            rd_en = 1'b0;
         end : rd_flow_proc
      join
      assert (wr_count == 20)
      else begin
         $error("TC8 FAIL : %0d writes accepted in %0d wr_clk, expected 20", wr_count, wr_clocks);
         error_count++;
      end
      assert (rd_count == 20)
      else begin
         $error("TC8 FAIL : %0d entries read in %0d rd_clk, expected 20", rd_count, rd_clocks);
         error_count++;
      end
      // TC8-2 : 두 흐름이 끝난 뒤 → 첫 rd_clk 하강 에지(SAME_DOMAIN_LIMIT)에 rd_empty '1', HOLD_CLOCKS 동안 '1'로 남음,
      //         wr_full '0'
      // 20개째(8'h33)를 꺼낸 읽기 에지 바로 뒤에 비었다고 나와야 한다(설계 문서 4.4 "걸리는 쪽은 늦으면 안 된다").
      // 마지막 꺼내기에서 읽기 포인터가 움직이지 않으면 33이 한 번 더 맨 앞에 남아 rd_empty가 '0'이다.
      @(negedge rd_clk);
      wait_edges = 1;
      while (rd_empty == 1'b0 && wait_edges < SAME_DOMAIN_LIMIT) begin
         @(negedge rd_clk);
         wait_edges++;
      end
      assert (rd_empty == 1'b1)
      else begin
         $error("TC8 FAIL : rd_empty %b after %0d rd_clk edges past the 20th read, expected 1", rd_empty, wait_edges);
         error_count++;
      end
      hold_clock = 0;
      repeat (HOLD_CLOCKS) begin
         @(negedge rd_clk);
         hold_clock++;
         assert (rd_empty == 1'b1)
         else begin
            $error("TC8 FAIL : rd_empty %b at hold clock %0d after the 20th read, expected 1", rd_empty, hold_clock);
            error_count++;
         end
      end
      @(negedge wr_clk);
      assert (wr_full == 1'b0)
      else begin
         $error("TC8 FAIL : wr_full %b after the streaming flows, expected 0", wr_full);
         error_count++;
      end

      //------------------------------------------------------
      // TC9 : 데이터가 있는 채로 다시 리셋
      //------------------------------------------------------
      // TC9-1 : 71, 72, 73을 써 둔 채로 두 리셋을 다시 건다 (맨 앞 리셋과 같은 규칙 : 두 도메인 모두
      //         리셋 중 상승 에지 4개 이상, 각 도메인 하강 에지에서 해제). 리셋 중 wr_en·rd_en '1', wr_data는 7F → 80
      // TC9-2 : 해제 뒤 첫 하강 에지(RESET_FLAG_LIMIT)에 rd_empty '1'·wr_full '0'이고 HOLD_CLOCKS 동안 그대로 남는다
      // TC9-3 : 그 뒤 9C 하나를 쓰면 받아들인 에지 뒤 rd_clk 상승 에지 정확히 3개째에 rd_data 9C가 나오고, 꺼내면 비워진다
      // 읽기 쪽 레지스터가 rd_rst를 보지 않고 초깃값으로만 0이면 리셋 뒤에도 두 포인터가 어긋나 rd_empty가 '0'이다.
      // 리셋 중 쓰기를 받아들이면 71 ~ 80 가운데 하나가 9C보다 먼저 나오거나 rd_empty가 '1'로 남지 않는다.
      wr_en   = 1'b1;
      wr_data = 8'h71;
      @(negedge wr_clk);
      wr_data = 8'h72;
      @(negedge wr_clk);
      wr_data = 8'h73;
      @(negedge wr_clk);
      // 쓰기 쪽은 wr_clk 하강 에지에서, 읽기 쪽은 rd_clk 하강 에지에서 바꾼다 (위 "타이밍")
      wr_rst  = 1'b1;
      wr_en   = 1'b1;
      wr_data = 8'h7F;
      @(negedge rd_clk);
      rd_rst  = 1'b1;
      rd_en   = 1'b1;
      repeat (RESET_CLOCKS) @(negedge wr_clk);
      wr_data = 8'h80;
      repeat (RESET_CLOCKS) @(negedge rd_clk);
      @(negedge wr_clk);
      wr_rst = 1'b0;
      wr_en  = 1'b0;
      @(negedge rd_clk);
      rd_rst = 1'b0;
      rd_en  = 1'b0;
      // 지금은 rd_rst를 푼 rd_clk 하강 에지다. 읽기 도메인부터 본다.
      wait_edges = 1;
      while (rd_empty == 1'b0 && wait_edges < RESET_FLAG_LIMIT) begin
         @(negedge rd_clk);
         wait_edges++;
      end
      assert (rd_empty == 1'b1)
      else begin
         $error("TC9 FAIL : rd_empty %b after %0d rd_clk edges past the 2nd reset, expected 1", rd_empty, wait_edges);
         error_count++;
      end
      hold_clock = 0;
      repeat (HOLD_CLOCKS) begin
         @(negedge rd_clk);
         hold_clock++;
         assert (rd_empty == 1'b1)
         else begin
            $error("TC9 FAIL : rd_empty %b at hold clock %0d after the 2nd reset, expected 1", rd_empty, hold_clock);
            error_count++;
         end
      end
      @(negedge wr_clk);
      wait_edges = 1;
      while (wr_full == 1'b1 && wait_edges < RESET_FLAG_LIMIT) begin
         @(negedge wr_clk);
         wait_edges++;
      end
      assert (wr_full == 1'b0)
      else begin
         $error("TC9 FAIL : wr_full %b after %0d wr_clk edges past the 2nd reset, expected 0", wr_full, wait_edges);
         error_count++;
      end
      hold_clock = 0;
      repeat (HOLD_CLOCKS) begin
         @(negedge wr_clk);
         hold_clock++;
         assert (wr_full == 1'b0)
         else begin
            $error("TC9 FAIL : wr_full %b at hold clock %0d after the 2nd reset, expected 0", wr_full, hold_clock);
            error_count++;
         end
      end
      wr_en   = 1'b1;
      wr_data = 8'h9C;
      write_cross_start = 1'b1;
      @(negedge wr_clk);
      wr_en   = 1'b0;
      write_cross_start = 1'b0;
      wait (write_cross_done == 1'b1);
      assert (rd_empty == 1'b0)
      else begin
         $error("TC9 FAIL : rd_empty still 1 on rd_clk rising edge %0d after the write of 9c, expected 0 on edge 3",
                write_cross_edges);
         error_count++;
      end
      // 내려갔다면 정확히 3번째 상승 에지여야 한다
      assert (rd_empty == 1'b1 || write_cross_edges == 3)
      else begin
         $error("TC9 FAIL : rd_empty fell on rd_clk rising edge %0d after the write of 9c, expected 3", write_cross_edges);
         error_count++;
      end
      assert (rd_data == 8'h9C)
      else begin
         $error("TC9 FAIL : rd_data %h after the 2nd reset, expected 9c", rd_data);
         error_count++;
      end
      rd_en = 1'b1;
      @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC9 FAIL : rd_empty %b right after reading 9c, expected 1", rd_empty);
         error_count++;
      end

      //------------------------------------------------------
      // TC9b : 데이터가 있는 채로 다시 리셋 (리셋 중 wr_en·rd_en '0')
      //------------------------------------------------------
      // TC9b-1 : B1, B2, B3을 써 둔 채로 두 리셋을 다시 건다 (TC9와 같은 규칙). 리셋 중 wr_en·rd_en '0'
      // TC9b-2 : 해제 뒤 첫 하강 에지(RESET_FLAG_LIMIT)에 rd_empty '1'·wr_full '0'이고 HOLD_CLOCKS 동안 그대로 남는다
      // TC9b-3 : 그 뒤 BC 하나를 쓰면 받아들인 에지 뒤 rd_clk 상승 에지 정확히 3개째에 rd_empty '0'·rd_data BC,
      //          꺼내면 비워진다
      // TC9는 리셋 중 rd_en이 '1'이라, 읽기 쪽 포인터가 rd_rst를 보지 않아도 리셋 동안 계속 꺼내 리셋된 쓰기 포인터를
      // 따라잡으면 리셋 뒤 상태가 맞아떨어진다(rd_clk이 빠른 조합). 여기서는 리셋 중 꺼내지 않으므로 리셋을 보지 않는
      // 포인터가 남은 만큼 두 포인터가 어긋나 rd_empty가 '0'이 된다. 쓰기 쪽 포인터가 wr_rst를 보지 않아도 같다.
      // 지금은 9C를 꺼낸 rd_clk 하강 에지다. 쓰기는 wr_clk 하강 에지에서 넣는다.
      @(negedge wr_clk);
      wr_en   = 1'b1;
      wr_data = 8'hB1;
      @(negedge wr_clk);
      wr_data = 8'hB2;
      @(negedge wr_clk);
      wr_data = 8'hB3;
      @(negedge wr_clk);
      // 쓰기 쪽은 wr_clk 하강 에지에서, 읽기 쪽은 rd_clk 하강 에지에서 바꾼다 (위 "타이밍")
      wr_en   = 1'b0;
      wr_rst  = 1'b1;
      @(negedge rd_clk);
      rd_rst  = 1'b1;
      repeat (RESET_CLOCKS) @(negedge wr_clk);
      repeat (RESET_CLOCKS) @(negedge rd_clk);
      @(negedge wr_clk);
      wr_rst = 1'b0;
      @(negedge rd_clk);
      rd_rst = 1'b0;
      // 지금은 rd_rst를 푼 rd_clk 하강 에지다. 읽기 도메인부터 본다.
      wait_edges = 1;
      while (rd_empty == 1'b0 && wait_edges < RESET_FLAG_LIMIT) begin
         @(negedge rd_clk);
         wait_edges++;
      end
      assert (rd_empty == 1'b1)
      else begin
         $error("TC9b FAIL : rd_empty %b after %0d rd_clk edges past the 3rd reset, expected 1", rd_empty, wait_edges);
         error_count++;
      end
      hold_clock = 0;
      repeat (HOLD_CLOCKS) begin
         @(negedge rd_clk);
         hold_clock++;
         assert (rd_empty == 1'b1)
         else begin
            $error("TC9b FAIL : rd_empty %b at hold clock %0d after the 3rd reset, expected 1", rd_empty, hold_clock);
            error_count++;
         end
      end
      @(negedge wr_clk);
      wait_edges = 1;
      while (wr_full == 1'b1 && wait_edges < RESET_FLAG_LIMIT) begin
         @(negedge wr_clk);
         wait_edges++;
      end
      assert (wr_full == 1'b0)
      else begin
         $error("TC9b FAIL : wr_full %b after %0d wr_clk edges past the 3rd reset, expected 0", wr_full, wait_edges);
         error_count++;
      end
      hold_clock = 0;
      repeat (HOLD_CLOCKS) begin
         @(negedge wr_clk);
         hold_clock++;
         assert (wr_full == 1'b0)
         else begin
            $error("TC9b FAIL : wr_full %b at hold clock %0d after the 3rd reset, expected 0", wr_full, hold_clock);
            error_count++;
         end
      end
      wr_en   = 1'b1;
      wr_data = 8'hBC;
      write_cross_start = 1'b1;
      @(negedge wr_clk);
      wr_en   = 1'b0;
      write_cross_start = 1'b0;
      wait (write_cross_done == 1'b1);
      assert (rd_empty == 1'b0)
      else begin
         $error("TC9b FAIL : rd_empty still 1 on rd_clk rising edge %0d after the write of bc, expected 0 on edge 3",
                write_cross_edges);
         error_count++;
      end
      // 내려갔다면 정확히 3번째 상승 에지여야 한다
      assert (rd_empty == 1'b1 || write_cross_edges == 3)
      else begin
         $error("TC9b FAIL : rd_empty fell on rd_clk rising edge %0d after the write of bc, expected 3", write_cross_edges);
         error_count++;
      end
      assert (rd_data == 8'hBC)
      else begin
         $error("TC9b FAIL : rd_data %h after the 3rd reset, expected bc (written first after the reset)", rd_data);
         error_count++;
      end
      rd_en = 1'b1;
      @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC9b FAIL : rd_empty %b right after reading bc, expected 1", rd_empty);
         error_count++;
      end

      //------------------------------------------------------
      // TC10 : 하나만 든 채로 기다림
      //------------------------------------------------------
      // TC10-1 : 8'hC5 하나를 쓴다 → 받아들인 에지 뒤 rd_clk 상승 에지 정확히 3개째에 rd_empty '0', rd_data C5
      // TC10-2 : rd_en '0'인 채로 HOLD_CLOCKS 동안 클럭마다 rd_empty '0', rd_data C5 (맨 앞 데이터가 기다리는 동안 그대로)
      // TC10-3 : 그 뒤 하나 꺼내면 rd_empty '1'
      // TC2·TC6·TC9는 맨 앞 데이터가 보이자마자 꺼내서, 기다리는 동안 값이 흔들리거나 사라지는 것을 보지 못한다.
      @(negedge wr_clk);
      wr_en   = 1'b1;
      wr_data = 8'hC5;
      write_cross_start = 1'b1;
      @(negedge wr_clk);
      wr_en   = 1'b0;
      write_cross_start = 1'b0;
      wait (write_cross_done == 1'b1);
      assert (rd_empty == 1'b0)
      else begin
         $error("TC10 FAIL : rd_empty still 1 on rd_clk rising edge %0d after the write of c5, expected 0 on edge 3",
                write_cross_edges);
         error_count++;
      end
      // 내려갔다면 정확히 3번째 상승 에지여야 한다
      assert (rd_empty == 1'b1 || write_cross_edges == 3)
      else begin
         $error("TC10 FAIL : rd_empty fell on rd_clk rising edge %0d after the write of c5, expected 3", write_cross_edges);
         error_count++;
      end
      assert (rd_data == 8'hC5)
      else begin
         $error("TC10 FAIL : rd_data %h when the only entry appears, expected c5", rd_data);
         error_count++;
      end
      hold_clock = 0;
      repeat (HOLD_CLOCKS) begin
         @(negedge rd_clk);
         hold_clock++;
         assert (rd_empty == 1'b0)
         else begin
            $error("TC10 FAIL : rd_empty %b at hold clock %0d with one entry, expected 0", rd_empty, hold_clock);
            error_count++;
         end
         assert (rd_data == 8'hC5)
         else begin
            $error("TC10 FAIL : rd_data %h at hold clock %0d with one entry, expected c5", rd_data, hold_clock);
            error_count++;
         end
      end
      rd_en = 1'b1;
      @(negedge rd_clk);
      rd_en = 1'b0;
      assert (rd_empty == 1'b1)
      else begin
         $error("TC10 FAIL : rd_empty %b right after reading c5, expected 1", rd_empty);
         error_count++;
      end

      //------------------------------------------------------
      // 결과 출력과 끝 : TC에서 FAIL이 하나라도 있으면 TEST PASS를 찍지 않는다
      //------------------------------------------------------
      if (error_count == 0) begin
         $display("TEST PASS tb_async_fifo WR_PERIOD %0d ns RD_PERIOD %0d ns TC1-TC10 TC9b (reset, one entry, fill, write when full, drain, read when empty, full release, streaming, reset with data and enables high, reset with data and enables low, single entry hold)", WR_PERIOD, RD_PERIOD);
      end
      else begin
         $display("TEST FAIL tb_async_fifo WR_PERIOD %0d ns RD_PERIOD %0d ns errors %0d", WR_PERIOD, RD_PERIOD, error_count);
      end
      $finish;

   end : stim_proc

endmodule : tb_async_fifo
