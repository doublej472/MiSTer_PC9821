#!/usr/bin/env python3
"""The open-work list is one file per item, and this holds the files, the index and every citation together.

An item is `todo/<theme>/<slug>.md` (format and rules: todo/README.md). This fails when:
  * an item file's header is malformed, its status is not a tag of todo/README.md's legend, or its
    `Theme:` line differs from its directory; a slug is not kebab-case or is used twice;
  * a file under todo/ is neither an item, a theme README, nor todo/README.md, numbers.md or
    closed.md (a stray file, e.g. an old numbered theme file), or a theme directory is not one of
    tools/gen/gen_todo_index.py's THEMES, or lacks its README.md;
  * the generated index in todo/README.md or TODO.md is stale (tools/gen/gen_todo_index.py --check);
  * todo/numbers.md does not map every number 1..N exactly once, or names a slug that is neither
    a live item nor listed in todo/closed.md; or closed.md lists a live slug;
  * a citation of an item path anywhere in the tree (`todo/<theme>/<slug>.md`) names no item, or a
    theme directory (`todo/<theme>/`) names no theme;
  * a relative markdown link in a todo/ file (`[text](relative/path#anchor)`) names no file;
  * the tree still cites an item by number (`item NN`). The two allowed forms: `retired item NN`
    for a number numbers.md marks retired, and the PRINTED ledger below (text inside a DOS
    probe's strings, which the kept captures identify the binary by; the number must resolve
    through numbers.md). The ledger is shrink-only: an entry whose site no longer carries its
    text fails as stale.
Raw captures (docs/probes/*.TXT), the vendored src/z486/ and sys/, and numbers.md itself are not
scanned for citations. `--selftest` plants each failure and requires it caught.
"""

from __future__ import annotations

import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "gen"))
import gen_todo_index as gen  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
FIXED = {"README.md", "numbers.md", "closed.md"}

ITEM_PATH = re.compile(r"(?<![\w/.-])todo/([A-Za-z0-9_-]+)/(?:([A-Za-z0-9_.-]+\.md)\b)?")
LEGACY = re.compile(r"\b(?P<retired>retired\s+)?items?\s+(?P<n>\d+)", re.IGNORECASE)
NUMBER_ROW = re.compile(r"^\|\s*(\d+)\s*\|\s*(?:`([^`]+)`|(retired))\s*\|\s*$")
CLOSED_ROW = re.compile(r"^- ([a-z0-9-]+)\s*$")
MD_LINK = re.compile(r"\]\(([^)\s]+)\)")
LEGEND_ROW = re.compile(r"^\|\s*\*\*([^*]+)\*\*\s*\|")

SKIP_DIRS = {"build", ".git", ".build", ".worktrees", "output_files", "__pycache__",
             "mister_deploy", "db", "incremental_db", "node_modules", "assets", "scratch"}
SKIP_REL = ("src/z486/", "sys/")
SKIP_FILES = {"todo/numbers.md", "tools/check/check_todo_split.py"}
SKIP_SUFFIX = (".rpt", ".qpf", ".sof", ".rbf", ".bin", ".hex", ".mif", ".png",
               ".wav", ".jpg", ".gif", ".o", ".a", ".so", ".elf", ".img",
               ".vcd", ".gch", ".com", ".COM", ".pyc")

# (citing file, exact text, the numbers it names): an `item NN` inside a probe's printed text,
# kept because the captures carry it; each number must resolve through todo/numbers.md.
# risky_decode.py holds the RISKY banner as the decoder matches it.
PRINTED = (
    ("tools/hwprobe/opnapro/opnapro.s", "(item 18 c)", (18,)),
    ("tools/hwprobe/rboot/rboot.s", "todo item 170", (170,)),
    ("tools/hwprobe/risky/risky.s", "items 28 /43F, 35 /989, 97 /461, 98 /43B", (28, 35, 97, 98)),
    ("tools/hwprobe/risky/risky_decode.py", "items 28 /43F, 35 /989, 97 /461, 98 /43B",
     (28, 35, 97, 98)),
)

problems: list[str] = []


def fail(msg: str) -> None:
    problems.append(msg)


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def legend(root: Path) -> set[str]:
    lines = read(root / "todo" / "README.md").splitlines()
    try:
        start = lines.index("## Status tags")
    except ValueError:
        fail("todo/README.md has no `## Status tags` section")
        return set()
    tags = set()
    for line in lines[start + 1:]:
        if line.startswith("## "):
            break
        m = LEGEND_ROW.match(line)
        if m:
            tags.add(m.group(1).strip())
    if not tags:
        fail("todo/README.md's `## Status tags` table has no tags")
    return tags


