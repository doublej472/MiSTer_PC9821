#!/usr/bin/env bash
# Capture the core's debug UART on the MiSTer, safely, and decode it.
# Usage:
#   tools/mister/mister_capture.sh start  [TAG]            kill stale readers, set the tty raw, begin a capture
#   tools/mister/mister_capture.sh stop   [TAG]            end it (verifies the PID), report the size
#   tools/mister/mister_capture.sh fetch  [TAG] [DIR]      copy it to DIR (default .build/dbglog/TAG.bin)
#   tools/mister/mister_capture.sh status                  who holds the tty, and the captures on the card
#   tools/mister/mister_capture.sh decode [TAG] [ARGS...]  tools/debug/decode_dbglog.py on the fetched capture
#   tools/mister/mister_capture.sh run TAG SECONDS         start, wait, stop, fetch, decode --summary
#   tools/mister/mister_capture.sh shots TAG COUNT SECS    COUNT screenshots, SECS apart, fetched into
#                                                   .build/dbglog/TAG-shots/ (then contact_sheet.py)
#   tools/mister/mister_capture.sh --selftest              the whole start/stop/fetch cycle, locally
#
# TAG defaults to "cap". Environment: MISTER_HOST, MISTER_PASS (default 1; empty = ssh keys), MISTER_TTY,
# MISTER_TMP, MISTER_SHOT_DIR, MISTER_CAPTURE_LOCAL=DIR (run the remote script locally with DIR as the card's /tmp).
# Fetches use scp -O: the card's sshd has no sftp.
set -euo pipefail
usage() { awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="${MISTER_HOST:-root@MiSTer}"
case $HOST in *@*) ;; *) HOST=root@$HOST ;; esac
SSHPASS_CMD=()
MISTER_PASS="${MISTER_PASS-1}"   # the stock MiSTer root password; MISTER_PASS= (empty) uses ssh keys
if [ -n "$MISTER_PASS" ]; then export SSHPASS="$MISTER_PASS"; SSHPASS_CMD=(sshpass -e); fi
TTY_DEV="${MISTER_TTY:-/dev/ttyS1}"
CARD_TMP="${MISTER_TMP:-/tmp}"
SHOT_DIR="${MISTER_SHOT_DIR:-/media/fat/screenshots/PC9821}"
LOCK_FILE="${MISTER_LOCK_FILE:-/tmp/zreg.lock}"
MISTER_CMD="${MISTER_CMD:-/dev/MiSTer_cmd}"
LOCAL="${MISTER_CAPTURE_LOCAL:-}"
OUT_DIR="${DBGLOG_DIR:-$REPO/.build/dbglog}"

