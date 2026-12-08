//------------------------------------------------------------
// TB: tb_unsigned_divider_equivalence
// SystemVerilog(unsigned_divider), Verilog 참조(unsigned_divider_ref), VHDL(unsigned_divider_vhd)에 같은 입력을 넣고
// 출력 3개(busy, done, quotient)를 신호마다 따로 비교한다(check_signal 한 줄에 신호 하나).
// 폭 네 가지를 함께 돌린다 : 8, 2(가장 작은 폭), 64(가장 큰 폭)는 보조 모듈 unsigned_divider_three_way 하나씩이고,
//   parameter 기본값(32)은 세 판의 기본값이 같은지 보려고 parameter를 넘기지 않은 세 인스턴스를 이 TB에 직접 둔다.
//   피제수·제수는 64비트 값 하나를 폭마다 아래 비트만 잘라 쓴다.
// 1단계 리셋 전 : 시각 1 ns에 모든 출력을 세 판 모두 비교한다.
// 2단계 무작위 : 입력은 하강 에지에서 바꾸고 다음 하강 에지에서 모든 폭의 모든 출력을 비교한다(매 클럭).
//   start는 무작위로 넣거나 여러 클럭 유지하고, 피연산자는 매 클럭 바꾼다(0, 1, 최댓값, 크기를 고른 무작위 값).
//   리셋은 드물게 넣는다. 폭마다 0으로 나누기, 처리 중 무시된 start, done 다음 클럭에 받은 start,
//   처리 중 리셋 횟수가 0이 아닌지 확인한다.
//------------------------------------------------------------
`timescale 1ns/1ps

// 폭 하나 : 같은 입력을 받는 세 판과 출력 비교, 실행 횟수
module unsigned_divider_three_way #(
    parameter int unsigned WIDTH = 32,
    parameter string       LABEL = "width 32"
) (
    input  logic             clk,
    input  logic             rst,
    input  logic             start,
    input  logic [WIDTH-1:0] dividend,
    input  logic [WIDTH-1:0] divisor
);
    // SystemVerilog판 출력
    logic             busy_sv;
    logic             done_sv;
    logic [WIDTH-1:0] quotient_sv;

    // Verilog 참조 출력
    logic             busy_ref;
    logic             done_ref;
    logic [WIDTH-1:0] quotient_ref;

    // VHDL 출력
    logic             busy_vhd;
    logic             done_vhd;
    logic [WIDTH-1:0] quotient_vhd;

    // 실행 횟수 (SystemVerilog판 기준)
    int unsigned starts         = 0;
    int unsigned zero_divisions = 0;
    int unsigned dones          = 0;
    int unsigned ignored_starts = 0;
    int unsigned back_to_back   = 0;
    int unsigned resets_busy    = 0;

    unsigned_divider #(
        .WIDTH (WIDTH)
    ) u_sv (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend),
        .divisor  (divisor),
        .busy     (busy_sv),
        .done     (done_sv),
        .quotient (quotient_sv)
    );

    unsigned_divider_ref #(
        .WIDTH (WIDTH)
    ) u_ref (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend),
        .divisor  (divisor),
        .busy     (busy_ref),
        .done     (done_ref),
        .quotient (quotient_ref)
    );

    unsigned_divider_vhd #(
        .WIDTH (WIDTH)
    ) u_vhd (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend),
        .divisor  (divisor),
        .busy     (busy_vhd),
        .done     (done_vhd),
        .quotient (quotient_vhd)
    );

    // 신호 하나를 세 판에서 비교한다. 다르면 폭, 신호 이름과 세 값을 보이고 멈춘다.
    task automatic check_signal(input string            name,
                                input int unsigned      cycle,
                                input logic [WIDTH-1:0] value_sv,
                                input logic [WIDTH-1:0] value_ref,
                                input logic [WIDTH-1:0] value_vhd);
        if (value_sv !== value_ref || value_sv !== value_vhd) begin
            $display("TEST FAIL tb_unsigned_divider_equivalence %s %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                     LABEL, name, cycle, $realtime, value_sv, value_ref, value_vhd);
            $finish;
        end
    endtask

    task automatic check_outputs(input int unsigned cycle);
        check_signal("busy",     cycle, busy_sv,     busy_ref,     busy_vhd);
        check_signal("done",     cycle, done_sv,     done_ref,     done_vhd);
        check_signal("quotient", cycle, quotient_sv, quotient_ref, quotient_vhd);
    endtask

    // 상승 에지에서 DUT가 보는 값으로 센다.
    always @(posedge clk) begin : coverage_proc
        if (rst) begin
            resets_busy += (busy_sv === 1'b1);
        end else if (start) begin
            if (busy_sv === 1'b1) begin
                ignored_starts++;
            end else begin
                starts++;
                zero_divisions += (divisor == '0);
                back_to_back   += (done_sv === 1'b1);
            end
        end
        dones += (done_sv === 1'b1);
    end

    function automatic logic coverage_ok();
        return starts > 0 && zero_divisions > 0 && dones > 0 && ignored_starts > 0 && back_to_back > 0 && resets_busy > 0;
    endfunction

    task automatic report();
        $display("tb_unsigned_divider_equivalence %s: %0d starts (%0d divide by zero), %0d done, %0d ignored starts, %0d back-to-back, %0d resets during division",
                 LABEL, starts, zero_divisions, dones, ignored_starts, back_to_back, resets_busy);
    endtask
endmodule : unsigned_divider_three_way


module tb_unsigned_divider_equivalence;
    localparam int unsigned CYCLES       = 400_000;
    localparam int unsigned SEED         = 20261208;
    localparam int unsigned RESET_CYCLES = 2;
    localparam int unsigned RST_RANGE    = 1024;   // rst = 1 확률 1/1024
    localparam int unsigned START_RANGE  = 4;      // 새 start 확률 1/4
    localparam int unsigned HOLD_RANGE   = 8;      // start를 여러 클럭 유지할 확률 1/8
    localparam int unsigned HOLD_MAX     = 200;
    localparam realtime     CLK_HALF     = 5ns;
    localparam realtime     PRE_RESET    = 1ns;
    localparam int unsigned DEFAULT_W    = 32;

    logic        clk          = 1'b0;
    logic        rst          = 1'b1;
    logic        start        = 1'b0;
    logic [63:0] dividend_all = '0;   // 폭마다 아래 비트만 쓴다
    logic [63:0] divisor_all  = '0;

    // 기본값 설정(32비트) : 세 판 출력
    logic                 busy_sv;
    logic                 done_sv;
    logic [DEFAULT_W-1:0] quotient_sv;
    logic                 busy_ref;
    logic                 done_ref;
    logic [DEFAULT_W-1:0] quotient_ref;
    logic                 busy_vhd;
    logic                 done_vhd;
    logic [DEFAULT_W-1:0] quotient_vhd;

    int          seed      = SEED;
    int unsigned hold_left = 0;
    int unsigned checks    = 0;
    int unsigned resets    = 0;
    int unsigned default_starts         = 0;
    int unsigned default_zero_divisions = 0;
    int unsigned default_dones          = 0;

    function automatic int unsigned random_below(input int unsigned limit);
        return $unsigned($random(seed)) % limit;
    endfunction

    unsigned_divider_three_way #(.WIDTH (8),  .LABEL ("width 8")) u_w8 (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend_all[7:0]),
        .divisor  (divisor_all[7:0])
    );

    unsigned_divider_three_way #(.WIDTH (2),  .LABEL ("width 2")) u_w2 (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend_all[1:0]),
        .divisor  (divisor_all[1:0])
    );

    unsigned_divider_three_way #(.WIDTH (64), .LABEL ("width 64")) u_w64 (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend_all),
        .divisor  (divisor_all)
    );

    // 기본값 설정 : parameter를 넘기지 않는다.
    unsigned_divider u_default_sv (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend_all[DEFAULT_W-1:0]),
        .divisor  (divisor_all[DEFAULT_W-1:0]),
        .busy     (busy_sv),
        .done     (done_sv),
        .quotient (quotient_sv)
    );

    unsigned_divider_ref u_default_ref (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend_all[DEFAULT_W-1:0]),
        .divisor  (divisor_all[DEFAULT_W-1:0]),
        .busy     (busy_ref),
        .done     (done_ref),
        .quotient (quotient_ref)
    );

    unsigned_divider_vhd u_default_vhd (
        .clk      (clk),
        .rst      (rst),
        .start    (start),
        .dividend (dividend_all[DEFAULT_W-1:0]),
        .divisor  (divisor_all[DEFAULT_W-1:0]),
        .busy     (busy_vhd),
        .done     (done_vhd),
        .quotient (quotient_vhd)
    );

    always begin : clock_gen_proc
        #CLK_HALF clk = ~clk;
    end

    // 기본값 설정의 신호 하나를 세 판에서 비교한다.
    task automatic check_signal(input string                name,
                                input int unsigned          cycle,
                                input logic [DEFAULT_W-1:0] value_sv,
                                input logic [DEFAULT_W-1:0] value_ref,
                                input logic [DEFAULT_W-1:0] value_vhd);
        if (value_sv !== value_ref || value_sv !== value_vhd) begin
            $display("TEST FAIL tb_unsigned_divider_equivalence default (width 32) %s cycle %0d at %0t ps: sv=%h ref=%h vhd=%h",
                     name, cycle, $realtime, value_sv, value_ref, value_vhd);
            $finish;
        end
    endtask

    task automatic check_default_outputs(input int unsigned cycle);
        check_signal("busy",     cycle, busy_sv,     busy_ref,     busy_vhd);
        check_signal("done",     cycle, done_sv,     done_ref,     done_vhd);
        check_signal("quotient", cycle, quotient_sv, quotient_ref, quotient_vhd);
    endtask

    task automatic compare(input int unsigned cycle);
        checks++;
        u_w8.check_outputs(cycle);
        u_w2.check_outputs(cycle);
        u_w64.check_outputs(cycle);
        check_default_outputs(cycle);
    endtask

    // 피연산자 : 0, 1, 최댓값을 자주 고르고, 나머지는 크기를 고르게 한 무작위 값
    function automatic logic [63:0] pick_operand();
        case (random_below(8))
            0:       return '0;
            1:       return 64'd1;
            2:       return '1;
            3:       return {$random(seed), $random(seed)} >> random_below(64);
            default: return {$random(seed), $random(seed)};
        endcase
    endfunction

    always @(posedge clk) begin : default_coverage_proc
        if (!rst && start && busy_sv === 1'b0) begin
            default_starts++;
            default_zero_divisions += (divisor_all[DEFAULT_W-1:0] == '0);
        end
        default_dones += (done_sv === 1'b1);
    end

    initial begin : stim_proc
        // 1단계 : 리셋 전
        #PRE_RESET;
        compare(0);
        if ($bits(u_default_sv.quotient) != DEFAULT_W || $bits(u_default_ref.quotient) != DEFAULT_W) begin
            $display("TEST FAIL tb_unsigned_divider_equivalence default width sv %0d ref %0d",
                     $bits(u_default_sv.quotient), $bits(u_default_ref.quotient));
            $finish;
        end
        $display("tb_unsigned_divider_equivalence before first reset: busy %b done %b quotient %h (three versions equal in all widths)",
                 busy_sv, done_sv, quotient_sv);

        repeat (RESET_CYCLES) @(negedge clk);
        rst = 1'b0;
        compare(0);

        // 2단계 : 무작위
        for (int unsigned cycle = 1; cycle <= CYCLES; cycle++) begin
            rst = (random_below(RST_RANGE) == 0);
            if (hold_left > 0) begin
                start = 1'b1;
                hold_left--;
            end else if (random_below(START_RANGE) == 0) begin
                start = 1'b1;
                if (random_below(HOLD_RANGE) == 0) hold_left = random_below(HOLD_MAX);
            end else begin
                start = 1'b0;
            end
            dividend_all = pick_operand();
            divisor_all  = pick_operand();
            resets += rst;
            @(negedge clk);
            compare(cycle);
        end

        u_w8.report();
        u_w2.report();
        u_w64.report();
        if (!u_w8.coverage_ok() || !u_w2.coverage_ok() || !u_w64.coverage_ok() ||
            default_starts == 0 || default_zero_divisions == 0 || default_dones == 0) begin
            $display("TEST FAIL tb_unsigned_divider_equivalence coverage (default width: %0d starts, %0d divide by zero, %0d done)",
                     default_starts, default_zero_divisions, default_dones);
            $finish;
        end
        $display("TEST PASS tb_unsigned_divider_equivalence: SV, Verilog reference and VHDL equal signal by signal in 4 widths (8, 2, 64, default 32) at %0d checks (before reset, every clock of %0d cycles); %0d resets; starts %0d / %0d / %0d / %0d, divide by zero %0d / %0d / %0d / %0d, done %0d / %0d / %0d / %0d, ignored starts %0d / %0d / %0d, back-to-back %0d / %0d / %0d, resets during division %0d / %0d / %0d",
                 checks, CYCLES, resets,
                 u_w8.starts, u_w2.starts, u_w64.starts, default_starts,
                 u_w8.zero_divisions, u_w2.zero_divisions, u_w64.zero_divisions, default_zero_divisions,
                 u_w8.dones, u_w2.dones, u_w64.dones, default_dones,
                 u_w8.ignored_starts, u_w2.ignored_starts, u_w64.ignored_starts,
                 u_w8.back_to_back, u_w2.back_to_back, u_w64.back_to_back,
                 u_w8.resets_busy, u_w2.resets_busy, u_w64.resets_busy);
        $finish;
    end

endmodule : tb_unsigned_divider_equivalence
