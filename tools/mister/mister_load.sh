#!/usr/bin/env bash
# Upload the PC-9821 z486 core to the MiSTer and load it through MiSTer's command FIFO (load_core).
#   tools/mister/mister_load.sh                 # default set: RBF + pack + MGL + image, load
#   tools/mister/mister_load.sh --packs-only    # packs and MGLs only, without the RBF
#   tools/mister/mister_load.sh --no-copy       # reload the installed core
#   tools/mister/mister_load.sh --no-image      # deploy without a disk entry
#   tools/mister/mister_load.sh --fdd0 A.d88 --fdd1 B.d88   # list a floppy per drive (hps_io slots 1, 2) in the MGL
#   tools/mister/mister_load.sh --hdd2 B.img    # list a second hard disk (hps_io slot 3) in the MGL
#   tools/mister/mister_load.sh --pack          # replace the pack already on the card
#   tools/mister/mister_load.sh --dumps DIR     # where the machine dumps live (see below)
#   tools/mister/mister_load.sh --skip-pack-check / --allow-stale-pack / --allow-marginal-hdmi / --clean-stale
#   env: MISTER_HOST (ssh destination, default root@MiSTer; a bare host name gets root@),
#        MISTER_PASS (default 1, the stock root password, through sshpass -e; empty = ssh keys),
#        MISTER_CORE (default PC9821Z486),
#        PC98_DUMPS / BIOS_DIR (default ./bios),
#        MISTER_IMG  (path to a PC-98 .img to upload+mount; default: mount
#                     hdd.img if it is already on the card),
#        MISTER_FDD0 / MISTER_FDD1 (floppy images to upload and list for drive 0
#                     and drive 1; the same as --fdd0/--fdd1)
#        MISTER_HDD2 (a second hard-disk image to upload and list; the same as --hdd2)
set -eu
cd "$(dirname "$0")/../.."

HOST=${MISTER_HOST:-root@MiSTer}
case $HOST in *@*) ;; *) HOST=root@$HOST ;; esac
RBF=output_files/z486_mister.rbf
CORE=${MISTER_CORE:-PC9821Z486}
DEST=/media/fat/_Computer/$CORE.rbf
# <setname> names MiSTer's per-core CONFIG file (PC9821.CFG), not the RBF.
SETNAME=PC9821
GAMES=/media/fat/games/PC9821
IMG=${MISTER_IMG:-}
IMGNAME=${IMG:+$(basename "$IMG")}
IMGNAME=${IMGNAME:-hdd.img}
FDD0=${MISTER_FDD0:-}
FDD1=${MISTER_FDD1:-}
HDD2=${MISTER_HDD2:-}

SSHP=""
MISTER_PASS="${MISTER_PASS-1}"   # the stock MiSTer root password; MISTER_PASS= (empty) uses ssh keys
if [ -n "$MISTER_PASS" ]; then export SSHPASS="$MISTER_PASS"; SSHP="sshpass -e"; fi
SSHO="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10"

shq() {
    local q="'\\''"
    printf "'%s'" "${1//\'/$q}"
}

remote_put() {
    local src=$1 dst=$2
    $SSHP ssh $SSHO "$HOST" "cat > $(shq "$dst")" < "$src"
}

MACHINES=xe10
copy=1
packs_only=0
mount_image=1
force_pack=0
skip_pack_check=0
allow_stale_pack=0
allow_marginal_hdmi=0
clean_stale=0
selftest=0
dumps_base=${PC98_DUMPS:-${BIOS_DIR:-bios}}
while [ $# -gt 0 ]; do
  arg=$1
  case "$arg" in
    --packs-only) packs_only=1 ;;
    --no-copy)  copy=0 ;;
    --no-image) mount_image=0 ;;
    --fdd0)     FDD0=${2:?--fdd0 needs a path}; shift ;;
    --fdd0=*)   FDD0=${arg#*=} ;;
    --fdd1)     FDD1=${2:?--fdd1 needs a path}; shift ;;
    --fdd1=*)   FDD1=${arg#*=} ;;
    --hdd2)     HDD2=${2:?--hdd2 needs a path}; shift ;;
    --hdd2=*)   HDD2=${arg#*=} ;;
    --pack)     force_pack=1 ;;
    --dumps)    dumps_base=${2:?--dumps needs a directory}; shift ;;
    --dumps=*)  dumps_base=${arg#*=} ;;
    --skip-pack-check)  skip_pack_check=1 ;;
    --allow-stale-pack) allow_stale_pack=1 ;;
    --allow-marginal-hdmi) allow_marginal_hdmi=1 ;;
    --clean-stale) clean_stale=1 ;;
    --selftest) selftest=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
  shift
