# ------------------------------------------------------------
# 보드 없이 ILA 연결/폭/클럭을 실제 Vivado BD에서 확인한다.
# bitstream 생성과 공식 matlab/sim gate 표시는 수행하지 않는다.
# ------------------------------------------------------------
set root [file normalize [file join [file dirname [info script]] ..]]
set ::env(FOURIER_ILA_PROFILE) pwm
set ::env(VHDL_CHECK_PROJECT_DIR) [file join $root build pwm_ila_bd_check]
source [file join $root vivado create_fourier.tcl]

set core [get_bd_cells ila_pwm]
if {[llength $core] != 1} {
    error "Expected one PWM ILA"
}
if {[get_property CONFIG.C_DATA_DEPTH $core] != 16384} {
    error "Unexpected PWM capture depth"
}
if {[get_property CONFIG.C_NUM_OF_PROBES $core] != 12} {
    error "Unexpected PWM probe count"
}
if {[get_property CONFIG.C_EN_STRG_QUAL $core] != 0} {
    error "PWM scope comparison requires continuous samples"
}
if {[get_property CONFIG.C_MONITOR_TYPE $core] ne "Native"} {
    error "PWM ILA requires Native probes, not AXI monitor mode"
}

set clock_net [get_bd_nets -of_objects [get_bd_pins ps/FCLK_CLK0]]
set ila_clock_net [get_bd_nets -of_objects [get_bd_pins ila_pwm/clk]]
if {$clock_net ne $ila_clock_net} {
    error "PWM ILA must use the motor's FCLK_CLK0"
}
set clock_hz [get_property CONFIG.FREQ_HZ [get_bd_pins ila_pwm/clk]]
if {$clock_hz != 100000000} {
    error "PWM ILA requires 100 MHz"
}

set total_width 0
foreach spec $pwm_ila::probes {
    lassign $spec index label width source_pin
    set source [get_bd_pins $source_pin]
    set probe [get_bd_pins ila_pwm/probe$index]
    set actual_width [get_property CONFIG.C_PROBE${index}_WIDTH $core]
    if {$actual_width != $width} {
        error "Probe width mismatch: $label"
    }
    set source_width 1
    if {[get_property LEFT $source] ne ""} {
        set source_width [expr {abs([get_property LEFT $source] - [get_property RIGHT $source]) + 1}]
    }
    if {$source_width != $width || [get_property DIR $source] ne "O"} {
        error "Expected existing output of width $width: $source_pin"
    }
    set probe_width [expr {abs([get_property LEFT $probe] - [get_property RIGHT $probe]) + 1}]
    if {$probe_width != $width} {
        error "Actual ILA pin width mismatch: probe$index is $probe_width, expected $width"
    }
    if {[get_bd_nets -of_objects $source] ne [get_bd_nets -of_objects $probe]} {
        error "Probe is not connected to $source_pin"
    }
    incr total_width $width
}
if {$total_width != 32} {
    error "Expected 32 total probe bits"
}

set stream [open [file join $project_dir validation.txt] w]
puts $stream "PASS: Vivado 2024.2 BD validated and generated"
puts $stream "ILA: 12 probes / 32 bits / 16384 samples / 100000000 Hz"
puts $stream "Continuous window: 163.84 us, 3.2768 PWM periods at 20 kHz"
puts $stream "No VHDL source, gate marker, bitstream or hardware capture was changed/generated."
close $stream
puts "PWM ILA BD CHECK PASS: 12 probes, 32 bits, 100 MHz, 16384 samples"
