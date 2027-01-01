#!/usr/bin/env python3
"""Every instantiation's port list, against the module it names.

An input left unconnected at an instance is an error (an unconnected output is only reported). A
parameter the parent and child both declare must appear in the instance's `#(...)`, as `.NAME(NAME)`
or an explicit value. Expected values are read from the RTL itself. Not seen: a port wired to the
wrong signal, a parameter passed under a different name, positional `#(8)` overrides and non-ANSI
headers (both reported UNRESOLVED), and anything inside src/z486/.

Usage: tools/check/check_port_lists.py [root] [--all | FILE ...]
       tools/check/check_port_lists.py --selftest
Exit 0 when no input is unconnected and no same-name parameter is dropped; 1 otherwise,
naming module, instance and port or parameter.
"""
import os, re, sys, pathlib

def strip_comments(s):
    s = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), s, flags=re.S)
    s = re.sub(r'//[^\n]*', '', s)
    return re.sub(r'"(\\.|[^"\\])*"', lambda m: '""' + '\n' * m.group(0).count('\n'), s)

def split_top(body):
    out, d, cur = [], 0, ''
    for ch in body:
        if ch in '([{': d += 1
        elif ch in ')]}': d -= 1
        if ch == ',' and d == 0: out.append(cur); cur = ''
        else: cur += ch
    out.append(cur); return out

def name_of(decl):
    d = re.sub(r'\[[^\]]*\]', ' ', decl.split('=')[0])
    t = re.findall(r'[A-Za-z_]\w*', d)
    return t[-1] if t else None

def _parse_ports(body):
    """List of (name, direction) for an ANSI port list, propagating direction across comma lists."""
    ports = []
    last_dir = None
    for item in split_top(body):
        n = name_of(item)
        if not n:
            continue
        d = item.lower()
        found = None
        for k in ('input', 'output', 'inout'):
            if re.search(r'\b' + k + r'\b', d):
                found = k
                break
        if found is not None:
            last_dir = found
            ports.append((n, found))
        elif last_dir is not None:
            ports.append((n, last_dir))
    return ports


def _strip_parens(body):
    """Remove parenthesized expressions (preserving depth-0 text such as `.sig` and `.*`)."""
    out, d = [], 0
    for ch in body:
        if ch == '(':
            d += 1
        elif ch == ')':
            if d > 0:
                d -= 1
        elif d == 0:
            out.append(ch)
    return ''.join(out)


def _strip_generates(body):
    """Strip `generate ... endgenerate` blocks so generate-local parameters do not leak to module scope."""
    return re.sub(r'\bgenerate\b.*?\bendgenerate\b', ' ', body, flags=re.S)

SKIP_DIRS = ('.build', '.worktrees', 'lanes', 'output_files', 'db', 'incremental_db', 'mister_deploy', '.git',
             '__pycache__', 'build', 'reference', 'tools', 'tests')
TEMPLATE_TOKEN_RE = re.compile(r'@[A-Z0-9_]+@')


def in_source_tree(path: pathlib.Path, root: pathlib.Path) -> bool:
    try:
        rel = path.relative_to(root)
    except ValueError:
        return False
    return not any(part in SKIP_DIRS for part in rel.parts)


def source_files(root):
    """Every *.sv / *.v under root, pruning SKIP_DIRS during the walk (rglob would descend into every
    lane checkout and build tree first, which costs minutes)."""
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for fn in sorted(filenames):
            if fn.endswith(('.sv', '.v')):
                yield pathlib.Path(dirpath) / fn


_PORT_CACHE = {}