# The script that runs ON THE CARD (BusyBox sh): `sh -s -- ACTION TAG TTY TMPDIR LOCKF`.
remote_body() {
cat <<'REMOTE'
act=$1; tag=$2; tty=$3; tmpd=$4; lockf=$5
out=$tmpd/dbg-$tag.bin; pidf=$tmpd/dbg-$tag.pid
is_tty() { [ -c "$tty" ]; }
holders() {
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    [ "$p" = "$$" ] && continue
    for fd in "$d"/fd/*; do
      if [ "$(readlink "$fd" 2>/dev/null)" = "$tty" ]; then echo "$p"; break; fi
    done
  done
}
comm_of() { cat "/proc/$1/comm" 2>/dev/null || echo "?"; }
alive() { [ -d "/proc/$1" ]; }
term() {  # TERM, then KILL if it is still there
  kill "$1" 2>/dev/null || return 0
  n=0; while alive "$1" && [ $n -lt 20 ]; do sleep 0.1; n=$((n+1)); done
  alive "$1" && kill -9 "$1" 2>/dev/null
  return 0
}
case $act in
start)
  if [ -d "$lockf" ]; then
    owner="$(cat "$lockf/owner" 2>/dev/null || echo unknown)"
    echo "ERROR: $lockf is held ($owner); refusing to disturb an active run"
    exit 1
  elif [ -f "$lockf" ]; then
    lpid=$(sed -n 's/.*pid=\([0-9]*\).*/\1/p' "$lockf" 2>/dev/null | head -1)
    if [ -n "$lpid" ] && alive "$lpid"; then
      echo "ERROR: $lockf is held by pid $lpid; refusing to disturb an active run"
      exit 1
    fi
  fi
  for p in $(holders); do
    if [ "$(comm_of "$p")" = cat ]; then
      dst="$(readlink "/proc/$p/fd/1" 2>/dev/null || true)"
      case "$dst" in
        "$tmpd"/dbg-*.bin) echo "killing stale reader pid $p (cat on $tty -> $dst)"; term "$p" ;;
        *) echo "WARNING: pid $p (cat -> ${dst:-?}) holds $tty and is not our reader: left alone" ;;
      esac
    else echo "WARNING: pid $p ($(comm_of "$p")) holds $tty and is not a cat: left alone"; fi
  done
  if is_tty; then
    stty -F "$tty" 115200 raw -echo -hupcl || { echo "ERROR: could not set $tty raw 115200"; exit 1; }
  else
    echo "note: $tty is not a character device (a test?): no stty"
  fi
  : > "$out"
  nohup sh -c "exec cat '$tty' > '$out'" </dev/null >/dev/null 2>&1 &
  pid=$!
  echo "$pid" > "$pidf"
  sleep 1
  alive "$pid" || { echo "ERROR: the reader (pid $pid) is not running"; exit 1; }
  mine=$(for p in $(holders); do echo "$p"; done | tr '\n' ' ')
  case " $mine " in *" $pid "*) ;; *) echo "ERROR: pid $pid does not hold $tty"; exit 1;; esac
  echo "capturing $tty -> $out (pid $pid)" ;;
stop)
  [ -f "$pidf" ] || { echo "ERROR: no $pidf: nothing started under tag '$tag'"; exit 1; }
  pid=$(cat "$pidf")
  if alive "$pid" && [ "$(comm_of "$pid")" = cat ] && [ "$(readlink "/proc/$pid/fd/1" 2>/dev/null)" = "$out" ]; then
    term "$pid"; echo "stopped pid $pid"
  else
    echo "pid $pid is not our reader any more (exited, or the pid was reused): nothing signalled"
  fi
  rm -f "$pidf"
  echo "$out: $(wc -c < "$out") bytes" ;;
status)
  for p in $(holders); do echo "holder of $tty: pid $p ($(comm_of "$p"))"; done
  ls -l "$tmpd"/dbg-*.bin "$tmpd"/dbg-*.pid 2>/dev/null || echo "no captures under $tmpd" ;;
*) echo "unknown action $act"; exit 2 ;;
esac
REMOTE
}

SSH=("${SSHPASS_CMD[@]}" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 "$HOST")
quiet() { grep -viE 'WARNING: (connection|post)|vulnerable|store now|upgraded|openssh.com/pq' || true; }

run_remote() {
  local act=$1 tag=$2
  if [ -n "$LOCAL" ]; then
    remote_body | sh -s -- "$act" "$tag" "$TTY_DEV" "$LOCAL" "$LOCK_FILE" 9>&-
  else
    remote_body | "${SSH[@]}" sh -s -- "$act" "$tag" "$TTY_DEV" "$CARD_TMP" "$LOCK_FILE" 2>&1 | quiet
  fi
}

card() { if [ -n "$LOCAL" ]; then sh -c "$1" </dev/null; else "${SSH[@]}" -n "$1" </dev/null 2>&1 | quiet; fi; }

fetch_file() {  # fetch_file REMOTE LOCAL
  if [ -n "$LOCAL" ]; then cp "$1" "$2"; else "${SSHPASS_CMD[@]}" scp -O -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "$HOST:$1" "$2"; fi
}

cap_dir() { if [ -n "$LOCAL" ]; then echo "$LOCAL"; else echo "$CARD_TMP"; fi; }

