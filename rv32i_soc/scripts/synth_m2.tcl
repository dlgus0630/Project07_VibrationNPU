set root [file normalize [file join [file dirname [info script]] ..]]
if {[catch {exec python3 [file join $root scripts verify_m2.py] check} gate]} {
    error $gate
}
puts $gate
set output [file join $root build m2 synthesis]
file mkdir $output
cd $output
set_param general.maxThreads 2

set part xc7a35tcpg236-1
set top rv32_pipeline_core
create_project -in_memory -part $part
foreach file {
    rtl/cpu/rv32_pkg.sv
    rtl/cpu/rv32_alu.sv
    rtl/cpu/rv32_decoder.sv
    rtl/cpu/rv32_immediate.sv
    rtl/cpu/rv32_lsu.sv
    rtl/cpu/rv32_regfile.sv
    rtl/pipeline/rv32_forwarding.sv
    rtl/pipeline/rv32_fetch.sv
    rtl/pipeline/rv32_execute.sv
    rtl/pipeline/rv32_pipeline_core.sv
} {
    read_verilog -sv [file join $root $file]
}
synth_design -mode out_of_context -top $top -part $part
report_utilization -file [file join $output ${top}_utilization.rpt]
close_project
puts "PASS Basys3 OOC synthesis $top"
