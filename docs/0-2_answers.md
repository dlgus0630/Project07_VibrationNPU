# 0-2 질문에 대한 답

[0-2 설계](0-2_flow_test_design.md) 3.6절과 4.5절의 질문에 작업자가 직접 답한다. 이 답은 병합 조건이다.

질문마다 세 칸을 둔다.

| 칸 | 언제 쓰나 |
|---|---|
| 측정 전 답 | RTL을 쓰기 전이나 쓰는 동안. 날짜를 함께 적는다 |
| 측정 결과 | 흐름 시험, 0-2 설계 6절 측정, 결함 사본 결과가 나온 뒤 |
| 맞았나, 틀렸다면 왜 | 측정 뒤 |

- 측정 전 답은 측정 결과를 본 뒤에 고치지 않는다. 틀린 답은 셋째 칸에서 바로잡는다.
- 측정 결과 칸의 "근거"는 결과가 나올 자리다. 값은 결과가 나온 뒤 적는다.
- 수치 예측(DSP48 수, Fmax 변화, 플립플롭 수, 메모리 면적 비율, 실행 시간)은 [0-2 설계 6절](0-2_flow_test_design.md#6-예측-기록-측정-전에-작업자가-적는다)에 적는다.

## mac_pipe (3.6절)

### Q1. `MUL_STAGES`를 1에서 3으로 늘리면 FPGA와 ASIC의 Fmax가 각각 어떻게 달라지고, 왜 다른가

- 측정 전 답 :
- 측정 결과 : 근거 `flow/flow02/run_flow02.py`의 `fpga_mac_pipe_ms1` ~ `ms3`, `flow/asic/run_asic.py`의 `mac_pipe` MUL_STAGES 1 ~ 3 실행, 0-2 설계 6절 Fmax 행
- 맞았나, 틀렸다면 왜 :

### Q2. 누산기는 왜 26비트인가. 실제 v2 코어의 내적 길이와 맞는가

- 측정 전 답 :
- 측정 결과 : 근거 0-2 설계 3.5절, `tb/tb_mac_pipe.sv`의 되돌아감 시험, `formal/mac_pipe/README.md`. 내적 길이는 1단계 결과
- 맞았나, 틀렸다면 왜 :

### Q3. `clear`를 데이터와 같은 클럭에 실어 보내는 까닭은 무엇이고, 따로 보내면 무엇이 틀어지나

- 측정 전 답 :
- 측정 결과 : 근거 `tb/tb_mac_pipe.sv`의 clear 시험, `formal/mac_pipe/README.md`, 결함 사본 "clear 지연 누락"
- 맞았나, 틀렸다면 왜 :

## async_fifo (4.5절)

### Q4. 포인터를 왜 ADDR_W + 1비트로 두나. 그 한 비트가 없으면 full과 empty를 왜 구별할 수 없나

- 측정 전 답 :
- 측정 결과 : 근거 `tb/tb_async_fifo.sv`의 full·empty 시험, `formal/async_fifo/README.md`
- 맞았나, 틀렸다면 왜 :

### Q5. full은 동기화된 읽기 그레이 포인터의 어느 비트를 어떻게 비교해서 정하나. 이진 포인터처럼 "최상위 비트만 다르다"로 비교하면 왜 안 되나

- 측정 전 답 :
- 측정 결과 : 근거 결함 사본 MV7, `formal/async_fifo/README.md`
- 맞았나, 틀렸다면 왜 :

### Q6. 왜 이진 포인터가 아니라 그레이 포인터를 넘기나. 변환식을 잘못 쓰면 무엇이 깨지나

- 측정 전 답 :
- 측정 결과 : 근거 결함 사본 MV8, `formal/async_fifo/README.md`
- 맞았나, 틀렸다면 왜 :

### Q7. 한쪽 도메인만 리셋하면 무엇이 틀어지나

- 측정 전 답 :
- 측정 결과 : 근거 `tb/tb_async_fifo.sv`의 재리셋 시험, `tb/README.md`
- 맞았나, 틀렸다면 왜 :

### Q8. 깊이를 8에서 4나 16으로 바꾸면 면적, 처리량, 형식 검증 시간이 어떻게 바뀌나

- 측정 전 답 :
- 측정 결과 : 근거 `flow/flow02/run_flow02.py`의 `fpga_async_fifo`, `flow/asic/run_asic.py`의 `async_fifo` 실행, `formal/async_fifo/async_fifo_prove.sby`
- 맞았나, 틀렸다면 왜 :
