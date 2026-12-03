# PWM 실측 사진과 VHDL 시뮬레이션 비교

듀티는 **한 주기에서 HIGH인 시간의 비율**이다.
사진에 표시된 주파수 20 kHz의 주기는 `1 / 20,000 = 50 μs`다.

| 상태 | 듀티 계산 | HIGH 시간 | 적용 듀티 코드 |
|---|---|---:|---:|
| 기본 출력·첫 이상 경고 | 25 / 50 × 100 = 50% | 25 μs | 2048 / 4096 |
| 연속 두 번째 이상, 출력 제한 | 12.5 / 50 × 100 = 25% | 12.5 μs | 1024 / 4096 |
| 연속 세 번째 이상, 래치 정지 | PWM LOW 유지 | HIGH 구간 없음 | 적용값 0, 구동 비활성 |

사진은 보관된 **2026-09-15 JD1 실측 원본**이고, XSim 화면은 **2026-12-03 현재 VHDL**을
실행해 캡처했다. TB는 고정 50% 요청에 이상 판정을 순서대로 넣어 안전 제한과 PWM 출력을
관측한다. 클럭은 100 MHz, PWM 한 주기는 5,000클럭으로 사진과 같은 20 kHz다.

## 전체 상태 변화

![현재 VHDL의 50%·25%·래치 정지·재arm 파형](images/gui_2026-12-03/pwm_overview.png)

`class_valid`가 HIGH인 순간에 `class_id`를 새 판정으로 센다.
첫 이상에서는 `warning=1`로 경고하고 50%를 유지한다. 두 번째 이상에서는 `derated=1`로
25%를 적용한다. 세 번째 이상에서는 `fault=1`, `armed=0`으로 PWM을 차단한다.
그 뒤 정상 판정이 들어와도 래치가 유지되고, 명시적 OFF/ON 뒤 출력이 재개된다.

| 관측 시각 | 상태 변화 |
|---|---|
| 153.035 μs | 연속 이상 1회, warning 발생 |
| 253.035 μs | 연속 이상 2회, 요청 듀티 1024로 제한 |
| 303.025 μs | 다음 PWM 주기 경계에서 적용 듀티 1024 반영 |
| 503.035 μs | 연속 이상 3회, fault 래치·PWM 차단 |
| 654.045 μs | 정상 판정으로 연속 횟수는 초기화되지만 래치 유지 |
| 655.075 μs 이후 | SW OFF로 래치 해제, 명시적 재arm 후 50% 복귀 |

## 1. 기본 출력 50%

| JD1 실측 사진 | 현재 VHDL XSim 화면 |
|---|---|
| ![JD1 50% 실측](../measurements/scope_captures_2026-09-15/jd1_pwm_baseline_50pct.jpg) | ![VHDL 50%](images/gui_2026-12-03/pwm_50pct.png) |

실측 화면의 **50.0% / 50.00 μs / 20.00 kHz**를 확인한다.
시뮬레이션에서는 `requested_duty=2048`, `active_duty=2048`, `armed=1`이고,
PWM의 HIGH와 LOW 길이가 같다. 한 주기 5,000클럭 중 HIGH 2,500클럭을 TB가 자동 판정한다.
첫 이상 경고가 생긴 뒤에도 같은 펄스 폭을 유지한다.

## 2. 제한 출력 25%

| JD1 실측 사진 | 현재 VHDL XSim 화면 |
|---|---|
| ![JD1 25% 실측](../measurements/scope_captures_2026-09-15/jd1_pwm_derated_25pct.jpg) | ![VHDL 25%](images/gui_2026-12-03/pwm_25pct.png) |

실측 화면의 **25.0% / 50.00 μs / 20.00 kHz**를 확인한다.
주기는 유지하면서 HIGH 시간만 12.5 μs로 줄어든다.
시뮬레이션에서는 `consecutive=2`, `derated=1`, `active_duty=1024`이고,
한 주기 중 HIGH 1,250클럭을 TB가 자동 판정한다.

`requested_duty`는 새 명령, `active_duty`는 현재 PWM 주기에 적용 중인 값이다.
두 번째 이상에서 요청값이 바뀌면 **다음 PWM 주기 경계**에 적용해 펄스 중간의 폭 변경을 피한다.

## 3. 래치 정지와 LOW 유지

| JD1 실측 사진 | 현재 VHDL XSim 화면 |
|---|---|
| ![JD1 래치 LOW 실측](../measurements/scope_captures_2026-09-15/jd1_pwm_latched_0pct.jpg) | ![VHDL 래치 LOW](images/gui_2026-12-03/pwm_latched_low.png) |

실측 사진에서는 PWM 펄스가 사라지고 LOW가 평탄하게 유지된다.
사진의 `66.6%?`, `300.0ns?`처럼 `?`가 붙은 자동 측정 표시는 듀티 판정에 사용하지 않는다.
이 구간은 반복 펄스의 주기를 읽는 대신 **출력이 계속 LOW인지** 확인한다.

시뮬레이션의 530 μs 커서에서는 `fault=1`, `armed=0`, `active_duty=0`, `pwm=0`이다.
이때 `requested_duty`는 2048로 남아 있다. **구동 허용 신호가 차단되어 출력은 LOW로 유지된다.**
TB는 연속 15,000클럭 동안 LOW를 검사하고, 정상 판정만으로 래치가 해제되지 않는지도 확인한다.

## 코드와 원본

- [같은 세 조건의 ILA 신호·트리거 구성](ILA_PWM_EXPERIMENTS.md)
- [PWM 비교 VHDL TB](../fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd): TC1~TC4 자동 판정
- [운전·출력 제한](../fourier/vhdl/motor_run_control_rtl.vhd)
- [안전 상태 갱신](../fourier/vhdl/safety_supervisor_rtl.vhd)
- [주기 경계 반영·출력 차단](../fourier/vhdl/pwm_period_rtl.vhd)
- [원본 보드 시험 기록](../artifacts/safety_supervisor_hardware_2026-09-15.md)
- [실제 VCD에서 추출한 시각·듀티](evidence/gui_2026-12-03/waveform_observations.json)
- [XSim 로그](evidence/gui_2026-12-03/tb_pwm_scope_vhdl.log) · [원본 WDB](evidence/gui_2026-12-03/tb_pwm_scope_vhdl.wdb)
