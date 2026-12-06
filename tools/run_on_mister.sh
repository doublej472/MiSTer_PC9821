#!/usr/bin/env bash
# Run the core on the MiSTer and read its telemetry over SSH (MISTER_HOST, default root@MiSTer; MISTER_PASS= uses ssh keys).
# Writes nothing to the card but the load_core command; provisioning is tools/mister_load.sh.
# Debug UART: /dev/ttyS1 at 115200 8N1; the byte before each record's LF is the trigger:
#   W  a request outstanding for 200 ms (wedge)   S  no request for 200 ms   P  2 s heartbeat (not evidence of progress)
#
# Usage:
#   tools/run_on_mister.sh state             what the card runs, what it holds, and what is local
#   tools/run_on_mister.sh load              load the MGL through /dev/MiSTer_cmd
#   tools/run_on_mister.sh capture [seconds] capture the serial only
#   tools/run_on_mister.sh decode FILE       decode a capture
#   tools/run_on_mister.sh boot [seconds]    load, wait, capture, and decode
#   tools/run_on_mister.sh loop [seconds]    boot, but REFUSE if the card is not running the local RBF

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${MISTER_HOST:-root@MiSTer}"
case $HOST in *@*) ;; *) HOST=root@$HOST ;; esac
SSHPASS_CMD=()
MISTER_PASS="${MISTER_PASS-1}"
if [ -n "$MISTER_PASS" ]; then export SSHPASS="$MISTER_PASS"; SSHPASS_CMD=(sshpass -e); fi

CARD_CORE="/media/fat/_Computer/PC9821Z486.rbf"
CARD_MGL="/media/fat/PC9821Z486.mgl"
RBF="$REPO/output_files/z486_mister.rbf"

