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

import ast
import io
import re
import shutil
import subprocess
import sys
import tempfile
import tokenize
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

TOOLS = [
    "tools/mister/mister_load.sh",
    "tools/mister/deploy_mister.sh",
    "tools/mister/mister_packs.sh",
    "tools/mister/run_on_mister.sh",
    "tools/mister/mister_regress.py",
    "tools/mister/mister_load_loop.py",
]

RE_DECL = re.compile(r"^\s*([A-Za-z_]\w*)=([A-Za-z0-9_.-]+)\s*(?:#.*)?$", re.M)
RE_PY_DECL = re.compile(r"""^\s*([A-Za-z_]\w*)\s*=\s*["']([A-Za-z0-9_.-]+)["']\s*(?:#.*)?$""", re.M)
RE_EMIT = re.compile(r"<setname>([^<]*)</setname>")
RE_CONFIG = re.compile(r"(?<!\w)config/([A-Za-z0-9_.${}-]+)\.CFG")
RE_CORE = re.compile(r"^\s*CORE=\$\{[A-Za-z_]+:-([A-Za-z0-9_.-]+)\}", re.M)
RE_PACK = re.compile(r"pc98pack-([A-Za-z0-9_]+)\.bin")
RE_MACHINES = re.compile(r"^\s*MACHINES=\"?([a-z0-9 ]+)\"?\s*$", re.M)
RE_MACHINE_DEFAULT = re.compile(r"^\s*machine=([A-Za-z0-9_]+)\s*$", re.M)
RE_VARREF = re.compile(r"\$\{?(\w+)\}?")
RE_PY_VARREF = re.compile(r"\{(\w+)\}")


def strip_comments(text: str) -> str:
    return "\n".join(ln for ln in text.splitlines() if not ln.lstrip().startswith("#"))


def strip_py_comments_and_docstrings(text: str) -> str:
    """Remove Python # comments and module/class/function docstrings while keeping code strings."""
    lines = text.splitlines()
    doc_lines: set[int] = set()
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return strip_comments(text)
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            if (node.body and isinstance(node.body[0], ast.Expr)
                    and isinstance(node.body[0].value, ast.Constant)
                    and isinstance(node.body[0].value.value, str)):
                ds = node.body[0]
                for ln in range(ds.lineno, (ds.end_lineno or ds.lineno) + 1):
                    doc_lines.add(ln)
    kept = ["" if idx in doc_lines else ln for idx, ln in enumerate(lines, 1)]
    src = "\n".join(kept) + "\n"
    out = list(src.splitlines(keepends=True))
    try:
        for tok in tokenize.generate_tokens(io.StringIO(src).readline):
            if tok.type == tokenize.COMMENT:
                ln, col = tok.start
                if 1 <= ln <= len(out):
                    ending = "\n" if out[ln - 1].endswith("\n") else ""
                    out[ln - 1] = out[ln - 1][:col] + ending
    except tokenize.TokenError:
        return "\n".join(kept)
    return "".join(out)


def code_of(p: Path, text: str) -> str:
    return strip_py_comments_and_docstrings(text) if p.suffix == ".py" else strip_comments(text)


def py_imported_names(text: str) -> list[tuple[str, str]]:
    """Return [(module_name, imported_name)] for `from <mod> import ...` statements."""
    out: list[tuple[str, str]] = []
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return out
    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                out.append((node.module, alias.asname or alias.name))
    return out


def rel(p: Path, root: Path = ROOT) -> str:
    try:
        return str(p.relative_to(root))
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
        (t / "output_files" / "artifact-timing.json").write_text(
            '{"other_setup": -0.1, "sdram_io_min": 0.25}\n'
        )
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
RE_PY_INLINE_SLOT = re.compile(r'type="s"\s+index="(\d+)"\s+path="\{(\w+)\}"')
RE_SCRIPTS = re.compile(r"(?:/|\$\w+/|\b)Scripts(?:/|\b)")
RE_DOC_SLOT = re.compile(r"^\| (\d+) \| ([A-Z][A-Za-z0-9-]*\d?) \|$", re.M)
RE_CONF_MOUNT = re.compile(r"S(\d+),[A-Z0-9?*]*,Mount ([^;\"]+);")


