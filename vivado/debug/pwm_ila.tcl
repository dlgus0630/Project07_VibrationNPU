# ------------------------------------------------------------
# PWM 실험용 ILA : 정상 50%, 제한 25%, 래치 LOW 관측
# 기존 BD 연결에 관측 입력만 추가한다. VHDL 포트/연산은 유지한다.
# 선택 : FOURIER_ILA_PROFILE=pwm (기본값 off)
# ------------------------------------------------------------
namespace eval pwm_ila {
    variable clock_hz 100000000
    variable sample_depth 16384
    variable cell_name ila_pwm

    # 번호 / 화면에서 읽을 이름 / 폭 / 기존 BD 출력 핀
    variable probes {
        {0  class_valid        1  accelerator/class_valid}
        {1  class_id           1  accelerator/class_id}
        {2  warning            1  motor/motor_warning}
        {3  derated            1  motor/motor_derated}
        {4  fault_latched      1  motor/motor_fault}
        {5  fault_cause        2  motor/motor_fault_cause}
        {6  consecutive        8  motor/motor_fault_consec}
        {7  requested_duty    13  motor/motor_requested_duty}
        {8  armed              1  motor/motor_armed}
        {9  pwm                1  motor/motor_pwm}
        {10 watchdog_fault     1  motor/motor_watchdog_fault}
        {11 ps_heartbeat       1  accelerator/ps_heartbeat}
    }

    proc profile {} {
        set selected off
        if {[info exists ::env(FOURIER_ILA_PROFILE)]} {
            set selected $::env(FOURIER_ILA_PROFILE)
        }
        if {$selected ni {off pwm}} {
            error "FOURIER_ILA_PROFILE must be off or pwm"
        }
        return $selected
    }

    proc enabled {} {
        return [expr {[profile] eq "pwm"}]
    }

    proc insert {} {
        variable probes
        variable sample_depth
        variable cell_name

        if {![enabled]} {
            return
        }

        # 100 MHz 메인 클럭으로 연속 저장한다. PWM 자체를 클럭으로 쓰지 않는다.
        set core [create_bd_cell -type ip -vlnv xilinx.com:ip:ila:6.2 $cell_name]
        set properties [list \
            CONFIG.C_MONITOR_TYPE Native \
            CONFIG.C_NUM_OF_PROBES [llength $probes] \
            CONFIG.C_DATA_DEPTH $sample_depth \
            CONFIG.C_ADV_TRIGGER false \
            CONFIG.C_EN_STRG_QUAL 0 \
            CONFIG.C_INPUT_PIPE_STAGES 0]

        foreach spec $probes {
            lassign $spec index label width source_pin
            lappend properties CONFIG.C_PROBE${index}_WIDTH $width
        }
        set_property -dict $properties $core

        connect_bd_net [get_bd_pins ps/FCLK_CLK0] [get_bd_pins $cell_name/clk]
        foreach spec $probes {
            lassign $spec index label width source_pin
            connect_bd_net [get_bd_pins $source_pin] \
                [get_bd_pins $cell_name/probe$index]
        }
    }

    proc write_probe_map {folder} {
        variable probes
        variable clock_hz
        variable sample_depth

        file mkdir $folder
        set stream [open [file join $folder pwm_ila_probes.tsv] w]
        puts $stream "# clock_hz=$clock_hz depth=$sample_depth capture_mode=ALWAYS"
        puts $stream "probe\tlabel\twidth\tsource_pin\tbd_net"
        foreach spec $probes {
            lassign $spec index label width source_pin
            set net [get_bd_nets -of_objects [get_bd_pins $source_pin]]
            puts $stream "probe$index\t$label\t$width\t$source_pin\t$net"
        }
        close $stream
    }
}
