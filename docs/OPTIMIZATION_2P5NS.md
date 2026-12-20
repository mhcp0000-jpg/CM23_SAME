# 400 MHz 목표 RTL 최적화

최종 기본 합성 구성은 `mcu_asic_top`, `DEBUG=1`, 16-line instruction buffer, 2-stage IF/EX, 4 KiB ROM, 64 KiB 1RW SRAM입니다. 2.5 ns는 Nangate45 공개 표준셀에서 도전한 조합 논리 매핑 목표입니다. 실제 SRAM Liberty, clock-to-Q, setup/hold, 배선 및 코너를 포함한 STA는 최종 공정에서 수행해야 합니다.

## 최종 구조

```mermaid
flowchart LR
  PC[PC register] --> F[64-bit fetch / 16-line buffer]
  F --> C[RV32C expand / opcode decode]
  C --> R[GPR read + retire bypass]
  R --> FF[IF/EX register: instruction, operands, control]
  FF --> EX[ALU / branch / MUL / DIV]
  FF --> LSU[LSU address / PMP / alignment]
  EX --> W[Retire / GPR write]
  LSU --> W
  W --> R
  EX --> PC
  LSU --> BUS[Shared bus arbitration]
  F <--> BUS
  BUS <--> SRAM[4 x 4096 x 32-bit SRAM]
  BUS <--> ROM[ROM / address register]
  BUS <--> MMIO[CLINT / PLIC]
  MMIO --> EX
  JTAG[JTAG TAP / DM] -->|halt / resume / CSR| EX
  JTAG -->|SBA| BUS
```

IF와 EX 사이의 레지스터에 명령어와 opcode class, 두 operand를 저장합니다. 직전 명령의 retire data와 새로운 명령의 GPR 주소가 일치하면 그 값을 IF/EX에 직접 전달합니다. GPR 읽기 때문에 별도 파이프라인 단계가 추가되지 않습니다. SRAM LOAD는 요청 에지에서 동기 메모리에 수락되고 다음 에지에서 결과를 기록합니다.

### 최적화 항목

- 기존 최장 경로는 GPR 읽기에서 `minstret[63]`으로 이어졌습니다. 64-bit cycle/instret counter는 byte별 carry-full 상태를 등록하여 늦은 EX retire enable의 carry를 한 byte 안에 제한했습니다. 64-bit wrap과 CSR write 우선순위를 검사했습니다.
- 자연 정렬 PMP는 TOR word address 비교, NA4 equality, NAPOT masked equality를 사용합니다. alignment와 permission을 병렬 판정합니다.
- 16-line direct-mapped fetch buffer는 128 byte의 instruction data와 tag를 보관하며 SRAM byte write가 겹치는 word를 무효화합니다. 추가 SRAM data port나 fetch 파이프라인 단계가 필요하지 않습니다.
- IF에서 instruction class를 선행 decode하고 GPR operand와 bypass 값을 등록합니다. EX의 분기 비교와 PC 업데이트를 병렬 mux로 구성했습니다.
- Logic ROM은 주소를 요청 에지에 등록하여 decode가 응답 cycle에서 동작합니다. Yosys `-nordff`로 이 경계를 보존합니다.
- Divider는 음수 결과의 부호 보정을 마지막 restoring step 뒤에 분리했습니다. unsigned/nonnegative 결과의 32-cycle 반복 연산은 유지하며 signed negative correction은 1-cycle이 추가됩니다.

## CoreMark 용량 탐색

32 iterations, GCC `-O2`, 2,000-byte 데이터셋과 실제 공용 버스의 SRAM으로 비교했습니다. 모든 후보에서 seed/list/matrix/state CRC 및 retire count가 일치했습니다.

| 64-bit fetch line 수 | instruction 데이터 | CoreMark/MHz |
| ---: | ---: | ---: |
| 1 (이전 기준) | 8 B | 2.429 |
| 2 | 16 B | 2.497 |
| 4 | 32 B | 2.590 |
| 8 | 64 B | 2.716 |
| **16 (선정)** | **128 B** | **2.777** |
| 32 | 256 B | 2.830 |
| 64 | 512 B | 2.878 |

