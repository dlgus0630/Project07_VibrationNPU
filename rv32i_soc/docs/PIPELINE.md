# M2 RV32I 파이프라인 설계

M1의 멀티사이클 CPU는 비교용으로 보존합니다. M2는 동일한 native BRAM 포트와 retire trace를 쓰는 별도 RV32I CPU입니다. M 확장, CSR과 인터럽트는 이 구조에서 M3가 추가합니다.

| 단계 | 레지스터와 역할 |
|---|---|
| IF | `rv32_fetch`가 요청 PC와 폐기 여부를 관리합니다. 유효한 BRAM 응답의 PC·명령어·fetch 오류를 IF/ID에 넣습니다. |
| ID | IF/ID의 명령을 디코드하고 즉시값과 피연산자를 구합니다. ID/EX는 PC·명령·제어·레지스터 번호와 값을 보존합니다. |
| EX | `rv32_forwarding`이 최신 값을 고릅니다. `rv32_execute`는 ALU, 분기 판정, 목표 주소, 메모리 유효 주소를 계산합니다. EX/MEM에 결과와 메모리 제어를 기록합니다. |
| MEM | `mem_request_sent`로 요청 수락을 한 번만 기록합니다. 응답까지 EX/MEM을 유지합니다. MEM/WB는 load 결과, ALU 결과 또는 오류 원인을 받습니다. |
| WB | 유효한 명령만 레지스터 파일과 retire trace를 갱신합니다. 예외는 원인·PC를 기록하고 멈춥니다. x0에는 쓰지 않습니다. |

## 주소와 데이터가 늦을 때

- **RAW forwarding.** EX/MEM과 MEM/WB가 같은 레지스터를 쓰면 EX/MEM이 우선합니다. EX/MEM의 최신 명령이 load이면 기존 MEM/WB 값은 사용하면 안 됩니다. 응답을 받아 load가 MEM/WB로 이동할 때 한 칸을 비우고, 다음 클럭에 새 값을 WB에서 가져옵니다. 이 방식은 BRAM 응답에서 EX 결과까지의 긴 조합 경로를 피하는 대신 의존 load 뒤에 bubble이 생깁니다.
- **메모리 backpressure.** 젊은 EX는 오래된 MEM의 요청 완료까지 기다립니다. 이때 WB가 값을 쓰고 사라질 수 있으므로 대기 중 ID/EX의 일치 피연산자도 갱신합니다. 그렇지 않으면 EX가 다시 움직일 때 이전 값을 사용할 수 있습니다.
- **PC redirect.** EX의 분기·점프가 완료되면 IF/ID와 ID/EX의 젊은 명령을 무효화합니다. BRAM에 이미 제시한 요청 주소는 `READY`가 올 때까지 유지합니다. 해당 응답만 소비하고 폐기한 뒤 새 PC에서 읽습니다. 최초 설계는 outstanding fetch 한 건과 IF/ID 한 칸을 사용하므로 분기 비용과 연속 fetch 처리율을 후속 측정에서 확인합니다.
- **정밀한 오류와 reset.** 오래된 MEM 오류와 젊은 EX redirect가 같은 클럭에 도착하면 MEM 오류가 우선합니다. 주소 정렬 오류는 요청 전에 차단합니다. reset은 CPU와 BRAM 응답 상태에 함께 적용하며 이미 수락한 정상 BRAM write의 메모리 내용은 보존됩니다.

## 회귀에서 확인하는 증거

- `tb_forwarding`, `tb_fetch`, `tb_execute`를 각각 통과한 뒤 파이프라인을 검증합니다. M1 명령 프로그램과 M2 의존성 프로그램은 기본 BRAM·데이터 대기·명령과 데이터 동시 대기의 세 환경에서 실행합니다. 대기 중 load를 reset으로 중단하고 같은 프로그램을 처음부터 재실행하는 경우도 별도로 확인합니다.
- 독립 Python 모델은 architectural trace와 실제 데이터 명령의 주소·데이터·byte mask까지 비교합니다. 이를 통해 retire 결과 뒤에 숨을 수 있는 중복 메모리 접근이나 잘못된 경로의 store도 검사합니다. SVA는 요청 안정성, MEM 유지, load-use 대기, flush 및 예외 우선순위를 검사합니다.
- UVM native memory agent는 설정 객체, sequencer/driver, monitor와 analysis port를 제공합니다. 같은 monitor를 passive로도 실행해 DUT의 byte lane, 오류 및 response backpressure를 독립 byte 메모리 scoreboard에 연결합니다. AXI에는 프로토콜에 맞는 별도 agent가 필요하며, 시나리오 구성과 scoreboard 연결 방식은 재사용합니다.

## M2 실행 결과

XSim에서 신규 단위 TB 3개와 프로그램·메모리 조건 조합 67건을 통과했습니다. 독립 모델과 retire/예외 이벤트 1,558건 및 데이터 요청 747건이 일치했습니다. 실행 중 load-use bubble 21회, 잘못된 경로의 fetch 응답 폐기 107회, MEM 오류가 젊은 분기보다 우선한 상황 3회를 관측했습니다. load 응답 대기 중 reset 후 재실행도 통과했습니다.

UVM에서는 active agent와 구동 신호를 내보내지 않는 passive agent가 같은 DUT를 관측했습니다. 요청과 응답 각 51건, 그중 오류 응답 3건과 응답 대기 72클럭을 확인했습니다. UVM 오류·치명 오류는 0건입니다.

Basys3 부품 개별 합성에서 CPU 코어는 LUT 1,615개(7.76%), FF 1,835개(4.41%)를 사용했습니다. BRAM 및 DSP 사용량은 0이며, 외부 인스턴스로 연결하는 IMEM/DMEM은 이 합성 범위 밖입니다. 동일 부품의 M1 개별 합성 값 대비 LUT 42개, FF 595개를 더 사용했습니다. 이 차이는 자원 보고서 비교이며 보드 주파수나 처리 시간의 차이는 배치배선과 실측에서 측정합니다.

## 실행

```bash
python3 rv32i_soc/scripts/verify.py check
python3 rv32i_soc/scripts/verify_m2.py run
python3 rv32i_soc/scripts/verify_m2.py check
vivado -mode batch -nojournal -nolog -source rv32i_soc/scripts/synth_m2.tcl
```

M2의 로그와 서명은 `rv32i_soc/build/m2/`에 저장합니다. 결과는 Basys3 부품 대상 CPU 개별 합성을 포함합니다. 통합 배치배선과 실물 Fmax·CPI/IPC는 이후 SoC 단계에서 측정합니다.
