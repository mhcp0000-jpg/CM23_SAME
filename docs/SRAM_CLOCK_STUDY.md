# SRAM 1사이클과 클록 구조 비교

## 권고 구조

동기식 데이터 SRAM용으로 구현한 프로파일은 **IF/Predecode → EX/Request → MEM/WB** 단일 발행 순차 실행 3단계입니다. EX에서 분기를 해소하고, SRAM 응답은 MEM/WB에서 처리합니다.

| 단계 | 하는 일 |
| --- | --- |
| IF/Predecode | 명령어 halfword 정렬, 압축 명령 확장, 명령 및 제어 비트 등록 |
| EX/Request | GPR 읽기와 등록된 결과 포워딩, ALU·분기, 주소 계산, PMP 검사, SRAM 요청 |
| MEM/WB | SRAM 응답 lane 선택 및 부호 확장, GPR 기록과 순차 retirement |

로컬 SRAM 포트는 요청 수락과 응답 유효를 분리합니다. 기존 d_ready_i는 완료 신호입니다. 새 포트는 앞 응답을 소비하는 에지에 독립적인 후속 요청을 수락할 수 있어야 합니다. SRAM 응답 데이터를 EX의 주소 가산기와 PMP를 거쳐 다시 SRAM으로 보내는 직결 포워딩은 긴 클록 경로를 만듭니다. 우선 등록된 WB만 포워딩하고 바로 뒤의 LOAD 사용자에 1사이클 interlock을 둡니다. 오래 걸리는 MMIO와 fault가 가능한 외부 버스는 순서와 부작용을 보장합니다.

## 실측과 추정

동일한 CoreMark 2회 ELF를 동일 SoC에서 비교했습니다. I-port는 기존 무대기 창입니다. SRAM 1사이클 모델은 D-RAM에서 read address를 에지에 받아 다음 에지에 읽기를 완료합니다. RAM store는 수락 에지에 반영합니다.

| D-RAM 모델 | mcycle | minstret | CoreMark/MHz | LOAD 응답 대기 |
| --- | ---: | ---: | ---: | ---: |
| 무대기 | 650,697 | 576,450 | 3.073627 | 0 |
| 동기식 읽기 1사이클 | 760,104 | 576,450 | 2.631219 | 109,407 |

두 측정에서 CRC가 일치했습니다. SRAM 1사이클 모델의 공개 ISA 회귀는 Verilator와 Icarus 각각 57개 통과, 비정렬 접근 정책에 따른 예상 실패 1개였습니다. 109,407회 D-RAM LOAD의 직후 명령을 추적한 결과, 41,428회는 GPR 결과에 즉시 의존했고, 30,657회는 독립적인 메모리 명령, 37,322회는 그 밖의 독립 명령이었습니다. 동적 비순차 전환은 74,262회였습니다.

| 대기 모델 | 추정 mcycle | 추정 CoreMark/MHz |
| --- | ---: | ---: |
| 3단계, 독립 ALU만 겹침 | 722,782 | 2.767 |
| 3단계, 독립 ALU와 SRAM 요청을 겹침 | 692,125 | 2.890 |
| 같은 3단계에 비순차 전환마다 1사이클 추가 | 766,387 | 2.610 |

추정은 기본 분기 비용과 나머지 CPI가 같다는 가정입니다. 아래 실제 RTL 측정과 비교합니다. 이 벤치마크를 기준으로 분기 버블을 하나 더 받는 구조는 3단계보다 약 10.7% 더 높은 클록이 나와야 절대 CoreMark가 같아집니다.

## 클록 경로

기준 ECP5 post-route 내부 경로는 32.953 ns, 30.35 MHz입니다. 실행 명령 레지스터에서 디코드, 주소 계산, PLIC 데이터 선택을 거쳐 GPR 파일 쓰기로 이어지는 경로가 지배했습니다. 외부 D read 입력에서 GPR 쓰기까지도 18.391 ns로 보고됐습니다. 자동 핀 배치 조건이며 외부 SRAM setup/hold는 적용하지 않았습니다.

클록 분리 후보를 같은 Nangate45 typical, ABC, 구동 INV_X1, 부하 5 fF 조건으로 비교했습니다. 세 후보 모두 지향성 SoC·PMP와 정수 참조 테스트를 통과했고, 동일 SRAM CoreMark CRC·사이클을 유지했습니다. 이 후보들은 클록 경로의 부분 개선이며 SRAM 요청과 다음 EX를 겹치는 3단계는 이후 별도 RTL 프로파일로 검증했습니다.

| RTL 후보 | 조합 지연 스크리닝 | 표준셀 면적 |
| --- | ---: | ---: |
| 기준 | 3.251 ns | 48,149 µm² |
| fetch에서 압축 명령 확장 후 등록 | 2.902 ns | 49,867 µm² |
| MMIO 응답 등록 | 3.203 ns | 48,837 µm² |
| 두 변경 조합 | 2.829 ns | 49,326 µm² |

