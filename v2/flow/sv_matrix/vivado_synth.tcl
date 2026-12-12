#------------------------------------------------------------
# vivado_synth.tcl : SV 도구 호환 매트릭스 viv_syn 열의 Vivado 배치 합성
#------------------------------------------------------------
# 부르는 법 : vivado -mode batch -nojournal -nolog -source vivado_synth.tcl
#             -tclargs <최상위 모듈> <부품 번호> <출력 폴더> <소스 1> <소스 2> ...
# 하는 일   : 소스를 주어진 순서대로(패키지 먼저) 읽고 out of context로 합성한 뒤
#             사용률 보고서와 시뮬레이션용 넷리스트(funcsim)를 출력 폴더에 쓴다.
# 메모리 안 프로젝트만 쓰므로 저장된 보드 프로젝트와 다른 결과물은 건드리지 않는다.
# 실행기(run_sv_matrix.py)가 콘솔을 로그로 남기고 합성 오류와 넷리스트 시뮬레이션을 판정한다.
#------------------------------------------------------------

# 인수 : 최상위 모듈, 부품 번호, 출력 폴더, 소스 파일 (하나 이상)
if {$argc < 4} {
   error "usage: -tclargs <top> <part> <output folder> <source> ..."
}
set top     [lindex $argv 0]
set part    [lindex $argv 1]
set out_dir [lindex $argv 2]
set sources [lrange $argv 3 end]

# 1. 소스 읽기 : 모두 SystemVerilog로, 주어진 순서대로
foreach source $sources {
   read_verilog -sv $source
}

# 2. 합성 : out of context (I/O 버퍼 없이 모듈만)
synth_design -top $top -part $part -mode out_of_context

# 3. 사용률 보고서
report_utilization -file [file join $out_dir utilization.rpt]

# 4. 시뮬레이션용 넷리스트 : UNISIM 기본 소자로 된 Verilog (같은 TB로 xsim에서 돌린다)
write_verilog -mode funcsim -force [file join $out_dir ${top}_funcsim.v]
