#!/usr/bin/env bash
# Compile the seven INTEGRATED tiers (boot, portharness, userdisk, throttle, dma_snoop_throttle, vram_code, boot_snap) and stop. No simulation, no disk, no pack.
#
#   bash tests/pc9821/run_integrated_build.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD

FAILED=()
echo "==> compile-only: the integrated tiers, which tools/bench.py --all cannot build"

build_tier() {
  local name=$1 runner=$2 log start
  log=$(mktemp)
  start=$SECONDS
  if bash "tests/pc9821/$runner" --compile-only >"$log" 2>&1; then
    printf '%-13s %s (%ss)\n' "$name" "COMPILE OK" "$((SECONDS - start))"
  else
    printf '%-13s %s (%ss)\n' "$name" "COMPILE FAILED" "$((SECONDS - start))"
    tail -40 "$log" | sed 's/^/    /'
    FAILED+=("$name")
  fi
  rm -f "$log"
}

for pair in "boot run_boot.sh" "portharness run_portharness.sh" "userdisk run_userdisk.sh" \
            "throttle run_throttle.sh" "dma_snoop_throttle run_dma_snoop_throttle.sh" \
            "vram_code run_vram_code.sh" "boot_snap run_boot_snap.sh"; do
  set -- $pair
  if [[ ! -f "tests/pc9821/$2" ]]; then
    echo "no such runner: tests/pc9821/$2" >&2
    exit 2
  fi
  build_tier "$1" "$2"
done

echo
if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo "INTEGRATED BUILD: FAIL (${#FAILED[@]} of 7 tiers did not elaborate: ${FAILED[*]})"
  exit 1
fi
echo "INTEGRATED BUILD: PASS (7 of 7 tiers elaborated: boot, portharness, userdisk, throttle, dma_snoop_throttle, vram_code, boot_snap)"