def _port_index(root):
    key = pathlib.Path(root).resolve()
    cached = _PORT_CACHE.get(key)
    if cached is not None:
        return cached
    index = {}
    conflicts = []
    for f in source_files(root):
        if not in_source_tree(f, root):
            continue
        try:
            raw = f.read_text(errors='ignore')
        except Exception:
            continue
        src = strip_comments(raw)
        if TEMPLATE_TOKEN_RE.search(src):
            continue
        for m in re.finditer(r'\bmodule\s+([A-Za-z_]\w*)\b', src):
            name = m.group(1)
            i = _skip_ws(src, m.end())
            if i < len(src) and src[i] == '#':
                i = _skip_ws(src, i + 1)
                if i < len(src) and src[i] == '(':
                    j = _balanced(src, i)
                    if j < 0:
                        continue
                    i = j + 1
            i = _skip_ws(src, i)
            if i >= len(src) or src[i] != '(':
                continue
            j = _balanced(src, i)
            if j < 0:
                continue
            ports = _parse_ports(src[i + 1:j])
            if ports:
                if name in index:
                    if index[name][1] != ports:
                        conflicts.append((name, index[name][0], str(f)))
                    continue
                index[name] = (str(f), ports)
    res = (index, conflicts)
    _PORT_CACHE[key] = res
    return res


def module_ports(root, name):
    return _port_index(root)[0].get(name)


def index_conflicts(root):
    return _port_index(root)[1]

RESERVED = set(('module endmodule if else for while case endcase begin end always assign initial '
                'function task localparam parameter wire reg integer generate endgenerate input '
                'output inout return default posedge negedge or and not xor').split())

def _iter_instances(body):
    """Yield (child, inst, ov_or_None, port_body, start_pos) for every `child [#(...)] inst [range] (...);`."""
    for m in re.finditer(r'\b([A-Za-z_]\w*)(?:\s*(?=#)|\s+(?=[A-Za-z_]))', body):
        child = m.group(1)
        if child in RESERVED:
            continue
        i = _skip_ws(body, m.end())
        ov = None
        if i < len(body) and body[i] == '#':
            i = _skip_ws(body, i + 1)
            if i >= len(body) or body[i] != '(':
                continue
            j = _balanced(body, i)
            if j < 0:
                continue
            ov = body[i + 1:j]
            i = _skip_ws(body, j + 1)
        mi = re.match(r'([A-Za-z_]\w*)\s*(?:\[[^\]]*\]\s*)?\(', body[i:])
        if not mi or mi.group(1) in RESERVED:
            continue
        k = i + mi.end() - 1
        j = _balanced(body, k)
        if j < 0:
            continue
        semi = _skip_ws(body, j + 1)
        if semi >= len(body) or body[semi] != ';':
            continue
        yield (child, mi.group(1), ov, body[k + 1:j], m.start())


def audit(root, target, verbose):
    src = strip_comments(target.read_text(errors='ignore'))
    errs, info, unres = [], [], []
    for mod, inst, _ov, body, pos in _iter_instances(src):
        if '.' not in body:
            continue
        top_body = _strip_parens(body)
        has_wildcard = re.search(r'\.\s*\*', top_body) is not None
        conns = set(re.findall(r'\.\s*([A-Za-z_]\w*)', top_body))
        declared = module_ports(root, mod)
        if declared is None:
            unres.append((mod, inst)); continue
        dfile, ports = declared
        line = src.count('\n', 0, pos) + 1
        if not has_wildcard:
            for pname, pdir in ports:
                if pname in conns: continue
                if pdir == 'input':
                    errs.append((mod, inst, pname, dfile, line))
                else:
                    info.append((mod, inst, pname, pdir))
        for c in sorted(conns):
            if c not in [p[0] for p in ports]:
                errs.append((mod, inst, c + ' (connected but not a port)', dfile, line))
    if verbose:
        for mod, inst, port, dfile in info:
            print("  info  %-26s %-20s unconnected OUTPUT %s" % (mod, inst, port))
        for mod, inst in unres:
            print("  ??    %-26s %-20s module not found / non-ANSI - NOT CHECKED" % (mod, inst))
    return errs, unres


_PARAM_TYPE = r'(?:(?:integer|int|bit|logic|reg|real|string|signed|unsigned|type)\s+)*'

