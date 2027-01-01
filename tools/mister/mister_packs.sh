#!/usr/bin/env bash
# Manage the PC-9821 firmware pack FILES already on the MiSTer SD card.
#
# On-card pack inventory and switching only; tools/mister/mister_load.sh builds, verifies and uploads.
# The MGLs name the active pack (relative to games/PC9821/); every pack one names is PROTECTED
# from prune. Alternates live in games/PC9821/packs/. A pack file is a pc98pack*.bin of exactly
# the pack size (tools/images/pack_layout.py PACK_SIZE); every other file in games/PC9821 (a CD track's
# .bin among them) is the user's, never listed as stale and never removed.
#
# Usage:
#   tools/mister/mister_packs.sh list                     # what each MGL loads, what is stashed, what is stale
#   tools/mister/mister_packs.sh use <pack.bin> [mgl]    # install packs/<pack.bin> as that MGL's pack
#   tools/mister/mister_packs.sh stash <file> [name]     # upload a local pack into packs/
#   tools/mister/mister_packs.sh prune [--yes]           # delete the stale packs (asks first; --yes does not)
#
# env: MISTER_HOST (ssh destination, default root@MiSTer; a bare host name gets root@),
#      MISTER_PASS (default 1, the stock root password, through sshpass -e; empty = ssh keys)
set -euo pipefail
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
usage() { awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$SELF"; }
cd "$(dirname "$0")/../.."

HOST=${MISTER_HOST:-root@MiSTer}
case $HOST in *@*) ;; *) HOST=root@$HOST ;; esac
GAMES=/media/fat/games/PC9821
DEFAULT_MGL=/media/fat/PC9821Z486.mgl
SSHP=""
MISTER_PASS="${MISTER_PASS-1}"
if [ -n "$MISTER_PASS" ]; then export SSHPASS="$MISTER_PASS"; SSHP="sshpass -e"; fi
PACK_SIZE=$(python3 -c 'import sys; sys.path.insert(0, "tools/images"); import pack_layout; print(pack_layout.PACK_SIZE)')
SSHO="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10"
run() { $SSHP ssh $SSHO "$HOST" "$@"; }

shq() {
  local q="'\\''"
  printf "'%s'" "${1//\'/$q}"
}

remote_put() {
  local src=$1 dst=$2
  $SSHP ssh $SSHO "$HOST" "cat > $(shq "$dst")" < "$src"
}

MGL_PACK_SED='s/.*<file[^>]*type="f"[^>]*path="\([^"]*\)".*/\1/p'

