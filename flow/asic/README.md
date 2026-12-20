# v2 ASIC 흐름 (0-2)

상태 : 설치 완료 (2026-12-13). ORFS 기본 예제 `sky130hd/gcd`가 GDS까지 끝났고, 지표가 ORFS 공식 기준값 안에 들었다.

## 1. 선택

| 항목 | 선택 | 까닭 |
|---|---|---|
| 흐름 | OpenROAD-flow-scripts(ORFS) + SKY130 HD | 0-2 계획의 추천 흐름. 막히면 OpenLane 2로 바꾼다 |
| 설치 방식 | 사전 빌드 OpenROAD를 사용자 폴더에 풀기, sudo·Docker 없음 | 이 PC에는 Docker가 없다. 시스템 패키지를 바꾸지 않는다 |
| SV 앞단 | OSS CAD Suite의 Yosys + slang | ORFS 문서가 Yosys 0.58 이상과 `slang_version` 확인을 요구한다. 0-1 결정 C와 같다 |
| GDS·DRC·LVS | KLayout 앱 0.30.7 | 고른 ORFS 커밋은 GDS 병합에 KLayout 앱(`KLAYOUT_CMD`)을 쓴다. 최신 ORFS 문서의 "Python 모듈" 안내는 그 뒤 바뀐 것이다 |
| ORFS 커밋 | `16b0cb56055c630ea08b8a93913f0b5410398352` (2026-05-13) | 사전 빌드 OpenROAD(2026-05-12 커밋)와 맞춘다. 아래 2절 |

## 2. 설치한 것

경로의 `<도구 폴더>`는 저장소 밖 사용자 도구 폴더다. 실제 위치는 그 폴더의 설치 기록에 있다.

### OpenROAD

| 항목 | 값 |
|---|---|
| 배포처 | Precision Innovations의 OpenROAD VaultLink (ORFS 문서의 사전 빌드 안내) |
| 버전 | `26Q2-1164-g08f67ee5ec` (배포처의 최신, 2026-05-14 게시) |
| 파일 | `openroad_26Q2-1164-g08f67ee5ec_amd64-ubuntu-24.04.deb` (63,800,256 B) |
| MD5 | 배포처 목록의 값 `+1hKUJeH+uFmJ24UjnUk3g==`(base64)과 일치 |
| SHA-256 | `f3f1eeaa18f327503f72cc45dcef5b1514ec2e89726ec53b4553bf4f951168a3` (받은 파일에서 계산) |
| 푼 위치 | `<도구 폴더>/openroad-26Q2-1164/root` (`dpkg-deb -x`, 설치 스크립트는 실행하지 않음) |

패키지가 요구하는 시스템 라이브러리 가운데 Qt5(Core, Gui, Widgets, Charts, DBus)와 tclreadline이 이 PC에 없다. Ubuntu 24.04 저장소에서 `apt-get download`로 받아 `<도구 폴더>/openroad-26Q2-1164/deps`에 풀었다. 나머지(libtcl8.6, libyaml-cpp0.8, libpython3.12 등)는 시스템에 있다.

| 파일 | SHA-256 |
|---|---|
| `libqt5core5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `8fb5c6a51ae436fefc41e0c9ad7a363ba8ab6b35db727eff5a469de2ee9f52bc` |
| `libqt5gui5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `e2c8a969c3566bdad2b692c611ec0e6bbeaeed88db55e71bbd4f61a414b89252` |
| `libqt5widgets5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `bdcb4395194d5062fcbda9ba70ae6d4deef75671d70140543d58ef34728dff53` |
| `libqt5charts5_5.15.13-1_amd64.deb` | `ecbe66ccf9ad309f0874c12c0cb15a888b4de61933ea175543753a03b5209fd5` |
| `libqt5dbus5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `c40a1469d41339bb8888f35d7dc6327d4bdd634b69974eaaaabe1b03f8924344` |
| `tcl-tclreadline_2.3.8-2build2_amd64.deb` | `7f61dca1a7f55c445babfd2c718ff5359de8a61288125089c1c8a9e788c11f00` |

실행 파일의 RUNPATH는 `/opt/or-tools/lib`로 고정돼 있다. 그래서 `<도구 폴더>/openroad-26Q2-1164/bin/openroad`와 `bin/sta` 감싸개 스크립트가 `LD_LIBRARY_PATH`에 푼 위치의 `opt/or-tools/lib`와 `deps/usr/lib/x86_64-linux-gnu`를 넣고 실행한다. GUI 없이 쓰도록 `QT_QPA_PLATFORM=offscreen`을 기본으로 둔다.

실행 확인 (2026-12-13) :

| 명령 | 출력 |
|---|---|
| `openroad -version` | `26Q2-1164-g08f67ee5ec` |
| `openroad -no_init -no_splash -exit t.tcl` (`puts "tcl ok [info patchlevel]"`) | `tcl ok 8.6.14` |
| `sta -version` | `3.1.0` |

### ORFS

- `git clone --depth 1` 뒤 `git fetch --shallow-since=2026-04-20`로 이력을 받아, `tools/OpenROAD` 서브모듈 고정점을 커밋마다 비교했다. 서브모듈은 받지 않는다(OpenROAD·Yosys를 빌드하지 않음).
- 최신 master(`26f18dd`, 2026-12-12)는 OpenROAD `93e80ff`를 고정한다. 사전 빌드판 `08f67ee5ec`(2026-05-12)보다 7개월 뒤라 그대로 쓰지 않는다.
- `08f67ee5ec`를 조상으로 갖는 첫 고정점은 OpenROAD `3958383`(41커밋 뒤)이고, 그것을 고정한 ORFS 커밋이 `16b0cb5`다. 바로 앞 고정점 `570a36c`는 `08f67ee5ec`와 갈라진 가지에 있다.
- 크기 약 1.6 GB (`<도구 폴더>/OpenROAD-flow-scripts`).

### KLayout

| 항목 | 값 |
|---|---|
| 파일 | `klayout_0.30.7-1_amd64.deb` (Ubuntu-24, 65,627,854 B). 고른 ORFS 커밋의 설치 스크립트가 요구하는 버전 |
| MD5 | `145adaa044101bb41179aa63ec6d7f86` (klayout.de 목록과 일치) |
| SHA-256 | `5d4f9dc7d8a56f074e58c4c7247979a3674e9a8a5703b1be8c26c32179c5f10e` |
| 의존 | Qt5 모듈 10개, libgit2 1.7, libruby 3.2, libhttp-parser 2.9, libssh2를 `apt-get download`로 받아 `<도구 폴더>/klayout-0.30.7/deps`에 풀었다 |
| 실행 | `bin/klayout` 감싸개(`LD_LIBRARY_PATH`, `RUBYLIB`, `QT_PLUGIN_PATH`, offscreen). `klayout -v` = `KLayout 0.30.7`, Python 매크로 실행 확인 |

OpenROAD 감싸개에도 `QT_PLUGIN_PATH`를 넣었다. 빠지면 마지막 보고서 단계(그림 저장)가 `GUI-0077 no Qt platform plugin`으로 멈춘다(2026-12-13 첫 실행).

## 3. 기본 예제 확인 (sky130hd/gcd, 2026-12-13)