def mgl_slots(root: Path = ROOT) -> tuple[list[str], str]:
    top = (root / "z486_mister.sv").read_text()
    slot_of = {drive: int(n) for n, drive in RE_CONF_MOUNT.findall(top)}
    bad: list[str] = []
    seen: list[str] = []
    if not slot_of:
        return ["z486_mister.sv: no `S{n},...,Mount <drive>` entry found, so the MGL slot "
                "check is vacuous"], ""
    uses: list[tuple[str, int, str]] = []
    for name in ("tools/mister/mister_load.sh", "tools/mister/deploy_mister.sh"):
        for n, var in RE_SH_SLOT.findall(strip_comments((root / name).read_text())):
            uses.append((name, int(n), var))
    m = RE_PY_SLOT.search((root / "tools/mister/mister_regress.py").read_text())
    if m:
        for n, var in re.findall(r"\((\d+), (\w+)\)", m.group(1)):
            uses.append(("tools/mister/mister_regress.py", int(n), var))
    else:
        bad.append("tools/mister/mister_regress.py: mgl_text's slot table not found")
    ll_code = strip_py_comments_and_docstrings((root / "tools/mister/mister_load_loop.py").read_text())
    ll_slots = RE_PY_INLINE_SLOT.findall(ll_code)
    if ll_slots:
        for n, var in ll_slots:
            uses.append(("tools/mister/mister_load_loop.py", int(n), var))
    else:
        bad.append("tools/mister/mister_load_loop.py: mgl_text's MGL slot entry not found")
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
    doc = (root / "docs/user/images.md").read_text()
    rows = RE_DOC_SLOT.findall(doc)
    if {d: int(n) for n, d in rows} != slot_of or len(rows) != len(slot_of):
        bad.append("docs/user/images.md: the MGL slot table %s differs from CONF_STR's %s"
                   % ({d: int(n) for n, d in rows}, slot_of))
    return bad, " ".join(sorted(set(seen)))


def check_paths(paths: list[Path], root: Path = ROOT, check_slots: bool = True,
                check_staging: bool = True) -> tuple[list[str], dict]:
    raw = {p: p.read_text() for p in paths}
    code = {p: code_of(p, t) for p, t in raw.items()}
    failures: list[str] = []

    declared: dict[tuple[str, str], str] = {}
    py_by_stem = {p.stem: rel(p, root) for p in paths if p.suffix == ".py"}
    for p in paths:
        rx = RE_PY_DECL if p.suffix == ".py" else RE_DECL
        for var, val in rx.findall(code[p] if p.suffix == ".py" else raw[p]):
            if var.lower() == "setname":
                declared[(rel(p, root), var)] = val
    for p in paths:
        if p.suffix != ".py":
            continue
        here = rel(p, root)
        for mod_name, name in py_imported_names(raw[p]):
            if name.lower() != "setname":
                continue
            src_rel = py_by_stem.get(mod_name.split(".")[-1])
            if src_rel is not None and (src_rel, name) in declared:
                declared[(here, name)] = declared[(src_rel, name)]

    def declared_in(where: str) -> set[str]:
        return {v for (f, v) in declared if f == where}

    emitted: list[tuple[str, str]] = []
    sources: list[tuple[str, str, str | None]] = [
        (f, "declares %s" % v, val) for (f, v), val in declared.items()]
    for p in paths:
        here = rel(p, root)
        is_py = p.suffix == ".py"
        for val in RE_EMIT.findall(code[p]):
            if is_py and "{" in val:
                for var in RE_PY_VARREF.findall(val):
                    if var in declared_in(here):
                        emitted.append((here, "{" + var + "}"))
                        sources.append((here, "emits <setname>{%s}</setname>" % var, None))
                    else:
                        failures.append(
                            "%s: emits <setname>{%s}</setname>, but %s does not declare/import it "
                            "(that file declares: %s)"
                            % (here, var, here,
                               ", ".join(sorted(declared_in(here))) or "nothing"))
            elif not is_py and "$" in val:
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
        here = rel(p, root)
        is_py = p.suffix == ".py"
        for name in RE_CONFIG.findall(code[p]):
            config_paths += 1
            if is_py and "{" in name:
                for var in RE_PY_VARREF.findall(name):
                    if var not in declared_in(here):
                        failures.append(
                            "%s: the config path keys on {%s}, which %s does not declare as setname "
                            "(that file declares: %s) - MiSTer keys that file on <setname>, "
                            "not on the RBF name"
                            % (here, var, here,
                               ", ".join(sorted(declared_in(here))) or "nothing"))
            elif not is_py and "$" in name:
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
                    % (rel(p, root), name, ", ".join(sorted(machines))))

    deploy_tool = next((p for p in paths if p.name == "deploy_mister.sh"), None)
    if check_staging and deploy_tool is not None:
        staging = staging_leaves_no_config(deploy_tool)
        failures.extend(staging)
        staging_ok: bool | None = not staging
    else:
        staging_ok = None

    if not check_slots:
        slots_seen = None
    else:
        slot_bad, slots_seen = mgl_slots(root)
        failures.extend(slot_bad)

    scripts_refs = [rel(p, root) for p in paths if RE_SCRIPTS.search(code[p])]
    for where in scripts_refs:
        failures.append("%s names the card's Scripts/ folder on a code line: no script is "
                        "installed on the MiSTer, so no tool writes there" % where)

    info = {
        "setname": setname, "declared": declared, "emitted": emitted,
        "config_paths": config_paths, "machines": machines, "pack_refs": pack_refs,
        "staging_ok": staging_ok, "slots_seen": slots_seen, "scripts_refs": scripts_refs,
    }
    return failures, info


