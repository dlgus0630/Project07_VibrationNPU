# ARM 대비 PL 가속 성능

2026-09-16 Zybo Z7-20의 Verilog 참조 구현에서 타이머 환산을 수정한 뒤 저장된 64샘플 프레임 두 개를 번갈아 100회 재생했습니다. ARM Cortex-A9의 D-cache는 OFF이며, PL 클럭은 100 MHz입니다. ARM C와 PL은 같은 프레임으로 정수 FFT, 네 대역 특징 추출, 4→4→2 INT8 MLP를 계산합니다. [보드 재측정 기록](../HANDOFF.md#다음-작업-순서--zybo-단일보드-완전-통합-2026-09-15-결정) · [UART 재생 명령](../fourier/firmware/main.c)

| UART 필드 | 평균 | 최소–최대 | 구간 |
|---|---:|---:|---|
| `cpu_us` | 3,391.43 µs | 3,387–3,399 µs | heartbeat 쓰기와 ARM C 정수 계산 |
| `e2e_us` | 107.56 µs | 106–110 µs | BRAM 입력 쓰기 → PL 시작과 완료 대기 → 결과 읽기·비교 |
| `pl_cycles` | 833클럭 (8.33 µs) | 833클럭 | PL 코어의 입력 읽기, FFT·특징·NPU, 결과 기록 |
| `npu_cycles` | 18클럭 (0.18 µs) | 18클럭 | PL 코어 안의 INT8 MLP 구간 |

프레임당 처리 지연의 비율은 ARM D-cache OFF 조건에서 **3,391.43 / 107.56 = 31.53배**입니다. 보드 벤치마크는 프레임 입력이 준비된 상태에서 시작하고 UART는 타이머를 읽은 후에 출력합니다. PL 경로의 결과 비교는 미리 계산한 C 기준값을 사용합니다. `e2e_us`는 데이터 이동만이 아니라 PS 쪽 처리 전체(BRAM 입력 64회 쓰기, START·완료 폴링, 결과 11워드 읽기, C 기준값 비교)를 포함하며, 완료 폴링은 반복할 때마다 `platform_ticks()`와 `platform_microseconds()`를 호출합니다. 이 구간을 나눈 측정은 아직 없습니다. [코드의 타이머 범위](../fourier/firmware/app_inference.c)

2026-09-12 및 2026-09-14 기록의 `cpu_us`·`e2e_us`는 BSP 타이머 매크로의 나눗셈 괄호 문제로 약 4분의 1로 출력된 값입니다. 원시 CSV는 당시 출력 기록이며, 위 표는 수정된 펌웨어로 다시 실행한 측정값입니다. PL 하드웨어 카운터는 두 시기의 기록에서 각각 833클럭과 18클럭입니다. [타이머 원인과 검증](../artifacts/single_board_integration_2026-09-16.md) · [초기 UART CSV](../artifacts/uart_benchmark_100_v5.csv)