done

is_zreg() { case "$1" in *[zZ][rR][eE][gG]*) return 0 ;; *) return 1 ;; esac; }
zreg_mode=0
if is_zreg "$CORE"; then zreg_mode=1; fi

. tools/mister/mister_hdmi_gate.sh

if [ "$selftest" = "1" ]; then
    tmp=$(mktemp -d)
    printf '{"other_setup": -0.100, "other_tns": 0.0, "other_clock": "pll_hdmi", "seed": 3, "sdram_io_min": 0.250, "sdram_io_worst": "in_hold@MIN_fast_1100mv_-40c"}\n' > "$tmp/ok.json"
    printf '{"other_setup": -0.340, "sdram_io_min": 0.000}\n' > "$tmp/edge.json"
    printf '{"other_setup": -0.600, "other_tns": -23.1, "sdram_io_min": 0.250}\n' > "$tmp/bad.json"
    printf '{"other_setup": -0.100, "sdram_io_min": -0.010, "sdram_io_worst": "in_hold@MIN_fast_1100mv_-40c"}\n' > "$tmp/badsio.json"
    printf '{"other_setup": -0.100}\n' > "$tmp/nosio.json"
    printf '{"other_setup": -0.100, "sdram_io_min": 0.250, "mc_hold_min": -0.020, "mc_hold_worst": "clk_sys@MIN_fast_1100mv_-40c"}\n' > "$tmp/badhold.json"
    printf '{"other_setup": -0.100, "sdram_io_min": 0.250, "mc_hold_min": 0.120, "mc_removal_min": 0.300, "mc_mpw_min": 0.400}\n' > "$tmp/mcok.json"
    printf '{"note": "no timing"}\n' > "$tmp/none.json"
    fail=0
    hdmi_gate "$tmp/ok.json" >/dev/null 2>&1 || { echo "selftest FAIL: -0.100 + 0.250 sdram_io must pass"; fail=1; }
    hdmi_gate "$tmp/edge.json" >/dev/null 2>&1 || { echo "selftest FAIL: -0.340 + 0.000 sdram_io must pass"; fail=1; }
    hdmi_gate "$tmp/mcok.json" >/dev/null 2>&1 || { echo "selftest FAIL: positive 4-corner hold/removal/mpw must pass"; fail=1; }
    if hdmi_gate "$tmp/bad.json" >/dev/null 2>&1; then
        echo "selftest FAIL: -0.600 must be refused"; fail=1
    fi
    if hdmi_gate "$tmp/badsio.json" >/dev/null 2>&1; then
        echo "selftest FAIL: negative sdram_io_min must be refused"; fail=1
    fi
    if hdmi_gate "$tmp/nosio.json" >/dev/null 2>&1; then
        echo "selftest FAIL: missing sdram_io_min must be refused"; fail=1
    fi
    if hdmi_gate "$tmp/badhold.json" >/dev/null 2>&1; then
        echo "selftest FAIL: negative 4-corner hold must be refused"; fail=1
    fi
    if hdmi_gate "$tmp/none.json" >/dev/null 2>&1; then
        echo "selftest FAIL: missing pll_hdmi margin must be refused"; fail=1
    fi
    if hdmi_gate "$tmp/missing.json" >/dev/null 2>&1; then
        echo "selftest FAIL: absent artifact-timing.json must be refused"; fail=1
    fi
    allow_marginal_hdmi=1
    hdmi_gate "$tmp/bad.json" >/dev/null 2>&1 || { echo "selftest FAIL: escape must override bad pll_hdmi"; fail=1; }
    hdmi_gate "$tmp/badsio.json" >/dev/null 2>&1 || { echo "selftest FAIL: escape must override bad sdram_io_min"; fail=1; }
    hdmi_gate "$tmp/nosio.json" >/dev/null 2>&1 || { echo "selftest FAIL: escape must override missing sdram_io_min"; fail=1; }
    hdmi_gate "$tmp/badhold.json" >/dev/null 2>&1 || { echo "selftest FAIL: escape must override bad 4-corner hold"; fail=1; }
    hdmi_gate "$tmp/missing.json" >/dev/null 2>&1 || { echo "selftest FAIL: escape must override absent file"; fail=1; }
    allow_marginal_hdmi=0
    printf '{"other_setup": -0.1,' > "$tmp/broken.json"
    printf '[1, 2]\n' > "$tmp/list.json"
    printf '{"other_setup": "n/a"}\n' > "$tmp/text.json"
    for j in broken list text; do
        if hdmi_gate "$tmp/$j.json" >/dev/null 2>&1; then echo "selftest FAIL: an unreadable record ($j) must be refused"; fail=1; fi
    done
    allow_marginal_hdmi=1
    hdmi_gate "$tmp/broken.json" >/dev/null 2>&1 || { echo "selftest FAIL: the escape must override an unreadable record"; fail=1; }
    allow_marginal_hdmi=0
    printf '{"other_tns": 0.0, "other_clock": "pll_hdmi", "sdram_io_min": 0.250}\n' > "$tmp/notns.json"
    out=$(hdmi_gate "$tmp/notns.json" 2>&1) && { echo "selftest FAIL: no setup value must be refused"; fail=1; }
    case $out in *"records no pll_hdmi margin"*) ;; *) echo "selftest FAIL: no setup value read as a margin: $out"; fail=1 ;; esac
    printf '{"other_tns": -23.1, "sdram_io_min": 0.250}\n' > "$tmp/negtns.json"
    out=$(hdmi_gate "$tmp/negtns.json" 2>&1) || true
    case $out in *"margin -23.100"*) echo "selftest FAIL: the TNS was read as the margin"; fail=1 ;; esac
    printf 'rbf bytes' > "$tmp/a.rbf"
    sum=$(sha256sum "$tmp/a.rbf" | awk '{print $1}')
    printf '{"other_setup": -0.100, "sdram_io_min": 0.250, "rbf_sha256": "%s"}\n' "$sum" > "$tmp/mine.json"
    printf '{"other_setup": -0.100, "sdram_io_min": 0.250, "rbf_sha256": "%064d"}\n' 0 > "$tmp/other.json"
    hdmi_gate "$tmp/mine.json" "$tmp/a.rbf" >/dev/null 2>&1 || { echo "selftest FAIL: a record of this RBF must pass"; fail=1; }
    if hdmi_gate "$tmp/other.json" "$tmp/a.rbf" >/dev/null 2>&1; then
        echo "selftest FAIL: a record of another RBF must be refused"; fail=1
    fi
    allow_marginal_hdmi=1
    hdmi_gate "$tmp/other.json" "$tmp/a.rbf" >/dev/null 2>&1 || { echo "selftest FAIL: the escape must override a foreign record"; fail=1; }
    allow_marginal_hdmi=0
    hdmi_gate "$tmp/ok.json" "$tmp/a.rbf" >/dev/null 2>&1 || { echo "selftest FAIL: a record without rbf_sha256 must pass"; fail=1; }
    printf '{"other_setup": 0.101, "sdram_io_min": 0.250, "wedge_class": 1}\n' > "$tmp/wedge.json"
    printf '{"other_setup": 0.101, "sdram_io_min": 0.250, "wedge_class": 0}\n' > "$tmp/nowedge.json"
    if hdmi_gate "$tmp/wedge.json" >/dev/null 2>&1; then
        echo "selftest FAIL: a load-wedge-class placement must be refused"; fail=1
    fi
    hdmi_gate "$tmp/nowedge.json" >/dev/null 2>&1 || { echo "selftest FAIL: wedge_class 0 must pass"; fail=1; }
    allow_marginal_hdmi=1
    hdmi_gate "$tmp/wedge.json" >/dev/null 2>&1 || { echo "selftest FAIL: the escape must override the load-wedge class"; fail=1; }
    allow_marginal_hdmi=0
    for n in PC9821Z486-zreg PC9821Z486-ZREG90 zreg-shmoo.img ZREG.mgl; do
        is_zreg "$n" || { echo "selftest FAIL: $n is zreg-named"; fail=1; }
    done
    for n in PC9821Z486 PC9821Z486-test hdd.img PC9821Z486_20261029.rbf; do
        if is_zreg "$n"; then echo "selftest FAIL: $n is not zreg-named"; fail=1; fi
    done
    for s in "Game (Disk 1) [A]'s.img" "path with spaces & \$HOME; rm -rf /" "a'b'c (1).d88"; do
        eval "got=$(shq "$s")"
        if [ "$got" != "$s" ]; then echo "selftest FAIL: shq round-trip failed for $s (got $got)"; fail=1; fi
    done
    rm -rf "$tmp"
    if [ "$fail" = "0" ]; then echo "mister_load selftest: PASS"; exit 0; fi
    echo "mister_load selftest: FAIL"; exit 1
