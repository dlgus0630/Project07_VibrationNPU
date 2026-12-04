# MATLAB 함수 구조 정리와 수치 비교

FFT·NPU 계산, 실측 통계, 그림 출력, Simulink 재생 실행, 파일 지문 관리를 역할별 함수로
분리했습니다. 입력 데이터, 정수화 규칙, 반환 배열, 기존 보고서 필드와 CSV 열 이름은 유지했습니다.
현재 구조와 실행 방법은 [MATLAB 코드 안내](../../../matlab/README.md)를 참고합니다.

## 실행한 수치 검사

GNU Octave 8.4.0에서 **실제 `.m` 함수**를 실행했습니다.
[정리 전 코드](before/)와 현재 코드, 독립 Python 정수 참조의 결과를 비교했습니다.

| 검사 | 결과 |
|---|---|
| 기존 기준 입력 20개 | 프레임당 139개 정수값 완전 일치 |
| 원본 실측 360프레임 | 프레임당 139개 정수값 완전 일치 |
| 경계값 검사용 271프레임 | 프레임당 139개 정수값 완전 일치 |
| 고정 seed 난수 1,000프레임 | 프레임당 139개 정수값 완전 일치 |
| 기존 Golden MEM 중간값 | 20개 입력의 FFT·특징·은닉값·점수 일치 |
| Simulink 어댑터 함수·배치 함수 | 원본 실측 360프레임 일치 |
| 층별 경계값 모델 32개 | 음수 내림·포화·동점 처리 일치 |
| 블록용 생성 NPU 코드 | 32개 모델의 코드 문자열을 `.m` 함수로 실행해 일치 |
| 진동 통계·PSD·타이밍 | 실측 6개 run과 상수 프레임 경계값의 모든 필드 일치 |

139개 값은 FFT 실수 64개, 허수 64개, 대역 특징 4개, 은닉값 4개, 출력 점수 2개,
클래스 1개입니다. 경계값과 난수 벡터는 소프트웨어 검사용 입력으로 구분했습니다.

이번 수치 검사는 GNU Octave에서 수행했습니다. MATLAB·Simulink 전체 모델 실행 상태는
`equivalence.json`의 `matlab_simulink_executed: false`로 기록했습니다.

- [수치 비교 결과와 실행 소스 해시](equivalence.json)
- [실행 로그](execution.log)
- [실행 검사 코드](../../../tests/matlab/verify_readable_math.m)
- [검사 실행 도구](../../../tools/check_matlab_readability.py)
- [보관한 원본 코드 해시](before_sha256.json)

```bash
python3 tools/check_matlab_readability.py
```

NumPy, SciPy, GNU Octave가 필요합니다. 별도 경로의 Octave는 `--runtime-config`에
`executable`과 `environment`를 가진 JSON을 지정할 수 있습니다.

## 구문·원본 보존 검사

MISS_HIT 0.9.44로 MATLAB 소스 47개의 구문 검사와 주요 소스 44개의 정적 검사를 통과했습니다.
서식만 바꾼 기존 파일 20개는 식별자·상수·연산자·키워드가 동일함을 확인했습니다.
해당 비교는 공백·주석·줄 연결·구분자 토큰을 제외합니다.

- [서식 변경 파일의 토큰 비교](format_only.json)
- [기존 측정·설계 증거의 원본 해시 확인](original_integrity.json)

`original_integrity.json`은 기존 GUI 캡처·저장 결과 42개, RTL 검증 의존 파일 64개,
펌웨어 검증 의존 파일 25개, C Golden 검증 의존 파일 13개 및 아키텍처·상태도 출처 파일을
각 원본 manifest와 대조한 결과입니다. 모든 항목이 원래 해시와 일치했습니다.
