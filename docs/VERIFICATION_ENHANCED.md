# 추가 검증 및 coverage closure

기준은 2.49029 ns / 2.777616 CoreMark/MHz로 검증된 16-line ASIC RTL입니다. 기존 `14dad1e`의 RTL 파일별 SHA-256과 현재 RTL이 모두 일치함을 확인했습니다. 따라서 이전 ISA/ACT, Sail, 합성 결과와 추가 시험 데이터를 같은 RTL에 대한 증거로 합쳤습니다.

## 1. 미완료 formal 속성 해결

| 검증 | 기존 | 추가 결과 |
| --- | --- | --- |
| PMP 전체 8-entry, 32-bit 등가 | 직접 SAT 미완료 | Bitwuzla SMT PASS |
| PMP 실제 3-port 동시 검사 | 1-port 참조 및 random | 3-port, valid/disabled/invalid 포함 SMT PASS |
| 16-line SRAM/cache 데이터 정합성 | shadow 7-cycle PASS, 10-cycle 직접 SAT 미완료 | 256-byte SRAM의 cache 일치와 byte shadow를 각각 base+귀납 증명 PASS |
| 코어 제어 / GPR operand / counter | 8-cycle PASS | 12-cycle SMT PASS |
| CLINT / PLIC | bound 12 및 귀납 증명 PASS (timer divider 4) | 실제 ASIC 기본 timer divider 1도 bound 12 및 귀납 증명 PASS |

PMP SMT는 `mcu_pmp`의 generic exclusive-bound decoder와 자연 정렬 fast path를 각 port에서 동일한 임의의 8개 PMP entry 및 32-bit 주소로 비교합니다. 자연 정렬 byte/halfword/word의 `allow`와 `matched`가 같으며, 비정렬/oversize 활성 요청은 거절되고 비활성 포트는 통과함을 확인했습니다. `fault_address`도 검사합니다.

캐시 증명은 16-line과 4-bank SRAM 구조를 그대로 사용하고 SRAM 깊이를 256 byte로 줄였습니다. 각 cache index에 두 SRAM 태그 주소가 존재하므로 교체도 포함됩니다. 임의의 word에 대해 다음 두 정리를 독립적으로 증명했습니다.

1. 유효 tag의 cache data, fetch response, DATA response 및 실제 SRAM word가 일치합니다.
2. 인터페이스가 수락한 write의 byte shadow와 실제 SRAM word의 해당 byte가 일치합니다.

두 정리는 각각 SMT BMC 초기 검증과 temporal induction을 통과했습니다. 결합하면 알려진 byte의 데이터 정합성을 모든 도달 가능한 시간에 대해 증명합니다. 리셋 초기 상태 및 진행 중인 D 버스 요청 유지 가정이 적용되며 메모리 용량은 위의 축소 구성입니다. 이전 10-cycle 직접 shadow BMC는 SMT에서도 timeout이 발생했습니다. 그 경로를 그대로 성공 처리하지 않고 더 강한 두 귀납 정리로 검증 항목을 닫았습니다.

코어 12-cycle 증명에는 기존 `formal/asic_core.ys`처럼 `product` 산술 결과 cutpoint가 적용됩니다. 곱셈 산술은 별도 정수 oracle, ACT, Sail 및 mixed stream에서 검사했습니다.

## 2. 추가 기능 시험

| 시험 | 검사 범위 | 결과 |
| --- | --- | --- |
| PMP 3-port 독립 Python reference | 300,000개 입력 검사, Verilator 및 Icarus | PASS/PASS |
| 64 KiB SRAM 전체 address readback | 4-bank 전체 16,384 word를 초기화 후 읽기, 이어서 각각 100,000 random cycles | PASS/PASS |
| PLIC/CLINT 독립 모델 | 각 100,000 cycles, timer divider 1/4, IRQ·tie·claim/complete·rollover·reset | PASS/PASS |
| Mixed RV32IMC stream | 16 seeds × 1,200 연속 연산, 레지스터 및 SRAM state oracle | 19,200/19,200 PASS |
| Sail 동일 ELF 차등 | mixed stream 16개 | 49,433 retire 일치 |
| Icarus mixed stream | 4 seeds × 1,200 연산 | 4,800/4,800 PASS |
| 실제 ASIC JTAG | U-mode trigger/EBREAK, 실행 중 abstract 거절, SBA 연속 읽기, DTM hard reset, sticky busy | PASS/PASS |
| Debug Module 단위 | delayed/faulted bus, busy 동안 resume 금지, 오류/byte lane/increment/reset cancellation | PASS/PASS |
| RTL 및 Nangate45 매핑 netlist | JTAG로 106-byte 프로그램 로드 및 실행 후 12-byte SRAM signature 비교 | PASS/PASS |

Mixed stream은 직전 writeback에 의존하는 operand, signed/unsigned multiply/divide, byte/halfword/word store/load, taken 및 not-taken 분기, JALR을 포함합니다. 16개 stream 각각은 같은 cache index에 매핑되는 SRAM 코드 두 개를 실행하고 해당 명령을 overwrite한 뒤 FENCE.I와 재실행 결과를 확인합니다. 독립 Python 모델이 주기적으로 GPR 및 최종 메모리 상태를 검사합니다.