collect() {
  run "
    for m in /media/fat/PC9821*.mgl; do
      [ -e \"\$m\" ] || continue
      p=\$(sed -n '$MGL_PACK_SED' \"\$m\" | head -1)
      echo \"MGL|\$m|\$p\"
    done
    for f in $GAMES/*.bin $GAMES/packs/*.bin; do
      [ -e \"\$f\" ] || continue
      echo \"FILE|\$f|\$(wc -c < \"\$f\")\"
    done
    echo \"END\"
  "
}

# The collect output's pack files (in $GAMES, not packs/) that no MGL names.
stale_packs() {
  awk -F'|' -v games="$GAMES" -v size="$PACK_SIZE" '
    $1 == "MGL"  { if ($3 != "") named[games "/" $3] = 1; next }
    $1 == "FILE" { n = split($2, part, "/")
                   if ($2 == games "/" part[n] && part[n] ~ /^pc98pack.*\.bin$/ && $3 == size) cand[$2] = 1 }
    END { for (f in cand) if (!(f in named)) print f }' | sort
}

case "${1:-list}" in
list)
  RAW=$(collect)
  echo "== what each MGL loads (the MGLs are the source of truth)"
  printf '%s\n' "$RAW" | awk -F'|' -v games="$GAMES" '
    $1 == "MGL" {
      if ($3 == "") { printf "  %-28s NAMES NO PACK\n", $2; next }
      named[games "/" $3] = 1
      printf "  %-28s -> %s\n", $2, $3
      next
    }
    $1 == "FILE" { have[$2] = $3 }
    END {
      for (p in named) {
        if (p in have) printf "      present, %s bytes\n", have[p]
        else           printf "      MISSING FROM THE CARD - the core will not find it\n"
      }
    }'
  echo
  echo "== stashed alternates in $GAMES/packs/"
  printf '%s\n' "$RAW" | awk -F'|' '$1=="FILE" && $2 ~ /\/packs\// { printf "  %-40s %s bytes\n", $2, $3 }'
  printf '%s\n' "$RAW" | awk -F'|' '$1=="FILE" && $2 ~ /\/packs\// { found=1 } END { if (!found) print "  (none)" }'
  echo
  echo "== stale packs: pc98pack*.bin of $PACK_SIZE bytes in $GAMES that no MGL names"
  printf '%s\n' "$RAW" | stale_packs | sed 's/^/  /'
  printf '%s\n' "$RAW" | stale_packs | grep -q . || echo "  (none)"
  ;;

use)
  name=${2:?usage: mister_packs.sh use <pack.bin> [mgl]  -- a name under packs/}
  mgl=${3:-$DEFAULT_MGL}
  q_name=$(shq "$name")
  q_mgl=$(shq "$mgl")
  q_games=$(shq "$GAMES")
  q_sed=$(shq "$MGL_PACK_SED")
  run "name=$q_name; mgl=$q_mgl; games=$q_games
       test -f \"\$games/packs/\$name\" || { printf 'no such stash: %s/packs/%s\n' \"\$games\" \"\$name\" >&2;
         echo 'available:' >&2; ls -1 \"\$games/packs/\" >&2; exit 1; }
       test -f \"\$mgl\" || { printf 'no such MGL: %s\n' \"\$mgl\" >&2; exit 1; }
       target=\$(sed -n $q_sed \"\$mgl\" | head -1)
       [ -n \"\$target\" ] || { printf '%s names no pack (type=f entry); not touching it\n' \"\$mgl\" >&2; exit 1; }
       cp -f \"\$games/packs/\$name\" \"\$games/\$target.tmp\" && mv -f \"\$games/\$target.tmp\" \"\$games/\$target\"
       printf 'installed %s as %s, which %s names\n' \"\$name\" \"\$target\" \"\$mgl\"
       printf '  sha256 '; sha256sum \"\$games/\$target\" | cut -c1-16"
  ;;

stash)
  file=${2:?usage: mister_packs.sh stash <file> [name]}
  name=${3:-$(basename "$file")}
  [ -f "$file" ] || { echo "no such file: $file" >&2; exit 1; }
  run "mkdir -p $(shq "$GAMES/packs")"
  remote_put "$file" "$GAMES/packs/$name"
  run "wc -c < $(shq "$GAMES/packs/$name")" | sed 's/^/  stashed bytes: /'
  ;;

prune)
  yes=0
  case "${2:-}" in --yes) yes=1 ;; "") ;; *) usage; exit 1 ;; esac
  stale=$(collect | stale_packs)
  if [ -z "$stale" ]; then echo "no stale packs in $GAMES"; exit 0; fi
  echo "stale packs in $GAMES (pc98pack*.bin, $PACK_SIZE bytes, named by no MGL):"
  printf '%s\n' "$stale" | sed 's/^/  /'
  if [ "$yes" != 1 ]; then
    if [ ! -t 0 ]; then echo "not removed: confirm on a terminal, or pass --yes" >&2; exit 1; fi
    printf 'remove them? [y/N] '
    read -r ans || ans=
    case $ans in y|Y|yes) ;; *) echo "nothing removed"; exit 1 ;; esac
  fi
  q_games=$(shq "$GAMES")
  q_sed=$(shq "$MGL_PACK_SED")
  run "
    games=$q_games
    nl='
'
    prot=\"\$nl\"
    for m in /media/fat/PC9821*.mgl; do
      [ -e \"\$m\" ] || continue
      p=\$(sed -n $q_sed \"\$m\" | head -1)
      [ -n \"\$p\" ] && prot=\"\$prot\$games/\$p\$nl\"
    done
    gone=0
    for f in $(printf '%s\n' "$stale" | sed "s/'/'\\\\''/g; s/.*/'&'/" | tr '\n' ' '); do
      case \"\$f\" in \"\$games\"/pc98pack*.bin) ;; *) printf '  skip   %s (not a pack name)\n' \"\$f\"; continue;; esac
      case \"\$prot\" in *\"\$nl\$f\$nl\"*) printf '  keep   %s (an MGL names it)\n' \"\$f\"; continue;; esac
      [ \"\$(wc -c < \"\$f\" 2>/dev/null)\" -eq $PACK_SIZE ] 2>/dev/null || { printf '  skip   %s (not $PACK_SIZE bytes)\n' \"\$f\"; continue; }
      rm -f \"\$f\" && { printf '  remove %s\n' \"\$f\"; gone=\$((gone+1)); }
    done
    echo \"  \$gone removed\""
  ;;

*)
  usage; exit 1;;
esac
