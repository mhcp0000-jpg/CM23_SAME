# 2단계 ASIC SoC 구현·검증 결과

이 문서는 이전 공용 버스 기준의 검증 기록입니다. 현재 구성의 성능과 검증 결과는 [2.5 ns 최적화](OPTIMIZATION_2P5NS.md), [검증 종합 점수](VERIFICATION_SCORE.md)를 참조합니다.

대상은 `mcu_asic_top`으로 고정했습니다. 기본 메모리는 4 KiB 부트 ROM과 64 KiB SRAM이며, 합성용 구성은 `DEBUG=1`입니다. 2단계 IF/EX, RV32IMC + Zicsr/Zifencei, M/U-mode, 8-entry PMP, CLINT, 8-source PLIC, JTAG DTM/DM 및 32-entry retire/trap trace를 포함합니다. 디버그 포트가 필요 없는 빌드는 `DEBUG=0`을 선택할 수 있습니다.

공용 버스는 내부 request/response 인터페이스입니다. 외부 AHB-Lite 시스템에 연결할 때는 `mcu_soc`의 요청/응답 포트를 적합한 브리지에 연결해야 합니다. 디버그는 Minimal RISC-V Debug 0.13.2 범위에 SBA, machine CSR 접근 및 1개 exact-address trigger를 추가한 구성입니다. TRACE32 실물 프로브와 양산 접근 권한 제어는 시스템 통합 단계의 항목입니다.

## 최종 데이터 경로

```mermaid
flowchart TB
    JTAG[JTAG TAP / DTM / DM] -->|halt, resume, abstract GPR/CSR| EX
    IF[IF 조립 및 압축 명령 확장] --> FFR[IF/EX 레지스터]
    FFR --> EX[EX: GPR, ALU, LSU, CSR, PMP]
    EX -->|명령 주소 및 분기 목표| ARB
    EX -->|32-bit LOAD/STORE| ARB
    JTAG -->|정지 중 8/16/32-bit SBA| ARB
    ARB[공용 요청 중재 및 주소 decode]
    ARB --> ROM[동기 ROM 4 KiB]
    ARB --> SRAM[동기 1RW SRAM 4096x32 x 4]
    ARB --> CLINT[CLINT]
    ARB --> PLIC[PLIC]
    ROM -->|최대 64-bit IF 읽기| BUF[2-word fetch buffer]
    SRAM -->|인접 뱅크 2개 읽기| BUF
    BUF --> IF
    SRAM -->|32-bit LOAD 응답| EX
    CLINT -->|IRQ| EX
    PLIC -->|IRQ| EX
    EX --> TRACE[Retire/trap trace]
    TRACE --> JTAG
```

Fetch는 64-bit 정렬된 두 word를 인접 SRAM 뱅크에서 한 에지에 읽습니다. DATA와 MMIO 요청이 우선이며, fetch buffer는 남은 단어를 재사용하고 유휴 버스에서 다음 단어를 선행 읽습니다. PMP는 실제 명령의 halfword 및 데이터 주소를 검사합니다. STORE는 겹치는 fetch 태그를 무효화합니다. LOAD 요청 수락부터 GPR 기록까지 1사이클이고, 응답을 기다리는 EX가 유지됩니다. SRAM에 별도의 주소 파이프라인 레지스터를 추가하지 않았습니다.

## 실제 top 검증