def _balanced(src, i):
    """Index of the ')' that closes the '(' at src[i]."""
    d = 0
    while i < len(src):
        if src[i] == '(': d += 1
        elif src[i] == ')':
            d -= 1
            if d == 0: return i
        i += 1
    return -1

def _skip_ws(src, i):
    while i < len(src) and src[i] in ' \t\r\n': i += 1
    return i

def _header_params(hdr):
    """Names in a `#( parameter A = 1, B = 2, parameter [3:0] C = 0 )` list."""
    names = []
    for item in split_top(hdr):
        if '=' not in item: continue
        lhs = re.sub(r'\[[^\]]*\]', ' ', item.split('=')[0])
        toks = re.findall(r'[A-Za-z_]\w*', lhs)
        if toks: names.append(toks[-1])
    return names

def _body_params(body, kinds):
    """Names declared by `parameter`/`localparam` statements in a module body, including the
    comma-continued `parameter A = 1, B = 2;` form."""
    names = []
    for m in re.finditer(r'\b(' + '|'.join(kinds) + r')\b([^;]*);', body):
        names += _header_params(m.group(2))
    return names

def module_table(files):
    """name -> {'file', 'params' (overridable), 'all' (parameter+localparam), 'body'}."""
    table = {}
    for f in files:
        try: src = strip_comments(pathlib.Path(f).read_text(errors='ignore'))
        except Exception: continue
        for m in re.finditer(r'\bmodule\s+([A-Za-z_]\w*)\b', src):
            name = m.group(1)
            end = src.find('endmodule', m.end())
            if end < 0: continue
            i = _skip_ws(src, m.end())
            hdr = []
            if i < len(src) and src[i] == '#':
                i = _skip_ws(src, i + 1)
                if i < len(src) and src[i] == '(':
                    j = _balanced(src, i)
                    hdr = _header_params(src[i + 1:j])
                    i = j + 1
            body = src[i:end]
            body_mod = _strip_generates(body)
            params = set(hdr) | set(_body_params(body_mod, ('parameter',)))
            alln = params | set(_body_params(body_mod, ('localparam',)))
            table.setdefault(name, {'file': str(f), 'params': params, 'all': alln, 'body': body})
    return table

def instances(body):
    """(child, instance, override text or None) for every `child [#(...)] inst (...);`."""
    return [(child, inst, ov) for child, inst, ov, _pb, _pos in _iter_instances(body)]

def param_audit(table, parents):
    """[(parent file, parent, child, instance, [dropped names])] and [(parent, child, inst)]
    whose overrides are positional (unresolved)."""
    errs, unres = [], []
    for pname in parents:
        p = table[pname]
        for child, inst, ov in instances(p['body']):
            if child not in table or child == pname: continue
            common = p['all'] & table[child]['params']
            if not common: continue
            if ov is not None and ov.strip() and '.' not in ov:
                unres.append((pname, child, inst)); continue
            passed = set(re.findall(r'\.\s*([A-Za-z_]\w*)\s*\(', ov or ''))
            dropped = sorted(common - passed)
            if dropped:
                errs.append((p['file'], pname, child, inst, dropped))
    return errs, unres

def param_main(root, targets):
    files = sorted(set(list(root.glob('src/**/*.sv')) + list(root.glob('src/**/*.v')) +
                       list(root.glob('*.sv'))))
    files = [f for f in files if in_source_tree(f, root)]
    table = module_table(files)
    tset = set(str(pathlib.Path(t).resolve()) for t in targets)
    parents = [n for n, e in table.items()
               if 'src/z486/' not in str(pathlib.Path(e['file']).resolve().relative_to(root))
               and str(pathlib.Path(e['file']).resolve()) in tset]
    return param_audit(table, parents)

