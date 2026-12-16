# Reproducing the Sail comparison

Build the upstream Sail RISC-V 0.16 C emulator and its static libraries. The source and build paths below refer to that checkout. The Sail compiler install must provide the Sail runtime headers. This driver links against the official model library and only supplies ELF, HTIF and CSV I/O.

```sh
mkdir -p build
c++ -std=gnu++17 -O1 -DACT4_SAIL_016 \
  -I"$SAIL_SRC/c_emulator" -I"$SAIL_SRC/dependencies/elfio" \
  -I"$SAIL_BUILD" -I"$SAIL_BUILD/c_emulator" -I"$SAIL_BUILD/config" \
  -I"$SAIL_BUILD/_deps/jsoncons-src/include" -I"$SAIL_LIB" \
  sim/sail/sail_rv32.cpp "$SAIL_SRC/c_emulator/riscv_callbacks_log.cpp" \
  "$SAIL_BUILD/c_emulator/libriscv_model.a" \
  "$SAIL_BUILD/dependencies/softfloat/libsoftfloat.a" \
  "$SAIL_BUILD/sail_runtime/libsail_runtime.a" -lgmp -o build/mcu_sail
python sim/regress.py --sail build/mcu_sail \
  --sail-config "$SAIL_BUILD/config/rv32d_v128_e32.json"
```

The test ELF exercises RV32IMC instructions and uses HTIF for completion. The comparison checks PC, instruction bits, GPR destination and value for every instruction through the RTL tohost completion. The model may complete its 64-bit HTIF write with one further store to the high word.