fi

dumps_dir() {
    local m=$1
    if [ -f "$dumps_base/$m/BANK4.BIN" ]; then echo "$dumps_base/$m"
    elif [ -f "$dumps_base/BANK4.BIN" ]; then echo "$dumps_base"
    else echo ""
    fi
}

verify_pack_against_dumps() {
    local m=$1 pack=$2 dir
    dir=$(dumps_dir "$m")
    if [ -z "$dir" ]; then
        echo "  no dumps for $m under $dumps_base (BANK4.BIN/BIOS.ROM/FONT.ROM/BANK3.BIN/" >&2
        echo "  BANK0..7.BIN): the pack cannot be verified against the dumps" >&2
        echo "  set PC98_DUMPS (or --dumps DIR), or pass --skip-pack-check to bypass" >&2
        return 1
    fi
    echo "  verifying $pack against the $m dumps ($dir)"
    python3 tools/images/check_pack.py --pack "$pack" --dumps "$dir"
}

pack_name() { echo "pc98pack-$1.bin"; }
MGL=/media/fat/$CORE.mgl

if [ "$zreg_mode" = "1" ]; then
    echo "test core $CORE: only zreg-named files on the card are written or deleted"
    if [ "$force_pack" = "1" ]; then
        echo "ERROR: --pack would overwrite the card's pack; a zreg core uses the pack already" >&2
        echo "       on the card, read-only" >&2
        exit 2
    fi
    if { [ "$mount_image" = "1" ] || [ -n "$IMG" ]; } && ! is_zreg "$IMGNAME"; then
        echo "ERROR: $IMGNAME is not a zreg-named copy: the run would mount or upload it." >&2
        echo "       Upload a copy with MISTER_IMG=<path>/<something>-zreg.img, or pass" >&2
        echo "       --no-image with MISTER_IMG unset" >&2
        exit 2
    fi
    for f in "$FDD0" "$FDD1" "$HDD2"; do
        if [ -n "$f" ] && ! is_zreg "$(basename "$f")"; then
            echo "ERROR: image $f is not a zreg-named copy" >&2; exit 2
        fi
    done
