# JTAG 디버그 및 온칩 트레이스

mcu_soc의 DEBUG=1을 선택하면 JTAG TAP, DMI, 단일 hart Debug Module과 32개 실행 이벤트를 보관하는 원형 버퍼가 합성됩니다. 두 파이프라인에서 사용할 수 있습니다. DEBUG=0이 기본값입니다.

```mermaid
flowchart LR
    JTAG["JTAG 핀"] <--> TAP["TAP / DTM"]
    TAP <-->|DMI| DM["Debug Module"]
    DM <-->|halt · resume · step · GPR| CORE["RV32 코어"]
    DM <-->|hart 정지 중| SRAM["D 포트 SRAM 접근"]
    CORE -->|retire · trap| TRACE["32개 이벤트 원형 버퍼"]
    TRACE -->|DMI 읽기| DM
```

## 보드와 SRAM 연결

- JTAG 신호는 jtag_tck_i, jtag_tms_i, jtag_tdi_i, jtag_tdo_o입니다. 프로토타입 IDCODE는 0x00000001이며, 보드 구성에서는 JTAG_IDCODE를 해당 TAP에 배정한 값으로 설정합니다.
- 핀의 시스템 리셋은 TAP과 DMI 양쪽을 초기화합니다. 실물 통합에서 두 클록 도메인의 리셋 해제, 비동기 토글 동기화기와 bundled-data 경로에 대한 CDC 및 타이밍 제약을 적용해야 합니다.
- Debug Module의 시스템 버스 접근은 hart가 정지한 동안 DEBUG_RAM_BASE부터 DEBUG_RAM_BYTES 범위의 SRAM만 사용합니다. 이 창을 실제 SRAM에 맞춰 설정합니다. debug_bus_o가 높으면 대상은 split 응답 대신 d_ready_i 및 d_rdata_i/d_fault_i로 완료합니다. 읽기 데이터는 word lane에 맞춰 반환하고, 쓰기는 d_strb_o에 따라 적용합니다.
- 핀을 통해 해당 SRAM과 hart 상태에 접근할 수 있습니다. 제품에서 디버그 접근을 허용하는 정책이나 잠금이 정해지기 전에는 DEBUG=0으로 빌드합니다.

## 디버거 지원 범위

OpenOCD용 RISC-V Debug 0.13 호환 프로토타입입니다. halt/resume, single-step, GPR·DPC·DCSR, EBREAK 진입, 8/16/32-bit SRAM 접근을 제공합니다. EBREAK 소프트웨어 중단점은 실행 코드가 쓰기 가능한 메모리에 있고 DCSR의 해당 권한별 ebreak 설정이 켜져 있어야 합니다. 프로그램 버퍼, 하드웨어 주소 breakpoint/watchpoint 및 디버거 제어 시스템 리셋은 후속 항목입니다. SRAM 대기 중에는 진행 중인 명령이나 응답을 완료한 뒤 후속 실행을 차단하고 정지합니다.

| DMI 주소 | 트레이스 레지스터 |
| --- | --- |
| 0x70 | bit 0 기록 활성화, 쓰기 bit 1 clear, 읽기 [10:6] 다음 쓰기 슬롯 및 [16:11] 유효 엔트리 수 |
| 0x71 | 읽을 물리 슬롯 [4:0] |
| 0x72 | PC와 이벤트 종류. bit 0이 1이면 trap |
| 0x73 | retire인 경우 명령 인코딩, trap인 경우 cause |

버퍼가 차면 가장 오래된 엔트리부터 덮어씁니다. 버퍼가 가득 차면 다음 쓰기 슬롯이 가장 오래된 엔트리입니다. 순서가 고정된 스냅샷은 halt하거나 기록을 비활성화한 뒤 읽습니다. RTL은 기록 공간을 기다리며 실행을 정지하지 않습니다.

## 시뮬레이션

```sh
mkdir -p build
verilator --binary --timing --top-module debug_tb -GPIPELINED=0 --Mdir build/debug-2 -f rtl/files.f sim/debug_tb.sv
build/debug-2/Vdebug_tb
verilator --binary --timing --top-module debug_tb -GPIPELINED=1 --Mdir build/debug-3 -f rtl/files.f sim/debug_tb.sv
build/debug-3/Vdebug_tb
verilator --binary --timing --top-module debug_tb -DREMOTE_BITBANG --Mdir build/debug-openocd -f rtl/files.f sim/debug_tb.sv
python sim/openocd_smoke.py build/debug-openocd/Vdebug_tb
python sim/openocd_smoke.py build/debug-openocd/Vdebug_tb --gdb riscv-none-elf-gdb
```

Windows에서는 실행 파일명에 .exe를 사용합니다.

Verilator와 Icarus의 두 프로파일 JTAG 핀 테스트는 LOAD 응답 전 halt 요청, 응답 뒤 정확한 DPC, GPR 쓰기,
single-step 중 STORE 1회 실행, EBREAK 진입, SBA의 byte/halfword/word 접근과 트레이스 순환을 검사합니다.
LOAD fault가 halt 요청과 겹칠 때는 원래 PC와 cause가 트레이스에 들어가고 후속 명령은 실행되지 않는지 검사합니다.
OpenOCD 시험은 TAP 탐색, 계측된 PC의 single-step, SRAM 접근, 소프트웨어 브레이크포인트 설치·복원을 검사합니다.
GDB 시험은 OpenOCD에 연결해 single-step 이후 PC 및 SRAM 읽기·쓰기를 확인합니다.
3단계 코어의 디버그 활성·비활성 구성에서 Yosys SAT 제어 속성을 5사이클 범위로 검사했습니다.

```sh
iverilog -g2012 -s debug_tb -Pdebug_tb.PIPELINED=1 -o build/debug.vvp -f rtl/files.f sim/debug_tb.sv
vvp build/debug.vvp
```

Icarus에서 2단계를 검사할 때는 `-Pdebug_tb.PIPELINED=0`을 사용합니다.

## FPGA 측정 재현

ECP5-85K speed grade 8, 3단계 구성, 자동 핀 배치의 post-route 결과입니다.

| 구성 | 시스템 Fmax | TRELLIS_COMB | TRELLIS_FF |
| --- | ---: | ---: | ---: |
| 디버그 없는 기존 기준 | 36.14 MHz | 13,370 | 1,229 |
| 초기 디버그, GPR 쓰기 포트 분리 | 31.41 MHz | 17,952 | 2,546 |
| 최종 디버그, GPR 쓰기 포트 공유 | 32.24 MHz | 15,053 | 1,554 |

최종 구성은 30 MHz 목표를 통과했습니다.

```sh
mkdir -p build
yosys -m slang -s synth/ecp5_debug.ys
nextpnr-ecp5 --85k --package CABGA756 --speed 8 --json build/mcu_soc_debug_ecp5.json --textcfg build/debug-ecp5.config --lpf-allow-unconstrained --freq 30 --report build/debug-route.json
```

이 흐름은 FPGA 내부 클록을 비교합니다. 보드 SRAM과 JTAG의 외부 I/O 타이밍 및 ASIC 공정의 CDC와 STA는 대상 통합에서 확인해야 합니다.