| 검사 | 결과 | 구성 |
| --- | --- | --- |
| riscv-tests | 57 PASS, 1 XFAIL | 64·256 KiB Verilator, 64 KiB Icarus 및 DEBUG=1 Verilator |
| 독립 Python 정수 참조 | 3,186/3,186 | 64 KiB 6개 분할, 256 KiB 전체, DEBUG=1 64 KiB |
| Sail 같은 ELF retire 차등 | 21,082/21,082 (256 KiB), 21,102/21,102 (64 KiB) | 64·256 KiB, DEBUG=1 64 KiB |
| ACT I/M/Zca/Zifencei | 74/74 | 실제 공용 버스, 256 KiB 시험용 SRAM |
| ACT PMP/권한 | 56/56 | 실제 공용 버스, 256 KiB 시험용 SRAM |
| PMP 독립 경계 reference vector | 120,000/120,000 | 32-bit 8-entry 자연 정렬 fast path |
| SoC·PMP 지향성 | PASS | 64·256 KiB 및 두 시뮬레이터 |
| 공용 메모리 랜덤 | 40,000 cycle PASS | fetch 10,908, read 8,032, write 7,907, 경합 16,295 |
| ROM 부트, CLINT/PLIC, fault | PASS | ASIC top 및 기존 두 프로파일 |
| JTAG trigger, CSR/PMP abstract | PASS | Icarus·Verilator ASIC platform |
| JTAG 정지/step/EBREAK/SBA/trace | PASS | 기존 2·3단계 debug 회귀 |
| OpenOCD 및 GDB | PASS | 실제 64 KiB ASIC top, RTL의 JTAG 핀에서 remote bitbang |
| Nangate45 매핑 후 기능 시뮬레이션 | PASS | 동일한 OpenOCD JTAG 시험, 4개 SRAM 기능 모델 |

`rv32ui-ma_data`는 unaligned LOAD/STORE 허용을 전제로 하는 legacy test로, 현재 구현은 명시적인 misaligned trap 정책을 사용합니다. 해당 정책은 privileged misaligned tests에서 확인했습니다.

64 KiB에 정수 oracle을 분할 배치한 이유는 시험용 펌웨어 용량입니다. ACT upstream ELF는 일부 테스트의 `.data`가 96 KiB에 달하고, 전체 테스트의 64 KiB 링크를 완료할 수 없었습니다. 256 KiB 구성은 동일한 코어, PMP, 중재, 주변장치와 SRAM 사이클을 사용하고 뱅크 깊이만 증가시킵니다. 이 ACT 결과는 선택한 upstream 내용에 대한 Sail 서명 비교입니다. 공식 ACT 전체 인증에는 최종 ISA 구성 선언과 인증용 실행이 필요합니다.

### Formal

- Yosys SAT, 디버그 활성 2단계 core 제어 속성 8 cycle PASS. 곱셈 산술은 SAT cutpoint이며 정수·ACT·Sail 회귀에서 별도 검사했습니다.
- 공용 메모리 요청 중재 및 이전 응답 태그 속성 12 cycle PASS, 축소 ROM/SRAM으로 실행했습니다.
- CLINT/PLIC 제어 속성 PASS.
- 자연 정렬 PMP fast path와 기존 범용 PMP의 등가성을 32-bit 2-entry 및 8-bit 8-entry로 증명했습니다. 모든 32-bit word-aligned 영역의 overlap/containment가 시작 주소 비교와 동일함을 추가로 증명했습니다. 32-bit 8-entry 직접 SAT 증명은 제한 시간 내 끝나지 않아 중단했습니다.

### Coverage

Verilator의 동일한 256 KiB ASIC model에서 190개 coverage sample을 합산했습니다. 디버그 구성은 별도 1 KiB platform sample을 집계했습니다. 구성별 원본 coverage point는 [기계 판독용 결과](evidence/asic_verification.json)에 기록했습니다.

| RTL | Line | Branch |
| --- | ---: | ---: |
| Core | 97/112 | 135/190 |
| PMP | 16/16 | 11/14 |
| Shared memory | 11/12 | 37/44 |
| CLINT | 17/17 | 8/8 |
| PLIC | 17/17 | 16/16 |
| Divider | 2/2 | 22/22 |
| Compressed expander | 43/48 | 12/20 |
| Debug Module (platform sample) | 17/32 | 43/56 |
| JTAG DTM (platform sample) | 26/36 | 36/52 |

Core의 미실행 line에는 비활성 3-stage WB 및 DEBUG 경로가 일부 포함됩니다. 디버그 활성 구성은 별도 JTAG 시험을 실행했으며, 위 coverage 수치상 분기는 아직 전부 닫히지 않았습니다. PMP 경계, JTAG 오류 처리, reserved compressed encoding 및 리셋/인터럽트의 기능 coverage를 제품 구성에 맞춰 추가로 닫아야 합니다.