실행 : `flow/`에서 `OPENROAD_EXE`, `OPENSTA_EXE`, `YOSYS_EXE`(OSS CAD Suite), `KLAYOUT_CMD`를 지정하고 `make DESIGN_CONFIG=./designs/sky130hd/gcd/config.mk`. 첫 실행은 위 Qt 문제로 마지막 단계에서 멈췄고, 고친 뒤 이어서 끝났다. 앞단은 기본 `read_verilog`라 slang 경로는 이 예제로 확인되지 않는다.

| 지표 | 결과 | ORFS 기준 (`rules-base.json`) |
|---|---|---|
| 최종 WNS (클럭 1.1 ns) | −1.78 ns | ≥ −1.86 |
| 최종 TNS | −74.93 ns | ≥ −79.8 |
| 상세 배선 DRC 오류 | 0 | ≤ 0 |
| 면적 | 5,116 µm² | ≤ 5,797 |
| 전력 | 8.76 mW | — |
| 단계 시간 합계 / 최대 메모리 | 119 s / 839 MB | — |
| GDS | `6_final.gds` 951,124 B | — |

음수 WNS는 이 예제가 일부러 빡빡한 클럭(1.1 ns)을 쓰기 때문이고, ORFS 기준도 음수다. 이 표는 "설치한 도구 조합이 ORFS의 기대 결과를 재현한다"는 확인이다.

## 4. slang 앞단 확인 (0-1 R15 사례, 2026-12-13)

저장소 밖 설계 설정으로 `flow/sv_matrix/cases/r15_signed_mac.sv`(signed 8 × 8 곱, 26비트 누산, 파이프라인 없음)를 넣었다. `SYNTH_HDL_FRONTEND = slang`, `SLANG_PLUGIN_PATH = <OSS CAD Suite>/share/yosys/plugins/slang.so`, `CORE_UTILIZATION = 40`, SDC는 10 ns 클럭과 입출력 지연 2 ns.

| 지표 | 결과 |
|---|---|
| 앞단 | 합성 로그 `3. Executing SLANG frontend.` |
| 합성 면적 (Yosys) | 4,754.56 µm² |
| 최종 면적 | 5,507 µm², 이용률 48 % |
| 최종 WNS·TNS (10 ns) | 0, 0 (최악 여유 +1.63 ns) |
| 최소 주기 | 8.37 ns (119.46 MHz) |
| 상세 배선 | 위반 182 → 0, 반복 끝에 해소. 단계 시간 535 s (전체 562 s 가운데) |
| GDS | `6_final.gds` |

- 다이는 111.025 × 111.025 µm(이용률 40 %로 정한 면적, 코어 11,516 µm²)이고 신호 핀은 72개다(DEF `PINS 74`에서 전원 2개를 뺌). 둘레 444 µm에 핀 72개면 핀 하나에 약 6.2 µm라, 핀이 몰려서 상세 배선이 오래 걸렸다고 단정할 수 없다. 2026-12-14에 로그를 다시 보았다. 전역 배선의 자원 초과는 0이었다. 상세 배선 3회째부터 남은 위반 14 ~ 17건은 저장된 중간 보고서(`5_route_drc.rpt-5` ~ `-25`)에서 모두 같은 종류였다. 오른쪽 변의 출력 핀 7개와 VDD 형상 사이의 met3 간격 위반이다. 535 s 가운데 434 s가 이 위반을 붙잡은 stubborn tiles 반복 7회에 들었다. 핀 수나 이용률이 원인이라는 근거는 없고, 오른쪽 변 핀 자리와 전원 형상의 간격이 원인으로 보인다 [판단]. 오른쪽 변을 비우고 다시 돌리는 대조 실험은 하지 않았다. (처음 기록의 "핀 60개, 핀 주변이 붐빔"은 핀 수를 잘못 센 것이라 고쳤다.)
- 최소 주기 8.37 ns에는 입력 지연 2 ns가 들어 있다. 입력 포트 → 곱셈 → 덧셈 → 누산 레지스터 경로다.

## 5. DRC·LVS 확인 (sky130hd/gcd, 2026-12-13)

| 검사 | 방법 | 결과 |
|---|---|---|
| DRC | `make … drc` (KLayout, `platforms/sky130hd/drc/sky130hd.lydrc`) | `6_drc_count.rpt` = 0 |
| LVS (그대로) | `make … lvs` | 실패 : `Can't find a value for a R, C or L device in … 6_final_concat.cdl, line 5721`. sky130hd CDL의 `conb_1`에 값 없는 저항 `rI12 VGND LO short`가 있다 |
| LVS (고친 규칙) | 아래 로컬 보정 | `INFO : Congratulations! Netlists match.` |

로컬 보정 : ORFS가 2026-09-05 커밋 `5eebdc0d`("Updates to fix sky130hd LVS issues")에서 이 문제를 고쳤다. 고른 커밋 `16b0cb5`의 작업 사본은 고치지 않고, 그 커밋의 두 파일만 `git show`로 꺼내 `<도구 폴더>/orfs-local-patches/sky130hd-lvs-5eebdc0d/`에 두었다.

| 파일 | SHA-256 | 바뀐 점 |
|---|---|---|
| `sky130hd.cdl` | `7fe13f045cdab9574e977a7c7cb02c3a4fb3f1db39cbd6ff11047fc8e0542107` | `conb_1`의 `short` 저항을 `0`으로 |
| `sky130hd.lylvs` | `d2d231d7cd00a8261d6653c5f3757badefb1dc0aba29441d8406272e75cd8b90` | 0옴 tie 저항을 net 합치기로 바꾸고, 최상위 셀의 VNB·VSS를 합친다(`$top_cell` 사용) |

실행 순서 :
1. `make DESIGN_CONFIG=… CDL_FILE=<보정 폴더>/sky130hd.cdl objects/<플랫폼>/<설계>/base/6_final_concat.cdl` (결합 CDL을 다시 만든다)
2. `klayout -b -rd in_gds=<6_final.gds> -rd cdl_file=<6_final_concat.cdl> -rd top_cell=<DESIGN_NAME> -rd report_file=<6_lvs.lvsdb> -r <보정 폴더>/sky130hd.lylvs`

`top_cell`은 고친 커밋의 Makefile이 넘기는 값이라, 고른 커밋의 `make lvs`로는 줄 수 없어 KLayout을 직접 부른다.

## 6. 게이트 수준 시뮬레이션 (2026-12-13)

ORFS 사본의 `platforms/sky130hd`에는 셀 Verilog 모델이 없어 따로 받았다. 기능 확인용이며 지연은 넣지 않는다.

### 셀 모델

