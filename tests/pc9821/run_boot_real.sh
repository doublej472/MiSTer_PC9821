#!/usr/bin/env bash
# The integrated boot tier on the REAL SDRAM controller (tb_pc9821_boot.sv with BOOT_REAL_SDRAM):
# the same diagnostic-pack boot as run_boot.sh, with every memory access through src/memory/sdram.v.
#   bash tests/pc9821/run_boot_real.sh                 build and run
#   bash tests/pc9821/run_boot_real.sh --compile-only  elaborate only
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
BUILD=tests/pc9821/build
RUN_DIR=$BUILD/boot_real
OBJ=$RUN_DIR/obj
mkdir -p "$RUN_DIR"
if [[ "${BENCH_CCACHE:-1}" != "0" && -z "${OBJCACHE:-}" ]] && command -v ccache >/dev/null 2>&1; then
  export OBJCACHE=ccache
fi
COMPILE_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --compile-only) COMPILE_ONLY=1 ;;
    *) echo "$0: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

./tests/pc9821/diagnostic/build.py \
  --out "$RUN_DIR/diagnostic_pack.bin" \
  --mem "$RUN_DIR/diagnostic_pack.mem"
for hex in ucode.hex dispatch_op.hex dispatch_grp.hex; do
  ln -sfn "$ROOT/src/z486/$hex" "$RUN_DIR/$hex"
done

source tests/pc9821/z486_rtl.sh
RTL=("${PC9821_Z486_RTL[@]}" tests/pc9821/tb_pc9821_boot.sv \
     tests/pc9821/sdram_backend_model.sv \
     src/memory/sdram.v src/memory/sdram_backend.sv \
     tests/pc9821/sdram_chip_model.sv)

verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET +define+BOOT_REAL_SDRAM \
  -I"$Z" -I"$X" --top-module tb_pc9821_boot --Mdir "$OBJ" "${RTL[@]}"

BOOT_LOG="$RUN_DIR/boot_real.log"
if [[ $COMPILE_ONLY == 1 ]]; then
  echo "BOOT_REAL: COMPILE OK  (elaborated, not run)"
  exit 0
fi
(cd "$RUN_DIR" && timeout "${BENCH_TIMEOUT_INT:-300}" ./obj/Vtb_pc9821_boot) | tee "$BOOT_LOG"

if ! grep -qE '^CYCLES used=[0-9]+ of 20000000 .*backend=real controller$' "$BOOT_LOG" ||
   ! grep -qE '^CYCLES ASSERTED' "$BOOT_LOG"; then
  echo "run_boot_real.sh: the real-controller boot did not complete with its CYCLES line" >&2
  exit 1
fi
if ! grep -qE '^TB_PC9821_BOOT: PASS[[:space:]]*$' "$BOOT_LOG"; then
  echo "run_boot_real.sh: the boot did not print 'TB_PC9821_BOOT: PASS'" >&2
  exit 1
fi
if grep -qE '^[[:space:]]*(FAIL|MISMATCH)' "$BOOT_LOG"; then
  echo "run_boot_real.sh: boot_real log contains a FAIL/MISMATCH line" >&2
  exit 1
fi