def check_layout(root: Path, tags: set[str]) -> dict[str, Path]:
    todo = root / "todo"
    live: dict[str, Path] = {}
    for p in sorted(todo.iterdir()):
        rel = p.relative_to(root).as_posix()
        if p.is_file():
            if p.name not in FIXED:
                fail(f"{rel} is a stray file: todo/ holds only README.md, numbers.md, closed.md "
                     f"and one directory per theme")
            continue
        if p.name not in gen.THEMES:
            fail(f"{rel}/ is not a theme (tools/gen/gen_todo_index.py THEMES: {', '.join(gen.THEMES)})")
            continue
        if not (p / "README.md").is_file():
            fail(f"{rel}/ has no README.md (the theme's title and scope)")
        for f in sorted(p.iterdir()):
            frel = f.relative_to(root).as_posix()
            if f.name == "README.md":
                continue
            if f.is_dir() or f.suffix != ".md":
                fail(f"{frel} is a stray entry: a theme directory holds only .md item files")
                continue
            it = gen.parse(f)
            if not it:
                fail(f"{frel}: malformed header (expected `# Title`, a blank line, "
                     f"`- Status: **TAG**`, `- Theme: <theme>`, a blank line, then the body)")
                continue
            if not gen.SLUG.match(f.stem):
                fail(f"{frel}: the slug {f.stem!r} is not lower-case kebab-case")
            if it["status"] not in tags:
                fail(f"{frel}: status {it['status']!r} is not a tag of todo/README.md's legend")
            if it["theme"] != p.name:
                fail(f"{frel}: `Theme: {it['theme']}` but the file is in todo/{p.name}/")
            if f.stem in live:
                fail(f"{frel}: slug {f.stem!r} is also used by "
                     f"{live[f.stem].relative_to(root).as_posix()} (slugs are unique across todo/)")
            else:
                live[f.stem] = f
    for t in gen.THEMES:
        if not (todo / t).is_dir():
            fail(f"todo/{t}/ is missing (a theme of tools/gen/gen_todo_index.py THEMES)")
    if not live:
        fail("no item files under todo/<theme>/")
    return live


def closed_slugs(root: Path, live: dict[str, Path]) -> set[str]:
    path = root / "todo" / "closed.md"
    if not path.is_file():
        fail("todo/closed.md is missing")
        return set()
    out: set[str] = set()
    for line in read(path).splitlines():
        m = CLOSED_ROW.match(line)
        if not m:
            continue
        s = m.group(1)
        if s in out:
            fail(f"todo/closed.md lists {s!r} twice")
        out.add(s)
        if s in live:
            fail(f"slug {s!r} is closed (todo/closed.md) but "
                 f"{live[s].relative_to(root).as_posix()} reuses it (a slug is never reused)")
    return out


def numbers(root: Path, live: dict[str, Path], closed: set[str]) -> tuple[dict[int, str], set[int]]:
    path = root / "todo" / "numbers.md"
    if not path.is_file():
        fail("todo/numbers.md is missing")
        return {}, set()
    slug_of: dict[int, str] = {}
    retired: set[int] = set()
    for line in read(path).splitlines():
        m = NUMBER_ROW.match(line)
        if not m:
            continue
        n = int(m.group(1))
        if n in slug_of or n in retired:
            fail(f"todo/numbers.md maps number {n} twice")
            continue
        if m.group(3):
            retired.add(n)
        else:
            slug_of[n] = m.group(2)
            if m.group(2) not in live and m.group(2) not in closed:
                fail(f"todo/numbers.md maps {n} to {m.group(2)!r}, which is neither a live item "
                     f"nor listed in todo/closed.md")
    every = set(slug_of) | retired
    if not every:
        fail("todo/numbers.md maps no numbers")
    else:
        lost = sorted(set(range(1, max(every) + 1)) - every)
        if lost:
            fail(f"todo/numbers.md is missing number(s) {lost} (every number keeps its row)")
    seen: dict[str, int] = {}
    for n, s in sorted(slug_of.items()):
        if s in seen:
            fail(f"todo/numbers.md maps both {seen[s]} and {n} to {s!r}")
        seen[s] = n
    return slug_of, retired