| 항목 | 값 |
|---|---|
| 판 | open_pdks `354ca965b3ea7bc881dc849e27f00d1e1d7a2376`(2026-12-11) 빌드의 `sky130_fd_sc_hd` |
| 파일 | ciel-releases 자산 `sky130_fd_sc_hd.tar.zst` (127,123,452 B). 관리 도구(Ciel)는 설치하지 않고 압축본만 받았다 |
| SHA-256 | `8c89f2b1a6c0ea473461c830c5b5b1a0ec689917d991d9ab55e27fbc11c56858` (릴리스 페이지 digest와 일치) |
| 꺼낸 것 | `sky130A/libs.ref/sky130_fd_sc_hd/verilog/`의 `primitives.v`(UDP 묶음)와 `sky130_fd_sc_hd.v`(셀 통합본)만 `<도구 폴더>/sky130_fd_sc_hd-354ca965/verilog/`에 둔다. 두 파일 머리에 Apache-2.0 고지 |
| xsim용 사본 | `verilog_xsim/` : 두 파일에서 `` `default_nettype none `` 줄만 `` `default_nettype wire ``로 바꿨다(23줄, 2,194줄, 다른 줄 변경 없음). 원본 그대로는 xvlog가 UDP 포트 선언을 `VRFC 10-1103`·`10-3594`·`10-9035` 오류로 거부한다 |

ORFS의 Liberty와 같은 판이라는 확인은 없다. 셀 기능은 판 사이에 바뀌지 않는다고 보고 쓴다 [판단].

### 실행 방법 (xsim)

```
xvlog -d FUNCTIONAL -d "UNIT_DELAY=#0" <모델>/primitives.v <모델>/sky130_fd_sc_hd.v <넷리스트>.v
xvlog -sv <TB>.sv
xelab -debug off <TB 최상위> -s sim
xsim sim -R
```

- `<모델>` = `<도구 폴더>/sky130_fd_sc_hd-354ca965/verilog_xsim`, `<넷리스트>` = ORFS `results/<플랫폼>/<설계>/base/`의 `6_final.v`(배선 뒤) 또는 `1_2_yosys.v`(합성 뒤).
- 매크로는 모델과 넷리스트를 읽는 첫 xvlog에만 준다. `FUNCTIONAL`은 기능 모델을 고르고, `UNIT_DELAY=#0`은 플립플롭 UDP에 지연을 넣지 않는다. `USE_POWER_PINS`는 정의하지 않는다(ORFS `6_final.v`에 전원 핀이 없다).
- TB는 RTL용을 그대로 쓴다. 넷리스트는 파라미터가 없으므로 TB가 파라미터 없이 이름 연결로 DUT를 부를 때만 바로 쓸 수 있다. 포트 순서는 넷리스트마다 달라도 이름 연결이라 상관없다.
- 지연이 0이라 같은 시각 안의 순서 문제가 생길 수 있다. 입력을 하강 에지에서 바꾸고 출력을 하강 에지에서 읽는 TB 형식이면 피한다.

### 확인 결과 (R15 사례)

4절의 `r15_signed_mac` 결과에 기존 `flow/sv_matrix/tb/tb_r15_signed_mac.sv`를 붙였다.

| 넷리스트 | 결과 |
|---|---|
| `6_final.v` (배선 뒤) | `TEST PASS tb_r15_signed_mac TC1-TC8`. xelab 경고 1건은 부하용 클럭 버퍼(`clkload0`)의 출력 `X` 미연결 |
| `1_2_yosys.v` (합성 뒤) | `TEST PASS tb_r15_signed_mac TC1-TC8`, 경고 0 |
| 대조 : `6_final.v` 사본에서 `a_in[0]`·`a_in[7]` 입력 버퍼 연결을 맞바꿈 | `TEST FAIL … errors 7` (TC2 : 3이 −126이 되어 acc_out 630) |

- 처음 대조로 `a_in[0]`·`a_in[1]`을 맞바꿨을 때는 PASS였다. 이 TB의 `a_in` 값(3, −128, 127, −1)은 모두 0번과 1번 비트가 같아 그 바꿈을 구별하지 못한다. 매트릭스 TB의 한계다. 같은 방법으로 `tb/tb_mac_pipe.sv`를 보니 a·b 모두 3·4번, 5·6번 비트가 늘 같아 TC10(85 · 85, 85 · -86)을 더했다. `tb_async_fifo.sv`의 쓰기 데이터는 모든 비트 쌍이 구별된다.

## 7. mac_pipe·async_fifo 설정 (2026-12-14)

상태 : 준비. 작업자 RTL이 없어 실제 결과는 없다. 확인용 구현으로 흐름이 끝까지 도는지와 판정이 갈리는지만 확인했다. 확인용 구현의 측정값은 적지 않는다(0-2 설계 문서 6절 예측).

### 7.1 파일

| 파일 | 내용 |
|---|---|
| `mac_pipe/config.mk` | 설계 `mac_pipe`, RTL `rtl/core/mac_pipe.sv`, `MUL_STAGES ?= 1`, 결과 폴더 `ms<n>` |
| `constraints/asic/mac_pipe.sdc` | 클럭 `clk` 10 ns, 입출력 지연 2.0 ns |
| `async_fifo/config.mk` | 설계 `async_fifo`, RTL `rtl/common/sync_2ff.sv`·`async_fifo.sv`, parameter 기본값 |
| `constraints/asic/async_fifo.sdc` | 클럭 `wr_clk` 10 ns, `rd_clk` 8 ns, 비동기 클럭 묶음, 두 클럭 사이 `set_max_delay`, 입출력 지연 |
| `run_asic.py` | 실행기. 흐름 → DRC → LVS → STA 점검을 돌리고 PASS·FAIL·ERROR를 정한다 |
| `selftest_run_asic.py` | 실행기 판정 자체 시험. 가짜 STA 점검 출력·지표 JSON·DRC 보고서를 판정 함수에 넣는다(도구를 부르지 않는다, 7.4절) |

### 7.2 부르는 법

저장소 루트에서 부른다. 도구는 PATH에 없어도 된다(실행기 머리의 상수가 `~/tools` 아래 전체 경로다).

```
python3 flow/asic/run_asic.py --design mac_pipe --mul-stages 1
python3 flow/asic/run_asic.py --design mac_pipe --mul-stages 2
python3 flow/asic/run_asic.py --design mac_pipe --mul-stages 3
python3 flow/asic/run_asic.py --design async_fifo
```

- 실행마다 새 폴더 `build/asic/run_<임의>/`(Git 제외)를 만들고 ORFS의 `WORK_HOME`으로 넘긴다. ORFS의 `logs/`, `objects/`, `reports/`, `results/`가 그 아래 `sky130hd/<설계>/<FLOW_VARIANT>/`에 생긴다. ORFS 작업 사본에는 쓰지 않는다.
- 실행 폴더가 따로라 여러 실행을 함께 돌려도 겹치지 않는다. ORFS는 단계마다 코어를 모두 쓴다(환경 변수 `NUM_CORES`로 줄인다).
- 도구 파일(OpenROAD, OpenSTA, Yosys, slang 플러그인, KLayout, ORFS `Makefile`, LVS 보정 두 파일)이나 `make`가 없으면 돌리지 않고 종료 코드 2로 끝난다.
- 실행기 없이 ORFS를 직접 부를 때는 `DESIGN_CONFIG`에 절대 경로를 준다. `config.mk`가 자기 위치에서 저장소 루트를 구하기 때문이다.

```
make -C <도구 폴더>/OpenROAD-flow-scripts/flow DESIGN_CONFIG=$PWD/flow/asic/mac_pipe/config.mk MUL_STAGES=2 \
     WORK_HOME=<작업 폴더> OPENROAD_EXE=… OPENSTA_EXE=… YOSYS_EXE=… KLAYOUT_CMD=… SLANG_PLUGIN_PATH=…
```

