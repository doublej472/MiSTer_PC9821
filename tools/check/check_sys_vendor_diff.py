#!/usr/bin/env python3
"""Verify that frozen sys/ remains byte-identical to Template_MiSTer commit d6324f2.

AGENTS.md and NOTICE part 2 freeze sys/ as an unmodified copy of Template_MiSTer commit d6324f2.
This checker verifies every file under sys/ against the pinned SHA-256 manifest (and optionally
against a Template_MiSTer checkout supplied via --upstream).

Usage:
    python3 tools/check/check_sys_vendor_diff.py [--tree sys] [--upstream DIR] [--selftest]

Exit 0 = byte-identical, 1 = modified/missing/foreign file or selftest failure.
"""
from __future__ import annotations

import argparse
import hashlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PINNED_COMMIT = "d6324f2"

# Pinned SHA-256 manifest of Template_MiSTer commit d6324f2 sys/ (NOTICE part 2).
MANIFEST: dict[str, str] = {
    "alsa.sv": "74943b658cd3f4adc5b74c72f225fb42b95122a1c5e453df860a4c6a9bf72fc9",
    "arcade_video.v": "f391cca38773dc6a2a84ac78393045f3f3c0688edba0e2ee32b89925972bc63f",
    "ascal.vhd": "b460748da9c97fdb0efa5949ba55437eb7778112b3d683c39649427ea1a893af",
    "audio_out.sv": "11aab123cce330e894d3ce9cf18e71460edbee43d3580a76d3bd1d516b3df40c",
    "build_id.tcl": "148dc6a8124d36ac2898a45d085960cc05178a76d7297fde8877925fc0a74e88",
    "ddr_svc.sv": "8dfa874b9a93b4dbbe3b2fcf4f9035a895262cc090d398f4099941a626f41c08",
    "emu_ports.vh": "32971de42ae92c42b1ec83e07bc35b9513b8a48de2eda5d5654581a2bb41c06e",
    "f2sdram_safe_terminator.sv": "400bcbcfc0b4aae324fe813866a5443d577bf4de9b4ab1454cb068733d170261",
    "gamma_corr.sv": "2754944c6fe05d921374d1fecc26621782520b3bc6fbf600ca561e9f37c7af88",
    "hps_io.sv": "be6bc117bed9a958ab7dbbf5f14079026fc12f00b67e637256a112976f31d2fa",
    "hq2x.sv": "2146b69cf63c26a4b41407e9ac1b4462db4d7e3ea6d8a99f31ba12712d68f975",
    "i2c.v": "09bd7ebd5d84fb57f6a9d569e5214f3154c49e55826c15bd78884f3c781fec5b",
    "i2s.v": "927d2aea6797fb837f383e5e8a3259609e132ed24883127240ab21601f467efa",
    "iir_filter.v": "570a8095c15af84a60015b5eab105cee6e2d7edde77e20f0ce40c075ab2db8b7",
    "ltc2308.sv": "825fa1197c8e9f31c19c2fef1b01693133fb7df3cfb2dd831f2848a98fc6899c",
    "math.sv": "d384fa9fcf73100cb28a2affc5db1e4aacc87620287971c3882507fc3af056cc",
    "mcp23009.sv": "8a84df1f962b3f5490ef3f86222114a5762ae036937153b42700d9c65e228342",
    "mt32pi.sv": "4ad39571d16a4b25347030d75ffdf601803ddec71e2e3fcabe962103cc45a1a2",
    "osd.v": "3d544d9ed6e3e39b49ec814dff884176e7f6a052e4a5693a9c5f0e6005e9d83e",
    "pll.13.qip": "f25f58e7c0290583f33ee0fdd729a4470cc69312686f0f1ecb95c61115d61cec",
    "pll_audio.13.qip": "60edce734c54e4b9f9d56f078bc797841e52c6817f4d27e0cfe77db5d77b2596",
    "pll_audio.qip": "278496eefe70d18f6b3ccf624c3a4595ccca74a9a6740eb4520200f1e929a236",
    "pll_audio.v": "1662fff7650cd443db81db7f0707f5583d223372b3e3c41af2d41ea4f3ac38f3",
    "pll_audio/pll_audio_0002.qip": "4cedd5394006286e0be61acdcbb6455f35cdf5c1488f4eb4a76b60e20eb43fb8",
    "pll_audio/pll_audio_0002.v": "2b24d2a561d81cc8b20f725884ee9c243e619058e42ebcdcf6f491d33008696c",
    "pll_cfg.qip": "7c1573f321012132479272242434d02058b1bcfe8d89843130ef11173a901eae",
    "pll_cfg/altera_pll_reconfig_core.v": "9058d2c68e9cb0b1b6b3ab5487daad8aeaf04461e162aba317857dd133329189",
    "pll_cfg/altera_pll_reconfig_top.v": "34c11c19e6bf3797d2db2e41314ce802f5a01041265ce943b54e7f20eb2027c9",
    "pll_cfg/pll_cfg.v": "e07ae93193537830b3bc9029465e763a6bfe354c25b7e7747eeeb4094b08ad10",
    "pll_cfg/pll_cfg_hdmi.v": "d3874dda124af03656054fa1ae1ee70f1a4d3cea6d4670795a5168325bb6760a",
    "pll_hdmi.13.qip": "625df824716313233400454bc1142615fb3a234a494225691c8a554753b1731b",
    "pll_hdmi.qip": "5571604010bf98858a0797a2286d2389e105d32a97b42508865b02ba4237dd0d",
    "pll_hdmi.v": "499561547c1045a46f1137558e2bab83d8e026e5d32669b5c5779a264b7ed676",
    "pll_hdmi/pll_hdmi_0002.qip": "de648286a832ee72839dd6abb444231a4238d32b2c26f29426399d2221d7bf5b",
    "pll_hdmi/pll_hdmi_0002.v": "27c77f35c89e97994477801f83edf3c7e9c5b9e57df49864434d300c40e9f1f7",
    "pll_hdmi_adj.vhd": "ae18c82eef2f6b9c7783c68ac272d03f570eb1bdaddce14a1908c351da51a71b",
    "pll_q13.qip": "c2b9c95a49d9b1100b0640bbdeea1acff845b0a8cbc11a7259c0913d2c61cfa8",
    "pll_q17.qip": "7139faf33ae28066e805f290b15401eddb092d4b7d31b529a3ce1f0213fbc90a",
    "scandoubler.v": "d36181c5fde9df0a504c547e23f60bcf201420052ada2682f081b00fd9485e6b",
    "scanlines.v": "1fc7ac5359fd224a3fc06388f7671e07bf57cf6a39f35803a265661c56c564d4",
    "sd_card.sv": "25114f9a0e9ab4dd702633ae927fc825dc79a4d9f7746c1bb75dbd10d61eb6d6",
    "shadowmask.sv": "88429d137b4ce9f6538a052f03d874604f46decf6d69b3fc824cc795efcf3193",
    "sigma_delta_dac.v": "352d31dd185bce14d9d1e8a4999fbb5f2b5b2e42b048bdc9f4b828119cc5127a",
    "spdif.v": "a617bba332c4611caf81ba585b8f6828c7899aec5f81664a870f10419cb9b451",
    "sys.qip": "246a7032e993b5e0591d22122921fd919e55dc49441fe6b2ee2b80e98fd40f84",
    "sys.tcl": "e9ab2b7c89b4347854810387550a65458aa3ec9de1bd26ad74328d73376f6a88",
    "sys_analog.tcl": "fe7fb4be5199b3100d81147becf00dc61f126cdfe287d2911054165491415409",
    "sys_dual_sdram.tcl": "4f41376069b2070079d8ba4ae4a722c8ecfe3ca4b99798d0bdd8cda986b5ad5b",
    "sys_top.sdc": "0a5fa4015b82ad7ce38e56d1ae4aadea6209af59c5dd9eff56a11139cf16ce86",
    "sys_top.v": "3e8f104f3aeb829e772d3b6a124bd426c2600fe29cd0e6e104869ce7cf3afe90",
    "sysmem.sv": "9f8cf78563cc31beb7dfc6d7048c51ba536ff4f1f9f640b4ff9f8d574456c94e",
    "vga_out.sv": "02a533c3dfd547afddea2946019ecc79bbe9c27bb6128c0999fa5fc9e78f8108",
    "video_cleaner.sv": "44b986d9bf8412e56bf8e4eae3dc87e04b4c378e58ec6119de5a8aed320e3572",
    "video_freak.sv": "6a9b8565f66894a8f2ec10c916593e980d260f29f1886bfe70bf6f3b0cf6edc0",
    "video_freezer.sv": "0f3f4710b072b7e90b0b6bfe7607dec18dbd6bed78d1994f32d6fa72a6b7aef3",
    "video_mixer.sv": "31ed2c917bd6680b4d60328e71a4f28015bd5fcec21e15b290eacec88971167d",
    "yc_out.sv": "8780932bb6c2c068d2f2b1d907db650221590db7e17fc5432343132b5e403b19",
}