SSH=("${SSHPASS_CMD[@]}" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 "$HOST")
HOST_SLUG="$(printf '%s' "${HOST#*@}" | tr -c 'A-Za-z0-9._-' '_')"
SCRATCH="${MISTER_SCRATCH:-$REPO/.build/mister/$HOST_SLUG}"
mkdir -p "$SCRATCH"
CAPTURE_FILE="$SCRATCH/capture.txt"

quiet() { grep -viE 'WARNING|vulnerable|store now|upgraded|openssh.com/pq' || true; }

cmd_state() {
    echo "== what the card is running"
    "${SSH[@]}" 'ps -eo args 2>/dev/null | grep -E "^/media/fat/MiSTer" | head -1' 2>&1 | quiet | sed 's/^/  /'
    echo "== the core on the card"
    "${SSH[@]}" "ls -la $CARD_CORE 2>/dev/null; echo -n '  sha256: '; sha256sum $CARD_CORE 2>/dev/null | cut -d' ' -f1" 2>&1 | quiet | sed 's/^/  /'

    echo "== the MGL, and the config file its setname selects"
    local setname
    setname="$("${SSH[@]}" "sed -n 's|.*<setname>\([^<]*\)</setname>.*|\1|p' $CARD_MGL 2>/dev/null | head -1 | tr -d '\r'" 2>/dev/null || true)"
    if [ -n "$setname" ]; then
        echo "  $CARD_MGL declares <setname>$setname</setname>"
    else
        setname=PC9821
        echo "  could NOT read $CARD_MGL; falling back to setname $setname"
    fi
    local cfg="/media/fat/config/$setname.CFG"
    local bytes
    bytes="$("${SSH[@]}" "test -f '$cfg' && od -An -tx1 '$cfg' | tr -d ' \n'" 2>/dev/null || true)"
    if [ -z "$bytes" ]; then
        echo "  $cfg  ABSENT - and that is correct: with the rotated OSD lists a missing"
        echo "     file IS the default (16 MB of RAM)"
    else
        echo "  $cfg  present, $((${#bytes} / 2)) bytes: $(echo "$bytes" | sed 's/../& /g')"
        case "$bytes" in
            *[!0]*)
                echo "     ^ NON-ZERO. If this predates the OSD rotation it now selects a"
                echo "       DIFFERENT size: the old 16 MB value is list entry 4, which is 1 MB,"
                echo "       and a 1 MB guest cannot boot the Xe10 BIOS - it freezes with a blank"
                echo "       screen. Fix it on the card (either is enough):"
                echo "         ssh root@<mister> 'rm $cfg'"
                echo "         ssh root@<mister> 'dd if=/dev/zero of=$cfg bs=16 count=1'"
                echo "       or re-select the size in the OSD, which rewrites the file." ;;
            *)
                echo "     all zero: that IS the default now (16 MB)" ;;
        esac
    fi

    echo "== the MGL and the packs it loads"
    "${SSH[@]}" "if [ -f $CARD_MGL ]; then wc -c < $CARD_MGL | sed 's/^/  mgl bytes: /'; else echo '  (no MGL on the card yet: run tools/mister_load.sh)'; fi
       sed -n 's|.*<file[^>]*type=\"f\"[^>]*path=\"\([^\"]*\)\".*|  pack the MGL names: \1|p' $CARD_MGL 2>/dev/null
       ls -l /media/fat/games/PC9821/*.bin 2>/dev/null | awk '{printf \"  %-44s %s bytes\n\", \$NF, \$5}'" 2>&1 | quiet | sed 's/^/  /'

    echo "== the local build"
    if [ -f "$RBF" ]; then
        echo "  $RBF  $(stat -c%s "$RBF") bytes"
        echo "  sha256 $(sha256sum "$RBF" | cut -d' ' -f1)"
        if [ -f "$REPO/output_files/fit-source.sha256" ]; then
            echo "  built in  $(sed -n 's/^tree: //p' "$REPO/output_files/fit-source.sha256")"
            echo "  rtl-hash  $(sed -n 's/^rtl-hash: //p' "$REPO/output_files/fit-source.sha256")"
            echo "  profile   $(sed -n 's/^profile: //p' "$REPO/output_files/fit-source.sha256"), clock $(sed -n 's/^clock: //p' "$REPO/output_files/fit-source.sha256") Hz"
            echo "  (that evidence describes the RTL, not this bitstream: if the RBF was copied"
            echo "   here by hand, confirm it came from the tree named above)"
        else
            echo "  no fit-source.sha256 beside it - this RBF has no recorded provenance"
        fi
        if [ -f "$REPO/output_files/artifact-timing.json" ]; then
            python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
v=d.get("hdmi_setup", d.get("other_setup"))
t=d.get("hdmi_tns", d.get("other_tns"))
print("  pll_hdmi %s ns (seed %s, TNS %s)" % ("-" if v is None else "%+.3f" % v,
      d.get("seed", "?"), "-" if t is None else "%.3f" % t))' \
                "$REPO/output_files/artifact-timing.json" 2>/dev/null || true
        fi
        echo "  to put it on the card:  tools/mister_load.sh"
    else
        echo "  NO LOCAL RBF - build first with tools/container_build.sh"
    fi
}

cmd_load() {
    echo "== load_core $CARD_MGL"
    "${SSH[@]}" "echo 'load_core $CARD_MGL' > /dev/MiSTer_cmd && echo '  sent'" 2>&1 | quiet | sed 's/^/  /'
}

cmd_capture() {
    local secs="${1:-12}"
    echo "== capturing /dev/ttyS1 for ${secs}s"
    "${SSH[@]}" "stty speed 115200 -F /dev/ttyS1" 2>/dev/null || true
    "${SSH[@]}" "timeout $secs cat /dev/ttyS1" 2>/dev/null > "$CAPTURE_FILE" || true
    echo "  $(stat -c%s "$CAPTURE_FILE") bytes -> $CAPTURE_FILE"
    if [ ! -s "$CAPTURE_FILE" ]; then
        echo "  NOTHING CAPTURED. Either the core is not running, or it has not reached a trigger."
        echo "  Check 'state', and give the guest longer - the first message is usually at ~2 s."
    fi
}

cmd_boot() {
    local secs="${1:-12}"
    cmd_load
    echo "== waiting 25s for the guest to reach its stall"
    sleep 25
    cmd_capture "$secs"
    echo
    cmd_decode "$CAPTURE_FILE"
}

cmd_loop() {
    local secs="${1:-12}"
    if [ ! -f "$RBF" ]; then
        echo "NO LOCAL RBF at $RBF" >&2
        echo "  build it first:  tools/container_build.sh" >&2
        return 1
    fi
    local local_sha card_sha
    local_sha="$(sha256sum "$RBF" | cut -d' ' -f1)"
    card_sha="$("${SSH[@]}" "sha256sum $CARD_CORE 2>/dev/null | cut -d' ' -f1" 2>/dev/null | tr -d '\r' || true)"
    echo "== the bitstreams"
    echo "  local $local_sha"
    echo "  card  ${card_sha:-(could not read $CARD_CORE)}"
    if [ "$local_sha" != "$card_sha" ]; then
        echo
        echo "  THEY DIFFER - the card is not running the tree you just built." >&2
        echo "  Deploy it:  tools/mister_load.sh" >&2
        echo "  Or measure what is on the card anyway:  PC9821_ALLOW_STALE=1 $0 loop $secs" >&2
        if [ "${PC9821_ALLOW_STALE:-0}" != "1" ]; then
            return 1
        fi
        echo "  PC9821_ALLOW_STALE=1 is set: measuring what is on the card, which may not be" >&2
        echo "  the local build. Every number below is about THAT artifact." >&2
    fi
    if [ -f "$REPO/output_files/fit-source.sha256" ]; then
        local prof clk
        prof="$(sed -n 's/^profile: //p' "$REPO/output_files/fit-source.sha256")"
        clk="$(sed -n 's/^clock: //p' "$REPO/output_files/fit-source.sha256")"
        if [ -n "$prof" ] && [ -n "$clk" ]; then
            echo "  profile $prof, clock $clk Hz"
        else
            echo "  profile and clock NOT RECORDED (this attribution predates those fields);"
            echo "    the running clock cannot be read from it, so do not assume the base 50 MHz"
        fi
    fi
    echo
    cmd_boot "$secs"
}

cmd_decode() {
    local f="${1:?usage: decode FILE}"
    python3 "$REPO/tools/decode_telemetry.py" "$f"
}

case "${1:-}" in
    load)    cmd_load ;;
    capture) cmd_capture "${2:-12}" ;;
    boot)    cmd_boot "${2:-12}" ;;
    loop)    cmd_loop "${2:-12}" ;;
    decode)  cmd_decode "${2:-}" ;;
    state)   cmd_state ;;
    *)
        awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
        exit 2 ;;
esac