단계와 로그 (실행 폴더 기준) :

| 단계 | 명령 | 로그 |
|---|---|---|
| 흐름 | `make` (기본 목표 `all` : 합성 → 평면 배치 → 배치 → CTS → 배선 → GDS) | `flow.log` |
| DRC | `make … drc` | `drc.log` |
| LVS 1 | `make … CDL_FILE=<보정 폴더>/sky130hd.cdl <objects>/6_final_concat.cdl` (5절 1번) | `lvs_cdl.log` |
| LVS 2 | `klayout -b … -rd top_cell=<설계> … -r <보정 폴더>/sky130hd.lylvs` (5절 2번) | `lvs.log` |
| STA 점검 | 실행 폴더에 `sta_check.tcl`을 쓰고 `make … run RUN_SCRIPT=…`. ORFS `final_report.tcl`처럼 `6_final.odb`·`6_final.sdc`를 읽고 `6_final.spef`를 붙인다. `check_setup`, 최소 주기, 같은 클럭 hold, async_fifo는 두 클럭 사이 경로와 동기화기 hold 경로를 본다 | `sta_check.log` |

도구 한 번의 벽시계 제한(초)은 실행기 머리의 상수다. 넘으면 프로세스 묶음을 끝내고 실행은 ERROR다.

| 상수 | 값 | 대상 |
|---|---|---|
| `FLOW_S` | 3600 | 흐름 `make` |
| `DRC_S` | 900 | `make drc` |
| `LVS_CDL_S` | 600 | 결합 CDL `make` |
| `LVS_S` | 900 | KLayout LVS |
| `STA_S` | 600 | `make run` (STA 점검) |

출력 파일 :

| 파일 | 내용 |
|---|---|
| `results.json` | 설계, MUL_STAGES, FLOW_VARIANT, status, reason, `git`(HEAD와 `rtl`·`flow/asic`·`constraints/asic` 아래 커밋되지 않은 변경), `sources`(시작할 때 잰 입력 파일 sha256), `sources_changed`(끝날 때 다시 재서 달라진 파일, 없으면 빈 목록), `tools`, `steps`(단계마다 종료 코드·걸린 초), `criteria`(기준마다 PASS·FAIL과 내용), `measurements` |
| `summary.md` | 상태, 단계 표, 기준 표, 측정 기록 표 |

종료 코드는 PASS면 0, 아니면 1, 도구가 없으면 2다.

### 7.3 결정

| 항목 | 선택 | 까닭 |
|---|---|---|
| 플랫폼·SV 앞단 | sky130hd, `SYNTH_HDL_FRONTEND = slang` | 1절 선택, 4절 R15 확인과 같은 조합 |
| 저장소 루트 | `config.mk`가 `$(lastword $(MAKEFILE_LIST))`로 자기 위치를 구하고 세 단계 위를 루트로 쓴다(`:=`) | 저장소 위치를 적지 않는다. ORFS의 하위 make도 같은 `DESIGN_CONFIG`를 다시 include하므로 같은 값이 나온다(확인 : 7.6절) |
| 도구 위치 | `config.mk`에 적지 않고 실행기가 make 인수로 넘긴다 (`OPENROAD_EXE`, `OPENSTA_EXE`, `YOSYS_EXE`, `KLAYOUT_CMD`, `SLANG_PLUGIN_PATH`) | 설정 파일이 이 PC의 설치 위치에 묶이지 않는다 |
| MUL_STAGES | `MUL_STAGES ?= 1`, `VERILOG_TOP_PARAMS = MUL_STAGES $(MUL_STAGES)` | ORFS가 이 값을 slang `-G MUL_STAGES=<n>`으로 넘긴다(`scripts/synth_preamble.tcl`) |
| 결과 폴더 | `FLOW_VARIANT = ms$(MUL_STAGES)` (async_fifo는 기본값 `base`) | flow02 작업 이름(`ms1` ~ `ms3`)과 같다. 같은 `WORK_HOME`에서도 단수끼리 겹치지 않는다 |
| async_fifo parameter | 넘기지 않는다 (RTL 기본값 DATA_W 8, ADDR_W 3) | FPGA 흐름(generic 없음), TB 기본값과 같다. 배선 뒤 넷리스트에 TB를 그대로 붙일 수 있다 |
| 다이 크기 | `CORE_UTILIZATION = 40`, 나머지(`PLACE_DENSITY` 등)는 sky130hd 기본값 | R15와 같은 값 |
| 코어 여백 | `CORE_MARGIN = 2` (기본 1.0 µm) | 기본값으로 돌린 async_fifo 확인용 구현이 KLayout DRC `m3.2`(met3 간격 0.3 µm) 8건으로 불합격했다. 코어 왼쪽 아래를 사이트 격자에 맞추면서 오른쪽 여백이 1 µm보다 좁아지고, 오른쪽 변의 met3 핀(다이 끝에서 안쪽으로 0.8 µm)과 코어 끝 전원 비아의 met3 보강 형상(PDN이 만드는 `DRCFILL`) 사이가 0.3 µm보다 가까워진다. 핀과 전원 형상이 모두 고정이라 상세 배선 DRC에는 나오지 않는다. 여백 2 µm는 ORFS sky130hd 예제 `aes`·`chameleon`과 같은 값이다. 핀 배치는 바꾸지 않았다 [판단] |
| `ABC_CLOCK_PERIOD_IN_PS` | mac_pipe 10000, async_fifo 8000 (빠른 클럭 `rd_clk`) | 비워 두면 `scripts/variables.mk`(217 ~ 222줄)가 SDC의 첫 `-period` 값(ns)을 단위 바꿈 없이 가져가 Yosys abc `-D`(ps)에 넣는다. R15는 `-D 10.0`이었다. 이 커밋의 `abc_speed.script`에는 `{D}`가 없어 사상 결과는 바뀌지 않고 단위만 맞춘다 |
| 핀 배치 | ORFS 기본(`place_pins`) | 4절의 오른쪽 변 핀 대조 실험은 따로 한다(7.7절) |
| mac_pipe 클럭 | `clk` 10 ns | FPGA `mac_pipe.xdc`와 같다 |
| mac_pipe 입출력 지연 | 클럭 포트를 뺀 모든 입력(`rst` 포함)과 모든 출력에 2.0 ns (주기의 20 %) | R15와 같다. 지연이 없으면 포트 경로가 제약 없음으로 남는다(기준 5). FPGA 흐름은 out of context라 주지 않는다 |
| async_fifo 클럭 | `wr_clk` 10 ns, `rd_clk` 8 ns | FPGA `async_fifo.xdc`와 같다 |
| 두 클럭 묶음 | `set_clock_groups -asynchronous -allow_paths` | 0-2 설계 문서 4.3절(ASIC은 두 클럭을 비동기 묶음으로 선언). `-allow_paths`가 없으면 OpenSTA 3.1.0은 뒤의 `set_max_delay`가 있어도 두 클럭 사이 레지스터 경로(그레이 포인터 → 동기화기 첫 단)를 두 방향 모두 보고하지 않는다. 메모리 → `rd_data` 출력 포트 경로만 남는다(7.6절 음성 확인) |
| 두 클럭 사이 한도 | `set_max_delay -ignore_clock_latency`, wr_clk → rd_clk 10.0 ns, rd_clk → wr_clk 8.0 ns | 보내는 클럭의 주기 (FPGA `async_fifo.xdc`, Vivado XPM_CDC_GRAY와 같은 규칙). `-datapath_only`는 OpenSTA 3.1.0이 받지 않는다(Error 563). ORFS 예제 `designs/asap7/mock-cpu`(두 클럭 FIFO)와 같은 방식 |
| 두 클럭 사이 hold | 두 방향 `set_false_path -hold` | `-allow_paths`면 hold 검사가 남는다. 무관한 두 클럭 사이 hold는 뜻이 없다. mock-cpu와 같다 |
| 메모리 → `rd_data` | false path로 빼지 않는다. 쓰기 클럭으로 저장한 메모리에서 `rd_data` 출력까지 wr_clk → rd_clk 한도 10 ns 아래에 둔다 | [판단] 한도가 유한한 쪽이 보수적이다. mock-cpu는 읽기 데이터 포트 전체를 false path로 뺀다 |
| async_fifo 입출력 지연 | 자기 클럭 주기의 20 % : `wr_rst`·`wr_en`·`wr_data` 입력과 `wr_full` 출력 2.0 ns(wr_clk), `rd_rst`·`rd_en` 입력과 `rd_empty`·`rd_data` 출력 1.6 ns(rd_clk) | mac_pipe와 같은 비율 |

