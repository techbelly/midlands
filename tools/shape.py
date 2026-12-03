#!/usr/bin/env python3
# The shape of the Elm, measured the same way every time, for RUBRIC.md's
# hard criteria: for each area, its longest function, its deepest
# indentation, and how many functions take more than five parameters.
#
#   python3 tools/shape.py            every area, one line each
#   python3 tools/shape.py middle     one area, with its ten longest functions
import glob, re, sys

AREAS = {
    'front': ['umgeni/src/Nile/*.elm', 'mooi/src/*.elm', 'mooi/src/Mooi/*.elm'],
    'middle': ['umgeni/src/Umgeni/' + f for f in ['Elaborate*.elm', 'Elaborate/*.elm', 'Meaning.elm', 'Staged.elm', 'Substitute*.elm', 'Substitute/*.elm', 'Shape.elm', 'Data.elm', 'Results.elm', 'Ir.elm', 'Ir/*.elm', 'Concrete.elm', 'Dual.elm', 'Run.elm']],
    'back': ['umgeni/src/Umgeni/Pass/*.elm', 'umgeni/src/Umgeni/Js*.elm', 'umgeni/src/Umgeni/Js/*.elm', 'umgeni/src/Umgeni/CLike.elm', 'umgeni/src/Umgeni/CLike/*.elm', 'umgeni/src/Umgeni/Scalar.elm', 'umgeni/src/Umgeni/Lists.elm', 'umgeni/src/Umgeni/Wasm.elm', 'umgeni/src/Umgeni/Wasm/*.elm', 'umgeni/src/Umgeni/Gpu/*.elm', 'umgeni/src/Umgeni/Compile.elm', 'umgeni/src/Main.elm'],
    'figures': ['site/src/Figure/*.elm', 'site/src/Page/*.elm'],
}
HEAD = re.compile(r'^([a-z][A-Za-z0-9_]*)((?: [^=:]+?)?) =\s*$|^([a-z][A-Za-z0-9_]*)((?: [^=:]+?)?) = ')

def functions(path):
    """Each top-level definition: its name, how many parameters, how many lines, how deep it indents."""
    out, name, params, start, depth, in_comment = [], None, 0, 0, 0, 0
    lines = open(path, encoding='utf8').read().split('\n')
    def close(end):
        if name:
            body = [l for l in lines[start:end] if l.strip()]
            out.append((len(body), name, params, depth, path))
    for i, line in enumerate(lines):
        in_comment += line.count('{-') - line.count('-}')
        if in_comment > 0 or line.startswith(('--', 'import ', 'module ', 'port ', 'type ', '    ', ' ')) or not line.strip():
            if name and line.strip() and in_comment <= 0 and not line.lstrip().startswith('--'):
                depth = max(depth, (len(line) - len(line.lstrip())) // 4)
            continue
        m = HEAD.match(line)
        if m and ':' not in line.split('=')[0]:
            close(i)
            name = m.group(1) or m.group(3)
            params = len(((m.group(2) or m.group(4) or '')).split())
            start, depth = i, 0
        elif re.match(r'^[a-z][A-Za-z0-9_]* :', line) or line.startswith(('{-', '-}')):
            close(i)
            name = None
    close(len(lines))
    return out

def area(name):
    return [f for pattern in AREAS[name] for path in sorted(glob.glob(pattern)) for f in functions(path)]

wanted = sys.argv[1:] or list(AREAS)
for name in wanted:
    fs = sorted(area(name), reverse=True)
    lines = sum(f[0] for f in fs)
    longest = fs[0]
    print(f"{name:8} {len(fs):4} functions, {lines:5} lines in them; longest {longest[0]} ({longest[1]}); "
          f"over 40 lines: {sum(1 for f in fs if f[0] > 40)}; deepest indent {max(f[3] for f in fs)}; "
          f"more than 5 parameters: {sum(1 for f in fs if f[2] > 5)}")
    if len(sys.argv) > 1:
        for n, fn, params, depth, path in fs[:10]:
            print(f"    {n:4} lines, {params} parameters, indent {depth}: {fn}  ({path})")
