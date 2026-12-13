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

저장소 밖 설계 설정으로 `v2/flow/sv_matrix/cases/r15_signed_mac.sv`(signed 8 × 8 곱, 26비트 누산, 파이프라인 없음)를 넣었다. `SYNTH_HDL_FRONTEND = slang`, `SLANG_PLUGIN_PATH = <OSS CAD Suite>/share/yosys/plugins/slang.so`, `CORE_UTILIZATION = 40`, SDC는 10 ns 클럭과 입출력 지연 2 ns.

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

4절의 `r15_signed_mac` 결과에 기존 `v2/flow/sv_matrix/tb/tb_r15_signed_mac.sv`를 붙였다.

| 넷리스트 | 결과 |
|---|---|
| `6_final.v` (배선 뒤) | `TEST PASS tb_r15_signed_mac TC1-TC8`. xelab 경고 1건은 부하용 클럭 버퍼(`clkload0`)의 출력 `X` 미연결 |
| `1_2_yosys.v` (합성 뒤) | `TEST PASS tb_r15_signed_mac TC1-TC8`, 경고 0 |
| 대조 : `6_final.v` 사본에서 `a_in[0]`·`a_in[7]` 입력 버퍼 연결을 맞바꿈 | `TEST FAIL … errors 7` (TC2 : 3이 −126이 되어 acc_out 630) |

- 처음 대조로 `a_in[0]`·`a_in[1]`을 맞바꿨을 때는 PASS였다. 이 TB의 `a_in` 값(3, −128, 127, −1)은 모두 0번과 1번 비트가 같아 그 바꿈을 구별하지 못한다. 매트릭스 TB의 한계다. 같은 방법으로 `v2/tb/tb_mac_pipe.sv`를 보니 a·b 모두 3·4번, 5·6번 비트가 늘 같아 TC10(85 · 85, 85 · -86)을 더했다. `tb_async_fifo.sv`의 쓰기 데이터는 모든 비트 쌍이 구별된다.

## 7. 남은 일

1. mac_pipe와 async_fifo의 설계 설정(`config.mk`, SDC)을 이 폴더에 둔다
2. 두 모듈의 RTL이 나오면 6절 방법으로 기존 TB(`v2/tb/`)를 배선 뒤 넷리스트에 붙인다. async_fifo는 두 클럭이라 지연 0 모델에서 동기화기 동작만 본다(준안정은 보지 못한다)
3. 큰 메모리 처리는 1단계에서 정한다. 고른 ORFS의 `SYNTH_MEMORY_MAX_BITS` 기본값은 4,096 bit이고(`scripts/variables.yaml`), 합성 중 추론 메모리 하나가 이 값을 넘으면 `mem_dump.py`가 흐름을 멈춘다. async_fifo(8 bit × 8 = 64 bit)는 해당 없다.
   - `platforms/sky130ram`의 미리 만든 매크로 4종(1rw1r) 가운데 비트당 면적이 가장 작은 것은 128×256(1,141.72 × 632.475 µm, 22.04 µm²/bit)이다 [계산].
   - 같은 셀 라이브러리에서 `edfxtp_1`(30.03 µm²)과 `mux4_1` 읽기 트리 몫(26.28 ÷ 3 ≈ 8.76 µm²)을 더하면 플립플롭 방식은 비트당 약 38.8 µm²다. 디코더·배선은 뺀 값이다 [계산].
   - 매크로 전원 핀은 소문자 `vdd`·`gnd`이고 `platforms/sky130hd/pdn.tcl`의 전역 연결 패턴(`VDD`, `VPWR`, `VSS`, `VGND` 등)에 걸리지 않는다. 연결하려면 전역 연결을 더해야 한다(미검증).
   - 매크로 Liberty의 최소 주기 0.102 ns, 클럭→출력 0.37 ns는 32 Kbit SRAM 값으로 믿기 어려워 타이밍 근거로 쓰지 않는다 [판단].

## 8. 시간 제한

ASIC 흐름이 1주 안에 끝나지 않으면 OpenLane 2로 바꾼다. 2주를 넘기면 "Yosys 합성 + 정적 타이밍"까지만 하고 그렇게 적는다. 시작일은 3번(기본 예제)을 처음 돌린 날로 한다.