### 7.4 판정 (`run_asic.py`)

| 상태 | 뜻 |
|---|---|
| PASS | 아래 기준을 모두 채움 |
| FAIL | 끝까지 돌았지만 기준을 못 채움. 못 채운 기준을 모두 사유에 적는다 |
| ERROR | 끝까지 돌지 못했거나 판정에 필요한 값을 읽지 못함 : 소스 없음(`source missing: <경로>`), make·KLayout의 종료 코드가 0이 아님, 시간 초과, 결과 파일 없음(`6_final.gds`·`.v`·`.odb`·`.sdc`·`.spef`, 기준이 읽는 로그·보고서), LVS 결과 줄 없음, STA 점검의 끝 줄이나 `same_clock_hold` 구역(async_fifo는 `sync_hold` 구역도) 없음, 아래 기준 6 ~ 8의 ERROR 경우, 실행 중에 입력 파일이 바뀜(끝날 때 해시를 다시 재서 시작할 때와 다르면 `sources changed during the run (<파일>); was <원래 상태> : <원래 사유>`). ERROR인 기준이 하나라도 있으면 FAIL인 기준이 함께 있어도 실행은 ERROR이고, 사유에는 ERROR인 기준만 적는다 |

| 번호 | 기준 | 보는 곳 |
|---|---|---|
| 1 | SV 앞단이 slang | `1_1_yosys_canonicalize.log`에 `Executing SLANG frontend.` |
| 2 | 합성 경고 0 (0-2 설계 문서 1절) | `1_1_yosys_canonicalize.log`(slang이 RTL을 읽는 단계)와 `1_2_yosys.log`(합성)에 `Warning:`이 든 줄이 없다. slang 진단은 `<파일>:<줄>: Warning: …`, Yosys 경고는 `Warning: …` 모양이다 |
| 3 | SDC를 경고·오류 없이 받아들임 | `1_synth.log`(사용자 SDC의 사본을 처음 `read_sdc`로 읽는 단계, `scripts/synth_odb.tcl`)에 `[WARNING`, `[ERROR`, `Warning:`, `Error:`가 든 줄이 없다 |
| 4 | DRC·LVS | 상세 배선 `5_route_drc.rpt`의 위반 0, KLayout `6_drc_count.rpt` = 0, LVS `Netlists match.`. 상세 배선 보고서의 `violation type:` 줄은 앞에 공백이 있어도 센다(우리 OpenROAD 판은 열 0에 찍지만 ORFS `util/viewDrc.py`도 `" *violation type:"`로 앞 공백을 허용한다) |
| 5 | 제약 없는 타이밍 없음 | STA 점검의 `check_setup -verbose`가 경고를 내지 않는다(제약 없는 끝점, 입출력 지연 없음, 클럭 없음, 여러 클럭, 루프, 생성 클럭). `Warning:` 줄은 앞에 공백이 있어도 센다 |
| 6 | async_fifo 두 클럭 사이 | STA 점검이 `find_timing_paths -from <클럭> -to <클럭>`으로 끝점마다 경로 하나를 모은다. 방향마다(wr_clk → rd_clk, rd_clk → wr_clk) 끝점이 레지스터인 `set_max_delay` 경로가 있고, `set_max_delay`가 아닌 setup 경로가 없으며, `set_max_delay` 경로 전체의 최악 여유 ≥ 0. 두 방향 모두 hold 쪽 끝점 0(`set_false_path -hold`가 걸렸는지를 보는 것이고, hold 위반 여부는 기준 7·8이 본다). 출력 포트 끝점(메모리 → `rd_data`)은 `-allow_paths`가 없어도 남으므로 레지스터 끝점으로 판정한다. 방향별 끝점 수(레지스터, 포트)와 최악 여유는 측정 기록에 적는다. ERROR : 같은 `RESULT cross_max`·`cross_min` 줄이 두 번 이상 나옴, 최악 여유를 유한한 숫자로 읽지 못함(아래 여유 읽기 규칙). 사유에 방향과 읽지 못한 글을 적는다 |
| 7 | 같은 클럭 hold (mac_pipe `clk`, async_fifo `wr_clk`·`rd_clk` 각각) | STA 점검이 클럭마다 `find_timing_paths -from <클럭> -to <같은 클럭> -path_delay min`으로 끝점마다 경로 하나를 모으고, 시작점이나 끝점이 최상위 포트인 경로(입출력 지연을 가정한 경로)는 뺀다. 남은 레지스터 사이 경로의 최악 여유 < 0 ns이거나 위반 끝점이 있으면 FAIL. 음의 허용 오차는 두지 않는다(0 ns는 통과). ERROR : 줄이 없음, 같은 줄이 두 번 이상, 클럭이 없음(`clock_found 0`), 레지스터 사이 min 경로 0개, 최악 여유를 유한한 숫자로 읽지 못함 |
| 8 | async_fifo 동기화기 첫 단 → 둘째 단 hold | 첫 단 레지스터는 이름이 아니라 경로로 고른다 : 기준 6에서 찾은 두 클럭 사이 `set_max_delay` 경로의 레지스터 끝점이다. 클럭마다 그 레지스터에서 출발하는 같은 클럭 min 경로를 센다(첫 단의 Q는 둘째 단의 D만 몬다). 경로 0개면 FAIL(두 클럭 사이 hold를 빼는 `set_false_path -hold`가 같은 클럭 경로까지 지웠거나 동기화기가 없음). 최악 여유 < 0 ns이거나 위반 경로가 있어도 FAIL. ERROR : 줄이 없음, 같은 줄이 두 번 이상, 클럭이 없음, 최악 여유를 유한한 숫자로 읽지 못함 |