fi

# Ensure target directories exist on the card.
$SSHP ssh $SSHO "$HOST" "mkdir -p /media/fat/_Computer $(shq "$GAMES") /media/fat/config"

[ "$packs_only" = "1" ] && copy=0

if [ "$copy" = "1" ]; then
    [ -f "$RBF" ] || { echo "$RBF not found; run the Quartus build first" >&2; exit 1; }

    echo "RBF to deploy:"
    echo "  $RBF  $(stat -c%s "$RBF") bytes"
    echo "  sha256 $(sha256sum "$RBF" | awk '{print $1}')"

    hdmi_gate output_files/artifact-timing.json "$RBF" || exit 1
    echo "copying RBF -> $DEST"
    remote_put "$RBF" "$DEST"
    LOCAL_SUM=$(sha256sum "$RBF" | awk '{print $1}')
    REMOTE_SUM=$($SSHP ssh $SSHO "$HOST" "sha256sum $(shq "$DEST")" | awk '{print $1}')
    [ "$LOCAL_SUM" = "$REMOTE_SUM" ] || { echo "RBF checksum mismatch" >&2; exit 1; }
    echo "  RBF sha256 $LOCAL_SUM verified"
fi

for m in $MACHINES; do
    PACK=$(pack_name "$m")
    LOCAL_PACK=""
    for candidate in "${PC98_PACK:-}" "build/$(pack_name "$m")" build/pc98pack.bin; do
        if [ -n "$candidate" ] && [ -f "$candidate" ]; then LOCAL_PACK="$candidate"; break; fi
    done
    if [ -z "$LOCAL_PACK" ]; then
        echo "no local pack for $m: looked for \${PC98_PACK:-<unset>}, build/$(pack_name "$m")" >&2
        echo "  and build/pc98pack.bin. Build one from a dump directory with:" >&2
        echo "    make pack PC98_DUMPS=/path/to/your/dumps" >&2
        continue
    fi
    echo "  pack for $m: $LOCAL_PACK"

    if [ "$skip_pack_check" = "1" ]; then
        echo "  WARNING: --skip-pack-check: $LOCAL_PACK is NOT being verified against the dumps" >&2
    elif ! verify_pack_against_dumps "$m" "$LOCAL_PACK"; then
        echo "  ERROR: the local pack for $m is not the dumps; refusing to deploy it." >&2
        echo "         rebuild it (tools/images/build_pack.py ... --out $LOCAL_PACK), or pass" >&2
        echo "         --skip-pack-check to bypass the check at your own risk." >&2
        exit 1
    fi

    q_pack=$(shq "$GAMES/$PACK")
    if [ "$zreg_mode" = "1" ] && ! $SSHP ssh $SSHO "$HOST" "test -f $q_pack"; then
        echo "ERROR: the card has no $GAMES/$PACK, and a zreg core never writes the pack" >&2
        echo "       (it is not a zreg file). Deploy the pack with a normal run first." >&2
        exit 1
    fi
    if [ "$force_pack" = "1" ] ||
       ! $SSHP ssh $SSHO "$HOST" "test -f $q_pack"; then
        echo "copying pack ($m) -> $GAMES/$PACK"
        remote_put "$LOCAL_PACK" "$GAMES/$PACK"
        LOCAL_SUM=$(sha256sum "$LOCAL_PACK" | awk '{print $1}')
        REMOTE_SUM=$($SSHP ssh $SSHO "$HOST" "sha256sum $q_pack" | awk '{print $1}')
        [ "$LOCAL_SUM" = "$REMOTE_SUM" ] || {
            echo "pack ($m) checksum mismatch on the card" >&2; exit 1; }
        echo "  sha256 $LOCAL_SUM verified"
    else
        LOCAL_SUM=$(sha256sum "$LOCAL_PACK" | awk '{print $1}')
        REMOTE_SUM=$($SSHP ssh $SSHO "$HOST" "sha256sum $q_pack" | awk '{print $1}')
        if [ "$LOCAL_SUM" = "$REMOTE_SUM" ]; then
            echo "keeping the pack already on the card -> $GAMES/$PACK"
            echo "  sha256 $REMOTE_SUM matches the local build"
        elif [ "$allow_stale_pack" = "1" ]; then
            echo "keeping the pack already on the card -> $GAMES/$PACK"
            echo "  WARNING: --allow-stale-pack: the card's pack ($REMOTE_SUM) differs from" >&2
            echo "  the verified local build ($LOCAL_SUM); the card runs the former" >&2
        else
            echo "ERROR: the card's pack ($REMOTE_SUM) differs from the verified local build" >&2
            echo "       ($LOCAL_SUM). The card would run firmware that was not the one just" >&2
            echo "       verified against the dumps -- how a stale pack caused the guest's" >&2
            echo "       ROM SUM ERROR. Refusing to continue." >&2
            echo "       Re-run with --pack to replace it, or --allow-stale-pack to accept it." >&2
            exit 1
        fi
    fi
