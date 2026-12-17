#!/usr/bin/env bash
# Stage the MiSTer load set offline into mister_deploy/ (no connection; tools/mister/mister_load.sh for a reachable card).
#   tools/mister/deploy_mister.sh [--allow-marginal-hdmi]   # stage an RBF whose pll_hdmi margin is below the floor
set -euo pipefail
cd "$(dirname "$0")/../.."

allow_marginal_hdmi=0
for arg in "$@"; do
    case $arg in
        --allow-marginal-hdmi) allow_marginal_hdmi=1 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done
. tools/mister/mister_hdmi_gate.sh

deploy=mister_deploy
SETNAME=PC9821
games="$deploy/games/$SETNAME"
mkdir -p "$games" "$deploy/_Computer"

rbf=output_files/z486_mister.rbf
pack=${PC98_PACK:-build/pc98pack.bin}

if [ ! -f "$rbf" ]; then
    echo "error: $rbf not built; run the Quartus build first" >&2
    exit 1
fi
if [ ! -f "$pack" ]; then
    echo "error: $pack not found. Build it from your own dumps with" >&2
    echo "       make pack PC98_DUMPS=/path/to/your/dumps" >&2
    exit 1
fi

hdmi_gate output_files/artifact-timing.json "$rbf" || exit 1
cp -f "$rbf"  "$deploy/_Computer/PC9821Z486.rbf"
cp -f "$pack" "$games/pc98pack-xe10.bin"

{
    echo '<mistergamedescription>'
    echo '	<rbf>_Computer/PC9821Z486</rbf>'
    echo "	<setname>$SETNAME</setname>"
    echo '	<file delay="1" type="s" index="0" path="hdd.img"/>'
    echo '	<file delay="1" type="f" index="0" path="pc98pack-xe10.bin"/>'
    echo '</mistergamedescription>'
} > "$deploy/PC9821Z486.mgl"

mapfile -t stale_cfg < <(find "$deploy" -type f -iname '*.cfg' 2>/dev/null | sort)
if [ "${#stale_cfg[@]}" -gt 0 ]; then
    echo "removing staged config file(s) - this tool never stages one:"
    for f in "${stale_cfg[@]}"; do
        echo "  $f"
        echo "    was: $(od -An -tx1 "$f" | tr -s ' ' | sed 's/^ //')"
        rm -f "$f"
    done
    find "$deploy" -type d -name config -empty -delete 2>/dev/null || true
    echo
fi

remaining_cfg=$(find "$deploy" -type f -iname '*.cfg' 2>/dev/null || true)
if [ -n "$remaining_cfg" ]; then
    echo "ERROR: $deploy still holds a config file; refusing to report a clean stage:" >&2
    printf '%s\n' "$remaining_cfg" | sed 's/^/  /' >&2
    exit 1
fi

echo "Staged MiSTer load set in $deploy/:"
find "$deploy" -type f | sort | sed "s|^$deploy/|  |"
echo

echo "NO *.CFG is staged anywhere under $deploy - the listing above is the check, not a claim."
echo "MiSTer keys the core's config on the MGL's <setname>, so this core's file is"
echo "/media/fat/config/PC9821.CFG: it holds the OSD settings saved on the card, and a staged"
echo "one would overwrite them. Without one the core starts with every OSD option at its default."
echo
echo "Copy your PC-98 HDD image into the games folder as:"
echo "  games/PC9821/hdd.img"
echo
echo "Select the PC9821 entry in the MiSTer menu. The MGL loads the ROM pack,"
echo "mounts hdd.img, and the core boots the disk."