두 변경 조합은 기준 대비 조합 지연 약 13% 감소, 면적 약 2.4% 증가입니다. SRAM 매크로 지연, CTS, 외부 IO 제약과 라우팅 후 ASIC STA는 별도 검증이 필요합니다.

## 재현

```sh
python sim/regress.py --soc --coremark ../coremark --iterations 2 --build-dir build/sram-compare
python sim/regress.py --soc --coremark ../coremark --iterations 2 --build-dir build/sram-compare --skip-build --sram1
build/sram-compare/model/Vmcu_tb +image=build/sram-compare/coremark.hex +sram1 +trace=build/sram-coremark.trace
riscv-none-elf-objdump -d -M no-aliases,numeric build/sram-compare/coremark.elf > build/sram-coremark.dis
python sim/load_dependencies.py build/sram-coremark.trace build/sram-coremark.dis
python sim/prepare_clock_study.py
```

후보는 build/clock-study 아래 baseline, decode, mmio, both에 생성됩니다. 각 후보 루트에서 sim/regress.py --soc --sram1과 기존 Nangate45·ECP5 스크립트를 실행합니다.

## 3단계 RTL 측정

![3단계 MCU 코어 블록 다이어그램](diagrams/pipeline3.png)

동일한 데이터 SRAM 모델로 CoreMark 32회를 비교했습니다. 두 실행에서 retire 9,222,912와 CRC e9f5/e714/1fd7/8e3a/8799가 일치했습니다.

| RTL | cycles | IPC | CoreMark/MHz |
| --- | ---: | ---: | ---: |
| 기존 2단계 | 12,161,680 | 0.75836 | 2.631215 |
| 3단계 분리 읽기 | 11,074,081 | 0.83284 | 2.889630 |

32회 비교는 단기 정규화 측정입니다. 코어의 LOAD 실행 지연과 프로그램의 전역 정지 사이클은 서로 다른 지표입니다. 여기서 개선량은 1,087,599 cycle 감소, CoreMark/MHz 약 9.8% 증가입니다.

### 배치·배선 비교와 선정

ECP5-85K CABGA756 speed grade 8에서 내부 클록 Fmax를 비교했습니다. 마지막 열은 같은 SRAM 모델의 CoreMark/MHz에 각 후보의 Fmax를 곱한 추정치입니다.

| 후보 | 내부 Fmax | 추정 CoreMark |
| --- | ---: | ---: |
| 기준 2단계 | 30.35 MHz | 79.86 |
| 2단계 + 압축 명령 선확장 | 37.66 MHz | 99.10 |
| 2단계 + 선확장·MMIO 응답 등록 | 35.43 MHz | 93.22 |
| 3단계 + 분리 읽기 | 33.19 MHz | 95.91 |
| 3단계 + 분기 redirect 재구성 | 33.14 MHz | 95.76 |
| **3단계 + redirect 재구성·레지스터 의존성 선비교** | **36.14 MHz** | **104.43** |

선정한 3단계에서는 IF/Predecode가 다음 명령의 두 source 인덱스와 선행 명령의 writeback destination을 비교해 1비트씩 등록합니다. EX는 등록한 비교 결과를 사용해 ALU bypass 또는 LOAD-use 정지를 고릅니다. 추정 처리량은 가장 빠른 2단계 후보 대비 약 5.4% 높습니다. 2단계는 기본값으로 유지하며 3단계는 `PIPELINED=1`로 선택합니다.

선정 RTL은 ACT 74/74, PMP ACT 56/56, `riscv-tests` 57개, 지향성 SRAM 늦은 fault·후속 STORE 차단 테스트를 통과했습니다. `rv32ui-ma_data`는 비정렬 데이터 접근을 요구하는 기존 예상 실패입니다. Sail과 같은 ELF로 비교한 retire 21,082건이 일치했습니다. Yosys SAT는 5사이클 범위에서 의존성 비교, 요청 보존, 늦은 fault 처리의 제어 속성을 검사했습니다. 1사이클 SRAM은 데이터 읽기 모델에 적용했습니다. 배치·배선 결과에는 외부 SRAM IO 타이밍이 빠져 있으며, 실물 처리량과 ASIC 클록은 대상 SRAM 매크로 및 공정에서 검증해야 합니다.

```sh
python sim/regress.py --soc --pipeline --sram1 --riscv-tests ../riscv-tests --upstream-waitstates
python sim/regress.py --soc --pipeline --sram1 --skip-build --coremark-only --coremark ../coremark --iterations 32
yosys -m slang -s formal/pipeline3.ys
yosys -m slang -s synth/ecp5_pipeline.ys
nextpnr-ecp5 --85k --package CABGA756 --speed 8 --json build/mcu_soc_pipeline_ecp5.json --textcfg build/pipeline3.config --lpf-allow-unconstrained --freq 30 --report build/pipeline3-route.json
```