cmd_fetch() {
  local tag=${1:-cap} dir=${2:-$OUT_DIR}
  mkdir -p "$dir"
  fetch_file "$(cap_dir)/dbg-$tag.bin" "$dir/$tag.bin"
  echo "fetched $dir/$tag.bin ($(wc -c < "$dir/$tag.bin") bytes)"
}

cmd_decode() {
  local tag=${1:-cap}; shift || true
  local docs_root="${PC9821_DOCS:-$REPO/../PC9821_docs}"
  python3 "$docs_root/tools/debug/decode_dbglog.py" "$OUT_DIR/$tag.bin" "$@"
}

cmd_shots() {
  local tag=$1 count=$2 secs=$3 before after i
  local dest="$OUT_DIR/$tag-shots"
  mkdir -p "$dest"
  before="$(card "ls '$SHOT_DIR' 2>/dev/null" || true)"
  for i in $(seq 1 "$count"); do
    card "echo screenshot > '$MISTER_CMD'" >/dev/null
    sleep "$secs"
  done
  sleep 2
  after="$(card "ls '$SHOT_DIR' 2>/dev/null" || true)"
  comm -13 <(echo "$before" | sort) <(echo "$after" | sort) | while read -r f; do
    if [ -n "$f" ]; then
      fetch_file "$SHOT_DIR/$f" "$dest/$f"
      local rsz lsz
      rsz="$(card "wc -c < '$SHOT_DIR/$f'" 2>/dev/null | tr -d '[:space:]')"
      lsz="$(wc -c < "$dest/$f" | tr -d '[:space:]')"
      if [ -n "$rsz" ] && [ "$rsz" -gt 0 ] 2>/dev/null && [ "$rsz" = "$lsz" ]; then
        card "rm -f '$SHOT_DIR/$f'" >/dev/null
      fi
    fi
  done
  echo "screenshots in $dest: $(ls "$dest" | wc -l)  (python3 tools/mister/contact_sheet.py $dest)"
}

