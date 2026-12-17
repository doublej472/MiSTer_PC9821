#!/usr/bin/env python3
"""The MiSTer tooling's naming contracts, checked against the tools that implement them.

The facts are source text (which name MiSTer keys a core's config file on, which pack a card's
MGL loads), read out of the tools themselves:
  1. Every tool that names the config file keys it on a setname variable, never the RBF name.
  2. Every <setname> a tool emits agrees with every setname declared (keyed by (file, variable)).
  3. Every hard-coded card pack name is pc98pack-<machine>.bin for a declared machine.
  4. The check is not vacuous: it fails if it found no setname, MGL emission or config path.
  5. Every MGL image slot a tool writes is the hps_io slot z486_mister.sv's CONF_STR gives that
     drive (S0 HDD, S1/S2 the floppies, S3 HDD2, S4 the CD-ROM).
  6. The MGL slot table in docs/user/images.md matches CONF_STR's slots.
  7. No tool writes under the card's Scripts/ folder, and the offline staging tree holds none
     (docs/user/images.md "Converting images").
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

TOOLS = [
    "tools/mister/mister_load.sh",
    "tools/mister/deploy_mister.sh",
    "tools/mister/mister_packs.sh",
    "tools/mister/run_on_mister.sh",
]

RE_DECL = re.compile(r"^\s*([A-Za-z_]\w*)=([A-Za-z0-9_.-]+)\s*(?:#.*)?$", re.M)
RE_EMIT = re.compile(r"<setname>([^<]*)</setname>")
RE_CONFIG = re.compile(r"(?<!\w)config/([A-Za-z0-9_.${}-]+)\.CFG")
RE_CORE = re.compile(r"^\s*CORE=\$\{[A-Za-z_]+:-([A-Za-z0-9_.-]+)\}", re.M)
RE_PACK = re.compile(r"pc98pack-([A-Za-z0-9_]+)\.bin")
RE_MACHINES = re.compile(r"^\s*MACHINES=\"?([a-z0-9 ]+)\"?\s*$", re.M)
RE_MACHINE_DEFAULT = re.compile(r"^\s*machine=([A-Za-z0-9_]+)\s*$", re.M)
RE_VARREF = re.compile(r"\$\{?(\w+)\}?")


def strip_comments(text: str) -> str:
    return "\n".join(ln for ln in text.splitlines() if not ln.lstrip().startswith("#"))


def rel(p: Path) -> str:
    try:
        return str(p.relative_to(ROOT))
    except ValueError:
        return str(p)


def staging_leaves_no_config(deploy: Path) -> list[str]:
    with tempfile.TemporaryDirectory() as td:
        t = Path(td)
        (t / "tools" / "mister").mkdir(parents=True)
        shutil.copy2(deploy, t / "tools" / "mister" / deploy.name)
        gate = deploy.parent / "mister_hdmi_gate.sh"
        if gate.is_file():
            shutil.copy2(gate, t / "tools" / "mister" / gate.name)
        (t / "output_files").mkdir()
        (t / "output_files" / "z486_mister.rbf").write_bytes(b"")
        (t / "build").mkdir()
        (t / "build" / "pc98pack.bin").write_bytes(b"\0" * 1024)
        planted = t / "mister_deploy" / "config" / "PC9821.CFG"
        planted.parent.mkdir(parents=True)
        planted.write_bytes(bytes([0x10, 0, 0, 0, 0, 0, 0, 0x80] + [0] * 8))

        r = subprocess.run(["bash", str(t / "tools" / "mister" / deploy.name)],
                           capture_output=True, text=True, cwd=str(t))
        if r.returncode != 0:
            return ["%s exited %d on a staging tree that already held a config; it must "
                    "sweep one, not refuse to run: %s"
                    % (deploy.name, r.returncode, (r.stderr or r.stdout).strip()[:300])]
        left = sorted(str(p.relative_to(t)) for p in (t / "mister_deploy").rglob("*")
                      if p.is_file() and p.suffix.lower() == ".cfg")
        found: list[str] = []
        if left:
            found.append("%s left a config in its own staging tree: %s - copying that tree "
                         "onto a card would overwrite the RAM size the user selected"
                         % (deploy.name, ", ".join(left)))
        if (t / "mister_deploy" / "Scripts").exists():
            found.append("%s staged a Scripts/ directory: no script is installed on the MiSTer"
                         % deploy.name)
        return found


# An MGL `<file type="s" index="N">` mounts into hps_io slot N, the digit of CONF_STR's
# `S{N},...,Mount <drive>` (Main_MiSTer menu.cpp; sys/hps_io.sv img_mounted[N]).
MGL_DRIVE_OF = {
    "IMGNAME": "HDD", "hdd.img": "HDD",
    "FDDNAME0": "FDD1", "FDDNAME1": "FDD2", "HDD2NAME": "HDD2",
    "hdd": "HDD", "fdd0": "FDD1", "fdd1": "FDD2", "hdd2": "HDD2", "cd": "CD-ROM",
}
RE_SH_SLOT = re.compile(r'type=\\?"s\\?" index=\\?"(\d+)\\?" path=\\?"\$?\{?([\w.]+)')
RE_PY_SLOT = re.compile(r"for idx, p in \(((?:\(\d+, \w+\),? ?)+)\):")
RE_SCRIPTS = re.compile(r"(?:/|\$\w+/|\b)Scripts(?:/|\b)")
RE_DOC_SLOT = re.compile(r"^\| (\d+) \| ([A-Z][A-Za-z0-9-]*\d?) \|$", re.M)
RE_CONF_MOUNT = re.compile(r"S(\d+),[A-Z0-9?*]*,Mount ([^;\"]+);")


def mgl_slots() -> tuple[list[str], str]:
    top = (ROOT / "z486_mister.sv").read_text()
    slot_of = {drive: int(n) for n, drive in RE_CONF_MOUNT.findall(top)}
    bad: list[str] = []
    seen: list[str] = []
    if not slot_of:
        return ["z486_mister.sv: no `S{n},...,Mount <drive>` entry found, so the MGL slot "
                "check is vacuous"], ""
    uses: list[tuple[str, int, str]] = []
    for name in ("tools/mister/mister_load.sh", "tools/mister/deploy_mister.sh"):
        for n, var in RE_SH_SLOT.findall(strip_comments((ROOT / name).read_text())):
            uses.append((name, int(n), var))
    m = RE_PY_SLOT.search((ROOT / "tools/mister/mister_regress.py").read_text())
    if m:
        for n, var in re.findall(r"\((\d+), (\w+)\)", m.group(1)):
            uses.append(("tools/mister/mister_regress.py", int(n), var))
    else:
        bad.append("tools/mister/mister_regress.py: mgl_text's slot table not found")
    for where, n, var in uses:
        drive = MGL_DRIVE_OF.get(var)
        if drive is None:
            bad.append("%s: writes an MGL slot %d for `%s`, which this check cannot name a "
                       "drive for (add it to MGL_DRIVE_OF)" % (where, n, var))
        elif slot_of.get(drive) != n:
            bad.append("%s: mounts %s (`%s`) at MGL index %d, but CONF_STR gives %s slot %s"
                       % (where, drive, var, n, drive, slot_of.get(drive, "none")))
        else:
            seen.append("%s=%d" % (drive, n))
    if not uses:
        bad.append("no tool writes an MGL slot, so the MGL slot check is vacuous")
    doc = (ROOT / "docs/user/images.md").read_text()
    rows = RE_DOC_SLOT.findall(doc)
    if {d: int(n) for n, d in rows} != slot_of or len(rows) != len(slot_of):
        bad.append("docs/user/images.md: the MGL slot table %s differs from CONF_STR's %s"
                   % ({d: int(n) for n, d in rows}, slot_of))
    return bad, " ".join(sorted(set(seen)))


def main(argv: list[str]) -> int:
    paths = [Path(a) for a in argv[1:]] or [ROOT / t for t in TOOLS]
    missing = [p for p in paths if not p.is_file()]
    if missing:
        for p in missing:
            print("  MISSING: %s" % p)
        return 1

    raw = {p: p.read_text() for p in paths}
    code = {p: strip_comments(t) for p, t in raw.items()}
    failures: list[str] = []

    declared: dict[tuple[str, str], str] = {}
    for p in paths:
        for var, val in RE_DECL.findall(raw[p]):
            if var.lower() == "setname":
                declared[(rel(p), var)] = val

    def declared_in(where: str) -> set[str]:
        return {v for (f, v) in declared if f == where}

    emitted: list[tuple[str, str]] = []
    sources: list[tuple[str, str, str | None]] = [
        (f, "declares %s" % v, val) for (f, v), val in declared.items()]
    for p in paths:
        here = rel(p)
        for val in RE_EMIT.findall(code[p]):
            if "$" in val:
                for var in RE_VARREF.findall(val):
                    if var in declared_in(here):
                        emitted.append((here, "$" + var))
                        sources.append((here, "emits <setname>$%s</setname>" % var, None))
                    else:
                        failures.append(
                            "%s: emits <setname>$%s</setname>, but %s does not declare it "
                            "(that file declares: %s)"
                            % (here, var, here,
                               ", ".join(sorted(declared_in(here))) or "nothing"))
            else:
                emitted.append((here, val))
                sources.append((here, "emits <setname>%s</setname>" % val, val))

    literals = {val for _, _, val in sources if val is not None}
    if not declared:
        failures.append("no tool declares a setname, so this check is vacuous")
    if not emitted:
        failures.append("no tool emits <setname>, so this check is vacuous")
    if len(literals) > 1:
        by_val: dict[str, list[str]] = {}
        for f, how, val in sources:
            if val is not None:
                by_val.setdefault(val, []).append("%s %s" % (f, how))
        failures.append(
            "the tools disagree about the setname - one of them decides the config path while "
            "another decides the <setname> the card's MGL carries: "
            + "; ".join("%s from %s" % (v, ", ".join(sorted(by_val[v])))
                         for v in sorted(by_val)))
    setname = sorted(literals)[0] if literals else None

    core = next((m.group(1) for p in paths if (m := RE_CORE.search(raw[p]))), None)

    config_paths = 0
    for p in paths:
        here = rel(p)
        for name in RE_CONFIG.findall(code[p]):
            config_paths += 1
            if "$" in name:
                for var in RE_VARREF.findall(name):
                    if var not in declared_in(here):
                        failures.append(
                            "%s: the config path keys on $%s, which %s does not declare "
                            "(that file declares: %s) - MiSTer keys that file on <setname>, "
                            "not on the RBF name"
                            % (here, var, here,
                               ", ".join(sorted(declared_in(here))) or "nothing"))
            elif setname is not None and name != setname:
                extra = " - that is the RBF name, not the setname" if name == core else ""
                failures.append("%s: the config path is literally %s.CFG but the setname "
                                "is %s%s" % (here, name, setname, extra))
    if config_paths == 0:
        failures.append("no tool names a config path, so this check is vacuous")

    machines: set[str] = set()
    for p in paths:
        for group in RE_MACHINES.findall(raw[p]):
            machines.update(group.split())
        machines.update(RE_MACHINE_DEFAULT.findall(raw[p]))
    pack_refs = 0
    if not machines:
        failures.append("no tool declares a machine list, so the pack check is vacuous")
    for p in paths:
        for name in RE_PACK.findall(code[p]):
            pack_refs += 1
            if machines and name not in machines:
                failures.append(
                    "%s: addresses pc98pack-%s.bin, but the tools declare only the machine(s) "
                    "%s - that pack is one no MGL can load"
                    % (rel(p), name, ", ".join(sorted(machines))))

    deploy_tool = next((p for p in paths if p.name == "deploy_mister.sh"), None)
    if deploy_tool is not None:
        staging = staging_leaves_no_config(deploy_tool)
        failures.extend(staging)
        staging_ok = not staging
    else:
        staging_ok = None

    if argv[1:]:
        slots_seen = None
    else:
        slot_bad, slots_seen = mgl_slots()
        failures.extend(slot_bad)

    scripts_refs = [rel(p) for p in paths if RE_SCRIPTS.search(code[p])]
    for where in scripts_refs:
        failures.append("%s names the card's Scripts/ folder on a code line: no script is "
                        "installed on the MiSTer, so no tool writes there" % where)

    print("  setname                 : %s" % (setname or "NONE"))
    print("  declared                : %s"
          % (", ".join("%s: %s=%s" % (f, v, val)
                       for (f, v), val in sorted(declared.items())) or "none"))
    print("  emitted in an MGL       : %s"
          % (", ".join("%s (%s)" % (v, f) for f, v in emitted) or "none"))
    print("  config paths checked    : %d" % config_paths)
    print("  machines declared       : %s" % (", ".join(sorted(machines)) or "none"))
    print("  card pack names checked : %d" % pack_refs)
    print("  staging sweep           : %s"
          % ("cannot leave a config file" if staging_ok else
             "NOT CHECKED (no deploy_mister.sh among the files given)" if staging_ok is None else
             "LEFT A CONFIG FILE - see below"))
    print("  Scripts/ folder         : %s"
          % ("named by %s" % ", ".join(scripts_refs) if scripts_refs else "no tool writes there"))
    print("  MGL slot indices        : %s"
          % ("NOT CHECKED (files given)" if slots_seen is None else slots_seen or "none"))

    if failures:
        print()
        for f in failures:
            print("  FAIL: %s" % f)
        print()
        print("MISTER LAYOUT CHECK: FAIL - %d problem(s)." % len(failures))
        return 1

    print()
    print("MISTER LAYOUT CHECK: PASS - the tools agree on setname '%s'; every config path "
          "keys on it; every card pack names a declared machine." % setname)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