게이트 검증은 이전 커밋의 매핑 netlist와 4개 SRAM 기능 모델로 실제 OpenOCD JTAG를 사용했습니다. 테스트 프로그램은 signed MUL/DIV/REM, 의존 LOAD, 부분 STORE, 조건/무조건 분기를 실행합니다. 예상 SRAM signature 세 word는 `0xfffffeb3`, `0x2a00002a`, `0x0000005a`입니다.

## 3. 검증 점수와 미커버 리뷰

최신 계산 결과는 [검증 종합 점수](VERIFICATION_SCORE.md)에, 원본 통계와 검사별 증거는 [추가 검증 JSON](evidence/verification_enhanced.json)에 기록했습니다. 이전 92.99점과 같은 분야별 배점을 유지하고 두 미완료 formal 항목의 증명 방법 및 결과를 갱신했습니다. 추가 시험은 해당 분야의 하위 검사로 포함합니다.

**최종 점수 97.79/100점**입니다. 215개 coverage sample에서 line 300/310 (96.77%), branch 396/442 (89.59%), toggle 14,448/17,012 (84.93%)를 확인했습니다. 정의한 67개 하위 평가 항목은 모두 통과했습니다. DTM의 line, branch, toggle은 각각 100%, Debug Module의 line/branch는 100%, CLINT의 line/branch/toggle은 100%를 달성했습니다.

나머지 미실행 code point에는 비활성인 3-stage WB/deferred-fault 경로, alternate PMP generic/fallback, 32-bit/narrow/no-buffer memory 설정, XLEN=64 압축 확장 분기가 포함됩니다. raw line/branch/toggle denominator에서 이 경로들을 제거하지 않았습니다. 현재 생산 대상 RTL configuration과 무관한 profile을 실행하여 총점을 올리는 방식도 사용하지 않았습니다.

이 점수 범위는 공개 도구 기반 기능 및 형식 검증입니다. 공정 PVT/STA, 실제 SRAM macro timing, 물리 CDC/RDC, DFT/ATPG/MBIST 및 물리 sign-off가 최종 silicon release의 별도 인수 조건입니다.

## 4. 재현

저장소 루트에서 Slang-enabled Yosys, Bitwuzla와 `yosys-smtbmc`, RV32 GCC, Verilator, Icarus, Sail이 PATH에 있는 상태로 실행합니다.