selftest() {
  local d fifo got
  mkdir -p "$REPO/.build"; d="$(cd "$(mktemp -d "$REPO/.build/mister-capture-selftest.XXXXXX")" && pwd -P)"
  fifo="$d/ttyS1"; mkfifo "$fifo"
  exec 9<>"$fifo"      # keep the FIFO open so a reader's open() does not block, as a tty's never does
  export MISTER_CAPTURE_LOCAL="$d" MISTER_TTY="$fifo" DBGLOG_DIR="$d/out" MISTER_LOCK_FILE="$d/zreg.lock"
  LOCAL="$d"; TTY_DEV="$fifo"; OUT_DIR="$d/out"; LOCK_FILE="$d/zreg.lock"
  nohup sh -c "exec cat '$fifo' > '$d/dbg-stale.bin'" </dev/null >/dev/null 2>&1 &
  local stale=$!
  nohup sh -c "exec cat '$fifo' > '$d/alien.bin'" </dev/null >/dev/null 2>&1 &
  local alien=$!
  sleep 0.5
  nohup sh -c "exec sleep 30 < '$fifo'" </dev/null >/dev/null 2>&1 &
  local bystander=$!
  sleep 0.5
  mkdir "$d/zreg.lock"
  echo "workstation pid 999999" > "$d/zreg.lock/owner"
  if run_remote start t1 >/dev/null 2>&1; then
    echo "SELFTEST FAIL: start succeeded while directory lock $d/zreg.lock was held"; kill "$stale" "$alien" "$bystander" 2>/dev/null; exit 1
  fi
  rm -rf "$d/zreg.lock"
  echo "pid=$bystander" > "$d/zreg.lock"
  if run_remote start t1 >/dev/null 2>&1; then
    echo "SELFTEST FAIL: start succeeded while file lock $d/zreg.lock was held"; kill "$stale" "$alien" "$bystander" 2>/dev/null; exit 1
  fi
  rm -f "$d/zreg.lock"
  run_remote start t1 | sed 's/^/  /'
  kill -0 "$stale" 2>/dev/null && { echo "SELFTEST FAIL: the stale reader survived start"; kill "$stale" "$alien" "$bystander" 2>/dev/null; exit 1; }
  kill -0 "$alien" 2>/dev/null || { echo "SELFTEST FAIL: start killed an alien cat reader"; kill "$bystander" 2>/dev/null; exit 1; }
  kill -0 "$bystander" 2>/dev/null || { echo "SELFTEST FAIL: start killed a process that is not a cat"; kill "$alien" 2>/dev/null; exit 1; }
  kill "$alien" "$bystander" 2>/dev/null || true
  python3 -c "import sys; sys.stdout.buffer.write(bytes(range(256))*4 + b'\xa5\x1f\x00\x01\x00\x00\x5a')" > "$d/feed.bin"
  (cat "$d/feed.bin" > "$fifo") &
  sleep 1
  run_remote stop t1 | sed 's/^/  /'
  cmd_fetch t1 "$d/out" >/dev/null
  cmp -s "$d/feed.bin" "$d/out/t1.bin" || { echo "SELFTEST FAIL: the fetched capture is not what was fed ($(wc -c < "$d/out/t1.bin") bytes)"; exit 1; }
  [ ! -f "$d/dbg-t1.pid" ] || { echo "SELFTEST FAIL: the pidfile survived stop"; exit 1; }
  echo 1 > "$d/dbg-t2.pid"; : > "$d/dbg-t2.bin"
  got="$(run_remote stop t2)"
  case "$got" in *"nothing signalled"*) ;; *) echo "SELFTEST FAIL: stop signalled a pid that is not the reader: $got"; exit 1;; esac
  local docs_root="${PC9821_DOCS:-$REPO/../PC9821_docs}"
  python3 "$docs_root/tools/debug/decode_dbglog.py" "$d/out/t1.bin" --summary | head -1 | grep -q "^1 records" || { echo "SELFTEST FAIL: the capture does not decode"; exit 1; }
  mkdir -p "$d/shots"
  SHOT_DIR="$d/shots"; MISTER_CMD="$d/cmd"
  (sleep 0.2; printf 'img1' > "$d/shots/a.png"; printf 'img2' > "$d/shots/b.png"; : > "$d/shots/empty.png") &
  cmd_shots sh 1 0 >/dev/null
  [ -f "$d/out/sh-shots/a.png" ] && [ -f "$d/out/sh-shots/b.png" ] || { echo "SELFTEST FAIL: cmd_shots missed multi-shot files"; exit 1; }
  [ ! -f "$d/shots/a.png" ] && [ ! -f "$d/shots/b.png" ] || { echo "SELFTEST FAIL: cmd_shots did not delete fetched non-empty shots"; exit 1; }
  [ -f "$d/shots/empty.png" ] || { echo "SELFTEST FAIL: cmd_shots deleted a 0-byte shot"; exit 1; }
  exec 9>&-
  rm -rf "$d"
  echo "mister_capture.sh --selftest: PASS (locks respected, stale cat killed, bystander left, round-trip + shots verified)"
}

case "${1:-}" in
  start)  run_remote start "${2:-cap}" ;;
  stop)   run_remote stop "${2:-cap}" ;;
  status) run_remote status "${2:-cap}" ;;
  fetch)  cmd_fetch "${2:-cap}" "${3:-$OUT_DIR}" ;;
  decode) shift; cmd_decode "$@" ;;
  shots)  [ $# -eq 4 ] || { usage; exit 2; }; cmd_shots "$2" "$3" "$4" ;;
  run)    [ $# -eq 3 ] || { usage; exit 2; }
          run_remote start "$2"; sleep "$3"; run_remote stop "$2"; cmd_fetch "$2"; cmd_decode "$2" --summary ;;
  --selftest) selftest ;;
  *)      usage; exit 2 ;;
esac
