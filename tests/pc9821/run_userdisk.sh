#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
BUILD=tests/pc9821/build
RUN_DIR=$BUILD/userdisk
OBJ=$RUN_DIR/obj
mkdir -p "$RUN_DIR"

IMAGE=${PC98_USERDISK:-}
SECTORS=32768
COMPILE_ONLY=0
IMAGE_FROM_ARG=0
for arg in "$@"; do
  case "$arg" in
    --compile-only) COMPILE_ONLY=1 ;;
    *)
      if [[ $IMAGE_FROM_ARG == 0 ]]; then IMAGE=$arg; IMAGE_FROM_ARG=1; else SECTORS=$arg; fi
      ;;
  esac
done
RUN_ARGS=()
if [[ -n "${CYCLES:-}" ]]; then RUN_ARGS+=(+CYCLES=$CYCLES); fi
#   TB_ARGS="+STOP_AT_PC=000fc6b5" bash tests/pc9821/run_userdisk.sh <image>
if [[ -n "${TB_ARGS:-}" ]]; then read -r -a _extra <<< "$TB_ARGS"; RUN_ARGS+=("${_extra[@]}"); fi
USERDISK_IMG_FILE=${USERDISK_IMG_FILE:-0}

LATE_MOUNT=${USERDISK_LATE_MOUNT:-0}

# The CPU IO port timing variant (USERDISK_IO=xe10): the same source built with -DIO_XE10, which
# ties the tier's pc9821_system io_timing_xe10 input high - the OSD's CPU IO port timing field at
# Xe10, the machine's measured access TIMES (docs/probes/XE10T-XE10.TXT /IO).
IO_VARIANT=${USERDISK_IO:-fast}
IO_DEFINE=()
VARIANT_SUFFIX=""
if [[ $LATE_MOUNT == 1 ]]; then
  VARIANT_SUFFIX="-late"
fi
if [[ $IO_VARIANT == xe10 ]]; then
  VARIANT_SUFFIX="$VARIANT_SUFFIX-xe10"
  IO_DEFINE=(-DIO_XE10)
fi
if [[ ${USERDISK_CD:-0} == 1 ]]; then
  VARIANT_SUFFIX="$VARIANT_SUFFIX-cd"
fi
if [[ ${USERDISK_SDPH:-0} == 1 ]]; then
  VARIANT_SUFFIX="$VARIANT_SUFFIX-sdph"
fi
FREQ_DEFINE=()
if [[ -n ${USERDISK_SYSFREQ:-} ]]; then
  VARIANT_SUFFIX="$VARIANT_SUFFIX-f$USERDISK_SYSFREQ"; FREQ_DEFINE+=(-DTB_SYS_FREQ="$USERDISK_SYSFREQ")
fi
if [[ -n ${USERDISK_CACHE_BITS:-} ]]; then
  VARIANT_SUFFIX="$VARIANT_SUFFIX-c$USERDISK_CACHE_BITS"; FREQ_DEFINE+=(-DTB_CACHE_BITS="$USERDISK_CACHE_BITS")
fi
if [[ -n $VARIANT_SUFFIX ]]; then
  RUN_DIR=$BUILD/userdisk$VARIANT_SUFFIX
  OBJ=$RUN_DIR/obj
  mkdir -p "$RUN_DIR"
fi

#   PC98_PACK   the pack. Defaults to build/pc98pack.bin.
# The ITF and main BIOS select the banks through port 0x043F and then execute what 0xF8000 shows
# (BANK4@0x253E/0x2551 select bank 3/4, BANK6@0x5308 writes 0xE2 and copies 0x21F8 words out of the
# window), so a pack built without them hands the guest 0xFF where its own code should be.
PACK=${PC98_PACK:-build/pc98pack.bin}
if [[ ! -f "$PACK" ]] && [[ $COMPILE_ONLY == 1 ]]; then
  echo "note: compile-only, and no pack at $PACK: not needed to elaborate the tier" >&2
elif [[ ! -f "$PACK" ]]; then
  echo "SKIPPED (no firmware pack): $PACK does not exist." >&2
  echo "Build one from your own dumps, then re-run:" >&2
  echo "  make pack PC98_DUMPS=/path/to/your/dumps" >&2
  echo "or point PC98_PACK at a pack you already have." >&2
  exit 2
fi
PACK_MEM=${PACK%.*}.mem
if [[ ! -f "$PACK_MEM" ]] && [[ $COMPILE_ONLY == 0 ]]; then
  echo "$PACK_MEM is missing: it is the benches' view of $PACK, written by 'make pack'." >&2
  echo "Rebuild the pair together:  make pack PC98_DUMPS=/path/to/your/dumps" >&2
  exit 2
fi
if [[ -f "$PACK" ]] && [[ -f "$PACK_MEM" ]]; then
ln -sfn "$(cd "$(dirname "$PACK")" && pwd)/$(basename "$PACK")" "$RUN_DIR/pc98pack.bin"
ln -sfn "$(cd "$(dirname "$PACK_MEM")" && pwd)/$(basename "$PACK_MEM")" "$RUN_DIR/pc98pack.mem"
echo "firmware pack: $PACK ($(stat -c %s "$PACK") bytes, sha256 $(sha256sum "$PACK" | cut -c1-16)...)"
fi