def selftest():
    """Plant each form in a scratch tree and require the verdict the docstring promises."""
    import tempfile
    cases = [
        ('passed through', 'module p #(parameter EN = 0) (); c #(.EN(EN)) u (.a(1\'b0)); endmodule', []),
        ('dropped (the MPU_EN form)',
         'module p (); parameter EN = 1\'b0; parameter W = 2;\n'
         'c #(.W(W)) u (.a(1\'b0)); endmodule', ['EN']),
        ('dropped, no #() at all', 'module p #(parameter EN = 1) (); c u (.a(1\'b0)); endmodule', ['EN']),
        ('dropped from a localparam knob (the top level form)',
         'module p (); localparam EN = 1\'b1; c #(.W(3)) u (.a(1\'b0)); endmodule', ['EN']),
        ('comma-continued header', 'module p #(parameter W = 1, EN = 0) (); c #(.W(W)) u (.a(1\'b0)); endmodule', ['EN']),
        ('pinned explicitly', 'module p #(parameter EN = 1) (); c #(.EN(1\'b0)) u (.a(1\'b0)); endmodule', []),
        ('no common name', 'module p #(parameter OTHER = 1) (); c u (.a(1\'b0)); endmodule', []),
        ('nested override expression', 'module p #(parameter EN = 1, W = 2) (); '
         'c #(.W((W > 1) ? (W) : 1)) u (.a(1\'b0)); endmodule', ['EN']),
    ]
    child = 'module c #(parameter EN = 1\'b0, parameter [3:0] W = 4\'d1) (input wire a); endmodule\n'
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        for name, psrc, want in cases:
            f = pathlib.Path(d) / 'm.sv'
            f.write_text(child + psrc + '\n')
            table = module_table([f])
            errs, unres = param_audit(table, ['p'])
            got = errs[0][4] if errs else []
            ok = got == want and not unres
            print('  %s  %-52s dropped=%s (want %s)' % ('ok  ' if ok else 'FAIL', name, got, want))
            bad += not ok
        f = pathlib.Path(d) / 'm.sv'
        f.write_text(child + 'module p #(parameter EN = 1) (); c #(1) u (.a(1\'b0)); endmodule\n')
        errs, unres = param_audit(module_table([f]), ['p'])
        ok = not errs and unres == [('p', 'c', 'u')]
        print('  %s  %-52s unresolved=%s' % ('ok  ' if ok else 'FAIL', 'positional override', unres))
        bad += not ok
        # Template files and tools/profile/ must not enter the module index, and real errors report 1-based lines.
        root_t = pathlib.Path(d) / 'tree'
        (root_t / 'tools' / 'profile').mkdir(parents=True)
        (root_t / 'tools' / 'profile' / 'pll_template.v').write_text(
            'module pll (input wire refclk, output wire outclk_0); // @M_CNT@\nendmodule\n')
        (root_t / 'src').mkdir()
        (root_t / 'src' / 'sub.sv').write_text('module sub (input wire a, input wire b); endmodule\n')
        top_t = root_t / 'top.sv'
        top_t.write_text('module top ();\n  pll u_pll (.refclk(1\'b0), .phase_en(1\'b0));\n  sub u_sub (.a(1\'b0));\nendmodule\n')
        aerrs, aunres = audit(root_t, top_t, verbose=False)
        ok = (aunres == [('pll', 'u_pll')] and len(aerrs) == 1 and aerrs[0][2] == 'b' and aerrs[0][4] == 3)
        print('  %s  %-52s errs=%s unres=%s' % ('ok  ' if ok else 'FAIL', 'template skipped + 1-based line number', aerrs, aunres))
        bad += not ok
        # Comma-continued ANSI ports, array instances, implicit .sig, wildcard .*, and generate-local params.
        (root_t / 'src' / 'sub2.sv').write_text('module sub2 (input wire a, b, output wire y); endmodule\n')
        top_t2 = root_t / 'top2.sv'
        top_t2.write_text(
            'module top2 ();\n'
            '  sub2 u_arr [1:0] (.a(1\'b0))   ;\n'
            '  sub2 u_imp (.a, .b(1\'b0));\n'
            '  sub2 u_star (.*);\n'
            'endmodule\n'
        )
        _PORT_CACHE.clear()
        aerrs2, _ = audit(root_t, top_t2, verbose=False)
        ok = (len(aerrs2) == 1 and aerrs2[0][1] == 'u_arr' and aerrs2[0][2] == 'b')
        print('  %s  %-52s errs=%s' % ('ok  ' if ok else 'FAIL', 'comma ANSI + array inst + .sig + .*', aerrs2))
        bad += not ok
        # Conflicting duplicate module definitions in real RTL must be flagged.
        (root_t / 'src' / 'sub_dup.sv').write_text('module sub (input wire a); endmodule\n')
        _PORT_CACHE.clear()
        confs = index_conflicts(root_t)
        ok = len(confs) == 1 and confs[0][0] == 'sub'
        print('  %s  %-52s conflicts=%s' % ('ok  ' if ok else 'FAIL', 'conflicting duplicate module definition', confs))
        bad += not ok
        _PORT_CACHE.clear()
    print()
    print('PORT LIST CHECK SELFTEST: %s' % ('PASS' if not bad else 'FAIL - %d case(s)' % bad))
    return 1 if bad else 0