done

if [ -n "$IMG" ] && [ "$copy" = "1" ]; then
    [ -f "$IMG" ] || { echo "image not found: $IMG" >&2; exit 1; }
    echo "copying image -> $GAMES/$IMGNAME"
    remote_put "$IMG" "$GAMES/$IMGNAME"
fi

FDDNAME0=""; FDDNAME1=""
for pair in "0:$FDD0" "1:$FDD1"; do
    drv=${pair%%:*}; path=${pair#*:}
    if [ -z "$path" ]; then continue; fi
    [ -f "$path" ] || { echo "floppy image for drive $drv not found: $path" >&2; exit 1; }
    name=$(basename "$path")
    if [ "$copy" = "1" ]; then
        echo "copying FDD$drv image -> $GAMES/$name"
        remote_put "$path" "$GAMES/$name"
    fi
    if [ "$drv" = "0" ]; then FDDNAME0=$name; else FDDNAME1=$name; fi
done
HDD2NAME=""
if [ -n "$HDD2" ]; then
    [ -f "$HDD2" ] || { echo "second hard-disk image not found: $HDD2" >&2; exit 1; }
    HDD2NAME=$(basename "$HDD2")
    if [ "$copy" = "1" ]; then
        echo "copying HDD2 image -> $GAMES/$HDD2NAME"
        remote_put "$HDD2" "$GAMES/$HDD2NAME"
    fi
fi

if [ "$zreg_mode" = "1" ]; then
    RBF_GLOB='/media/fat/_Computer/PC9821*[zZ][rR][eE][gG]*.rbf'
    MGL_GLOB='/media/fat/PC9821*[zZ][rR][eE][gG]*.mgl'
else
    RBF_GLOB='/media/fat/_Computer/PC9821*.rbf'
    MGL_GLOB='/media/fat/PC9821*.mgl'
fi
if [ "$clean_stale" = "1" ]; then
    echo "--clean-stale: removing other cores/MGLs ($RBF_GLOB, $MGL_GLOB)"
    STALE_ACT='rm -f "$f" && echo "  removed $f"'
else
    echo "other cores/MGLs on the card (kept; --clean-stale removes them):"
    STALE_ACT='echo "  $f"'
fi
q_dest=$(shq "$DEST")
q_mgl_exact=$(shq "/media/fat/$CORE.mgl")
q_mgl_prefix=$(shq "/media/fat/$CORE-")
$SSHP ssh $SSHO "$HOST" "
  for f in $RBF_GLOB; do
    [ -e \"\$f\" ] || continue
    case \"\$f\" in $q_dest) continue ;; esac
    $STALE_ACT
  done
  for f in $MGL_GLOB; do
    [ -e \"\$f\" ] || continue
    case \"\$f\" in $q_mgl_exact|$q_mgl_prefix*.mgl) continue ;; esac
    $STALE_ACT
  done"

# MGL file entries load in order; an S entry's index is the hps_io slot: 0 disk, 1 FDD0, 2 FDD1, 3 second hard disk.
# hps_io answers with that slot's bit in img_mounted (sys/hps_io.sv:518 (img_mounted  <= io_din[VD:0] ? io_din[VD:0] : 1'b1;)).
if [ "$mount_image" = "1" ]; then
    IMG_LINE="	<file delay=\"1\" type=\"s\" index=\"0\" path=\"$IMGNAME\"/>"
else
    IMG_LINE=""
fi
FDD_LINE0=""
FDD_LINE1=""
if [ -n "$FDDNAME0" ]; then FDD_LINE0="	<file delay=\"1\" type=\"s\" index=\"1\" path=\"$FDDNAME0\"/>"; fi
if [ -n "$FDDNAME1" ]; then FDD_LINE1="	<file delay=\"1\" type=\"s\" index=\"2\" path=\"$FDDNAME1\"/>"; fi
HDD2_LINE=""
if [ -n "$HDD2NAME" ]; then HDD2_LINE="	<file delay=\"1\" type=\"s\" index=\"3\" path=\"$HDD2NAME\"/>"; fi

# With no stored selection MiSTer passes 0 for every CONF_STR field (MkDocs_MiSTer developer/conf_str.md); it loads
# /media/fat/config/<setname>.CFG, the 16-byte status blob, at core start (Main_MiSTer user_io.cpp).
CFG=/media/fat/config/$SETNAME.CFG
q_cfg=$(shq "$CFG")
if $SSHP ssh $SSHO "$HOST" "test -f $q_cfg"; then
    echo "$CFG holds the saved OSD settings (kept as they are):"
    $SSHP ssh $SSHO "$HOST" "od -An -tx1 $q_cfg"
else
    echo "no $CFG: the core starts with every OSD option at its default"
fi

q_mgl=$(shq "$MGL")
for m in $MACHINES; do
    PACK=$(pack_name "$m")
    echo "writing MGL ($m) -> $MGL"
    $SSHP ssh $SSHO "$HOST" "cat > $q_mgl && cat $q_mgl" <<XML
<mistergamedescription>
	<rbf>_Computer/$CORE</rbf>
	<setname>$SETNAME</setname>
$IMG_LINE
$HDD2_LINE
$FDD_LINE0
$FDD_LINE1
	<file delay="1" type="f" index="0" path="$PACK"/>
</mistergamedescription>
XML
done

echo "load_core via /dev/MiSTer_cmd ($MGL)"
$SSHP ssh $SSHO "$HOST" "printf '%s\n' $(shq "load_core $MGL") > /dev/MiSTer_cmd && echo command_sent"
