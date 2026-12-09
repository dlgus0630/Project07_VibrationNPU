//------------------------------------------------------------
// rv32_forwarding : 실행 단계 피연산자의 우회 경로 선택과 load-use 정지
//------------------------------------------------------------
// 영역 : RV32I SoC 파이프라인 (rv32i_soc/rtl/pipeline). 조합 논리만 있다.
// 동작 : 앞선 두 명령(MEM 단계, WB 단계)이 같은 레지스터를 쓰면 더 최근인 MEM 단계 값이 이긴다.
//        MEM 단계 명령이 아직 값이 없는 load면 그 레지스터는 WB 값으로도 우회하지 않고
//        load_use_stall을 낸다 (더 오래된 WB 값을 가린다).
//        x0(레지스터 0)과 쓰지 않는 피연산자(use_rs1·use_rs2 = '0')는 우회하지 않는다.
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_forwarding (
   // 입력 신호 : 실행 단계 명령
   input  logic [4:0]  rs1,              // 읽는 레지스터 1
   input  logic [4:0]  rs2,              // 읽는 레지스터 2
   // 입력 신호 : 앞선 명령
   input  logic [4:0]  mem_rd,           // MEM 단계 명령의 rd
   input  logic [4:0]  wb_rd,            // WB 단계 명령의 rd
   input  logic        use_rs1,          // 실행 단계가 rs1을 씀
   input  logic        use_rs2,          // 실행 단계가 rs2를 씀
   input  logic        mem_write,        // MEM 단계 명령이 rd에 씀
   input  logic        mem_load,         // MEM 단계 명령이 아직 값이 없는 load
   input  logic        wb_write,         // WB 단계 명령이 rd에 씀
   // 입력 신호 : 값
   input  logic [31:0] latched_rs1,      // 레지스터 파일에서 읽어 둔 rs1 값
   input  logic [31:0] latched_rs2,      // 레지스터 파일에서 읽어 둔 rs2 값
   input  logic [31:0] mem_value,        // MEM 단계 결과
   input  logic [31:0] wb_value,         // WB 단계 결과

   // 출력 신호
   output logic [31:0] operand_a,        // 우회 반영한 rs1 값
   output logic [31:0] operand_b,        // 우회 반영한 rs2 값
   output logic        load_use_stall,   // load 값을 기다려야 함
   output logic        forward_mem,      // MEM 단계 값으로 우회함
   output logic        forward_wb        // WB 단계 값으로 우회함
);

   //---------------------------------------------------------
   // 내부 신호 : 레지스터 일치
   //---------------------------------------------------------
   logic mem_a;   // rs1이 MEM 단계 rd와 같음
   logic mem_b;   // rs2가 MEM 단계 rd와 같음
   logic wb_a;    // rs1이 WB 단계 rd와 같고 MEM 단계와는 다름
   logic wb_b;    // rs2가 WB 단계 rd와 같고 MEM 단계와는 다름

   assign mem_a = use_rs1 && rs1 != 0 && mem_write && mem_rd == rs1;
   assign mem_b = use_rs2 && rs2 != 0 && mem_write && mem_rd == rs2;
   assign wb_a = use_rs1 && rs1 != 0 && wb_write && wb_rd == rs1 && !mem_a;
   assign wb_b = use_rs2 && rs2 != 0 && wb_write && wb_rd == rs2 && !mem_b;
   assign load_use_stall = mem_load && (mem_a || mem_b);
   assign forward_mem = !mem_load && (mem_a || mem_b);
   assign forward_wb = wb_a || wb_b;

   //---------------------------------------------------------
   // 조합 논리 : 피연산자 선택
   // 기본은 읽어 둔 값, MEM 단계 값(load 아님), WB 단계 값 순서로 덮어쓴다.
   // wb_a·wb_b는 mem_a·mem_b와 동시에 '1'이 되지 않는다.
   //---------------------------------------------------------
   always_comb begin : operand_select_comb
      operand_a = latched_rs1;
      operand_b = latched_rs2;
      if (mem_a && !mem_load) begin
         operand_a = mem_value;
      end
      if (mem_b && !mem_load) begin
         operand_b = mem_value;
      end
      if (wb_a) begin
         operand_a = wb_value;
      end
      if (wb_b) begin
         operand_b = wb_value;
      end
   end
endmodule
