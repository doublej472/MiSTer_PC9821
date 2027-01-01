#!/usr/bin/env bash
# Compile the integrated tiers and key define variants and stop. No simulation, no disk, no pack.
#
#   bash tests/pc9821/run_integrated_build.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD

FAILED=()
BUILT=()
echo "==> compile-only: the integrated tiers and define variants, which tools/bench.py --all cannot build"

build_tier() {
  local name=$1 runner=$2; shift 2
  local log start
  log=$(mktemp)
  start=$SECONDS
  BUILT+=("$name")
  if env "$@" bash "tests/pc9821/$runner" --compile-only >"$log" 2>&1; then
    printf '%-20s %s (%ss)\n' "$name" "COMPILE OK" "$((SECONDS - start))"
  else
    printf '%-20s %s (%ss)\n' "$name" "COMPILE FAILED" "$((SECONDS - start))"
    tail -40 "$log" | sed 's/^/    /'
    FAILED+=("$name")
  fi
  rm -f "$log"
}

for pair in "boot run_boot.sh" "boot_real run_boot_real.sh" "portharness run_portharness.sh" \
            "userdisk run_userdisk.sh" "throttle run_throttle.sh" \
            "dma_snoop_throttle run_dma_snoop_throttle.sh" "vram_code run_vram_code.sh" \
            "boot_snap run_boot_snap.sh"; do
  set -- $pair
  if [[ ! -f "tests/pc9821/$2" ]]; then
    echo "no such runner: tests/pc9821/$2" >&2
    exit 2
  fi
  build_tier "$1" "$2"
done

build_tier "userdisk_cd"   "run_userdisk.sh" USERDISK_CD=1
build_tier "userdisk_sdph" "run_userdisk.sh" USERDISK_SDPH=1
build_tier "userdisk_late" "run_userdisk.sh" USERDISK_LATE_MOUNT=1
build_tier "userdisk_xe10" "run_userdisk.sh" USERDISK_IO=xe10

echo
if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo "INTEGRATED BUILD: FAIL (${#FAILED[@]} of ${#BUILT[@]} targets did not elaborate: ${FAILED[*]})"
  exit 1
fi
echo "INTEGRATED BUILD: PASS (${#BUILT[@]} of ${#BUILT[@]} targets elaborated: ${BUILT[*]})"