- 여유 읽기 규칙(`slack_number`) : 실수로 읽히지 않는 글(`none`, `unconstrained` 등), 유한하지 않은 값(`NaN`, `INF`, `-INF`), 절댓값이 `NO_VALUE_NS`(1e+30) 이상인 값은 읽지 못한 것으로 보고 ERROR로 둔다. 도구가 값이 없을 때 적는 큰 수(ORFS 지표 JSON의 `1e+39`)를 실제 여유로 쓰지 않으려는 것이다 [판단]. 전에는 `none`이면 검사를 건너뛰고 `NaN`·`INF`는 음수 비교가 참이 되지 않아 PASS였으며 `unconstrained`는 실행기가 예외로 멈췄다.
- 같은 `RESULT` 줄(`cross_max`, `cross_min`, `same_clock_hold`, `sync_hold`)이 두 번 이상 나오면 어느 줄을 믿을지 정할 수 없으므로 ERROR다. 전에는 첫 줄만 썼다.
- ORFS hold 지표는 기준이 아니라 대조용 기록이다 : `6_report.json`의 `finish__timing__hold__ws`·`finish__timing__hold__tns`·`finish__timing__drv__hold_violation_count`. 전역 지표에는 입출력 지연을 가정한 포트 경로가 섞여 있고, 경로가 하나도 없을 때도 위반 0건과 `1e+39`를 적어 ORFS 회귀 규칙도 그대로 통과한다. ORFS는 hold 위반이 남아도 종료 코드가 0이다. 그래서 hold 판정은 기준 7·8로 하고, 기준 7이 통과인데 전역 hold 최악 여유가 음수면 기준 7 사유에 그 사실을 적는다.
- 판정 자체 시험 : `python3 flow/asic/selftest_run_asic.py` (저장소 루트에서, ORFS 없이). 기준 4 ~ 8과 상태 묶기를 가짜 입력으로 확인한다. 슬랙 `NaN`·`INF`·`none`·`unconstrained`·`1e+39`, 같은 `RESULT` 줄 두 번, 줄 앞 공백이 있는 `violation type:`·`Warning:`, 경로 0개, 클럭 없음, 전역 hold 지표만 음수, 지표 JSON에 hold 키 없음, ERROR와 FAIL이 함께 있는 경우, 실행 중에 바뀐 입력 파일 찾기가 들어 있다. 사례마다 준비 → 실행 → 기대값 비교로 풀어 썼다. 판정 함수나 STA 점검 줄 모양을 고치면 다시 돌린다(모두 맞으면 종료 코드 0).
- 목표 클럭에서의 WNS·TNS는 적는 값이고 기준이 아니다(FPGA README 3절과 같다).
- 허용 경고 : 없음. 4절 R15 로그와 확인용 구현의 모든 실행에서 기준 2·3이 보는 로그에 경고 줄이 없어, ORFS가 RTL과 상관없이 내는 경고를 허용 목록으로 둘 필요가 없었다. 작업자 RTL에서 ORFS 자체 경고가 나오면 정확한 글과 [판단]을 여기에 적고 실행기에 더한다. 그 밖에는 기준을 늦추지 않는다.
- 측정 기록(기준이 아님) : 표준 셀 면적, 코어 면적, 이용률, WNS(최악 setup 여유)·TNS, 전력 합계는 ORFS 마지막 보고 단계의 `6_report.json`에서 읽는다. 클럭마다 최소 주기는 STA 점검의 `report_clock_min_period`를 `-include_port_paths` 없이와 있이 두 번 적는다. 입출력 지연(주기의 20 %)이 포트 경로에 들어가므로 둘을 나눠 본다. 상세 배선·KLayout DRC 위반 수, 클럭마다 같은 클럭 hold(레지스터 끝점 수, 위반 끝점 수, 최악 여유), ORFS 전역 hold 지표 세 값과, async_fifo는 방향별 `set_max_delay` 끝점 수(레지스터, 포트)와 최악 여유도 적는다.

### 7.5 OpenSTA로 못 하는 것

- `set_max_delay -datapath_only`가 없다. `-ignore_clock_latency`로 두 끝 클럭 지연을 빼고, hold는 `set_false_path -hold`로 따로 뺀다. Vivado `-datapath_only`와 같은 뜻으로 쓴다 [판단].
- `set_bus_skew`가 없다. 그래서 ASIC 쪽에서는 그레이 포인터 비트 사이 도착 차이를 묶지 못하고, 비트마다 보내는 클럭 한 주기 안에 닿는지만 본다. CDC 구조(동기화 단, 그레이 포인터)는 FPGA 흐름의 Vivado `report_cdc`로만 판정한다(0-2 설계 문서 1절).
- 동기화 플립플롭 두 단 사이에 ORFS가 버퍼를 넣거나 두 단을 멀리 놓는 것을 막는 설정(dont_touch, 배치 묶음)은 아직 없다. 준안정 해소 시간에 관한 것이라 STA 기준으로는 드러나지 않는다. 2026-12-14에 ORFS에 들어 있는 sky130hd 예제의 기존 플립플롭 쌍으로 방법을 알아보았고, 결과는 7.8절에 있다.
- `scripts/write_ref_sdc.tcl`은 클럭이 둘 이상이면 SDC 갱신을 건너뛴다. async_fifo의 SDC는 그대로 쓰인다.

### 7.6 저장소 밖 확인 (2026-12-14)

작업자 RTL 대신 FPGA 흐름 확인과 같은 저장소 밖 확인용 구현(`formal/*/README.md` 4절, async_fifo는 `sync_2ff.sv`로 나눈 것)을 저장소 밖 사본(`tools/`, `v2/`)에 넣고 실행기를 그 사본의 루트에서 돌렸다. 결과는 흐름이 끝까지 도는지와 판정이 갈리는지만 말한다.

