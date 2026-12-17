#!/usr/bin/env bash
# Open the Quartus GUI on the source tree inside the raetro/quartus container (X11 only: the image ships no Qt wayland plugin).
#   tools/fit/quartus_gui.sh [--shell] [--project NAME] [-- quartus args]
# Environment: QUARTUS_IMAGE, CONTAINER_RUNTIME.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
IMAGE="${QUARTUS_IMAGE:-docker.io/raetro/quartus:mister}"
RUNTIME="${CONTAINER_RUNTIME:-podman}"
PROJECT="z486_mister"

MODE=gui
PASSTHRU=()
while [ $# -gt 0 ]; do
  case "$1" in
    --shell)    MODE=shell ;;
    --project)  PROJECT="$2"; shift ;;
    --)         shift; PASSTHRU+=("$@"); break ;;
    *)          PASSTHRU+=("$1") ;;
  esac
  shift
done

command -v "$RUNTIME" >/dev/null 2>&1 || { echo "container runtime '$RUNTIME' not found" >&2; exit 1; }

QPF="$REPO_ROOT/$PROJECT.qpf"
if [ ! -f "$QPF" ]; then
  echo "no project file at $QPF" >&2
  exit 1
fi

COMMAND=(/opt/intelFPGA/quartus/bin/quartus "$PROJECT.qpf" "${PASSTHRU[@]}")
[ "$MODE" = shell ] && COMMAND=(/bin/bash)

RUNARGS=(--rm --name "pc9821-gui-$$" -e HOME=/tmp -e XDG_CACHE_HOME=/tmp/.cache)
if [ "$MODE" = shell ]; then RUNARGS+=(-it); else RUNARGS+=(-d); fi

if [ ! -S /tmp/.X11-unix/X0 ] && [ -z "${DISPLAY:-}" ]; then
  echo "no X11 socket at /tmp/.X11-unix/X0 and no DISPLAY; the Quartus image cannot do Wayland-native" >&2
  echo "(start XWayland first, or run under an X11 session)" >&2
  exit 1
fi

RUNARGS+=( -e "DISPLAY=${DISPLAY:-:0}" -e QT_X11_NO_MITSHM=1 )
RUNARGS+=( -v /tmp/.X11-unix:/tmp/.X11-unix:ro )

XAUTH=""
for c in "${XAUTHORITY:-}" "$HOME/.Xauthority"; do
  if [ -n "$c" ] && [ -r "$c" ]; then XAUTH="$c"; break; fi
done
if [ -n "$XAUTH" ]; then
  RUNARGS+=( -e "XAUTHORITY=/tmp/.Xauthority" -v "$XAUTH:/tmp/.Xauthority:ro" )
else
  echo "warning: no Xauthority file found; X auth may be rejected unless xhost is configured" >&2
fi

echo "==> launching $PROJECT.qpf in $IMAGE ($RUNTIME)"
echo "==> transport: X11"

exec "$RUNTIME" run "${RUNARGS[@]}" \
  -v "$REPO_ROOT:/work" \
  -w /work \
  "$IMAGE" \
  "${COMMAND[@]}"