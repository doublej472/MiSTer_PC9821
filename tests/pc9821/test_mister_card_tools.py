#!/usr/bin/env python3
"""The MiSTer card scripts against a fake card: no card, no network.

A temporary directory stands in for /media/fat, and shims for ssh, scp and sshpass, first on
PATH, run each remote command locally with /media/fat, /dev/MiSTer_cmd and /tmp/ rewritten into
it. MISTER_HOST names a host that cannot resolve, so a call that escaped the shims fails.

Checked: mister_packs.sh prune and list touch and call stale only pack files (the pc98pack*.bin
name AND the 1 MiB size pack_layout.PACK_SIZE defines) and prune asks first; mister_load.sh in
zreg mode never uploads a non-zreg image, even with --no-image, and does not tell the user to
delete a PC9821.CFG holding settings (nor does run_on_mister.sh); deploy_mister.sh applies the
pll_hdmi deploy gate; mister_regress.py --selftest says SKIP (exit 2) without mtools. The
selftests of mister_regress.py and mister_load.sh run here too.

--tree DIR runs the same checks on another checkout's scripts (the fail-first proof).
"""
from __future__ import annotations

import argparse
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACK = 0x100000
HOST = "root@card.invalid"

SHIM = r'''#!/usr/bin/env python3
import os, re, subprocess, sys
fake = os.environ["FAKE_CARD"]
def rw(s):
    return re.sub(r"(?<![\w./-])(/media/fat|/dev/MiSTer_cmd|/tmp/)",
                  lambda m: {"/media/fat": fake + "/fat", "/dev/MiSTer_cmd": fake + "/MiSTer_cmd",
                             "/tmp/": fake + "/tmp/"}[m.group(1)], s)
name = os.path.basename(sys.argv[0])
args = sys.argv[1:]
with open(fake + "/calls.log", "a") as f:
    f.write(name + " " + repr(args) + "\n")
if name == "sshpass":
    if args[:1] == ["-e"]:
        args = args[1:]
    os.execvp(args[0], args)
rest, i = [], 0
while i < len(args):
    if args[i] in ("-o", "-p", "-P", "-i"):
        i += 2
    elif args[i].startswith("-") and not rest:
        i += 1
    else:
        rest.append(args[i]); i += 1
if name == "ssh":
    cmd = " ".join(rest[1:])
    r = subprocess.run(["bash", "-c", rw(cmd)], stdout=subprocess.PIPE)
    out = r.stdout.decode("latin-1")
    for real, local in (("/media/fat", fake + "/fat"), ("/dev/MiSTer_cmd", fake + "/MiSTer_cmd"), ("/tmp/", fake + "/tmp/")):
        out = out.replace(local, real)
    sys.stdout.write(out)
    sys.exit(r.returncode)
if name == "scp":
    loc = lambda p: rw(p.split(":", 1)[1]) if re.match(r"^[^/]*@[^:/]*:", p) else p
    sys.exit(subprocess.run(["cp", "-f"] + [loc(p) for p in rest]).returncode)
'''

fails: list[str] = []


def check(cond: bool, what: str) -> None:
    print(("ok:   " if cond else "FAIL: ") + what)
    if not cond:
        fails.append(what)


class Card:
    def __init__(self, base: Path):
        self.base = base
        self.fat = base / "fat"
        self.games = self.fat / "games/PC9821"
        for d in (self.games / "packs", self.fat / "_Computer", self.fat / "config", base / "tmp", base / "bin"):
            d.mkdir(parents=True, exist_ok=True)
        (base / "MiSTer_cmd").write_text("")
        for n in ("ssh", "scp", "sshpass"):
            p = base / "bin" / n
            p.write_text(SHIM)
            p.chmod(p.stat().st_mode | stat.S_IXUSR)

    def env(self, **kw) -> dict:
        e = dict(os.environ, FAKE_CARD=str(self.base), MISTER_HOST=HOST, MISTER_PASS="",
                 PATH=f"{self.base / 'bin'}:{os.environ['PATH']}")
        e.update(kw)
        return e