## 최적화 비교

CoreMark는 실제 SRAM을 포함한 공용 버스에서 GCC `-O2`, 2,000-byte 데이터셋, 32 iterations로 비교했습니다. 모두 동일한 검사 CRC입니다.

| 구현 | Cycle | CoreMark/MHz |
| --- | ---: | ---: |
| 이전 공용 버스 | 24,226,347 | 1.321 |
| 1-word fetch buffer | 20,309,688 | 1.576 |
| 순차 prefetch 추가 | 16,638,661 | 1.923 |
| 선택적 invalidation·분기 fetch | 14,903,593 | 2.147 |
| 2-word narrow fetch | 13,853,464 | 2.310 |
| 최종 64-bit fetch | 13,175,481 | 2.429 |

최종 구조는 이전 공용 버스 대비 normalized CoreMark가 83.9% 상승했습니다. 공식 실행시간 조건을 반영해 20 MHz로 모델링한 640 iterations 시험은 263,498,380 cycle, 184,450,686 retired instructions, 13.174919 seconds, CRC PASS, status 1, **2.42886 CoreMark/MHz**입니다. [Arm Cortex-M23 공개 자료](https://developer.arm.com/Additional%20Resources/Compare%20IP%20for%20Cortex-A%20premium%20CPUs)의 2.64와 비교하면 약 8.0% 낮습니다. 컴파일러와 메모리 구성에 따라 점수는 달라집니다.

DEBUG=1의 같은 ASIC RTL에서 GCC `-O3`와 `-Os`를 각각 32 iterations로 비교한 결과는 2.330·1.902 CoreMark/MHz였습니다. 성능 기준은 `-O2`를 유지합니다.

### 기술 매핑과 타이밍

Nangate45 typical 공개 Liberty에 SRAM 4개를 black box로 두고, Debug Module 포함, 동일 ROM, ABC 2.5 ns delay target을 사용했습니다. 면적은 셀 면적 합이며 SRAM bitcell, analog 및 배선 면적은 포함하지 않습니다. ABC delay는 매핑 조합 논리 추정치입니다.

| ASIC 후보 | 표준셀 면적 (µm²) | ABC delay (ns) |
| --- | ---: | ---: |
| 이전 공용 버스 | 72,539 | 3.491 |
| 2-word narrow | 75,527 | 3.577 |
| wide + EX compressed decode, PMP 최적화 전 | 75,976 | 3.613 |
| wide + IF compressed decode, PMP 최적화 전 | 76,462 | 3.273 |
| wide + EX compressed decode, 최적화 후 | 69,479 | 3.440 |
| **최종 wide + IF compressed decode** | **70,339** | **3.075** |

최종 압축 확장 위치는 IF/EX 레지스터 앞을 선택했습니다. EX 확장에 비해 약 1.2% 셀 면적이 늘지만 ABC delay는 약 10.6% 줄었습니다. 자연 정렬 PMP 비교 경로와 디버그 레지스터 포트 공유를 함께 적용한 최종 구조는 원래 공용 버스 대비 셀 면적 약 3.0%, ABC delay 약 11.9%를 줄였습니다.

ECP5-85K speed grade 8, `DEBUG=1`, 64 KiB SRAM, 30 MHz auto-pin 배치배선 결과는 **30.14 MHz**, 12,679 COMB, 1,615 FF, 34 DP16KD입니다. 가장 긴 core clock 경로는 IF/EX 명령 레지스터에서 ROM 주소 setup으로 33.18 ns이고, logic 7.51 ns와 routing 25.67 ns입니다. JTAG 내부 clock 경로는 216.87 MHz로 보고되었지만 실제 JTAG 속도는 보드와 CDC 제약으로 설정합니다. 30 MHz 타깃의 core slack 최솟값은 약 0.156 ns입니다. 이 FPGA 측정은 자동 핀 배치의 단일 seed 결과입니다.

400 MHz 목표는 2.5 ns입니다. Nangate45 logic estimate 3.075 ns는 이 목표를 넘습니다. 공정 미정 상태이므로 실제 SRAM Liberty와 setup/hold, 배선, OCV, PVT, 전력 및 CTS를 포함한 STA에서 목표를 재판정해야 합니다.

## 재현

도구 설치와 SRAM wrapper 핀 연결은 [합성 가이드](ASIC_SYNTHESIS.md)를 참조합니다. 아래에서 `SAIL_CONFIG`는 RV32 Sail 모델의 JSON 파일을 가리킵니다.

```sh
python sim/regress.py --asic --ram-bytes 65536 --build-dir build/asic-final-64 --riscv-tests ../riscv-tests --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/regress.py --asic --asic-debug --ram-bytes 65536 --build-dir build/asic-final-debug-64 --riscv-tests ../riscv-tests --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/regress.py --asic --ram-bytes 262144 --build-dir build/asic-final-256 --coverage --riscv-tests ../riscv-tests --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/regress.py --asic --sim iverilog --ram-bytes 65536 --riscv-tests ../riscv-tests
python sim/run_act.py --asic --ram-bytes 262144 --model-dir build/asic-final-256/model --coverage-dir build/asic-final-256/act-isa-coverage --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/run_act.py --asic --ram-bytes 262144 --model-dir build/asic-final-256/model --coverage-dir build/asic-final-256/act-pmp-coverage --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config $SAIL_CONFIG --pmp
python sim/regress.py --asic --ram-bytes 65536 --build-dir build/asic-final-64 --skip-build --coremark-only --coremark ../coremark --iterations 640 --coremark-clock-hz 20000000 --sim-timeout 1100
python sim/platform_smoke.py
yosys -m slang -s formal/asic_core.ys
yosys -m slang -s formal/shared_memory.ys
yosys -m slang -s formal/pmp_aligned_equivalence.ys
yosys -m slang -s formal/peripherals.ys
python tests/pmp_model.py build/asic-pmp-natural.vec --natural
iverilog -g2012 -s pmp_vectors_tb -Ppmp_vectors_tb.NATURAL_WORD_ACCESS=1 -o build/asic-pmp-natural.vvp rtl/mcu_pmp.sv sim/pmp_vectors_tb.sv
vvp build/asic-pmp-natural.vvp +vectors=build/asic-pmp-natural.vec
yosys -m slang -s synth/mcu_asic_top.ys
yosys -m slang -s synth/mcu_asic_nangate45.ys
yosys -s synth/nangate45_sim_models.ys
verilator --binary --timing -Wno-fatal -DASIC_GATE_SIM --top-module asic_debug_remote_tb --Mdir build/asic-gate-debug build/nangate45_sim_models.v build/mcu_asic_nangate45.v rtl/mcu_sram_1rw.sv sim/asic_sram_macro_model.sv sim/asic_debug_remote_tb.sv
python sim/openocd_smoke.py build/asic-gate-debug/Vasic_debug_remote_tb --asic
yosys -m slang -s synth/ecp5_asic.ys
nextpnr-ecp5 --85k --package CABGA756 --speed 8 --json build/mcu_asic_ecp5.json --textcfg build/asic-final-ecp5.config --lpf-allow-unconstrained --freq 30 --detailed-timing-report --report build/asic-final-ecp5-route.json
```

Windows 환경은 실행 파일에 `.exe`를 붙이고 ABC에는 ASCII 임시 경로를 설정합니다. 사용한 upstream Git revision, 도구 버전, 측정값 및 coverage point는 [검증 증거 JSON](evidence/asic_verification.json)에 포함합니다.

## 양산 인수 판단

현 단계에서 RTL 설계 및 공개 도구 기반의 기능 검증과 프로토타입 합성 검증을 완료했습니다. 실물 TRACE32 연결도 최종 보드에서 확인해야 합니다. 실제 테이프아웃 승인은 [최종 공정 인수 기준](SIGNOFF.md)에 따른 최종 SRAM/PDK, CDC/RDC, DFT/ATPG/MBIST, RTL-넷리스트 LEC, 모든 timing corner, 물리 검증 및 미커버 속성 closure를 요구합니다. 400 MHz 달성은 최종 라이브러리에 대한 STA 결과로 확인해야 합니다.
