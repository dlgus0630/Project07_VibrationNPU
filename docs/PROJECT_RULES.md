# 프로젝트 원칙

v1(`fourier/`, `common/`, `ip/`, `vivado/`, `tools/`)과 v2(`v2/`)에 모두 적용한다. 둘이 다른 번호는 그 번호에 적는다.

1. FFT/NPU는 설명 가능한 소형 구조를 유지하고, 실제 데이터·run 분리 검증·안전 통합의 깊이를 기능 수보다 우선한다.
2. 개발 순서는 PC 학습, MATLAB Golden, Simulink, RTL simulation, synthesis,
   implementation, 보드 검증 순서로 유지한다.
3. Behavioral simulation이 실패한 상태에서는 synthesis로 넘어가지 않는다.
4. FPGA에서는 training을 수행하지 않고 inference만 구현한다.
5. 모델은 `4 -> 4 ReLU -> 2` 소형 MLP와 INT8 정수 연산을 유지한다. (v1만 적용. v2의 모델 범위는 v2 문서를 따른다.)
6. NPU의 MAC, PE, accumulator, activation, requantization, controller는 직접 작성한 RTL이다.
7. ARM은 센서 설정·데이터 이동·정책·로그를 담당하고, PL은 FFT/NPU와 hard real-time 제어를 담당한다.
8. AXI와 BRAM은 PS-PL 연결에 사용하며 DMA와 cache coherence는 범위에 넣지 않는다.
9. 합성되는 설계와 모든 시험 코드는 SystemVerilog로 작성한다(2026-12-07 사용자 결정). 기준은 한 프로젝트 안에서 설계 언어를 하나로 두고, 그 언어를 프로젝트가 겨냥하는 분야인 반도체 RTL 설계의 관행으로 정하는 것이다. HDL Coder는 계속 사용하지 않는다.
   - 예외는 남이 만든 IP(Xilinx IP 등)뿐이며, 원래 언어 그대로 연결한다.
   - 보드 검증된 Verilog 코드는 `reference/verilog_2026-09/`로 옮겨 비교 기준으로만 남긴다. 합성하지 않는다.
   - Vivado 블록 디자인 때문에 Verilog 래퍼가 필요하면 스크립트로 생성한다. 생성된 래퍼는 손으로 쓴 설계 코드로 보지 않는다.
   - v1은 2026-12에 VHDL 설계(`fourier/vhdl`)를 동작 기준으로 고정했다. SystemVerilog 이전은 Verilog 참조 15개 모듈 중 10개에서 멈췄다([`fourier/rtl/README.md`](../fourier/rtl/README.md)).
10. bit width, signedness, saturation, truncation, shift를 변경하기 전에 `DESIGN.md`를 갱신한다.
11. MATLAB 중간값, C 기준 모델, RTL testbench 결과를 자동 비교한다.
12. 실제로 실행하거나 측정하지 않은 결과를 PASS 또는 실측값으로 기록하지 않는다.
13. 합성 데이터 정확도를 실제 설비 고장 진단 정확도로 표현하지 않는다.
14. 실측 학습 데이터는 인접 window가 아니라 독립 acquisition run 기준으로 train/validation을 나눈다.
15. 커밋 작성자는 `dlgus0630` 한 명으로 유지하고 공동 작성자 메타데이터를 추가하지 않는다.
16. 통합 시 모터 제어 주기와 안전 정지는 PL이 소유하며, 이상 판정은 연속 frame 조건과 latched fault를 거쳐 적용한다.

## 규칙 변경 이력

- 2026-12-07 이전 9번 : 직접 작성하는 HDL은 Verilog-2001 `.v`만 사용한다. SystemVerilog 문법과 HDL Coder는 사용하지 않는다. (2026-11 VHDL 이전 때에도 이 문장은 갱신되지 않았다.)
- 2026-12-07 2번 : 개발 순서의 "Verilog simulation"을 언어와 무관한 "RTL simulation"으로 바꿨다.
- 2026-12-19 5번·9번 : v1 고정과 v2 적용 범위를 반영했다(정리 지시서 C4).