def walk(base: Path) -> dict[str, Path]:
    out: dict[str, Path] = {}
    for p in sorted(base.rglob("*")):
        if p.is_file() and "__pycache__" not in p.parts:
            out[p.relative_to(base).as_posix()] = p
    return out


def sha256_of(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_manifest(tree: Path, manifest: dict[str, str] = MANIFEST) -> list[str]:
    problems: list[str] = []
    if not tree.is_dir():
        return [f"MISSING directory: {tree}"]
    files = walk(tree)
    for rel in sorted(manifest.keys() - files.keys()):
        problems.append(f"MISSING file: sys/{rel} is in the pinned manifest ({PINNED_COMMIT}) but absent")
    for rel in sorted(files.keys() - manifest.keys()):
        problems.append(f"FOREIGN file: sys/{rel} is not in the pinned Template_MiSTer {PINNED_COMMIT} manifest")
    for rel in sorted(files.keys() & manifest.keys()):
        got = sha256_of(files[rel])
        if got != manifest[rel]:
            problems.append(
                f"MODIFIED file: sys/{rel} differs from Template_MiSTer {PINNED_COMMIT} "
                f"(got {got[:12]}, want {manifest[rel][:12]})"
            )
    return problems


def check_upstream(tree: Path, upstream: Path) -> list[str]:
    problems: list[str] = []
    up_sys = upstream / "sys" if (upstream / "sys").is_dir() else upstream
    if not up_sys.is_dir():
        return [f"MISSING upstream sys/ directory under {upstream}"]
    if (upstream / ".git").exists():
        head = subprocess.run(
            ["git", "-C", str(upstream), "rev-parse", "HEAD"],
            capture_output=True, text=True,
        ).stdout.strip()
        if not head.startswith(PINNED_COMMIT):
            problems.append(f"UPSTREAM HEAD {head[:12] or '?'} does not match pinned commit {PINNED_COMMIT}")
    up, ven = walk(up_sys), walk(tree)
    for rel in sorted(ven.keys() - up.keys()):
        problems.append(f"FOREIGN vs upstream: sys/{rel} not in {up_sys}")
    for rel in sorted(up.keys() - ven.keys()):
        problems.append(f"MISSING vs upstream: sys/{rel} exists in {up_sys} but not in {tree}")
    for rel in sorted(ven.keys() & up.keys()):
        if ven[rel].read_bytes() != up[rel].read_bytes():
            problems.append(f"DIFF vs upstream: sys/{rel} differs from {up_sys}/{rel}")
    return problems


def selftest(tree: Path) -> int:
    fails = 0
    with tempfile.TemporaryDirectory(prefix="sys-vendor-selftest-") as tmp:
        t = Path(tmp)
        clean = t / "clean"
        shutil.copytree(tree, clean)
        probs = check_manifest(clean)
        if probs:
            print("  selftest control: clean copy failed:", *probs, sep="\n    ")
            fails += 1
        else:
            print(f"  selftest control: clean copy ({len(MANIFEST)} files) -> passes")

        mod = t / "mod"
        shutil.copytree(tree, mod)
        (mod / "hps_io.sv").write_bytes((mod / "hps_io.sv").read_bytes() + b"\n// edit\n")
        got = check_manifest(mod)
        if any("MODIFIED file: sys/hps_io.sv" in g for g in got):
            print("  selftest A-modified: caught")
        else:
            print(f"  selftest A-modified: FAILED; got {got}")
            fails += 1

        rem = t / "rem"
        shutil.copytree(tree, rem)
        (rem / "osd.v").unlink()
        got = check_manifest(rem)
        if any("MISSING file: sys/osd.v" in g for g in got):
            print("  selftest B-missing: caught")
        else:
            print(f"  selftest B-missing: FAILED; got {got}")
            fails += 1

        add = t / "add"
        shutil.copytree(tree, add)
        (add / "foreign.v").write_text("module foreign; endmodule\n", encoding="utf-8")
        got = check_manifest(add)
        if any("FOREIGN file: sys/foreign.v" in g for g in got):
            print("  selftest C-foreign: caught")
        else:
            print(f"  selftest C-foreign: FAILED; got {got}")
            fails += 1

        up_bad = check_upstream(mod, clean)
        if any("DIFF vs upstream: sys/hps_io.sv" in g for g in up_bad):
            print("  selftest D-upstream-diff: caught")
        else:
            print(f"  selftest D-upstream-diff: FAILED; got {up_bad}")
            fails += 1

    print(f"SYS VENDOR DIFF SELFTEST: {'PASS' if fails == 0 else 'FAIL'}")
    return 1 if fails else 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tree", default=str(ROOT / "sys"))
    ap.add_argument("--upstream", default=None,
                    help="optional Template_MiSTer checkout at commit d6324f2 to diff directly")
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args(argv)
    tree = Path(args.tree)
    if args.selftest:
        return selftest(tree)
    problems = check_manifest(tree)
    notice = ROOT / "NOTICE"
    if notice.is_file() and f"commit {PINNED_COMMIT}" not in notice.read_text(encoding="utf-8", errors="replace"):
        problems.append(f"NOTICE does not cite Template_MiSTer commit {PINNED_COMMIT}")
    if args.upstream:
        problems.extend(check_upstream(tree, Path(args.upstream)))
    for p in problems:
        print("  FAIL", p)
    if problems:
        print(f"SYS VENDOR DIFF: FAIL - {len(problems)} problem(s)")
        return 1
    print(f"SYS VENDOR DIFF: PASS - all {len(MANIFEST)} frozen sys/ files match Template_MiSTer {PINNED_COMMIT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
