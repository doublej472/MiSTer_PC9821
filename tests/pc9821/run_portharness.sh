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
source tests/pc9821/z486_rtl.sh
timeout "${BUILD_TIMEOUT_INT:-900}" verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET \
  -I"$Z" -I"$X" --top-module tb_pc9821_portharness --Mdir "$RUN_DIR/obj" \
  "${PC9821_Z486_RTL[@]}" tests/pc9821/tb_pc9821_portharness.sv
cd "$RUN_DIR"
if [[ $COMPILE_ONLY == 1 ]]; then
  echo "PORTHARNESS: COMPILE OK  (elaborated, not run)"
  exit 0
fi
timeout "${BENCH_TIMEOUT_INT:-300}" ./obj/Vtb_pc9821_portharness +SCRIPT="$SCRIPT" "${EXTRA[@]:-}"
