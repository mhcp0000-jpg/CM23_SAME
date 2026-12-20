# ASIC 검증 종합 점수

**97.79 / 100점**

공개 도구 기반 RTL 프로토타입 검증 점수입니다. PDK, SRAM macro, 물리 sign-off 결과는 별도 평가합니다.

| 검증 분야 | 달성률 | 배점 | 획득 점수 |
| --- | ---: | ---: | ---: |
| ISA 및 ACT | 100.00% | 20 | 20.00 |
| 독립 참조 및 Sail 차등 | 100.00% | 15 | 15.00 |
| 메모리/PMP 무작위 검증 | 100.00% | 10 | 10.00 |
| 시스템 및 디버그 | 100.00% | 15 | 15.00 |
| Formal 속성 | 100.00% | 15 | 15.00 |
| Code coverage (line) | 96.77% | 10 | 9.68 |
| Code coverage (branch) | 89.59% | 8 | 7.17 |
| Code coverage (toggle) | 84.93% | 7 | 5.94 |
| **총점** | | **100** | **97.79** |

## 테스트별 통과율

| 검증 | 통과 | 대상 | 결과 |
| --- | ---: | ---: | --- |
| release16-64 RISC-V | 57 | 57 | PASS |
| release16-256 RISC-V | 57 | 57 | PASS |
| release16-iverilog RISC-V | 57 | 57 | PASS |
| ACT I/M/Zca/Zifencei | 74 | 74 | PASS |
| ACT privileged PMP | 56 | 56 | PASS |
| release16-64 정수 oracle | 3,186 | 3,186 | PASS |
| release16-256 정수 oracle | 3,186 | 3,186 | PASS |
| release16-iverilog 정수 oracle | 3,186 | 3,186 | PASS |
| Sail 64 KiB retire | 21,102 | 21,102 | PASS |
| Sail 256 KiB retire | 21,082 | 21,082 | PASS |
| Divider Icarus reference & latency | 10,016 | 10,016 | PASS |
| Divider Verilator reference & latency | 10,016 | 10,016 | PASS |
| Mixed dependency 64 operations | 19,200 | 19,200 | PASS |
| Mixed dependency Sail streams | 16 | 16 | PASS |
| Mixed dependency iverilog operations | 4,800 | 4,800 | PASS |
| PMP independent natural reference | 240,000 | 240,000 | PASS |
| Icarus SRAM cache 23a51234 | 100,000 | 100,000 | PASS |
| Icarus SRAM cache aff32102 | 100,000 | 100,000 | PASS |
| Icarus SRAM cache 5432e1ab | 100,000 | 100,000 | PASS |
| Verilator SRAM cache | 100,000 | 100,000 | PASS |
| PMP 3-port independent Verilator | 300,000 | 300,000 | PASS |
| PMP 3-port independent Icarus | 300,000 | 300,000 | PASS |
| 64 KiB SRAM all-word readback Verilator | 16,384 | 16,384 | PASS |
| 64 KiB SRAM random cycles Verilator | 100,000 | 100,000 | PASS |
| 64 KiB SRAM all-word readback Icarus | 16,384 | 16,384 | PASS |
| 64 KiB SRAM random cycles Icarus | 100,000 | 100,000 | PASS |
| release16-64 SoC/PMP 지향성 | 2 | 2 | PASS |
| release16-256 SoC/PMP 지향성 | 2 | 2 | PASS |
| release16-iverilog SoC/PMP 지향성 | 2 | 2 | PASS |
| Icarus ASIC boot/IRQ/fault | 1 | 1 | PASS |
| Icarus ASIC trigger/watchpoint/step | 1 | 1 | PASS |
| Icarus ASIC abstract CSR/PMP lock | 1 | 1 | PASS |
| Icarus ASIC trace/SBA/errors/reset | 1 | 1 | PASS |
| Icarus ASIC TAP pause/bypass/busy | 1 | 1 | PASS |
| Verilator ASIC boot/IRQ/fault | 1 | 1 | PASS |
| Verilator ASIC trigger/watchpoint/step | 1 | 1 | PASS |
| Verilator ASIC abstract CSR/PMP lock | 1 | 1 | PASS |
| Verilator ASIC trace/SBA/errors/reset | 1 | 1 | PASS |
| Verilator ASIC TAP pause/bypass/busy | 1 | 1 | PASS |
| RTL OpenOCD JTAG | 1 | 1 | PASS |
| RTL GDB step/PC/memory | 1 | 1 | PASS |
| Mapped Nangate45 gate OpenOCD | 1 | 1 | PASS |
| Legacy 2-stage JTAG | 1 | 1 | PASS |
| Legacy 3-stage JTAG | 1 | 1 | PASS |
| Generic netlist, four SRAM macros | 1 | 1 | PASS |
| CoreMark 640 iterations, CRC and duration | 1 | 1 | PASS |
| PLIC/CLINT reference Verilator | 100,000 | 100,000 | PASS |
| PLIC/CLINT reference Icarus | 100,000 | 100,000 | PASS |
| ASIC Verilator U-mode trigger/EBREAK and running abstract rejection | 1 | 1 | PASS |
| ASIC Verilator SBA read-on-data and autoincrement | 1 | 1 | PASS |
| ASIC Verilator TAP hard reset and busy recovery | 1 | 1 | PASS |
| ASIC Icarus U-mode trigger/EBREAK and running abstract rejection | 1 | 1 | PASS |
| ASIC Icarus SBA read-on-data and autoincrement | 1 | 1 | PASS |
| ASIC Icarus TAP hard reset and busy recovery | 1 | 1 | PASS |
| DM stall/fault/sticky error Verilator | 1 | 1 | PASS |
| DM stall/fault/sticky error Icarus | 1 | 1 | PASS |
| RTL OpenOCD mixed program signature | 1 | 1 | PASS |
| Nangate45 gate OpenOCD mixed program signature | 1 | 1 | PASS |
| Core control, counter and GPR operand bound 12 SMT | 1 | 1 | PASS |
| 16-line shared memory control bound 12 | 1 | 1 | PASS |
| 16-line shadow word data bound 7 | 1 | 1 | PASS |
| 16-line cache/physical data + byte-shadow inductive lemmas | 2 | 2 | PASS |
| PLIC/CLINT tick4 BMC and induction | 2 | 2 | PASS |
| PMP direct match: 2x32, 8x8, word bounds | 3 | 3 | PASS |
| PMP direct full 8-entry 32-bit SMT | 1 | 1 | PASS |
| PMP 3-port full 8-entry legal/invalid/disabled SMT | 1 | 1 | PASS |
| CLINT tick1 BMC and induction | 1 | 1 | PASS |