def scan_files(root: Path):
    for base, dirs, files in os.walk(root):
        rel_base = Path(base).relative_to(root).as_posix()
        rel_base = "" if rel_base == "." else rel_base + "/"
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and not d.startswith("obj")
                         and not (rel_base + d + "/").startswith(SKIP_REL))
        for name in sorted(files):
            rel = rel_base + name
            if name.endswith(SKIP_SUFFIX) or rel in SKIP_FILES:
                continue
            if rel.startswith("docs/probes/") and name.lower().endswith(".txt"):
                continue
            try:
                yield rel, (root / rel).read_text(encoding="utf-8")
            except (OSError, UnicodeDecodeError):
                continue


def check_citations(root: Path, live: dict[str, Path], slug_of: dict[int, str],
                    retired: set[int], printed=PRINTED) -> tuple[int, int]:
    cites = legacy_ok = 0
    printed_hit: set[tuple] = set()
    for rel, text in scan_files(root):
        for m in ITEM_PATH.finditer(text):
            theme, fname = m.group(1), m.group(2)
            if not fname:
                if theme not in gen.THEMES and theme not in ("<theme>",):
                    fail(f"{rel}: cites todo/{theme}/, which is not a theme")
                continue
            if fname == "README.md":
                if theme not in gen.THEMES:
                    fail(f"{rel}: cites todo/{theme}/README.md, which is not a theme's README")
                continue
            cites += 1
            slug = fname[:-3]
            if slug not in live:
                fail(f"{rel}: cites todo/{theme}/{fname}, which is no item"
                     + (" (closed: reword the citation)" if (root / "todo" / "closed.md").is_file()
                        and f"- {slug}" in read(root / "todo" / "closed.md") else ""))
            elif live[slug].parent.name != theme:
                fail(f"{rel}: cites todo/{theme}/{fname}, but the item is in "
                     f"todo/{live[slug].parent.name}/")
        for m in LEGACY.finditer(text):
            n = int(m.group("n"))
            line = text[text.rfind("\n", 0, m.start()) + 1:text.find("\n", m.end())]
            if m.group("retired"):
                if n not in retired:
                    fail(f"{rel}: `retired item {n}`, but todo/numbers.md does not mark {n} retired")
                else:
                    legacy_ok += 1
                continue
            site = next(((f, t, ns) for f, t, ns in printed if f == rel and t in line
                         and m.group(0) in t), None)
            if site:
                printed_hit.add(site)
                for k in site[2]:
                    if k not in slug_of and k not in retired:
                        fail(f"{rel}: printed `item {k}` is not in todo/numbers.md")
                legacy_ok += 1
                continue
            hint = (f"cite todo/<theme>/{slug_of[n]}.md" if n in slug_of and slug_of[n] in live
                    else f"write `retired item {n}`" if n in retired else "no such number")
            fail(f"{rel}: cites `{' '.join(m.group(0).split())}` by number; {hint}")
    for f, t, ns in printed:
        if (f, t, ns) not in printed_hit:
            fail(f"PRINTED ledger: {f} no longer carries {t!r} -- delete the entry")
    return cites, legacy_ok


def check_links(root: Path) -> None:
    for path in sorted((root / "todo").rglob("*.md")):
        for m in MD_LINK.finditer(read(path)):
            target = m.group(1).split("#", 1)[0]
            if not target or re.match(r"[a-z][a-z0-9+.-]*:", target):
                continue
            if not (path.parent / target).exists():
                fail(f"{path.relative_to(root).as_posix()}: link ({m.group(1)}) names no file")


def run(root: Path, printed=PRINTED) -> tuple[dict, dict, set, tuple[int, int]]:
    problems.clear()
    if not (root / "todo" / "README.md").is_file() or not (root / "TODO.md").is_file():
        fail("expected TODO.md and todo/README.md")
        return {}, {}, set(), (0, 0)
    tags = legend(root)
    live = check_layout(root, tags)
    closed = closed_slugs(root, live)
    slug_of, retired = numbers(root, live, closed)
    for s in gen.stale(root):
        fail(s)
    counts = check_citations(root, live, slug_of, retired, printed)
    check_links(root)
    return live, slug_of, retired, counts


