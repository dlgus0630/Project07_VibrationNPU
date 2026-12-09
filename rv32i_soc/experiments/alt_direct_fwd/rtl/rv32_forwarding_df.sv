//------------------------------------------------------------
// rv32_forwarding_df : 비교 실험 DF의 우회 경로 선택 (load 응답 직접 우회 추가)
//------------------------------------------------------------
// 영역 : RV32I SoC 비교 실험 alt_direct_fwd (rv32i_soc/experiments/alt_direct_fwd/rtl)
// 동작 : 우선순위는 rv32_forwarding과 같고 우회 경로가 하나 더 있다.
//        EX/MEM 단계 load의 응답을 오류 없이 받는 클럭(load_ready)에 정렬한 응답 값(load_value)을 바로 우회한다.
//        그 전까지는 기본 설계와 똑같이 실행 단계가 기다린다 (load_use_stall).
//------------------------------------------------------------

//------------------------------------------------------------
// 입출력 포트
//------------------------------------------------------------
module rv32_forwarding_df (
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
   input  logic        load_ready,       // 이 클럭에 MEM 단계 load 응답을 오류 없이 받음
   // 입력 신호 : 값
   input  logic [31:0] latched_rs1,      // 레지스터 파일에서 읽어 둔 rs1 값
   input  logic [31:0] latched_rs2,      // 레지스터 파일에서 읽어 둔 rs2 값
   input  logic [31:0] mem_value,        // MEM 단계 결과
   input  logic [31:0] load_value,       // 정렬·확장한 load 응답 값
   input  logic [31:0] wb_value,         // WB 단계 결과

   // 출력 신호
   output logic [31:0] operand_a,        // 우회 반영한 rs1 값
   output logic [31:0] operand_b,        // 우회 반영한 rs2 값
   output logic        load_use_stall,   // load 값을 기다려야 함
   output logic        forward_mem,      // MEM 단계 값으로 우회함
   output logic        forward_wb,       // WB 단계 값으로 우회함
   output logic        forward_load      // load 응답 값으로 바로 우회함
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
   assign load_use_stall = mem_load && (mem_a || mem_b) && !load_ready;
   assign forward_mem = !mem_load && (mem_a || mem_b);
   assign forward_load = mem_load && load_ready && (mem_a || mem_b);
   assign forward_wb = wb_a || wb_b;

   //---------------------------------------------------------
   // 조합 논리 : 피연산자 선택
   // 기본은 읽어 둔 값, MEM 단계 값(load 아님), load 응답 값(받는 클럭), WB 단계 값 순서로 덮어쓴다.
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
      if (mem_a && mem_load && load_ready) begin
         operand_a = load_value;
      end
      if (mem_b && mem_load && load_ready) begin
         operand_b = load_value;
      end
      if (wb_a) begin
         operand_a = wb_value;
      end
      if (wb_b) begin
         operand_b = wb_value;
      end
   end
endmodule
