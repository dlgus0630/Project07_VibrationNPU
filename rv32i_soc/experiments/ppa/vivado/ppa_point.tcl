# One sweep point: OOC synthesis, opt, place, route at a single clock period.
# Usage: vivado -mode batch -nojournal -nolog -source ppa_point.tcl -tclargs <point_args.tcl>
# The argument file sets: part top period outdir threads files defines generics
#                         save_dcp full_reports power_report
# All runs use the default synth/opt/place/route directives and the same settings.
source [lindex $argv 0]

set_param general.maxThreads $threads
file mkdir $outdir
cd $outdir

foreach f $files {
    read_verilog -sv $f
}

# Single clock. HD.CLK_SRC tells OOC timing that clk is driven by a global buffer.
set xdc [file join $outdir clock.xdc]
set fh [open $xdc w]
puts $fh "create_clock -name clk -period [format %.3f $period] \[get_ports clk\]"
puts $fh "set_property HD.CLK_SRC BUFGCTRL_X0Y0 \[get_ports clk\]"
close $fh
read_xdc -mode out_of_context $xdc

set synth_args [list -top $top -part $part -mode out_of_context]
foreach d $defines {
    lappend synth_args -verilog_define $d
}
foreach g $generics {
    lappend synth_args -generic $g
}
synth_design {*}$synth_args
opt_design
place_design
route_design

report_timing_summary -no_detailed_paths -file [file join $outdir timing_summary.rpt]
report_utilization -file [file join $outdir utilization.rpt]

proc path_info {path} {
    if {$path eq ""} {
        return [dict create slack NA]
    }
    return [dict create \
        slack [get_property SLACK $path] \
        startpoint [get_property STARTPOINT_PIN $path] \
        endpoint [get_property ENDPOINT_PIN $path] \
        logic_levels [get_property LOGIC_LEVELS $path] \
        datapath_delay [get_property DATAPATH_DELAY $path] \
        logic_delay [get_property DATAPATH_LOGIC_DELAY $path] \
        route_delay [get_property DATAPATH_NET_DELAY $path] \
        skew [get_property SKEW $path] \
        requirement [get_property REQUIREMENT $path]]
}

set setup_path [lindex [get_timing_paths -setup -max_paths 1 -nworst 1] 0]
set hold_path [lindex [get_timing_paths -hold -max_paths 1 -nworst 1] 0]
set fh [open [file join $outdir point_metrics.txt] w]
dict for {k v} [path_info $setup_path] {
    puts $fh "setup_$k=$v"
}
dict for {k v} [path_info $hold_path] {
    puts $fh "hold_$k=$v"
}
close $fh

if {$full_reports} {
    report_timing -setup -max_paths 10 -nworst 1 -sort_by slack -input_pins \
        -file [file join $outdir timing_paths.rpt]
    report_utilization -hierarchical -file [file join $outdir utilization_hier.rpt]
}
if {$power_report} {
    # Vectorless default activity. Estimate only, not a measurement.
    report_power -file [file join $outdir power.rpt]
}
if {$save_dcp} {
    write_checkpoint -force [file join $outdir post_route.dcp]
}
puts "PPA_POINT_DONE"
