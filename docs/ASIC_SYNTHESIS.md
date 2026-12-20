# CM23_SAME 2단계 ASIC 합성 가이드

| 항목 | 설정 |
| --- | --- |
| 합성 top | `mcu_asic_top` |
| RTL 파일 목록 | `rtl/files.f` |
| 코어 클록 포트 | `clk_i` |
| STA 클록 이름 및 제약 | `core_clk`, **2.500 ns (400 MHz 목표)** |
| 리셋 | `rst_ni`, active-low, 시스템 로직은 코어 클록 에지에서 샘플 |
| 기본 ROM | 4 KiB, `0x0001_0000`, `ROM_INIT` 이미지, 리셋 PC 동일 |
| 기본 SRAM | **4096 word × 32 bit × 4뱅크**, 64 KiB, `0x8000_0000` |
| JTAG | `DEBUG=1`로 디버그 포함 합성, 코어와 별도의 `jtag_tck_i` |
| 명령어 메모리 인터페이스 | 64-bit 정렬 읽기 (인접한 32-bit 뱅크 2개), 16-line/128-byte fetch buffer 및 순차 선행 읽기 |
| 데이터 메모리 인터페이스 | 32-bit, byte write enable, 1사이클 동기 응답 |

## 블록 다이어그램

![공용 버스의 M/S 연결과 JTAG Debug Module](diagrams/asic_jtag_connections.png)

![2단계 코어의 F/F, GPR·CSR, JTAG 정지 및 레지스터 접근](diagrams/asic_core_debug_registers_detailed.png)