def selftest(real_root: Path) -> int:
    live, slug_of, retired, _ = run(real_root)
    if problems or not live or not retired:
        print("TODO SPLIT SELFTEST: FAIL - the real list does not pass, or has no items or retired numbers")
        for p in problems:
            print("      " + p)
        return 1
    slug = sorted(live)[0]
    item = live[slug].relative_to(real_root).as_posix()
    theme = live[slug].parent.name
    other = next(t for t in gen.THEMES if t != theme)
    num = next(n for n, s in sorted(slug_of.items()) if s == slug)
    gone = min(retired)

    def plant(name: str, edit, expect: str) -> bool:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shutil.copytree(real_root / "todo", root / "todo")
            shutil.copy(real_root / "TODO.md", root / "TODO.md")
            (root / "src").mkdir()
            (root / "src" / "ok.sv").write_text(f"// see {item}, and retired item {gone}\n")
            edit(root)
            run(root, printed=())
            hit = any(expect in p for p in problems)
            print(f"  {'caught' if hit else 'MISSED'}: {name}")
            if not hit:
                for p in problems:
                    print("      " + p)
            return hit

    def sub(rel: str, a: str, b: str):
        def edit(r: Path) -> None:
            p = r / rel
            p.write_text(read(p).replace(a, b, 1))
        return edit

    def write(rel: str, body: str):
        def edit(r: Path) -> None:
            (r / rel).parent.mkdir(parents=True, exist_ok=True)
            (r / rel).write_text(body)
        return edit

    def regen(edit):
        def both(r: Path) -> None:
            edit(r)
            for path, block in gen.targets(r):
                path.write_text(gen.splice(read(path), block, path.name))
        return both

    status = gen.parse(real_root / item)["status"]
    stray, unknown = "6-audio", "misc"   # an old numbered theme file; a directory no theme names
    ok = all([
        plant("a status outside the legend", sub(item, f"**{status}**", "**KNOWN GAP**"),
              "not a tag of todo/README.md's legend"),
        plant("a Theme: line that differs from the directory",
              sub(item, f"- Theme: {theme}", f"- Theme: {other}"), "but the file is in"),
        plant("a malformed header", sub(item, "- Status:", "Status:"), "malformed header"),
        plant("one slug in two themes",
              regen(lambda r: shutil.copy(r / item, r / "todo" / other / f"{slug}.md")),
              "slugs are unique"),
        plant("a stale index", sub(item, read(real_root / item).split("\n", 1)[0],
                                   "# A planted retitle."), "generated block is stale"),
        plant("a stray numbered theme file", write(f"todo/{stray}.md", "# 6. Audio\n"),
              "is a stray file"),
        plant("an unknown theme directory", write(f"todo/{unknown}/README.md", "# Misc\n"),
              "is not a theme"),
        plant("a number dropped from numbers.md",
              sub("todo/numbers.md", f"| {gone} | retired |\n", ""), "missing number(s)"),
        plant("numbers.md naming a deleted, unclosed item",
              regen(lambda r: (r / item).unlink()), f"maps {num} to {slug!r}"),
        plant("a closed slug reused", lambda r: (r / "todo/closed.md").write_text(
              read(r / "todo/closed.md") + f"- {slug}\n"), "a slug is never reused"),
        plant("a citation of a missing item",
              write("src/bad.sv", f"// see todo/{theme}/no-such-item.md\n"), "which is no item"),
        plant("a citation with the wrong theme",
              write("src/bad.sv", f"// see todo/{other}/{slug}.md\n"), "but the item is in"),
        plant("a citation by number",
              write("src/bad.sv", f"// see item {num}\n"), "by number"),
        plant("a relative link that names no file",
              lambda r: (r / item).write_text(read(r / item) + "\n[x](../no-such-dir/x" + ".md#a)\n"),
              "names no file"),
        plant("`retired item NN` for a live number",
              write("src/bad.sv", f"// see retired item {num}\n"), "does not mark"),
    ])
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        shutil.copytree(real_root / "todo", root / "todo")
        shutil.copy(real_root / "TODO.md", root / "TODO.md")
        run(root, printed=(("src/gone.s", "item 1", (1,)),))
        hit = any("no longer carries" in p for p in problems)
        print(f"  {'caught' if hit else 'MISSED'}: a stale PRINTED ledger entry")
        ok = ok and hit
    print(f"TODO SPLIT SELFTEST: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


def main() -> int:
    if "--selftest" in sys.argv[1:]:
        return selftest(ROOT)
    live, slug_of, retired, (cites, legacy) = run(ROOT)
    if problems:
        for p in problems:
            print("  FAIL " + p)
        print()
        print(f"TODO SPLIT CHECK: FAIL - {len(problems)} problem(s)")
        return 1
    print(f"TODO SPLIT CHECK: PASS - {len(live)} items in {len(gen.THEMES)} themes, index current; "
          f"numbers.md maps {len(slug_of) + len(retired)} numbers ({len(slug_of)} to slugs, "
          f"{len(retired)} retired); {cites} item-path citation(s) all resolve; "
          f"{legacy} numbered citation(s), each `retired item NN` or PRINTED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
