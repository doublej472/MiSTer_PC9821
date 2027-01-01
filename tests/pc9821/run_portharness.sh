#!/usr/bin/env bash
# Fast subsystem measurement: run a port script against the real I/O bus.
#   bash tests/pc9821/run_portharness.sh tests/pc9821/f3-port-ranges.txt
#   bash tests/pc9821/run_portharness.sh --compile-only
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
SCRIPT=""
EXTRA=()
COMPILE_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --compile-only) COMPILE_ONLY=1 ;;
    *) if [[ -z "$SCRIPT" ]]; then SCRIPT="$arg"; else EXTRA+=("$arg"); fi ;;
  esac
done
if [[ $COMPILE_ONLY == 0 ]]; then
  : "${SCRIPT:?usage: $0 <script>   (grammar: tb_pc9821_portharness.sv header)}"
fi
if [[ -n "$SCRIPT" ]]; then
  case "$SCRIPT" in /*) ;; *) SCRIPT="$ROOT/$SCRIPT" ;; esac
  [[ -f "$SCRIPT" ]] || { echo "no such script: $SCRIPT" >&2; exit 2; }
fi
RUN_DIR=tests/pc9821/build/portharness
mkdir -p "$RUN_DIR/obj"
if [[ "${BENCH_CCACHE:-1}" != "0" && -z "${OBJCACHE:-}" ]] && command -v ccache >/dev/null 2>&1; then
  export OBJCACHE=ccache
fi
IOBUS_RTL=(
  src/pc9821/storage/pc9821_fdc.sv
  src/pc9821/input/pc9821_mouse.sv
  src/pc9821/core/pc9821_ports_pkg.sv
  src/pc9821/core/pc9821_dmac.sv
  src/pc9821/core/pc9821_iobus_hit_decode.sv
  src/pc9821/core/pc9821_artic.sv
  src/pc9821/core/pc9821_iobus_wait.sv
  src/pc9821/core/pc9821_iobus_egc_regs.sv
  src/pc9821/core/pc9821_iobus_store.sv
  src/pc9821/core/pc9821_iobus.sv
  src/pc9821/core/pc9821_legacy_periph.sv
  src/pc9821/core/pc9821_device_select.sv
  tests/pc9821/pc9821_iobus_harness.sv
)
timeout "${BUILD_TIMEOUT_INT:-900}" verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET \
  --top-module tb_pc9821_portharness --Mdir "$RUN_DIR/obj" \
  "${IOBUS_RTL[@]}" tests/pc9821/tb_pc9821_portharness.sv
cd "$RUN_DIR"
if [[ $COMPILE_ONLY == 1 ]]; then
  echo "PORTHARNESS: COMPILE OK  (elaborated, not run)"
  exit 0
fi
timeout "${BENCH_TIMEOUT_INT:-300}" ./obj/Vtb_pc9821_portharness +SCRIPT="$SCRIPT" ${EXTRA[@]+"${EXTRA[@]}"}
