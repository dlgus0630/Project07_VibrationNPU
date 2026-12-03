# PWM 세 조건을 설명하는 ILA 구성

기존 오실로스코프 사진의 **정상 50% → 제한 25% → 래치 정지 LOW**를 기준으로 구성한다.
오실로스코프는 JD1 핀의 전압 파형을 보여주고, ILA는 그 출력을 만든 FPGA 내부 상태를 함께 보여준다.
ILA의 `motor_pwm` 관측점은 JD1로 나가는 내부 논리 신호다. 핀 전압·상승 시간은 기존 실측 사진에서 확인한다.

| 조건 | ILA에서 함께 읽을 값 | 사진과 비교할 PWM |
|---|---|---|
| 정상 운전 | `armed=1`, `requested_duty=2048`, `fault=0` | 주기 50 μs, HIGH 25 μs, 50% |
| 연속 이상 2회 | `consecutive=2`, `warning=1`, `derated=1`, 요청 1024 | 주기 50 μs, HIGH 12.5 μs, 25% |
| 연속 이상 3회 | `consecutive=3`, `fault=1`, `cause=1`, `armed=0` | 펄스가 사라지고 LOW 유지 |

첫 이상은 경고만 발생하므로 50%를 유지한다. 정상 판정 하나로 정지 래치를 해제하지 않으며,
SW0 OFF/ON으로 명시적으로 해제·재arm한다.
실험의 고정 50% 요청은 open-loop 설정으로 맞춘다. 폐루프 PI 운전의 듀티는 속도 오차에 따라 변한다.
현재 레지스터 기준으로 `OPEN_LOOP_DUTY(0x43C0006C)=2048`,
`CONTROL_2(0x43C00068)`의 bit0=1이며, bit1의 anti-windup 설정은 유지한다.

```mermaid
flowchart LR
    NPU[FFT·NPU] -->|class_valid / class_id| SAFETY[Safety supervisor]
    SAFETY -->|derated / fault| RUN[운전 허용·듀티 제한]
    RUN -->|requested_duty / enabled| PWM[PWM 20 kHz]
    PWM -->|motor_pwm| JD1[JD1 → 모터 드라이버]
    NPU -.-> ILA[ILA: 공통 100 MHz 클럭]
    SAFETY -.-> ILA
    RUN -.-> ILA
    PWM -.-> ILA
```

## 관측 신호

기존 BD 출력에 ILA 입력만 연결한다. VHDL 연산, 레지스터 주소, 최상위 포트는 유지한다.
신호·폭·연결 위치는 [pwm_ila.tcl](../vivado/debug/pwm_ila.tcl)의 한 표에서 관리한다.

| ILA 포트 | 이름 | 폭 | 읽는 이유 |
|---|---|---:|---|
| probe0 | `class_valid` | 1 | 새 판정을 센 시점 |
| probe1 | `class_id` | 1 | 0=정상, 1=이상; valid와 함께 읽기 |
| probe2 | `warning` | 1 | 첫 이상 이후 경고 |
| probe3 | `derated` | 1 | 출력 제한 진입 시점 |
| probe4 | `fault_latched` | 1 | 정지 래치 진입 시점 |
| probe5 | `fault_cause` | 2 | 01=분류, 10=watchdog, 11=둘 다 기록 |
| probe6 | `consecutive` | 8 | 연속 이상 1·2·3회 구분 |
| probe7 | `requested_duty` | 13 | 2048=50%, 1024=25% |
| probe8 | `armed` | 1 | 최종 구동 허용 상태 |
| probe9 | `pwm` | 1 | 실제 출력 논리의 HIGH·LOW 시간 |
| probe10 | `watchdog_fault` | 1 | 분류 정지와 heartbeat 정지 구분 |
| probe11 | `ps_heartbeat` | 1 | 캡처 구간 내 heartbeat 발생 여부 |

