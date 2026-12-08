// SystemVerilog 설계 파일 목록. 컴파일 순서대로 적고, 경로는 저장소 루트 기준이다.
// XSim 회귀(tools/run_sv_regression.py)가 이 목록을 읽는다. Vivado 빌드도 SystemVerilog 이전 중에 같은 목록을 읽게 한다.
// 모듈은 Verilog 참조와 클럭 단위 동등성을 통과한 뒤에 하나씩 추가한다.
fourier/rtl/pkg/vibration_types_pkg.sv
fourier/rtl/pkg/generated/constants_pkg.sv
fourier/rtl/pkg/npu_pkg.sv
fourier/rtl/pkg/fft_pkg.sv
fourier/rtl/pkg/core_pkg.sv
fourier/rtl/pkg/spi_pkg.sv
fourier/rtl/pkg/axi_regs_pkg.sv
fourier/rtl/pkg/encoder_pkg.sv
fourier/rtl/pkg/divider_pkg.sv
ip/reset_sync/rtl/reset_sync.sv
fourier/rtl/accel/mac_pe.sv
fourier/rtl/accel/npu_2pe.sv
fourier/rtl/accel/fft64_features.sv
fourier/rtl/accel/vibration_core.sv
fourier/rtl/io/mpu_reg_spi.sv
fourier/rtl/io/axi_vibration_top.sv
fourier/rtl/motor/encoder_quadrature.sv
fourier/rtl/motor/unsigned_divider.sv
fourier/rtl/motor/encoder_speed_hybrid.sv