def run(cmd, env, cwd, stdin=subprocess.DEVNULL) -> subprocess.CompletedProcess:
    return subprocess.run([str(c) for c in cmd], env=env, cwd=cwd, stdin=stdin, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)


def mgl(pack: str) -> str:
    return ("<mistergamedescription>\n\t<rbf>_Computer/PC9821Z486</rbf>\n\t<setname>PC9821</setname>\n"
            f'\t<file delay="1" type="f" index="0" path="{pack}"/>\n</mistergamedescription>\n')


def test_packs(tree: Path, tmp: Path) -> None:
    card = Card(tmp / "packs-card")
    g = card.games
    (card.fat / "PC9821Z486.mgl").write_text(mgl("pc98pack-xe10.bin"))
    files = {"pc98pack-xe10.bin": PACK, "pc98pack-old.bin": PACK, "GAME.bin": PACK,
             "Track02.bin": 2352 * 75, "pc98pack-odd.bin": 4096, "packs/pc98pack-alt.bin": PACK}
    for n, size in files.items():
        (g / n).write_bytes(bytes([len(n)]) * size)
    script = tree / "tools/mister/mister_packs.sh"
    r = run(["bash", script, "list"], card.env(), tree)
    stale = r.stdout.split("== stale", 1)[-1]
    check(r.returncode == 0 and "pc98pack-old.bin" in stale and "GAME.bin" not in stale
          and "Track02.bin" not in stale and "pc98pack-odd.bin" not in stale,
          f"packs list: only a 1 MiB pc98pack*.bin no MGL names is stale, never a CD track\n{r.stdout}")
    r = run(["bash", script, "prune"], card.env(), tree)
    check(r.returncode != 0 and all((g / n).exists() for n in files),
          f"packs prune: without --yes and no terminal to confirm on, nothing is removed (exit {r.returncode})\n{r.stdout}")
    r = run(["bash", script, "prune", "--yes"], card.env(), tree)
    left = {n for n in files if (g / n).exists()}
    check(r.returncode == 0 and left == set(files) - {"pc98pack-old.bin"},
          f"packs prune --yes: removes only the unnamed 1 MiB pc98pack*.bin (left {sorted(left)})\n{r.stdout}")


def fake_repo(tree: Path, tmp: Path, name: str, margin: float, rbf_bytes: bytes = b"rbf",
              sdram_io_min: float = 0.250) -> Path:
    """A copy of the scripts deploy/load need, with a built RBF, its timing record and a pack."""
    repo = tmp / name
    (repo / "output_files").mkdir(parents=True)
    (repo / "build").mkdir()
    shutil.copytree(tree / "tools", repo / "tools", ignore=shutil.ignore_patterns("hwprobe", "__pycache__"))
    (repo / "output_files/z486_mister.rbf").write_bytes(rbf_bytes)
    (repo / "output_files/artifact-timing.json").write_text(
        f'{{"other_setup": {margin}, "sdram_io_min": {sdram_io_min}, "sdram_io_worst": "in_hold@MIN_fast_1100mv_-40c"}}\n'
    )
    (repo / "build/pc98pack.bin").write_bytes(b"\x5a" * PACK)
    return repo


def test_load_zreg(tree: Path, tmp: Path) -> None:
    card = Card(tmp / "zreg-card")
    owner = b"OWNER DISK" * 100
    (card.games / "hdd.img").write_bytes(owner)
    (card.games / "pc98pack-xe10.bin").write_bytes(b"\x5a" * PACK)
    repo = fake_repo(tree, tmp, "zreg-repo", -0.1)
    img = tmp / "hdd.img"
    img.write_bytes(b"TEST COPY")
    r = run(["bash", repo / "tools/mister/mister_load.sh", "--no-image", "--skip-pack-check"],
            card.env(MISTER_CORE="PC9821Z486-zreg", MISTER_IMG=str(img), PC98_PACK=str(repo / "build/pc98pack.bin")),
            repo)
    check((card.games / "hdd.img").read_bytes() == owner and r.returncode != 0,
          f"load zreg --no-image: a non-zreg MISTER_IMG is refused, the card's hdd.img untouched (exit {r.returncode})\n{r.stdout}")


