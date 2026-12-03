# ------------------------------------------------------------
# Hardware Manager의 세 실험 트리거 설정
# 사용 : set ila [pwm_ila::configure_capture baseline]
#        run_hw_ila $ila
# 실험 : baseline / derate / latch
# 설정만 수행한다. 보드 프로그램/캡처 시작은 호출자가 선택한다.
# ------------------------------------------------------------
source [file join [file dirname [info script]] pwm_ila.tcl]

namespace eval pwm_ila {
    proc probe_for {core index width} {
        # 합성 후 net 이름 대신 LTX의 실제 ILA 포트 번호와 폭으로 확인한다.
        set matches {}
        foreach probe [get_hw_probes -of_objects $core] {
            if {[get_property PROBE_PORT $probe] == $index &&
                [get_property PROBE_PORT_BIT_COUNT $probe] == $width} {
                lappend matches $probe
            }
        }
        if {[llength $matches] == 0} {
            error "Expected probe$index of width $width; load the matching fourier_ila.ltx"
        }
        return [lindex $matches 0]
    }

    proc configure_capture {experiment {core {}}} {
        variable probes
        variable sample_depth

        if {$experiment ni {baseline derate latch}} {
            error "Experiment must be baseline, derate or latch"
        }
        if {$core eq {}} {
            set core [get_hw_ilas -filter {INSTANCE_NAME =~ *ila_pwm*}]
        }
        if {[llength $core] != 1} {
            error "Select exactly one ila_pwm core from the programmed debug build"
        }
        if {[get_property STATIC.MAX_DATA_DEPTH $core] != $sample_depth} {
            error "Expected a 16384-sample PWM ILA; check the bit/LTX pair"
        }

        set selected [dict create]
        foreach spec $probes {
            lassign $spec index label width source_pin
            dict set selected $label [probe_for $core $index $width]
        }

        # 이전 실험의 비교 조건을 초기화한 뒤 현재 조건만 적용한다.
        reset_hw_ila $core
        set_property CONTROL.DATA_DEPTH $sample_depth $core
        set_property CONTROL.WINDOW_COUNT 1 $core
        set_property CONTROL.TRIGGER_CONDITION AND $core
        set_property CONTROL.CAPTURE_MODE ALWAYS $core
        set_property CONTROL.TRIGGER_POSITION 4096 $core

        switch -- $experiment {
            baseline {
                # 정상 50%의 PWM 상승 에지. 경고가 없는 기준 파형을 잡는다.
                set_property TRIGGER_COMPARE_VALUE {eq1'b1} [dict get $selected armed]
                set_property TRIGGER_COMPARE_VALUE {eq1'b0} [dict get $selected warning]
                set_property TRIGGER_COMPARE_VALUE {eq1'b0} [dict get $selected derated]
                set_property TRIGGER_COMPARE_VALUE {eq1'b0} [dict get $selected fault_latched]
                set_property TRIGGER_COMPARE_VALUE {eq13'u2048} [dict get $selected requested_duty]
                set_property TRIGGER_COMPARE_VALUE {eq1'bR} [dict get $selected pwm]
            }
            derate {
                # 두 번째 연속 이상으로 제한 상태가 시작되는 순간.
                set_property TRIGGER_COMPARE_VALUE {eq1'bR} [dict get $selected derated]
            }
            latch {
                # 분류 이상에 의한 정지. watchdog 정지(cause=2)와 구분한다.
                set_property CONTROL.TRIGGER_POSITION 8192 $core
                set_property TRIGGER_COMPARE_VALUE {eq1'bR} [dict get $selected fault_latched]
                set_property TRIGGER_COMPARE_VALUE {eq2'b01} [dict get $selected fault_cause]
            }
        }
        puts "PWM ILA configured: $experiment; continuous 163.84 us at 100 MHz"
        return $core
    }
}
