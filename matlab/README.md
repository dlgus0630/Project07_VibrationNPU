# MATLAB 코드 구조와 작성 기준

계산 함수는 입력 인자로 받은 값으로 결과를 반환합니다. 실측 파일 읽기, 그림 출력,
Simulink 모델 생성, 결과 저장은 각 담당 함수에서 처리합니다.

[전체 MATLAB 파일별 책임과 하위 함수](MODULE_INDEX.md)에서 실행·입력·계산·표시·검증 파일을
모두 확인할 수 있습니다. 공개 함수의 입출력을 읽고, 본문의 `%%` 단계와 이름 붙인 하위 함수를 따라갑니다.

## 먼저 읽을 파일

프로젝트 루트에서 실측 프레임 하나를 계산합니다. 실험 번호와 프레임 번호는 1부터 시작합니다.

```matlab
result = RUN_VIBRATION_FRAME(1, 1);
result.features
result.hidden
result.logits
result.class_id
```

```text
RUN_VIBRATION_FRAME                 실측 프레임 선택
 ├─ measured/load_measured_vibration 원본 CSV·메타데이터·모델 읽기
 └─ infer_vibration_frame            한 프레임의 계산 순서
     ├─ fft64_fixed                 입력 재배치 → 회전 계수 → 버터플라이
     │   └─ band_features_fixed     주파수 대역 4개의 특징
     └─ npu_int8                    신경망 계산과 클래스 판정
         ├─ npu_hidden_layer        가중합 → 정수 축소 → ReLU·포화
         └─ npu_output_layer        가중합 → 정수 축소 → INT8 포화
```

## 함수의 입출력

| 함수 | 입력 | 출력 |
|---|---|---|
| `fft64_fixed` | INT16 범위 정수 64개, 센서 counts | FFT 실수·허수 각각 64×1, 특징 4×1 |
| `band_features_fixed` | FFT 실수·허수 각각 64×1 | 대역 특징 4×1, 0..127 |
| `npu_hidden_layer` | 특징 4개, 모델 | 은닉값 4×1, 0..127 |
| `npu_output_layer` | 은닉값 4개, 모델 | 점수 2×1, -128..127 |
| `npu_int8` | 특징 4개, 모델 | 은닉값·점수·클래스 0/1 |
| `infer_vibration_frame` | 원시 샘플 64개, 모델 | 각 계산 단계의 값을 담은 구조체 |
| `infer_vibration_frames` | 원시 샘플 N×64, 모델 | 행마다 한 프레임인 결과 행렬 |
| `measured/analyze_recorded_frames` | 실측 run, 명목 샘플링률 Hz | 진동 통계, 타이밍 통계, PSD counts²/Hz |

`fourier_*_sl.m`은 Simulink 블록과 계산 함수를 연결하는 어댑터입니다.
블록에 필요한 배열 방향을 맞추며, 계산 규칙은 위 함수에서 관리합니다.

## 전체 실험 실행

```matlab
study = RUN_MEASURED_STUDY(struct('Visible', 'off'));
```

`RUN_MEASURED_STUDY.m`의 여섯 단계는 설정 → 원본 읽기 → 진동 분석 → 모터 분석 →
Simulink 재생 → 결과 저장입니다. 다음 함수들이 실제 작업을 담당합니다.

| 담당 함수 | 책임 |
|---|---|
| `analyze_measured_vibration` | 배치 추론·통계 결과를 기존 표와 보고서 스키마로 구성 |
| `plot_measured_vibration` | 진동 분석 결과의 그림 출력 |
| `analyze_measured_motor` | 원본 모터 텔레메트리의 통계와 그림 출력 |
| `motor_record_metrics` | 한 모터 기록의 추종 오차·듀티·상태 수치 계산 |
| `measured_frame_quality` | 한 프레임의 DC·RMS·포화·간격 품질 계산 |
| `build_measured_models` | 기록 재생용 Simulink 블록과 연결 생성 |
| `run_measured_simulink` | 캐시 설정, 시뮬레이션 실행, 원본·정수 기준값 비교 |
| `compare_measured_reference` | 독립 정수 참조 결과와 비교 |
| `measured_study_inputs` / `verify_measured_inputs` | 실행에 사용한 입력·코드의 SHA-256 기록과 재확인 |
| `measured_study_outputs` / `write_measured_json` | 출력 파일 목록과 실행 상태 저장 |

## 작성 기준

- 파일은 하나의 공개 책임을 갖고, 해당 파일에서만 쓰는 세부 계산은 하위 함수로 둡니다.
- 함수 머리에 목적, 입력·출력의 크기와 단위를 적습니다.
- 본문은 `%%`로 동작 단계를 나누고, 한 줄에는 한 문장을 씁니다.
- `rawSamples`, `twiddleIndex`, `weightedSum`처럼 역할을 드러내는 이름을 씁니다.
- 가중합, 정수 축소, 범위 제한을 각각의 문장으로 풀어 씁니다.
- 주석에는 단위, 반올림 방향, 포화 범위, 동점 처리 등 계산의 근거를 남깁니다.
- 기존 함수 호출 방식, 저장 필드, CSV 열 이름, Simulink 블록명과 로그명을 유지합니다.

추론에는 DC가 포함된 원시값을 넣습니다. FFT는 각 단계에서 `floor`와 INT16 포화를 적용합니다.
특징은 1..6 / 7..12 / 13..20 / 21..31번 bin의 `abs(Re)+abs(Im)` 합을 32로 나눈 뒤
내림하고 127로 제한합니다. 최종 점수가 같으면 클래스 0입니다.
진단용 PSD의 평균 제거와 periodic Hann 창은 `analyze_recorded_frames`에서 적용합니다.

## 정리 전후 계산 비교

```bash
python3 tools/check_matlab_readability.py
```

이 검사는 GNU Octave에서 실제 `.m` 계산 함수를 실행합니다. 보관된 정리 전 코드 및 독립 정수
참조값과 FFT 실수·허수, 특징, 은닉값, 점수, 클래스를 비교합니다. 기존 MEM 기준값, 어댑터,
배치 처리, 진동 통계·PSD도 확인합니다. 검사 결과는 `reports/matlab_readability.json`에 저장합니다.

MATLAB·Simulink의 전체 실행 검사는 프로젝트 루트의 `RUN_MATLAB_CHECKS`와
`RUN_MEASURED_STUDY`가 담당합니다.

나머지 모듈과 파일 형식의 정리 전후 비교는 다음 명령으로 실행합니다.

```bash
python3 tools/check_matlab_modules.py
python3 tools/audit_matlab_interfaces.py
```

모듈 비교는 원본 모터 기록 통계, 프레임 품질, 3D 행렬·가진력·PSD·회전, 정책 상태 전이,
블록용 센서 변환과 프레임 버퍼를 확인합니다. 인터페이스 검사는 기존 함수의 입출력 개수,
출력 파일명, 프레임 표의 열 순서와 Simulink의 고정 신호 연결을 비교합니다.
이 비교 도구는 원본 코드 스냅샷이 포함된 전체 저장소에서 실행합니다.