def test_load_cfg(tree: Path, tmp: Path) -> None:
    card = Card(tmp / "cfg-card")
    cfg = card.fat / "config/PC9821.CFG"
    blob = bytes([0, 0, 0x40, 0, 0, 0, 0, 0x80] + [0] * 8)
    cfg.write_bytes(blob)
    (card.games / "pc98pack-xe10.bin").write_bytes(b"\x5a" * PACK)
    repo = fake_repo(tree, tmp, "cfg-repo", -0.1)
    r = run(["bash", repo / "tools/mister/mister_load.sh", "--no-image", "--skip-pack-check"],
            card.env(PC98_PACK=str(repo / "build/pc98pack.bin")), repo)
    text = r.stdout
    check(r.returncode == 0 and cfg.read_bytes() == blob and "rm " not in text and "dd if=/dev/zero" not in text,
          f"load: a PC9821.CFG holding settings is reported, never called wrong or to be deleted (exit {r.returncode})\n{text}")
    r = run(["bash", repo / "tools/mister/run_on_mister.sh", "state"], card.env(MISTER_SCRATCH=str(tmp / "scratch")), repo)
    check(cfg.read_bytes() == blob and "rm " not in r.stdout and "dd if=/dev/zero" not in r.stdout,
          f"run_on_mister state: the same, no advice to delete the settings\n{r.stdout}")


def test_deploy_gate(tree: Path, tmp: Path) -> None:
    for name, margin, args, want in (("dep-ok", -0.1, [], True), ("dep-bad", -0.6, [], False),
                                     ("dep-esc", -0.6, ["--allow-marginal-hdmi"], True)):
        repo = fake_repo(tree, tmp, name, margin)
        r = run(["bash", repo / "tools/mister/deploy_mister.sh", *args], dict(os.environ), repo)
        staged = (repo / "mister_deploy/_Computer/PC9821Z486.rbf").exists()
        check((r.returncode == 0) == want and staged == want,
              f"deploy: pll_hdmi {margin} ns {' '.join(args)} -> {'staged' if want else 'refused, nothing staged'} "
              f"(exit {r.returncode}, staged {staged})\n{r.stdout}")
    repo = fake_repo(tree, tmp, "dep-foreign", -0.1)
    (repo / "output_files/artifact-timing.json").write_text(
        '{"other_setup": -0.1, "sdram_io_min": 0.25, "rbf_sha256": "%064d"}\n' % 0
    )
    r = run(["bash", repo / "tools/mister/deploy_mister.sh"], dict(os.environ), repo)
    check(r.returncode != 0 and not (repo / "mister_deploy/_Computer/PC9821Z486.rbf").exists(),
          f"deploy: a timing record of another RBF is refused\n{r.stdout}")
    repo = fake_repo(tree, tmp, "dep-badsio", -0.1, sdram_io_min=-0.05)
    r = run(["bash", repo / "tools/mister/deploy_mister.sh"], dict(os.environ), repo)
    check(r.returncode != 0 and not (repo / "mister_deploy/_Computer/PC9821Z486.rbf").exists(),
          f"deploy: negative sdram_io_min is refused\n{r.stdout}")
    repo = fake_repo(tree, tmp, "dep-notiming", -0.1)
    (repo / "output_files/artifact-timing.json").unlink()
    r = run(["bash", repo / "tools/mister/deploy_mister.sh"], dict(os.environ), repo)
    check(r.returncode != 0 and not (repo / "mister_deploy/_Computer/PC9821Z486.rbf").exists(),
          f"deploy: missing artifact-timing.json is refused\n{r.stdout}")


def test_regress_no_mtools(tree: Path, tmp: Path) -> None:
    bindir = tmp / "nomtools-bin"
    bindir.mkdir()
    for tool in ("python3", "bash", "sh", "env"):
        w = shutil.which(tool)
        if w:
            (bindir / tool).symlink_to(w)
    r = run([sys.executable, tree / "tools/mister/mister_regress.py", "--selftest"], dict(os.environ, PATH=str(bindir)), tree)
    check(r.returncode == 2 and "SKIP" in r.stdout and ("mformat" in r.stdout or "PIL" in r.stdout),
          f"regress --selftest without mtools: SKIP, exit 2, never PASS (exit {r.returncode}; "
          f"last line {r.stdout.strip().splitlines()[-1:] })")


