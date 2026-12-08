# Custom RV32I SoC · Basys3

Project07 Zybo 가속기의 FFT64·INT8 NPU와 제어 RTL을 직접 설계한 RV32I CPU에 연결하는 확장입니다. M1은 동기식 메모리 계약과 멀티사이클 기준 CPU를 제공합니다. M2의 5단 구현과 검증 흐름은 [파이프라인 설계](docs/PIPELINE.md)에 있습니다. 설계 핵심은 [요구사항](docs/SRS.md), [BRAM·CPU 인터페이스](docs/INTERFACE.md), [Basys3·STM32·Raspberry Pi 개발 로드맵](docs/ROADMAP.md)에 있습니다.

## 읽는 순서

| 코드 | 역할 |
|---|---|
| [rv32_decoder.sv](rtl/cpu/rv32_decoder.sv), [rv32_immediate.sv](rtl/cpu/rv32_immediate.sv) | 명령 형식과 immediate를 구분합니다. |
| [rv32_alu.sv](rtl/cpu/rv32_alu.sv), [rv32_regfile.sv](rtl/cpu/rv32_regfile.sv) | 32비트 계산·비교와 레지스터 읽기·쓰기를 담당합니다. |
| [rv32_lsu.sv](rtl/cpu/rv32_lsu.sv), [rv32_sync_bram.sv](rtl/memory/rv32_sync_bram.sv) | 정렬, byte lane, 동기식 BRAM 응답을 처리합니다. |
| [rv32_reference_core.sv](rtl/cpu/rv32_reference_core.sv) | fetch, execute, 메모리 응답, retire 및 예외를 연결합니다. |
| [golden_model.py](verification/isa/golden_model.py), [tb_reference_core.sv](verification/isa/tb_reference_core.sv) | 명령어 의미를 독립적으로 실행하고 RTL trace·버스 동작을 관측합니다. |

## M1 검증 결과

Vivado XSim 2024.2에서 단위 TB 6개와 ISA 프로그램 17개가 통과했습니다. 독립 모델과 PC·명령어·GPR·store·예외를 포함한 이벤트 484건이 일치했습니다. 이 집합은 RV32I 명령 종류 40개, 조건 분기 6종의 taken/not-taken 양쪽, 메모리 지연과 예외를 포함합니다. 5단 파이프라인은 이 trace 계약을 사용해 다음 단계에서 검증합니다.

Basys3 부품 `xc7a35tcpg236-1` 대상 개별 합성 결과입니다.

| 블록 | LUT | FF | BRAM36 타일 | DSP |
|---|---:|---:|---:|---:|
| 멀티사이클 기준 CPU | 1,573 | 1,240 | 0 | 0 |
| 16 KiB 동기식 메모리 인스턴스 | 44 | 3 | 4 | 0 |

합성 보고서는 `rv32i_soc/build/m1/synthesis/`에 생성됩니다. 통합 자원, WNS/WHS와 Fmax는 보드 설계의 배치배선 이후에 기록합니다.

## 실행

저장소 루트에서 Vivado 2024.2 명령을 PATH에 추가하고 다음 명령을 실행합니다.

```bash
python3 rv32i_soc/scripts/verify.py run
python3 rv32i_soc/scripts/verify.py check
vivado -mode batch -nojournal -nolog -source rv32i_soc/scripts/synth_m1.tcl
```

검증 결과와 입력 해시는 `rv32i_soc/build/m1/pass.json`에 저장됩니다. 단위 TB 전부를 통과한 뒤에 기준 CPU의 ISA 회귀를 실행합니다. ISA 집계는 이 시험에서 실행한 명령과 분기 방향의 목록입니다.

V1은 원본 worktree 및 기존 MATLAB·XSim 실행 경로를 사용합니다. 확장 worktree의 V1 게이트는 `rv32i_soc/`를 해시 범위에서 제외합니다. 범위 정책을 바꾼 게이트 스크립트 자체는 V1 입력이므로, 확장 worktree에서 V1 게이트를 실행할 경우 그 작업 트리의 서명이 필요합니다.