DUMPS=${PC98_DUMPS:-${PC98_BANKS:-}}
if [[ -n "$DUMPS" ]] && [[ -f "$PACK" ]] && [[ -f "$PACK_MEM" ]]; then
  rhythm_args=()
  if [[ -n "${PC98_RHYTHM:-}" ]]; then rhythm_args=(--rhythm "$PC98_RHYTHM"); fi
  python3 tools/images/check_pack.py \
    --pack "$PACK" \
    --mem "$PACK_MEM" \
    --itf "$DUMPS/BANK4.BIN" \
    --bios "$DUMPS/BIOS.ROM" \
    --ide "$DUMPS/BANK3.BIN" \
    --font "$DUMPS/FONT.ROM" \
    --banks "$DUMPS" \
    "${rhythm_args[@]}"
else
  echo "note: PC98_DUMPS/PC98_BANKS unset, so this run does not cross-check the pack"
  echo "      against your dumps; set it (or use 'make pack') to have it verified."
fi

if [[ -z "$IMAGE" ]] && [[ $COMPILE_ONLY == 0 ]]; then
  echo "usage: $0 <disk-image> [sectors] [--compile-only]" >&2
  echo "   or:  PC98_USERDISK=/path/to/disk.img $0" >&2
  echo "example: $0 /path/to/<your-disk>.img 32768" >&2
  echo "firmware comes from build/pc98pack.bin ('make pack'); PC98_PACK overrides it." >&2
  exit 1
fi
if [[ -n "$IMAGE" ]] && [[ ! -f "$IMAGE" ]]; then
  echo "$0: no such disk image: $IMAGE" >&2
  exit 1
fi

WORDS=$((SECTORS * 256))

DISK_MEM=$RUN_DIR/userdisk.mem
MEMKEY=$RUN_DIR/userdisk.mem.key
KEY="$(stat -c '%n %s %Y' "$IMAGE" 2>/dev/null || echo missing) sectors=$SECTORS words=$WORDS"
if [[ $COMPILE_ONLY == 1 ]]; then
  echo "note: compile-only, so the disk image and its .mem are not consulted" >&2
elif [[ -f "$DISK_MEM" && -f "$MEMKEY" && "$(cat "$MEMKEY" 2>/dev/null)" == "$KEY" ]]; then
  echo "==> reusing userdisk.mem ($SECTORS sectors; image unchanged since it was written)"
else
  echo "==> generating userdisk.mem from $IMAGE ($SECTORS sectors, $WORDS words)"
  python3 - "$IMAGE" "$SECTORS" "$DISK_MEM" <<'PY'
import sys
img, sectors, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
with open(img, "rb") as f:
    data = f.read(sectors * 512)
with open(out, "w") as o:
    for i in range(len(data) // 2):
        o.write(format(int.from_bytes(data[2*i:2*i+2], "little"), "04x") + "\n")
PY
  echo "$KEY" > "$MEMKEY"
fi

for hex in ucode.hex dispatch_op.hex dispatch_grp.hex; do
  ln -sfn "$ROOT/src/z486/$hex" "$RUN_DIR/$hex"
done

source tests/pc9821/z486_rtl.sh
RTL=("${PC9821_Z486_RTL[@]}" tests/pc9821/tb_pc9821_userdisk.sv)
if [[ ${USERDISK_SDPH:-0} == 1 ]]; then
  RTL+=(src/pc9821/core/pc9821_sdram_phase_ctl.sv src/pc9821/core/pc9821_sdram_dps.sv)
fi

verilator --binary --timing -j "${VERILATOR_JOBS:-8}" -O2 -Wall -Wno-fatal \
  -Wno-PINMISSING -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -Wno-SYNCASYNCNET \
  -DIMG_WORDS="$WORDS" \
  "${IO_DEFINE[@]}" "${FREQ_DEFINE[@]}" \
  $([[ $LATE_MOUNT == 1 ]] && echo -DLATE_MOUNT) \
  $([[ ${USERDISK_CD:-0} == 1 ]] && echo -DUSERDISK_CD) \
  $([[ ${USERDISK_SDPH:-0} == 1 ]] && echo -DUSERDISK_SDPH) \
  -I"$Z" -I"$X" --top-module tb_pc9821_userdisk --Mdir "$OBJ" "${RTL[@]}"

if [[ $COMPILE_ONLY == 1 ]]; then
  echo "USERDISK: COMPILE OK  (elaborated, not run)"
else
  if [[ $USERDISK_IMG_FILE == 1 ]]; then RUN_ARGS+=("+IMG_FILE=$(cd "$(dirname "$IMAGE")" && pwd)/$(basename "$IMAGE")"); fi
  USERDISK_LOG="$RUN_DIR/userdisk.log"
  (cd "$RUN_DIR" && timeout "${BENCH_TIMEOUT_INT:-600}" ./obj/Vtb_pc9821_userdisk "${RUN_ARGS[@]}") | tee "$USERDISK_LOG"
  if grep -qE '^(TB_PC9821_USERDISK: FAIL|[[:space:]]*(FAIL|MISMATCH))' "$USERDISK_LOG"; then
    echo "run_userdisk.sh: log contains a FAIL/MISMATCH line (see $USERDISK_LOG)" >&2
    exit 1
  fi
  if ! grep -qE '^TB_PC9821_USERDISK: (PASS[[:space:]]*$|MEASURED )' "$USERDISK_LOG"; then
    echo "run_userdisk.sh: missing 'TB_PC9821_USERDISK: PASS' / 'MEASURED' verdict (see $USERDISK_LOG)" >&2
    exit 1
  fi
fi