```sh
yosys -m slang -s formal/pmp_full_smt.ys
yosys-smtbmc -s bitwuzla --presat -t 1 --timeout 240 build/verify2-pmp.smt2 > build/verify2-pmp-smt.log
yosys -m slang -s formal/pmp_threeport_smt.ys
yosys-smtbmc -s bitwuzla --presat -t 1 --timeout 240 build/verify2-pmp-threeport.smt2 > build/verify2-pmp-threeport-smt.log
yosys -m slang -s formal/shared_memory_coherence_smt.ys
yosys-smtbmc -s bitwuzla --presat -t 4 build/verify2-memory-coherence.smt2 > build/verify2-memory-coherence-final-base.log
yosys-smtbmc -s bitwuzla -i -t 4 build/verify2-memory-coherence.smt2 > build/verify2-memory-coherence-final-induction.log
yosys -m slang -s formal/shared_memory_shadow_smt.ys
yosys-smtbmc -s bitwuzla --presat -t 4 build/verify2-memory-shadow.smt2 > build/verify2-memory-shadow-base.log
yosys-smtbmc -s bitwuzla -i -t 4 build/verify2-memory-shadow.smt2 > build/verify2-memory-shadow-induction.log
yosys -m slang -s formal/asic_core_smt.ys
yosys-smtbmc -s bitwuzla --presat -t 13 --timeout 180 build/verify2-core.smt2 > build/verify2-core-smt.log
yosys -m slang -s formal/clint_tick1.ys > build/verify2-clint-tick1-formal.log

python tests/pmp_multiport_model.py build/verify2-pmp-3port.vec
verilator --binary --timing --top-module pmp_multiport_tb --coverage-line --coverage-toggle --Mdir build/verify2-pmp-3port rtl/mcu_pmp.sv sim/pmp_multiport_tb.sv
build/verify2-pmp-3port/Vpmp_multiport_tb +vectors=build/verify2-pmp-3port.vec +verilator+coverage+file+build/verify2-pmp-3port.dat > build/verify2-pmp-3port.log
iverilog -g2012 -s pmp_multiport_tb -o build/verify2-pmp-3port.vvp rtl/mcu_pmp.sv sim/pmp_multiport_tb.sv
vvp build/verify2-pmp-3port.vvp +vectors=build/verify2-pmp-3port.vec > build/verify2-pmp-3port-iverilog.log

verilator --binary --timing --top-module shared_memory_random_tb --coverage-line --coverage-toggle --Mdir build/verify2-full-sram -GRAM_BYTES=65536 -GFULL_READBACK=1 -GRANDOM_CYCLES=100000 -f rtl/files.f sim/shared_memory_random_tb.sv
build/verify2-full-sram/Vshared_memory_random_tb +verilator+coverage+file+build/verify2-full-sram.dat > build/verify2-full-sram.log
iverilog -g2012 -s shared_memory_random_tb -Pshared_memory_random_tb.RAM_BYTES=65536 -Pshared_memory_random_tb.FULL_READBACK=1 -Pshared_memory_random_tb.RANDOM_CYCLES=100000 "-Pshared_memory_random_tb.SEED=32'h715823ac" -o build/verify2-full-sram.vvp -f rtl/files.f sim/shared_memory_random_tb.sv
vvp build/verify2-full-sram.vvp > build/verify2-full-sram-iverilog.log

verilator --binary --timing --top-module peripherals_random_tb --coverage-line --coverage-toggle --Mdir build/verify2-peripherals-cov rtl/mcu_clint.sv rtl/mcu_plic.sv sim/peripherals_random_tb.sv
build/verify2-peripherals-cov/Vperipherals_random_tb +verilator+coverage+file+build/verify2-peripherals.dat > build/verify2-peripherals.log
iverilog -g2012 -s peripherals_random_tb -Pperipherals_random_tb.TICKS=4 "-Pperipherals_random_tb.SEED=32'h5804a1de" -o build/verify2-peripherals.vvp rtl/mcu_clint.sv rtl/mcu_plic.sv sim/peripherals_random_tb.sv
vvp build/verify2-peripherals.vvp > build/verify2-peripherals-iverilog.log

python sim/regress.py --asic --asic-debug --ram-bytes 65536 --coverage --build-dir build/verify2-dependency-64 --dependency-only --dependency-seeds 16 --dependency-operations 1200 --sail build/mcu_sail --sail-config $SAIL_CONFIG > build/verify2-dependency-64.log
python sim/regress.py --asic --asic-debug --sim iverilog --ram-bytes 65536 --build-dir build/verify2-dependency-iverilog --dependency-only --dependency-seeds 4 --dependency-operations 1200 > build/verify2-dependency-iverilog.log

python sim/platform_smoke.py
verilator --binary --timing --top-module platform_tb -DASIC_PLATFORM_TEST -GPIPELINED=0 --coverage-line --coverage-toggle --Mdir build/verify2-platform -f rtl/files.f sim/platform_tb.sv
build/verify2-platform/Vplatform_tb +verilator+coverage+file+build/verify2-platform.dat > build/verify2-platform.log
iverilog -g2012 -s platform_tb -DASIC_PLATFORM_TEST -Pplatform_tb.PIPELINED=0 -o build/verify2-platform.vvp -f rtl/files.f sim/platform_tb.sv
vvp build/verify2-platform.vvp > build/verify2-platform-iverilog.log
verilator --binary --timing --top-module debug_bus_tb --coverage-line --coverage-toggle --Mdir build/verify2-debug-bus rtl/mcu_debug.sv sim/debug_bus_tb.sv
build/verify2-debug-bus/Vdebug_bus_tb +verilator+coverage+file+build/verify2-debug-bus.dat > build/verify2-debug-bus.log
iverilog -g2012 -s debug_bus_tb -o build/verify2-debug-bus.vvp rtl/mcu_debug.sv sim/debug_bus_tb.sv
vvp build/verify2-debug-bus.vvp > build/verify2-debug-bus-iverilog.log

riscv-none-elf-gcc -march=rv32imc_zicsr_zifencei -mabi=ilp32 -nostdlib -Wl,--build-id=none -T tests/gate_functional.ld -o build/verify2-gate-functional.elf tests/gate_functional.S
riscv-none-elf-objcopy -O binary -j .text build/verify2-gate-functional.elf build/verify2-gate-functional.bin
riscv-none-elf-nm build/verify2-gate-functional.elf
python -c "import pathlib,struct; pathlib.Path('build/verify2-gate-expected.bin').write_bytes(struct.pack('<III',0xfffffeb3,0x2a00002a,0x5a))"
python sim/openocd_smoke.py build/release16-debug-remote/Vasic_debug_remote_tb --asic --functional-image build/verify2-gate-functional.bin --functional-end 0x8000105a --functional-expected build/verify2-gate-expected.bin > build/verify2-rtl-functional.log
python sim/openocd_smoke.py build/release16-gate-debug/Vasic_debug_remote_tb --asic --functional-image build/verify2-gate-functional.bin --functional-end 0x8000105a --functional-expected build/verify2-gate-expected.bin > build/verify2-gate-functional.log

python sim/collect_enhanced_evidence.py
python sim/verification_score.py docs/evidence/verification_enhanced.json --output docs/evidence/verification_score.json --markdown docs/VERIFICATION_SCORE.md
```

`gate_end` 주소는 `nm`으로 확인한 실제 심볼 주소로 지정합니다. 기존 194개 ASIC coverage 파일 및 gate/RTL JTAG 실행 파일은 [2.5 ns 검증 캠페인](OPTIMIZATION_2P5NS.md)으로 생성합니다. Windows에서는 실행 파일 확장자 `.exe`를 붙이며 PowerShell의 `-Wl,--build-id=none` 인수를 따옴표로 묶습니다.