| 실행 | 기대 | 결과 |
|---|---|---|
| mac_pipe, MUL_STAGES 1·2·3 (실행 세 번) | PASS | 세 실행 모두 PASS (기준 7개). 측정 기록이 모두 읽힘 |
| async_fifo | PASS | PASS (기준 10개). `set_max_delay` 끝점은 wr_clk → rd_clk 레지스터 4개(그레이 포인터 비트 수 ADDR_W + 1)와 출력 포트 8개(`rd_data`), rd_clk → wr_clk 레지스터 4개. 두 클럭 사이 hold 끝점 0. `6_final.sdc`에 `-allow_paths`가 남아 있음 |
| async_fifo, `CORE_MARGIN` 기본값으로 돈 첫 실행 | — | FAIL : `4 KLayout DRC : 6_drc_count.rpt : 8`. 모두 `m3.2`(오른쪽 변 met3 핀과 전원 `DRCFILL` 사이). 상세 배선 DRC는 0. 7.3절 코어 여백의 근거 |
| mac_pipe MUL_STAGES 1, `CORE_MARGIN` 기본값으로 돈 첫 실행 | — | PASS (KLayout DRC 0). 핀이 전원 비아 줄 옆에 놓일 때만 생기는 위반이라 실행마다 나지는 않는다 [판단] |
| async_fifo SDC에서 `-allow_paths`만 뺀 사본 | FAIL (기준 6) | FAIL, 종료 코드 1. 기준 6의 두 방향 모두 `no max_delay-constrained register endpoint` (wr_clk → rd_clk에는 출력 포트 끝점 8개만 남음, rd_clk → wr_clk는 끝점 없음). hold 끝점 0. 다른 기준은 PASS |
| mac_pipe 사본에 쓰지 않는 신호 `logic [7:0] spare_probe; assign spare_probe = 8'd300;`을 더함 (8비트에 300) | FAIL (기준 2) | FAIL, 종료 코드 1. 기준 2 : `1_1_yosys_canonicalize.log`에 slang 경고 1줄 `<파일>:24: Warning: vector literal too large for the given number of bits (9 bits needed) [-Wvector-overflow]`. 다른 기준은 PASS |
| `mac_pipe.sv`를 치운 사본, `--design mac_pipe --mul-stages 2` | ERROR, 종료 코드 1 | ERROR `source missing: v2/rtl/core/mac_pipe.sv`, 종료 코드 1. ORFS를 부르지 않음 |
| 인수 확인 : `--mul-stages` 없는 mac_pipe, `--mul-stages`를 준 async_fifo | 사용법 오류 | 둘 다 argparse 사용법 오류(종료 코드 2) |
| `config.mk`의 저장소 루트 | 사본 위치 | `make … print-VERILOG_FILES`·`print-SDC_FILE`이 사본의 경로를 냄. 하위 make로 도는 합성 단계가 같은 RTL을 읽고, `MUL_STAGES=2`면 곱 레지스터가 두 단으로 합성됨(`1_2_yosys.v` 레지스터 이름) |
| 배선 뒤 넷리스트 + TB (6절 방법, `xelab --relax`, 넷리스트와 같은 parameter) | `TEST PASS` | mac_pipe ms1·ms2·ms3, async_fifo 10/13·13/10 다섯 모두 `TEST PASS`. xelab 경고는 VRFC 10-2861(넷리스트에 parameter가 없음)뿐 |
| 대조 : ms3 넷리스트 + TB MUL_STAGES 1 | `TEST FAIL` | `TEST FAIL` (지연이 다름) |
| ORFS 작업 사본 | 바뀌지 않음 | 첫 실행 전에 만든 표식 파일보다 새 파일 없음, `git status` 변경 없음 |

- 기준 6은 처음에 방향마다 `set_max_delay` 끝점 수만 보았다. `-allow_paths`를 뺀 사본에서 wr_clk → rd_clk 방향은 메모리 → `rd_data` 출력 포트 끝점이 남아 통과하고 rd_clk → wr_clk 방향만 FAIL이었다. 그래서 끝점이 레지스터인 경로로 판정하게 고친 뒤 위 표의 실행을 모두 다시 돌렸다.
- slang 기본 설정은 폭 잘림(16비트 값을 8비트 변수에 대입)에 경고를 내지 않았다(저장소 밖 Yosys + slang 시험). 기준 2의 합성 경고 0이 폭 잘림이 없다는 뜻은 아니다. 폭 검사는 린트(`verilator -Wall`, flow02 lint 작업)의 몫이다.
- 그 밖에 확인 중 기준과 실행기 판정은 고치지 않았다. 설정에는 `CORE_MARGIN = 2`를 더했다(7.3절). 확인용 구현은 고치지 않았다.
- 게이트 수준 시뮬레이션은 실행기 밖에서 6절 명령으로 돌렸다(`xelab`에 `--relax`, `--timescale 1ns/1ps`). 실행기에 넣는 일은 7.7절이다.

판정 보강 뒤 다시 확인했다 (2026-12-14 ~ 12-19). 7.4절의 기준 7·8, 여유 읽기 규칙, 같은 `RESULT` 줄, 줄 앞 공백이 새로 들어간 판이다. 같은 확인용 구현과 저장소 밖 사본을 썼고, 반대 시험은 사본의 SDC·설정만 바꿨다.

| 실행 | 기대 | 결과 |
|---|---|---|
| `selftest_run_asic.py` (가짜 입력) | 사례마다 정한 PASS·FAIL·ERROR | 모두 기대대로 |
| 대조 : 같은 자체 시험을 일부러 예전 동작으로 되돌린 실행기 사본 세 개에 돌림 (`NaN`·`INF`를 숫자로 받음, 같은 줄이 여러 번이면 첫 줄만 씀, 줄 앞 공백을 허용하지 않음) | 각각 BAD | 세 사본 모두 해당 사례가 BAD, 종료 코드 1 |
| 대조 : 고치기 전 실행기(HEAD)에 같은 가짜 입력 | — | 교차 여유 `NaN`·`INF`·`none`과 같은 `cross_max` 줄 두 번이 PASS, 앞 공백이 있는 `Warning:`이 PASS, `unconstrained`에서 `ValueError`로 멈춤 |
| mac_pipe, MUL_STAGES 1 | PASS | PASS (기준 8개). 기준 7이 `same_clock_hold clk` 줄의 끝점 수와 최악 여유를 숫자로 읽음 |
| async_fifo | PASS | PASS (기준 14개). 기준 7이 `wr_clk`·`rd_clk` 줄을, 기준 8이 두 클럭의 동기화기 첫 단 → 둘째 단 경로를 읽음. 동기화기 경로는 클럭마다 그레이 포인터 비트 수만큼 남아 있어, 두 클럭 사이 hold를 빼는 제약이 같은 클럭 경로를 지우지 않았음 |
| 반대 : mac_pipe 사본 SDC에 `set_min_delay 1.0 -from [get_clocks clk] -to [get_clocks clk]`, 설정에 `SKIP_CTS_REPAIR_TIMING = 1`·`SKIP_INCREMENTAL_REPAIR = 1` (hold 보정 끔) | FAIL (기준 7) | FAIL, 종료 코드 1. 기준 7만 FAIL(위반 끝점 있음), 나머지 7개 기준은 PASS. ORFS 흐름 자체는 종료 코드 0으로 끝났다 |
| 반대 : 같은 `set_min_delay`, hold 보정은 켬 | PASS | PASS (기준 8개). CTS 단계에서 ORFS가 hold 위반 끝점을 찾아 hold 버퍼를 넣었고(`4_1_cts.log`), 배선 뒤 같은 클럭 hold 위반이 남지 않음 |
| 반대 : async_fifo 사본 SDC에 `set_false_path -hold -from [get_clocks wr_clk] -to [get_clocks wr_clk]` | ERROR (기준 7 wr_clk 경로 0개), 기준 8 wr_clk FAIL | ERROR, 종료 코드 1. 사유 `7 wr_clk same-clock hold : … no same-clock register min path for wr_clk`. 기준 8 wr_clk는 FAIL(동기화기 경로 없음), rd_clk 쪽 기준 7·8과 나머지 기준은 PASS |
| async_fifo SDC에서 `-allow_paths`만 뺀 사본 (위 표와 같은 조건) | ERROR (기준 6 rd_clk → wr_clk 여유 `none`) | ERROR, 종료 코드 1. 사유 `6 rd_clk -> wr_clk max_delay : … slack "none" is not a number`. 기준 6 wr_clk → rd_clk는 예전처럼 FAIL(레지스터 끝점 없음, 포트 끝점만), 기준 8은 두 클럭 모두 FAIL(첫 단을 고를 레지스터 끝점이 없음). 위 표의 같은 사례는 보강 전 판정으로 FAIL이었다 |