## RTL source coverage

| RTL | Line | Branch | Toggle |
| --- | ---: | ---: | ---: |
| `rtl/mcu_asic_top.sv` | — | — | 526/646 (81.4%) |
| `rtl/mcu_clint.sv` | 17/17 (100.0%) | 8/8 (100.0%) | 564/564 (100.0%) |
| `rtl/mcu_core.sv` | 107/113 (94.7%) | 156/186 (83.9%) | 5057/6516 (77.6%) |
| `rtl/mcu_debug.sv` | 32/32 (100.0%) | 56/56 (100.0%) | 941/1274 (73.9%) |
| `rtl/mcu_divider.sv` | 3/3 (100.0%) | 22/22 (100.0%) | 808/808 (100.0%) |
| `rtl/mcu_jtag_dtm.sv` | 36/36 (100.0%) | 52/52 (100.0%) | 442/442 (100.0%) |
| `rtl/mcu_plic.sv` | 17/17 (100.0%) | 16/16 (100.0%) | 284/330 (86.1%) |
| `rtl/mcu_pmp.sv` | 21/23 (91.3%) | 13/18 (72.2%) | 2644/2668 (99.1%) |
| `rtl/mcu_shared_memory.sv` | 15/16 (93.8%) | 39/44 (88.6%) | 1519/1772 (85.7%) |
| `rtl/mcu_soc.sv` | 3/3 (100.0%) | 14/14 (100.0%) | 1258/1572 (80.0%) |
| `rtl/mcu_sram_1rw.sv` | 2/2 (100.0%) | 6/6 (100.0%) | 170/170 (100.0%) |
| `rtl/rv_c_expander.sv` | 47/48 (97.9%) | 14/20 (70.0%) | 235/250 (94.0%) |

## 산정 기준

- 테스트 분야는 각 하위 검사의 통과율을 동일 비중으로 평균합니다. 대량의 vectors가 다른 검증을 압도하지 않도록 분야별 가중치를 고정했습니다.
- Code coverage는 동일한 RTL source point를 ASIC ISA/ACT, mixed instruction stream, 실제 JTAG platform 및 SRAM/PMP/divider/주변장치/DM 단위 모델에서 합쳐 계산합니다. 인스턴스별 원본 통계와 미실행 줄 번호는 검증 증거 JSON에 별도로 보관합니다.
- 의도된 misaligned trap 정책과 상충하는 upstream XFAIL은 별도로 기록합니다. Bounded 형식 검증에는 명시된 깊이가 적용되며 귀납 증명에는 명시된 초기 상태·프로토콜 가정이 적용됩니다. 종료되지 않은 증명은 미완료로 계산합니다.
- 점수는 이 프로젝트의 검증 범위와 진행도를 비교하기 위한 지표입니다. 실제 silicon sign-off에는 별도의 물리 및 타이밍 검증이 필요합니다.