def main():
    args = [a for a in sys.argv[1:]]
    if '--selftest' in args:
        return selftest()
    root = pathlib.Path(__file__).resolve().parents[2]
    if args and not args[0].startswith('--'):
        p = pathlib.Path(args[0])
        if p.is_dir(): root = p.resolve(); args = args[1:]
    allf = '--all' in args
    args = [a for a in args if not a.startswith('--')]
    if allf or not args:
        targets = sorted(set(list(root.glob('src/**/*.sv')) + list(root.glob('src/**/*.v')) +
                             list(root.glob('*.sv'))))
    else:
        targets = [pathlib.Path(a) for a in args]

    missing = [str(t) for t in targets if not t.exists()]
    if missing:
        for m in missing:
            print("  FAIL  %s does not exist" % m)
        print()
        print("PORT LIST CHECK: FAIL - %d named file(s) do not exist" % len(missing))
        return 1
    total = 0
    audited = 0
    for name, f1, f2 in index_conflicts(root):
        print("  FAIL  duplicate conflicting module definition for %s: %s vs %s" % (name, f1, f2))
        total += 1
    for t in targets:
        if 'z486/' in str(t): continue
        errs, unres = audit(root, t, verbose=allf or len(targets) == 1)
        audited += 1
        for mod, inst, port, dfile, line in errs:
            print("  FAIL  %s:%s" % (t, line))
            print("        %s instance %s in %s" % (mod, inst, pathlib.Path(dfile).name))
            print("        UNCONNECTED INPUT or bad port: %s" % port)
        total += len(errs)
    perrs, punres = param_main(root, [t for t in targets if 'z486/' not in str(t)])
    for pfile, parent, child, inst, dropped in perrs:
        print("  FAIL  %s" % pfile)
        print("        %s instance %s in %s" % (child, inst, parent))
        print("        PARAMETER DROPPED (declared by both, not in the instance's #()): %s"
              % ", ".join(dropped))
    for parent, child, inst in punres:
        print("  ??    %s instance %s in %s: positional parameter override - NOT CHECKED"
              % (child, inst, parent))
    total += len(perrs)
    print()
    if total:
        print("PORT LIST CHECK: FAIL - %d unconnected input(s)/bad connection(s)/dropped parameter(s)"
              % total)
        return 1
    if not audited:
        print("PORT LIST CHECK: FAIL - every target was skipped, so nothing was audited")
        return 1
    print("PORT LIST CHECK: PASS - no instantiation leaves an input undriven or drops a "
          "same-name parameter (%d file(s))" % audited)
    return 0

if __name__ == '__main__':
    sys.exit(main())