def selftest() -> int:
    fails = 0
    with tempfile.TemporaryDirectory(prefix="mister-layout-selftest-") as td:
        base = Path(td) / "base"
        for rel_p in TOOLS + ["z486_mister.sv", "docs/user/images.md"]:
            dst = base / rel_p
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / rel_p, dst)

        def run_case(name: str, edit_fn, expect: str | None) -> None:
            nonlocal fails
            t = Path(td) / f"case-{name}"
            shutil.copytree(base, t)
            edit_fn(t)
            probs, _ = check_paths([t / p for p in TOOLS], root=t, check_slots=True, check_staging=False)
            if expect is None:
                if probs:
                    print(f"  selftest {name}: FAILED (unexpected problems: {probs})")
                    fails += 1
                else:
                    print(f"  selftest {name}: clean tree -> passes")
            else:
                if any(expect in p for p in probs):
                    print(f"  selftest {name}: caught ({expect})")
                else:
                    print(f"  selftest {name}: FAILED to catch ({expect}); got {probs}")
                    fails += 1

        def replace_in(rel_p: str, old: str, new: str):
            def _do(t: Path) -> None:
                p = t / rel_p
                txt = p.read_text()
                assert old in txt, f"{old!r} not found in {rel_p}"
                p.write_text(txt.replace(old, new, 1))
            return _do

        run_case("control", lambda t: None, None)
        run_case("py-setname-mismatch",
                 replace_in("tools/mister/mister_regress.py", 'SETNAME = "PC9821"', 'SETNAME = "WRONG"'),
                 "disagree about the setname")
        run_case("py-cfg-uses-core",
                 replace_in("tools/mister/mister_regress.py",
                            'CARD_CFG = f"/media/fat/config/{SETNAME}.CFG"',
                            'CARD_CFG = f"/media/fat/config/{CORE}.CFG"'),
                 "keys on {CORE}")
        run_case("py-unknown-pack",
                 replace_in("tools/mister/mister_load_loop.py", 'pack="pc98pack-xe10.bin"', 'pack="pc98pack-bogus.bin"'),
                 "pc98pack-bogus.bin")
        run_case("py-wrong-mgl-slot",
                 replace_in("tools/mister/mister_load_loop.py",
                            'type="s" index="0" path="{hdd}"',
                            'type="s" index="3" path="{hdd}"'),
                 "mounts HDD (`hdd`) at MGL index 3")
        run_case("py-scripts-folder",
                 replace_in("tools/mister/mister_load_loop.py",
                            'SHOT_ROOT = "/media/fat/screenshots"',
                            'SHOT_ROOT = "/media/fat/Scripts/screenshots"'),
                 "Scripts/ folder")

    print(f"MISTER LAYOUT SELFTEST: {'PASS' if fails == 0 else 'FAIL'}")
    return 1 if fails else 0


def main(argv: list[str]) -> int:
    if "--selftest" in argv[1:]:
        return selftest()
    paths = [Path(a) for a in argv[1:]] or [ROOT / t for t in TOOLS]
    missing = [p for p in paths if not p.is_file()]
    if missing:
        for p in missing:
            print("  MISSING: %s" % p)
        return 1

    failures, info = check_paths(paths, root=ROOT, check_slots=not argv[1:], check_staging=True)
    setname = info["setname"]
    declared = info["declared"]
    emitted = info["emitted"]
    config_paths = info["config_paths"]
    machines = info["machines"]
    pack_refs = info["pack_refs"]
    staging_ok = info["staging_ok"]
    slots_seen = info["slots_seen"]
    scripts_refs = info["scripts_refs"]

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
