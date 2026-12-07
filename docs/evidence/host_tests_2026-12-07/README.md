# 펌웨어 가상 BSP 시험과 PC 수집 시험 재실행 (2026-12-07)

README 14-1의 연속 감시 시험과 PC 수집 시험은 저장된 실행 기록이 없었다. 보드 없이 돌릴 수 있는 시험이라 2026-12-07 커밋 `c095ceb`에서 다시 실행해 로그를 남겼다. 시험 안의 시간 값은 가상 BSP의 소프트웨어 값이며 하드웨어 측정이 아니다.

| 시험 | 명령 | 결과 | 출처 |
|---|---|---|---|
| 펌웨어 가상 BSP | `python3 tools/check_firmware_equivalence.py` | 명령 시나리오 20개, 연속 감시 시나리오 8개, host checker 8개 PASS, ARM 컴파일·링크 PASS | 가상 BSP 시험, C 펌웨어 (2026-12-07) |
| PC 수집 | `python3 tools/test_capture_dataset.py` | 250 Hz run은 3,993 µs 창 2개를 받고 1,000 µs 프레임 1개를 거부, 1,000 Hz run은 3,993 µs 프레임 1개를 거부, CAPTURE DATASET TEST PASS | PC 수집 시험, Python 수집 코드 (2026-12-07) |

연속 감시 시나리오 8개 : monitor_uninitialized, monitor_normal, monitor_sensor_lost, monitor_sample_timing, monitor_pl_timeout, monitor_pl_busy, monitor_frame_timeout, monitor_telemetry.

## 파일

- `firmware_console.txt`, `firmware_equivalence.json` : 펌웨어 가상 BSP 시험 출력과 보고서
- `capture_console.txt` : PC 수집 시험 출력 (임시 폴더 경로는 실행할 때마다 바뀐다)
