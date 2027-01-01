#!/usr/bin/env bash
# The integrated boot tier: the diagnostic pack through the real CPU/memory/IO path.
#
#   bash tests/pc9821/run_boot.sh                 build and run (golden CYCLES used=1722164)
#   bash tests/pc9821/run_boot.sh --compile-only  elaborate the tier only, no run
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
BUILD=tests/pc9821/build
RUN_DIR=$BUILD/boot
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
     tests/pc9821/sdram_backend_model.sv)

verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET \
  -I"$Z" -I"$X" --top-module tb_pc9821_boot --Mdir "$OBJ" "${RTL[@]}"

BOOT_LOG="$RUN_DIR/boot.log"
if [[ $COMPILE_ONLY == 1 ]]; then
  echo "BOOT: COMPILE OK  (elaborated, not run)"
  exit 0
fi
(cd "$RUN_DIR" && timeout "${BENCH_TIMEOUT_INT:-300}" ./obj/Vtb_pc9821_boot) | tee "$BOOT_LOG"

if ! grep -qE '^CYCLES used=1722164 of 20000000 .*backend= *real timing$' "$BOOT_LOG"; then
  echo "run_boot.sh: the boot did not report the required 'CYCLES used=1722164 ... backend=real timing' line" >&2
  exit 1
fi
if ! grep -qE '^TB_PC9821_BOOT: PASS[[:space:]]*$' "$BOOT_LOG"; then
  echo "run_boot.sh: the boot did not print 'TB_PC9821_BOOT: PASS'" >&2
  exit 1
fi
if grep -qE '^[[:space:]]*(FAIL|MISMATCH)' "$BOOT_LOG"; then
  echo "run_boot.sh: boot log contains a FAIL/MISMATCH line" >&2
  exit 1
fi