16-line은 8-line의 영역 대비 더 많은 명령을 유지하고, 32-line 대비 면적 증가를 제한하면서 2.5 ns의 조합 논리 목표를 충족한 구성으로 선택했습니다. ARM Cortex-M23의 공개 CoreMark 수치는 2.64 CoreMark/MHz입니다. [Arm CoreMark 비교표](https://developer.arm.com/Additional%20Resources/Compare%20IP%20for%20Cortex-A%20premium%20CPUs)

최종 `DEBUG=1` 64 KiB top에서 640 iterations 장시간 CoreMark를 다시 확인했습니다. 결과는 **230,413,449 cycle**, 184,450,686 retired instructions, 20 MHz 모델링 기준 11.52067245초, 2.777616 CoreMark/MHz, status 1 및 CRC PASS입니다. 이전 장시간 기준 2.428857 대비 약 14.36% 개선됐습니다.

## 기술 매핑 후보

Nangate45 typical, DEBUG=1, SRAM macro 4개 black box, 동일 boot ROM과 ABC I/O 제약을 사용했습니다. 아래 면적은 매핑된 표준셀 합이고 지연은 ABC 조합 논리 추정치입니다.

| 후보 | ABC delay (ns) | 셀 면적 (µm²) |
| --- | ---: | ---: |
| 이전 기준 (1-line) | 3.075 | 70,339 |
| PMP masked match | 3.099 | 67,544 |
| Byte carry register, 1-line | 3.018 | 69,175 |
| 8-line / 기존 EX GPR read | 2.964 | 73,668 |
| 16-line / 기존 EX GPR read | 2.935 | 80,468 |
| 8-line / IF GPR operand latch | 2.674 | 71,969 |
| 위 구성 + divider sign correction 분리 | 2.649 | 72,631 |
| Booth multiplier 매핑 | 2.955 | 68,834 |
| Split effective-address 후보 | 3.049 | 72,307 |
| 8-line / 균형 ABC 매핑 | 2.514 | 72,998 |
| **16-line / 균형 ABC 매핑** | **2.490** | **80,236** |
| 32-line / 균형 ABC 매핑 | 2.504 | 94,896 |

Booth 및 address split 후보는 시간·면적 균형이 열위여서 최종 기본 구성에는 채택하지 않았습니다. `synth/abc_balance.abc`는 balance, rewrite, refactor, 기술 매핑, buffer 및 셀 크기 조정 순서를 고정합니다. 이 결과에서 2.5 ns까지의 추정 여유는 약 10 ps이며 실제 400 MHz sign-off를 위해서는 PDK와 SRAM을 포함한 STA 및 여유 관리가 필요합니다.

최종 스크립트로 2.49029 ns 및 80,236.24 µm²를 재현했습니다. 이전 3.07497 ns 대비 추정 조합 지연은 19.02% 감소하고 셀 면적은 14.07% 증가했습니다. ECP5-85K speed grade 8, DEBUG=1, 64 KiB SRAM의 배치배선 내부 core clock 결과는 **33.03 MHz**입니다. Nangate45 매핑 넷리스트에는 SRAM 기능 모델을 연결하여 실제 OpenOCD의 정지/step/SBA/하드웨어 breakpoint 시험을 통과했습니다.

## 검증과 점수

검증 분야별 통과율, formal bound, line/branch/toggle coverage, 고정된 가중 종합 점수는 [검증 종합 점수](VERIFICATION_SCORE.md)에 제공합니다. [검증 증거 JSON](evidence/optimization_2p5ns.json)은 후보별 성능 및 지연, 최종 구성 결과와 coverage의 미실행 source line을 포함합니다.

2.5 ns 최적화 당시 점수는 **92.99/100**이었습니다. Verilator source-point union 194개 샘플에서 line 298/310 (96.13%), branch 384/442 (86.88%), toggle 13,878/17,012 (81.58%)를 달성했습니다. 동일 RTL을 대상으로 한 [추가 검증 결과](VERIFICATION_ENHANCED.md)는 기존에 종료되지 않았던 증명을 포함한 최신 점수를 제공합니다.

16-line 메모리의 요청 제어는 12-cycle SAT, 임의의 SRAM word에 대한 데이터·byte write·fetch 정합성은 7-cycle SAT를 통과했습니다. 8-line 후보에서는 동일 데이터 속성을 10-cycle까지 증명했습니다. 16-line의 10-cycle 직접 증명과 PMP 8-entry 32-bit 전체 직접 등가 증명은 제한 시간 후 중단했으며 점수에 미완료로 표시합니다. 독립 PMP 240,000 vector와 16-line 메모리 300,000 Icarus cycle 및 100,000 Verilator cycle을 추가로 검사했습니다.

## 재현 명령

```sh
python sim/regress.py --asic --asic-debug --ram-bytes 65536 --build-dir build/release16-64 --riscv-tests ../riscv-tests --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/regress.py --asic --asic-debug --ram-bytes 262144 --coverage --build-dir build/release16-256 --riscv-tests ../riscv-tests --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/run_act.py --asic --ram-bytes 262144 --model-dir build/release16-256/model --coverage-dir build/release16-256/act-isa-coverage --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config $SAIL_CONFIG
python sim/run_act.py --asic --ram-bytes 262144 --model-dir build/release16-256/model --coverage-dir build/release16-256/act-pmp-coverage --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config $SAIL_CONFIG --pmp
python sim/regress.py --asic --asic-debug --ram-bytes 65536 --build-dir build/release16-64 --skip-build --coremark-only --coremark ../coremark --iterations 640 --coremark-clock-hz 20000000 --sim-timeout 1200
python sim/platform_smoke.py
yosys -m slang -s formal/asic_core.ys
yosys -m slang -s formal/shared_memory.ys
yosys -m slang -s formal/shared_memory_data.ys
yosys -m slang -s formal/pmp_aligned_equivalence.ys
yosys -m slang -s formal/peripherals.ys
yosys -m slang -s synth/mcu_asic_top.ys
yosys -m slang -s synth/mcu_asic_nangate45.ys
python sim/collect_optimization_evidence.py
python sim/verification_score.py docs/evidence/optimization_2p5ns.json --output docs/evidence/verification_score.json --markdown docs/VERIFICATION_SCORE.md
```

`--fetch-lines 1/2/4/8/16/32/64`로 instruction buffer 용량을 비교할 수 있습니다. `--no-latch-operands --onehot-rf`, `--early-pmp`, `--no-early-control`, `--no-rom-address-reg`는 설계 후보 비교용입니다. Windows의 ABC 임시 경로에는 ASCII 경로를 사용합니다.

증거 수집 스크립트는 이 최적화 기록의 `build/release16-*`, `build/opt-*`, `build/timing-*` 로그와 coverage 파일을 사용합니다. 새 실행의 점수는 같은 검사 결과를 해당 manifest 형식으로 수집하고 `verification_score.py`로 계산할 수 있습니다.
