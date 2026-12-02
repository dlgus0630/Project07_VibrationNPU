set_param general.maxThreads 2
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/vibration_types.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/vibration_regs.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/common/reset_sync.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/input_sync_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/mac_pe_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/fault_latch_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/safety_supervisor_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/unsigned_divider_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/pwm_period_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/mpu_spi_fsm.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/fft64_features_fsm.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/npu_2pe_fsm.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/vibration_core_fsm.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/pid_controller_fsm.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/encoder_quadrature_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/encoder_speed_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/motor_run_control_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/fourier_motor_struct.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/fourier_motor_control.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/axi_registers_rtl.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/axi_vibration_struct.vhd}
read_vhdl -vhdl2008 {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/fourier/vhdl/axi_vibration_top.vhd}
synth_design -top axi_vibration_top -part xc7z020clg400-1 -mode out_of_context
write_checkpoint -force {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/build/portfolio_capture_2026-12-03/synthesis/axi_vibration_top.dcp}
report_utilization -file {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/build/portfolio_capture_2026-12-03/synthesis/axi_vibration_top_utilization.rpt}
report_utilization -hierarchical -file {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/build/portfolio_capture_2026-12-03/synthesis/axi_vibration_top_hierarchy.rpt}
close_design
synth_design -top fourier_motor_control -part xc7z020clg400-1 -mode out_of_context
write_checkpoint -force {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/build/portfolio_capture_2026-12-03/synthesis/fourier_motor_control.dcp}
report_utilization -file {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/build/portfolio_capture_2026-12-03/synthesis/fourier_motor_control_utilization.rpt}
report_utilization -hierarchical -file {/home/dlgus0630/Downloads/fpga_fourier_pid_v4/Project07_VibrationNPU/build/portfolio_capture_2026-12-03/synthesis/fourier_motor_control_hierarchy.rpt}
close_design
