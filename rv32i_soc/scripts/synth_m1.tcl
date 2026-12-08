# Check the new RTL in isolation on the Basys3 part. No board top is built here.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build m1 synthesis]
set part xc7a35tcpg236-1
if {[catch {exec python3 [file join $root scripts verify.py] check} gate]} {
    error $gate
}
puts $gate
file mkdir $output
cd $output
set_param general.maxThreads 2

set source_list [list \
    rtl/cpu/rv32_pkg.sv \
    rtl/cpu/rv32_alu.sv \
    rtl/cpu/rv32_decoder.sv \
    rtl/cpu/rv32_immediate.sv \
    rtl/cpu/rv32_regfile.sv \
    rtl/cpu/rv32_lsu.sv \
    rtl/cpu/rv32_reference_core.sv \
    rtl/memory/rv32_sync_bram.sv]

foreach top {rv32_reference_core rv32_sync_bram} {
    create_project -in_memory -part $part
    foreach file $source_list {
        read_verilog -sv [file join $root $file]
    }
    synth_design -mode out_of_context -top $top -part $part
    report_utilization -file [file join $output ${top}_utilization.rpt]
    close_project
    puts "PASS Basys3 OOC synthesis $top"
}
