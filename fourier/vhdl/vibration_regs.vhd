------------------------------------------------------------
-- vibration_regs : AXI4-Lite 레지스터 주소와 리셋 값
------------------------------------------------------------
-- 영역 : 공통 Package (fourier/vhdl)
-- 근거 : DESIGN.md의 AXI 주소 계약
-- 주소 : byte 주소 12비트. 28개 모두 config/constants.json의 REG_* offset과 같다
--        (ADDR_SAFETY = REG_SAFETY_DETAIL, ADDR_SPEED_TARGET = REG_SPEED_REFERENCE).
--        constants.json에서 생성하는 파일이 아니므로 주소를 바꾸면 두 곳을 같이 고친다.
-- 사용 : axi_registers
------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

package vibration_regs is

   subtype register_address is std_logic_vector(11 downto 0);

   constant ADDR_CONTROL        : register_address := x"000";
   constant ADDR_STATUS         : register_address := x"004";
   constant ADDR_CLASS          : register_address := x"008";
   constant ADDR_TOTAL_CYCLES   : register_address := x"00C";
   constant ADDR_NPU_CYCLES     : register_address := x"010";
   constant ADDR_FEATURE_0      : register_address := x"020";
   constant ADDR_FEATURE_1      : register_address := x"024";
   constant ADDR_FEATURE_2      : register_address := x"028";
   constant ADDR_FEATURE_3      : register_address := x"02C";
   constant ADDR_LOGIT_0        : register_address := x"030";
   constant ADDR_LOGIT_1        : register_address := x"034";
   constant ADDR_SPI_COMMAND    : register_address := x"040";
   constant ADDR_SPI_STATUS     : register_address := x"044";
   constant ADDR_HEARTBEAT      : register_address := x"048";
   constant ADDR_SAFETY         : register_address := x"04C";
   constant ADDR_SPEED_TARGET   : register_address := x"050";
   constant ADDR_SPEED_MEASURED : register_address := x"054";
   constant ADDR_MOTOR_DUTY     : register_address := x"058";
   constant ADDR_PID_INTEGRAL   : register_address := x"05C";
   constant ADDR_MOTOR_ARMED    : register_address := x"060";
   constant ADDR_WATCHDOG_COUNT : register_address := x"064";
   constant ADDR_CONTROL_2      : register_address := x"068";
   constant ADDR_OPEN_LOOP_DUTY : register_address := x"06C";
   constant ADDR_KP_GAIN        : register_address := x"070";
   constant ADDR_KI_GAIN        : register_address := x"074";
   constant ADDR_QUAD_STATUS    : register_address := x"078";
   constant ADDR_QUAD_POSITION  : register_address := x"07C";
   constant ADDR_QUAD_ILLEGAL   : register_address := x"080";

   -- AXI 응답 (BRESP, RRESP). SLVERR 조건은 axi_registers의 쓰기·읽기 응답 process에 있다.
   constant AXI_OKAY   : std_logic_vector(1 downto 0) := "00";
   constant AXI_SLVERR : std_logic_vector(1 downto 0) := "10";

   -- PI 이득 리셋 값 (signed 18비트, Q16) : Kp 58982 / 65536 ≈ 0.90, Ki 3932 / 65536 ≈ 0.060
   constant DEFAULT_KP : std_logic_vector(17 downto 0) := std_logic_vector(to_signed(58982, 18));
   constant DEFAULT_KI : std_logic_vector(17 downto 0) := std_logic_vector(to_signed(3932, 18));

end package vibration_regs;
