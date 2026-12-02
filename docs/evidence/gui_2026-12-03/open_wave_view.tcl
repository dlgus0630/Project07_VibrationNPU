# Vivado Tcl Console에서 실행한다. 원본 WCFG/WDB는 읽기만 한다.
set evidence_dir [file normalize [file dirname [info script]]]
if {![info exists capture_view]} {set capture_view pwm_overview}
set allowed_views {pwm_overview pwm_50pct pwm_25pct pwm_latched_low npu_18cycles axi_handshake spi_atomic_read}
if {$capture_view ni $allowed_views} {error "Unknown capture_view: $capture_view"}

set input [open [file join $evidence_dir ${capture_view}.wcfg] r]
set xml [read $input]
close $input
if {![regexp {<db_ref path="([^"]+)"} $xml whole old_path]} {error "WCFG database path missing"}
set wdb_path [file join $evidence_dir [file tail $old_path]]
if {![file exists $wdb_path]} {error "Recorded WDB missing: $wdb_path"}

set project_root [file dirname [file dirname [file dirname $evidence_dir]]]
set temporary_folder [file join $project_root build portfolio_wave_views]
file mkdir $temporary_folder
set escaped_path [string map [list & &amp\; \" &quot\;] $wdb_path]
set portable_xml [string map [list $old_path $escaped_path] $xml]
set portable_config [file join $temporary_folder ${capture_view}.wcfg]
set output [open $portable_config w]
puts $output $portable_xml
close $output

open_wave_database -noautoloadwcfg $wdb_path
open_wave_config $portable_config
