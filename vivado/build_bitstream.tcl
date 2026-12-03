source [file join [file dirname [info script]] common.tcl]
unset -nocomplain ::env(PYTHONHOME)
unset -nocomplain ::env(PYTHONPATH)
gate check matlab
gate check sim
source [file join $root vivado create_fourier.tcl]
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Synthesis failed"}
launch_runs impl_1 -to_step route_design -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "Implementation failed"}
open_run impl_1
set out [file join $root reports fourier]
set artifact_name fourier
if {[pwm_ila::enabled]} {
    set out [file join $root reports fourier_ila]
    set artifact_name fourier_ila
}
file mkdir $out
report_utilization -file [file join $out utilization.rpt]
report_timing_summary -report_unconstrained -file [file join $out timing.rpt]
report_drc -file [file join $out drc.rpt]
check_timing -verbose -file [file join $out check_timing.rpt]
foreach type {max min} {
    set path [get_timing_paths -delay_type $type -max_paths 1]
    if {[llength $path]!=1 || [get_property SLACK $path]<0} {error "Timing failed ($type), inspect reports/fourier"}
}
set violations [get_drc_violations -quiet -filter {SEVERITY == Error}]
if {[llength $violations]>0} {error "DRC errors; bitstream blocked"}
set bitpath [file join [get_property DIRECTORY [get_runs impl_1]] [get_property TOP [current_fileset]].bit]
if {[pwm_ila::enabled]} {
    write_debug_probes -force [file join $out ${artifact_name}.ltx]
    file copy -force [file join $project_dir pwm_ila_probes.tsv] $out
}
write_bitstream -force $bitpath
file copy -force $bitpath [file join $out ${artifact_name}.bit]
write_hw_platform -fixed -include_bit -force [file join $out ${artifact_name}.xsa]
puts "BUILD COMPLETE: $out"