- 위 반대 시험은 모두 ORFS 흐름·DRC·LVS·STA 점검의 종료 코드가 0이었다. `set_min_delay`(보정 끔) 사본의 hold 위반과 `wr_clk` false path 사본의 hold 경로 없음은 기준 7·8만 잡았고, 다른 기준은 모두 PASS였다.
- 반대 시험 사본의 SDC·설정 변경은 저장소에 넣지 않았다. 저장소의 SDC 두 개(`constraints/asic/`)는 고치지 않았다.

### 7.7 남은 일

- 작업자 RTL이 생기면 0-2 설계 문서 6절 예측을 먼저 커밋한 뒤 네 실행을 돌려 결과를 여기에 적는다.
- `flow/flow02/run_flow02.py`에 ASIC 작업(이 실행기의 네 실행, 6절 방법의 배선 뒤 넷리스트 시뮬레이션)을 더한다. flow02 README 6절의 "아직 설정 없음"도 그때 고친다.
- 오른쪽 변 핀 대조 실험(4절) : 4절 R15의 상세 배선 반복도 오른쪽 변 met3 핀과 전원 형상 사이 간격이었고, 그때 오른쪽 여백은 1.085 µm였다(다이 111.025 µm, 코어 오른쪽 끝 109.94 µm). 그래서 `CORE_MARGIN = 2`가 그 반복에도 영향을 줄 수 있다 [판단]. 핀 배치는 ORFS 기본 그대로이고, 대조 실험(여백 1과 2, 또는 오른쪽 변을 비운 핀 배치)은 따로 한다.
- 동기화 플립플롭의 dont_touch·배치 묶음(7.5절).
- Fmax 스윕 : 주기를 바꿔 실제로 통과하는 값을 찾는 스크립트가 없다. SDC의 주기와 `ABC_CLOCK_PERIOD_IN_PS`를 함께 바꾼다.

### 7.8 동기화 플립플롭 보호 조사 (2026-12-14)

ORFS에 들어 있는 sky130hd 예제(chameleon의 I²C 모듈)에서 같은 클럭에 물린 기존 2단 캡처 플립플롭 쌍으로 알아보았다. `async_fifo`·`sync_2ff`로 돌린 것이 아니므로 실제 적용 결과는 [미확인]이다. 저장소와 `~/tools` 아래는 고치지 않았다.

| 방법 | 훅 | 결과 |
|---|---|---|
| 1단 Q에서 2단 D까지 전용 넷만 보호 (`set_dont_touch <넷>`) | `PRE_FLOORPLAN_TCL` | GDS까지 끝났고 보호 표시가 최종 ODB에 남았다. 버퍼가 들어가도록 최소 지연을 억지로 건 시험에서도 두 단 사이는 직결로 남았다(보호하지 않은 쪽에는 지연 셀이 들어갔다) |
| 플립플롭 자체까지 보호 | 같은 훅 | CTS가 클럭 핀 연결을 바꾸지 못해 ODB-0370으로 멈췄다(`scripts/cts.tcl` 36행) |
| 플립플롭 보호 + 배치 묶음 | 전역 배치 | 리셋 쪽 버퍼 삽입이 막혀 RSZ-3006으로 더 일찍 멈췄다 |
| 쌍별 배치 묶음 (`placement_cluster`) | 전역 배치 | 끝까지 돌았다. 셀 중심 거리가 줄어도 실제 배선 길이는 늘어난 쌍이 있었다 |
| 쌍별 영역(FENCE 모양) + 넷 보호 | 전역·상세 배치 | 끝까지 돌았다. 셀 좌표 대신 직사각형과 여유 면적이 필요하다 |
| 위치 직접 고정 (`setPlacementStatus FIRM`) | 전역 배치 전 | 행·방향·사이트·탭을 맞춰야 겹치지 않는다 |
| 전용 동기화 셀 | sky130hd Liberty | 동기화·준안정 전용이라고 적힌 셀을 찾지 못했다 |

- [판단] 전용 넷만 보호하고 플립플롭 자체는 보호하지 않는다. 플립플롭을 잠그면 클럭과 리셋 연결까지 막혀 흐름이 멈춘다.
- 보호 대상은 이름만으로 고르지 않는다. 합성 뒤에 같은 클럭, Q → D 전용 넷, 단자 2개, 외부 포트 없음을 확인해 고른다. 실제 `sync_2ff`의 합성 뒤 이름은 [미확인]이다.
- 보호해도 배선 모양·길이·층은 고정되지 않는다. 그래서 적용한 뒤에는 최종 넷리스트의 연결, 두 단 사이 배선 길이, 같은 클럭 hold를 함께 본다.
- 넷을 보호하면 그 구간의 hold 보정용 지연 셀 삽입도 막힌다. ORFS는 hold 위반이 남아도 경고로 끝나고 종료 코드는 0이다. 그래서 실행기에 같은 클럭 hold 판정을 더했다(7.4절 기준 7·8).

## 8. 남은 일

1. mac_pipe와 async_fifo의 설계 설정(`config.mk`, SDC) : 실행기와 함께 7절에 두었다(2026-12-14). 작업자 RTL로 돌린 결과는 아직 없고, 남은 일은 7.7절에 있다
2. 두 모듈의 RTL이 나오면 6절 방법으로 기존 TB(`tb/`)를 배선 뒤 넷리스트에 붙인다. async_fifo는 두 클럭이라 지연 0 모델에서 동기화기 동작만 본다(준안정은 보지 못한다)
3. 큰 메모리 처리는 1단계에서 정한다. 고른 ORFS의 `SYNTH_MEMORY_MAX_BITS` 기본값은 4,096 bit이고(`scripts/variables.yaml`), 합성 중 추론 메모리 하나가 이 값을 넘으면 `mem_dump.py`가 흐름을 멈춘다. async_fifo(8 bit × 8 = 64 bit)는 해당 없다.
   - `platforms/sky130ram`의 미리 만든 매크로 4종(1rw1r) 가운데 비트당 면적이 가장 작은 것은 128×256(1,141.72 × 632.475 µm, 22.04 µm²/bit)이다 [계산].
   - 같은 셀 라이브러리에서 `edfxtp_1`(30.03 µm²)과 `mux4_1` 읽기 트리 몫(26.28 ÷ 3 ≈ 8.76 µm²)을 더하면 플립플롭 방식은 비트당 약 38.8 µm²다. 디코더·배선은 뺀 값이다 [계산].
   - 매크로 전원 핀은 소문자 `vdd`·`gnd`이고 `platforms/sky130hd/pdn.tcl`의 전역 연결 패턴(`VDD`, `VPWR`, `VSS`, `VGND` 등)에 걸리지 않는다. 연결하려면 전역 연결을 더해야 한다(미검증).
   - 매크로 Liberty의 최소 주기 0.102 ns, 클럭→출력 0.37 ns는 32 Kbit SRAM 값으로 믿기 어려워 타이밍 근거로 쓰지 않는다 [판단].

## 9. 시간 제한

ASIC 흐름이 1주 안에 끝나지 않으면 OpenLane 2로 바꾼다. 2주를 넘기면 "Yosys 합성 + 정적 타이밍"까지만 하고 그렇게 적는다. 시작일은 3번(기본 예제)을 처음 돌린 날로 한다.
