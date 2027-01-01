#!/usr/bin/env bash
# The VRAM-code tier: code run from a graphics window executes the bytes the window holds now, and
# runs no slower than on the Xe10.
#   bash tests/pc9821/run_vram_code.sh                 build and run (TB_PC9821_VRAM_CODE: PASS)
#   bash tests/pc9821/run_vram_code.sh --compile-only  elaborate the tier only, no run
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
BUILD=tests/pc9821/build
RUN_DIR=$BUILD/vram_code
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

./tests/pc9821/diagnostic/build.py --itf-src tests/pc9821/vram_code_guest.s \
  --out "$RUN_DIR/vram_code_pack.bin" --mem "$RUN_DIR/vram_code_pack.mem"
for hex in ucode.hex dispatch_op.hex dispatch_grp.hex; do
  ln -sfn "$ROOT/src/z486/$hex" "$RUN_DIR/$hex"
done

source tests/pc9821/z486_rtl.sh
RTL=("${PC9821_Z486_RTL[@]}" tests/pc9821/tb_pc9821_vram_code.sv \
     tests/pc9821/sdram_backend_model.sv)

verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET \
  -I"$Z" -I"$X" --top-module tb_pc9821_vram_code --Mdir "$OBJ" "${RTL[@]}"

if [[ $COMPILE_ONLY == 1 ]]; then
  echo "VRAM_CODE: COMPILE OK  (elaborated, not run)"
  exit 0
fi
LOG="$RUN_DIR/vram_code.log"
(cd "$RUN_DIR" && timeout "${BENCH_TIMEOUT_INT:-1800}" ./obj/Vtb_pc9821_vram_code) | tee "$LOG"
if ! grep -qE '^TB_PC9821_VRAM_CODE: PASS[[:space:]]*$' "$LOG"; then
  echo "run_vram_code.sh: missing 'TB_PC9821_VRAM_CODE: PASS' (see $LOG)" >&2
  exit 1
fi
if grep -qE '^[[:space:]]*(FAIL|MISMATCH)' "$LOG"; then
  echo "run_vram_code.sh: log contains a FAIL/MISMATCH line (see $LOG)" >&2
  exit 1
fi
