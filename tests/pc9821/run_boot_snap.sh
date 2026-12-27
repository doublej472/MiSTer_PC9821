#!/usr/bin/env bash
# The boot tier built --savable (tb_pc9821_boot_snap.sv, no timing controls) with the snapshot driver
# tests/pc9821/snap_main.cpp.
#
#   bash tests/pc9821/run_boot_snap.sh                      the round-trip proof (BOOT_SNAP: PASS)
#   bash tests/pc9821/run_boot_snap.sh --compile-only       build only
#   bash tests/pc9821/run_boot_snap.sh --run [plusargs...]  one run with the driver's plusargs
#                                                           (snap_main.cpp lists them)
#
# The proof: one uninterrupted run saves the model when CPU_RUN is released and again in the middle
# of POST and hashes its final state; two runs restored from those snapshots must report the same
# CYCLES line and the same final-state hash. Then the CPU Speed knob: 33 MHz selected after the
# restore at CPU_RUN must end in the state of a run that selects 33 MHz from the first cycle. Snapshots go to $SNAP_DIR (default build/boot_snap/snap).
#
# The snapshot key is the sha256 of the generated model (the RTL, the Verilator version and flags as
# they reach C++), the driver, the compiler and every $readmem image the model loads before a save.
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
BUILD=tests/pc9821/build
RUN=$BUILD/boot_snap
OBJ=$RUN/obj
mkdir -p "$RUN"
COMPILE_ONLY=0
RUN_ONLY=0
ARGS=()
for arg in "$@"; do
  case "$arg" in
    --compile-only) COMPILE_ONLY=1 ;;
    --run) RUN_ONLY=1 ;;
    *) [[ $RUN_ONLY == 1 ]] || { echo "$0: unknown argument: $arg" >&2; exit 2; }; ARGS+=("$arg") ;;
  esac
done

./tests/pc9821/diagnostic/build.py --out "$RUN/diagnostic_pack.bin" --mem "$RUN/diagnostic_pack.mem" >/dev/null
for hex in ucode.hex dispatch_op.hex dispatch_grp.hex; do
  ln -sfn "$ROOT/src/z486/$hex" "$RUN/$hex"
done

source tests/pc9821/z486_rtl.sh
RTL=("${PC9821_Z486_RTL[@]}" tests/pc9821/tb_pc9821_boot_snap.sv tests/pc9821/sdram_backend_model.sv)

VFLAGS=(--cc --exe --build --savable -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-SYNCASYNCNET -Wno-MULTIDRIVEN
  -CFLAGS -DVM_TOP=Vtb_pc9821_boot_snap)
build() {
  verilator "${VFLAGS[@]}" -I"$Z" -I"$X" --top-module tb_pc9821_boot_snap --Mdir "$OBJ" \
    -o Vtb_pc9821_boot_snap "${RTL[@]}" "$ROOT/tests/pc9821/snap_main.cpp" > "$RUN/build.log" 2>&1
}
# A stale precompiled header in the object directory fails the C++ build; one clean rebuild clears it.
build || { grep -q "PCH files were found, but they were invalid" "$RUN/build.log" && rm -rf "$OBJ" && build; } || {
  tail -30 "$RUN/build.log" >&2; exit 1; }

KEY=$( { verilator --version; ${CXX:-g++} --version | head -1
         printf '%s\n' "${VFLAGS[@]}"
         (cd "$OBJ" && cat $(ls Vtb_pc9821_boot_snap*.cpp Vtb_pc9821_boot_snap*.h | sort))
         cat tests/pc9821/snap_main.cpp
         for f in diagnostic_pack.mem ucode.hex dispatch_op.hex dispatch_grp.hex; do cat "$RUN/$f"; done
       } | sha256sum | cut -c1-32)
echo "$KEY" > "$RUN/snap.key"
if [[ $COMPILE_ONLY == 1 ]]; then
  echo "BOOT_SNAP: COMPILE OK (key $KEY)"
  exit 0
fi
sim() { (cd "$RUN" && timeout "${BENCH_TIMEOUT_INT:-300}" ./obj/Vtb_pc9821_boot_snap +SNAP_KEY="$KEY" "$@"); }
if [[ $RUN_ONLY == 1 ]]; then
  sim "${ARGS[@]}"
  exit
fi

SNAP=$(realpath -m "${SNAP_DIR:-$RUN/snap}")
mkdir -p "$SNAP"
MID=1300001
verdict() { grep -E '^(CYCLES used=|SNAP final state:|TB_PC9821_BOOT_SNAP: PASS)' "$1"; }
sim +STATE_HASH +SAVE="$SNAP/cpurun.zst" > "$RUN/full.log"
sim +STATE_HASH +SAVE="$SNAP/mid.zst" +SAVE_AT=$MID > "$RUN/full_mid.log"
sim +STATE_HASH +RESTORE="$SNAP/cpurun.zst" > "$RUN/from_cpurun.log"
sim +STATE_HASH +RESTORE="$SNAP/mid.zst" > "$RUN/from_mid.log"
sim +STATE_HASH +SPEED=1 > "$RUN/speed1.log"
sim +STATE_HASH +SPEED=1 +RESTORE="$SNAP/cpurun.zst" > "$RUN/speed1_from_cpurun.log"
grep -h '^SNAP ' "$RUN"/full.log "$RUN"/full_mid.log "$RUN"/from_cpurun.log "$RUN"/from_mid.log
REF=$(verdict "$RUN/full.log")
[[ $(wc -l <<<"$REF") == 3 ]] || { echo "BOOT_SNAP: FAIL - the uninterrupted run did not pass (see $RUN/full.log)" >&2; exit 1; }
echo "$REF"
for log in full_mid from_cpurun from_mid; do
  if [[ "$(verdict "$RUN/$log.log")" != "$REF" ]]; then
    echo "BOOT_SNAP: FAIL - $log differs from the uninterrupted run:" >&2
    diff <(echo "$REF") <(verdict "$RUN/$log.log") >&2
    exit 1
  fi
done
REF1=$(verdict "$RUN/speed1.log")
[[ $(wc -l <<<"$REF1") == 3 && "$REF1" != "$REF" ]] || {
  echo "BOOT_SNAP: FAIL - the 33 MHz run did not pass, or did not differ from Full (see $RUN/speed1.log)" >&2; exit 1; }
if [[ "$(verdict "$RUN/speed1_from_cpurun.log")" != "$REF1" ]]; then
  echo "BOOT_SNAP: FAIL - 33 MHz selected after the restore differs from 33 MHz from the first cycle:" >&2
  diff <(echo "$REF1") <(verdict "$RUN/speed1_from_cpurun.log") >&2
  exit 1
fi
echo "BOOT_SNAP: PASS (runs restored at CPU_RUN and at posedge $MID end in the uninterrupted run's state; 33 MHz selected at the restore ends as 33 MHz from reset)"
