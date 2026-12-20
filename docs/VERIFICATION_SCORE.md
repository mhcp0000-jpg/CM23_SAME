# ASIC 검증 종합 점수

**92.99 / 100점**

공개 도구 기반 RTL 프로토타입 검증 점수입니다. PDK, SRAM macro, 물리 sign-off 결과는 별도 평가합니다.

| 검증 분야 | 달성률 | 배점 | 획득 점수 |
| --- | ---: | ---: | ---: |
| ISA 및 ACT | 100.00% | 20 | 20.00 |
| 독립 참조 및 Sail 차등 | 100.00% | 15 | 15.00 |
| 메모리/PMP 무작위 검증 | 100.00% | 10 | 10.00 |
| 시스템 및 디버그 | 100.00% | 15 | 15.00 |
| Formal 속성 | 71.43% | 15 | 10.71 |
| Code coverage (line) | 96.13% | 10 | 9.61 |
| Code coverage (branch) | 86.88% | 8 | 6.95 |
| Code coverage (toggle) | 81.58% | 7 | 5.71 |
| **총점** | | **100** | **92.99** |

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
| PMP independent natural reference | 240,000 | 240,000 | PASS |
| Icarus SRAM cache 23a51234 | 100,000 | 100,000 | PASS |
| Icarus SRAM cache aff32102 | 100,000 | 100,000 | PASS |
| Icarus SRAM cache 5432e1ab | 100,000 | 100,000 | PASS |
| Verilator SRAM cache | 100,000 | 100,000 | PASS |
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
| Core control, counter and GPR operand bound 8 | 1 | 1 | PASS |
| 16-line shared memory control bound 12 | 1 | 1 | PASS |
| 16-line shadow word data bound 7 | 1 | 1 | PASS |
| 16-line shadow word data bound 10 | 0 | 1 | INCONCLUSIVE |
| CLINT/PLIC bounded properties | 2 | 2 | PASS |
| PMP direct match: 2x32, 8x8, word bounds | 3 | 3 | PASS |
| PMP direct full 8-entry 32-bit SAT | 0 | 1 | INCONCLUSIVE |

## RTL source coverage

| RTL | Line | Branch | Toggle |
| --- | ---: | ---: | ---: |
| `rtl/mcu_asic_top.sv` | — | — | 526/646 (81.4%) |
| `rtl/mcu_clint.sv` | 17/17 (100.0%) | 8/8 (100.0%) | 435/564 (77.1%) |
| `rtl/mcu_core.sv` | 107/113 (94.7%) | 154/186 (82.8%) | 5015/6516 (77.0%) |
| `rtl/mcu_debug.sv` | 31/32 (96.9%) | 51/56 (91.1%) | 872/1274 (68.4%) |
| `rtl/mcu_divider.sv` | 3/3 (100.0%) | 22/22 (100.0%) | 808/808 (100.0%) |
| `rtl/mcu_jtag_dtm.sv` | 35/36 (97.2%) | 48/52 (92.3%) | 439/442 (99.3%) |
| `rtl/mcu_plic.sv` | 17/17 (100.0%) | 16/16 (100.0%) | 184/330 (55.8%) |
| `rtl/mcu_pmp.sv` | 21/23 (91.3%) | 12/18 (66.7%) | 2443/2668 (91.6%) |
| `rtl/mcu_shared_memory.sv` | 15/16 (93.8%) | 39/44 (88.6%) | 1519/1772 (85.7%) |
| `rtl/mcu_soc.sv` | 3/3 (100.0%) | 14/14 (100.0%) | 1232/1572 (78.4%) |
| `rtl/mcu_sram_1rw.sv` | 2/2 (100.0%) | 6/6 (100.0%) | 170/170 (100.0%) |
| `rtl/rv_c_expander.sv` | 47/48 (97.9%) | 14/20 (70.0%) | 235/250 (94.0%) |

## 산정 기준

- 테스트 분야는 각 하위 검사의 통과율을 동일 비중으로 평균합니다. 대량의 vectors가 다른 검증을 압도하지 않도록 분야별 가중치를 고정했습니다.
- Code coverage는 동일한 RTL source point를 ASIC ISA/ACT, 실제 JTAG platform 및 SRAM/PMP/divider 단위 모델에서 합쳐 계산합니다. 인스턴스별 원본 통계와 미실행 줄 번호는 검증 증거 JSON에 별도로 보관합니다.
- 의도된 misaligned trap 정책과 상충하는 upstream XFAIL은 별도로 기록합니다. 형식 검증은 각 속성의 명시된 bound에 한정되며 종료되지 않은 증명은 미완료로 계산합니다.
- 점수는 이 프로젝트의 검증 범위와 진행도를 비교하기 위한 지표입니다. 실제 silicon sign-off에는 별도의 물리 및 타이밍 검증이 필요합니다.