총 **12개 포트·32비트**다. 클럭은 모터와 같은 `ps/FCLK_CLK0=100 MHz`이며,
**16,384 samples × 10 ns = 163.84 μs**, 즉 PWM 약 3.28주기를 연속 저장한다.
PWM 펄스가 LOW로 멈춘 뒤에도 ILA 클럭은 계속 동작하므로 정지 구간을 기록할 수 있다.
관측 신호와 동기인 클럭을 쓰는 원칙은 [AMD UG908](https://docs.amd.com/r/2022.1-English/ug908-vivado-programming-debugging/ILA-Core-and-Timing-Considerations)을 따른다.

UART `x` 명령 사이에는 사람의 입력 간격이 있다. 163.84 μs 한 화면에 세 명령 전체를 담으려 하지 않고,
아래 세 트리거로 각 조건을 따로 잡는다. 이 창에서 heartbeat 펄스가 안 보이는 것만으로 watchdog 이상을 판단하지 않는다.

## 세 트리거

| 이름 | 트리거 조건 | 앞쪽 저장 | 확인할 내용 |
|---|---|---:|---|
| `baseline` | 정상·armed·요청 2048 상태의 PWM 상승 에지 | 4,096 samples, 40.96 μs | 50 μs 주기와 25 μs HIGH |
| `derate` | `derated`의 0→1 상승 에지 | 4,096 samples, 40.96 μs | 두 번째 이상 → 요청 1024 → 다음 PWM 주기에서 폭 감소 |
| `latch` | `fault_latched`의 0→1 상승 에지, `cause=01` | 8,192 samples, 81.92 μs | 세 번째 이상 → armed 해제 → PWM LOW 유지 |

두 번째 이상에서 요청값은 즉시 바뀌지만 PWM 폭은 다음 주기 경계에 반영한다.
세 번째 이상은 구동 허용을 차단한다. 이때 **요청값이 2048로 남아 있어도 PWM은 LOW**다.
따라서 요청값만으로 정지를 판단하지 않고 `fault`, `armed`, `pwm`을 함께 읽는다.
처음부터 제한·정지 상태인 경우 상승 에지 트리거는 기다리는 상태로 남는다.
기준 상태에서 트리거를 준비하고 해당 상태로 진입하는 순서를 사용한다.

## 빌드 선택

기본 빌드는 `off`다. ILA를 선택하면 프로젝트는 `build/fourier_ila`, 출력은 `reports/fourier_ila`로 분리한다.
기존 MATLAB·시뮬레이션 gate와 routed setup/hold·DRC 검사는 그대로 적용한다.

```bash
# 보드 없이 블록 디자인과 ILA 연결을 확인
vivado -mode batch -source vivado/check_pwm_ila.tcl

# 현재 소스의 MATLAB·공식 sim gate를 통과한 뒤 디버그 구현 생성
FOURIER_ILA_PROFILE=pwm vivado -mode batch -source vivado/build_bitstream.tcl
```

Vivado가 PATH에 없다면 설치 폴더의 `bin/vivado`를 사용한다.
보드 파일 경로를 지정하는 환경에서는 `DIGILENT_BOARD_REPO`를 설치된 Zybo Z7-20 board repository로 설정한다.

디버그 구현 산출물은 `fourier_ila.bit`, **같은 구현의** `fourier_ila.ltx`, `fourier_ila.xsa`,
`pwm_ila_probes.tsv`다. ILA가 추가된 설계의 자원·타이밍 보고서도 이 폴더에 저장한다.
README의 기존 자원·WNS/WHS 수치를 디버그 설계 수치로 사용하지 않는다.

Hardware Manager에서 해당 bit/LTX 쌍이 로드된 경우 다음 Tcl로 트리거를 설정한다.
설정 함수는 ILA 조건만 바꾸며 FPGA 프로그램이나 캡처 시작을 자동 수행하지 않는다.
Zynq PS 초기화를 마쳐 공통 FCLK0가 동작 중인 상태에서 ILA를 탐색한다.

```tcl
source vivado/debug/pwm_capture.tcl

set ila [pwm_ila::configure_capture baseline]
run_hw_ila $ila

# 다른 조건으로 바꿀 때: baseline 대신 derate 또는 latch
# set ila [pwm_ila::configure_capture derate]
# run_hw_ila $ila
```

캡처가 끝나면 Hardware Manager에서 upload한 데이터를 `.ila`와 CSV로 함께 보관한다.
포트 번호·폭은 LTX에서 확인하므로 합성 중 달라질 수 있는 내부 net 이름에 의존하지 않는다.
비교 조건을 바꾸기 전 초기화는 [reset_hw_ila](https://docs.amd.com/r/2024.2-English/ug835-vivado-tcl-commands/reset_hw_ila)를 따른다.

## 검증 범위와 연결 자료

**Vivado 2024.2에서 Native ILA BD 검증·IP 출력 생성·12개 실제 핀의 폭과 연결 검사를 통과**했다.
ILA 관측 연결을 제외하면 기존 9개 모듈, 외부 포트 13종, AXI/BRAM 인터페이스 7개,
기능 net 47개와 주소 맵이 기존 BD와 같다. 생성된 ILA VHDL의 포트 폭 합도 32비트로 확인했다.
기본 off 선택과 잘못된 옵션 거부, Tcl 로드는 확인했다.
디버그 설계의 전체 합성·배치배선·bit/LTX 생성과 보드에서의 트리거 적용·캡처는 이번 확인 범위에 포함하지 않는다.
기존 실측 사진과 현재 VHDL XSim 파형은 [PWM 비교 문서](PWM_SCOPE_COMPARISON.md)에 연결한다.
실제 보드에서 읽은 ILA 캡처가 추가된 상태로 표시하지 않는다.

- [ILA 연결 검사](../vivado/check_pwm_ila.tcl)
- [Hardware Manager 트리거](../vivado/debug/pwm_capture.tcl)
- [정상·제한·정지 원본 사진과 VHDL 파형](PWM_SCOPE_COMPARISON.md)
- [설정·검증 기록](evidence/ila_pwm_2026-12-03/README.md)