def test_special_filenames(tree: Path, tmp: Path) -> None:
    """Spaces, parentheses, brackets, and apostrophes in filenames survive ssh upload and card ops."""
    card = Card(tmp / "quoted-card")
    repo = fake_repo(tree, tmp, "quoted-repo", -0.1)
    src_dir = tmp / "quoted-src"
    src_dir.mkdir()
    hdd_name = "Game (Disk 1) [A]'s.img"
    fdd0_name = "Save (Floppy 0)'s.d88"
    hdd2_name = "Data [Extra] (2).img"
    (src_dir / hdd_name).write_bytes(b"HDD-DATA" * 16)
    (src_dir / fdd0_name).write_bytes(b"FDD0-DATA" * 16)
    (src_dir / hdd2_name).write_bytes(b"HDD2-DATA" * 16)
    r = run(["bash", repo / "tools/mister/mister_load.sh", "--skip-pack-check",
             "--fdd0", str(src_dir / fdd0_name), "--hdd2", str(src_dir / hdd2_name)],
            card.env(MISTER_IMG=str(src_dir / hdd_name), PC98_PACK=str(repo / "build/pc98pack.bin")),
            repo)
    mgl_text = (card.fat / "PC9821Z486.mgl").read_text() if (card.fat / "PC9821Z486.mgl").exists() else ""
    check(r.returncode == 0
          and (card.games / hdd_name).read_bytes() == b"HDD-DATA" * 16
          and (card.games / fdd0_name).read_bytes() == b"FDD0-DATA" * 16
          and (card.games / hdd2_name).read_bytes() == b"HDD2-DATA" * 16
          and hdd_name in mgl_text and fdd0_name in mgl_text and hdd2_name in mgl_text,
          f"load special filenames: spaces/parens/apostrophes upload intact (exit {r.returncode})\n{r.stdout}")

    pack_name = "pc98pack (Alt 1)'s.bin"
    alt_pack = src_dir / pack_name
    alt_pack.write_bytes(b"\x3c" * PACK)
    special_mgl = card.fat / "PC9821 (Custom)'s.mgl"
    special_mgl.write_text(mgl("pc98pack-xe10.bin"))
    script = tree / "tools/mister/mister_packs.sh"
    r1 = run(["bash", script, "stash", str(alt_pack)], card.env(), tree)
    r2 = run(["bash", script, "use", pack_name, "/media/fat/PC9821 (Custom)'s.mgl"], card.env(), tree)
    check(r1.returncode == 0 and r2.returncode == 0
          and (card.games / "packs" / pack_name).read_bytes() == b"\x3c" * PACK
          and (card.games / "pc98pack-xe10.bin").read_bytes() == b"\x3c" * PACK,
          f"packs stash/use special filenames: spaces/parens/apostrophes work (rc={r1.returncode},{r2.returncode})\n{r1.stdout}\n{r2.stdout}")


def test_selftests(tree: Path, tmp: Path) -> None:
    for cmd, ok in (([sys.executable, tree / "tools/mister/mister_regress.py", "--selftest"], (0, 2)),
                    (["bash", tree / "tools/mister/mister_load.sh", "--selftest"], (0,))):
        r = run(cmd, dict(os.environ, MISTER_HOST=HOST), tree)
        check(r.returncode in ok, f"{Path(cmd[1]).name} --selftest (exit {r.returncode})\n"
              + "\n".join(x for x in r.stdout.splitlines() if not x.startswith("ok:")))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tree", type=Path, default=ROOT, help="the checkout whose scripts are tested")
    a = ap.parse_args()
    tree = a.tree.resolve()
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        for t in (test_packs, test_load_zreg, test_load_cfg, test_deploy_gate, test_regress_no_mtools,
                  test_special_filenames, test_selftests):
            t(tree, tmp)
    print("test_mister_card_tools:", "PASS" if not fails else f"FAIL ({len(fails)})")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
