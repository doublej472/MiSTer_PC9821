#!/usr/bin/env bash
# The DMA-snoop throttle tier: DMA writes the backend accepts in a gated (cpu_ce=0) CPU run
# still invalidate every line they land in.
#   bash tests/pc9821/run_dma_snoop_throttle.sh                 build and run (TB_PC9821_DMA_SNOOP_THROTTLE: PASS)
#   bash tests/pc9821/run_dma_snoop_throttle.sh --compile-only  elaborate the tier only, no run
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
BUILD=tests/pc9821/build
RUN_DIR=$BUILD/dma_snoop_throttle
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

./tests/pc9821/diagnostic/build.py --itf-src tests/pc9821/dma_snoop_guest.s \
  --out "$RUN_DIR/dma_snoop_pack.bin" --mem "$RUN_DIR/dma_snoop_pack.mem"
for hex in ucode.hex dispatch_op.hex dispatch_grp.hex; do
  ln -sfn "$ROOT/src/z486/$hex" "$RUN_DIR/$hex"
done

source tests/pc9821/z486_rtl.sh
RTL=("${PC9821_Z486_RTL[@]}" tests/pc9821/tb_pc9821_dma_snoop_throttle.sv \
     tests/pc9821/sdram_backend_model.sv)

verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET \
  -I"$Z" -I"$X" --top-module tb_pc9821_dma_snoop_throttle --Mdir "$OBJ" "${RTL[@]}"

if [[ $COMPILE_ONLY == 1 ]]; then
  echo "DMA_SNOOP_THROTTLE: COMPILE OK  (elaborated, not run)"
  exit 0
fi
LOG="$RUN_DIR/dma_snoop_throttle.log"
(cd "$RUN_DIR" && timeout "${BENCH_TIMEOUT_INT:-1800}" ./obj/Vtb_pc9821_dma_snoop_throttle) | tee "$LOG"
if ! grep -qE '^TB_PC9821_DMA_SNOOP_THROTTLE: PASS[[:space:]]*$' "$LOG"; then
  echo "run_dma_snoop_throttle.sh: missing 'TB_PC9821_DMA_SNOOP_THROTTLE: PASS' (see $LOG)" >&2
  exit 1
fi
if grep -qE '^[[:space:]]*(FAIL|MISMATCH)' "$LOG"; then
  echo "run_dma_snoop_throttle.sh: log contains a FAIL/MISMATCH line (see $LOG)" >&2
  exit 1
fi