위 상세 그림은 초기 2단계 공용 버스 구조의 기록입니다. 최적화 후 IF/EX operand latch와 retire bypass는 [최신 구조](OPTIMIZATION_2P5NS.md#최종-구조)에 반영했습니다.

## 포트와 사이클

코어는 2단계 고정입니다. Fetch와 데이터 주소의 발행은 공용 버스에서 중재하고 LOAD/STORE 및 MMIO를 우선합니다. 주소 중재와 뱅크 선택은 조합 회로입니다. 매크로가 주소를 받는 에지와 코어가 결과를 기록하는 에지 사이가 1사이클입니다. 응답 대상·뱅크·fetch 주소를 저장하는 레지스터는 매크로 수락 에지와 병렬로 갱신합니다.

2단계 EX는 LOAD 응답까지 해당 명령을 유지합니다. IF에서 압축 명령을 확장하고 opcode 및 GPR operand를 취출합니다. 현 EX의 retire 결과를 다음 IF/EX operand 레지스터로 bypass하므로 LOAD 응답 이후에도 추가적인 의존성 bubble이 생기지 않습니다. 공용 버스 경합은 요청 수락 전 대기입니다. 명령어 fetch는 8-byte 정렬된 두 word를 병렬 읽고 16개 line의 주소 태그와 데이터를 저장합니다. 8-byte 경계를 걸치는 32비트 명령은 추가 단어를 가져옵니다. 분기 목표의 선행 fetch는 EX에서 결정하며, SRAM 쓰기는 겹치는 fetch word의 valid bit를 무효화합니다. PMP는 실제 취출하는 명령어의 각 halfword를 검사합니다. [현재 IF/EX 블록 다이어그램](OPTIMIZATION_2P5NS.md#최종-구조)을 참조합니다.

## SRAM 매크로 규격

뱅크마다 **동기식 1RW, 4096×32, 주소 12비트, 4개 byte write enable**을 사용합니다. 읽기 또는 쓰기 하나를 클록 에지에 수락하고, 읽기 데이터는 그 에지 이후에 유효해야 합니다. 읽기 출력을 추가로 한 번 더 등록하는 매크로 모드는 이 인터페이스에 맞지 않습니다. 데이터의 동시 읽기·쓰기는 요구하지 않습니다.

| 논리 핀 | 연결 |
| --- | --- |
| `clk_i` | 코어 클록 |
| `en_i` | 뱅크 선택 및 요청 유효, active-high |
| `write_i` | 1 쓰기, 0 읽기 |
| `addr_i[11:0]` | SRAM 주소의 `[15:4]` |
| `wdata_i[31:0]`, `rdata_o[31:0]` | 쓰기 및 읽기 데이터 |
| `wstrb_i[3:0]` | active-high, 비트 0은 데이터 `[7:0]` |

SRAM 주소의 `[3:2]`가 뱅크를 선택합니다. 명령어 fetch는 뱅크 0/1 또는 2/3을 동시에 읽으며, LOAD/STORE는 하나의 뱅크만 액세스합니다. RTL 시뮬레이션에는 `mcu_sram_1rw`의 추론 메모리를 사용합니다. `MCU_ASIC_SRAM`을 정의하면 대신 `mcu_sram_macro_4096x32` 블랙박스 네 개를 생성합니다. 파운드리 매크로의 포트 이름이나 극성이 다르면 `rtl/mcu_sram_1rw.sv`에서 매핑합니다. 예를 들어 active-low chip enable과 byte write mask는 해당 핀에 맞게 반전합니다. 매크로의 Liberty, LEF, GDS와 전원·테스트 핀 연결은 실제 메모리 컴파일러 출력에 맞춥니다. SRAM 값은 리셋으로 초기화하지 않으므로 부팅 펌웨어에서 초기화합니다.

## 바로 실행

저장소 루트에서 GCC, Icarus, Yosys와 Slang 플러그인이 PATH에 잡힌 상태로 실행합니다.

```sh
python sim/platform_smoke.py
yosys -m slang -s synth/mcu_asic_top.ys
yosys -m slang -s synth/mcu_asic_nangate45.ys
```

테스트가 `build/platform/boot.hex`를 만들고, 범용 합성은 이 이미지로 `build/mcu_asic_top_generic.v`를 생성합니다. 생산용으로는 스크립트의 `ROM_INIT`을 실제 부트 이미지로 지정합니다. 스크립트는 SRAM 블랙박스가 정확히 네 개인지 확인합니다. Nangate45 스크립트에는 `DEBUG=1`, `FETCH_LINES=16`, 2.5 ns 매핑 목표, `-nordff` 및 `synth/abc_balance.abc` 균형 매핑이 적용되며 `build/nangate45.lib`가 필요합니다. `-nordff`는 명시한 logic ROM address register의 위치를 합성 중 보존합니다. 매핑 출력은 `build/mcu_asic_nangate45.v`입니다.

Icarus에서 공용 버스 top의 부트 ROM, SRAM 코드 실행, CLINT·PLIC 인터럽트, JTAG SRAM 읽기·쓰기를 시험했습니다. 공용 버스의 1사이클 SRAM 응답과 한 번에 한 요청만 발행하는 제어도 확인했습니다. Yosys 합성과 구조 검사에서 SRAM 블랙박스 네 개를 확인했습니다.

## 대상 공정 매핑과 STA

표준셀 Liberty로 매핑할 때는 스크립트의 `synth` 이후, `write_verilog` 이전에 `dfflibmap -liberty <stdcell.lib>`와 `abc -liberty <stdcell.lib>`를 적용합니다. `synth -noabc`로 앞 단계의 범용 ABC 매핑을 생략할 수 있습니다. OpenSTA 등의 타이밍 분석에는 매핑된 넷리스트, 표준셀 Liberty와 SRAM Liberty를 읽고 `synth/mcu_asic_top.sdc`를 적용합니다. 시스템 I/O 지연, 실제 클록 불확실성, JTAG 클록·CDC 제약, CTS 및 배선 기생성분은 대상 통합에 맞춰 추가합니다.

400 MHz에서 별도로 확인할 경로는 **코어 → PMP·버스 중재 → SRAM 주소·enable·쓰기 마스크 setup**과 **SRAM 출력 → 뱅크 mux·LOAD 데이터 정렬 → GPR 쓰기 setup**입니다. 명령어 경로는 SRAM 출력 → fetch 조립·압축 명령 확장 → IF/EX 레지스터를 확인합니다. 클록 제약은 목표이며, 대상 공정 표준셀과 SRAM Liberty로 확인한 STA 수치가 달성 여부를 결정합니다. 공개 기술 매핑 및 검증 결과는 [ASIC 검증 결과](ASIC_VERIFICATION.md)를 참조합니다.
