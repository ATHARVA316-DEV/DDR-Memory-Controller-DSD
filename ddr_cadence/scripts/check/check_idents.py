#!/usr/bin/env python3
"""check_idents.py - flags identifiers used inside a module but never declared
(typos, missing wires). Heuristic: understands ANSI ports, wire/reg/integer/
genvar/parameter/localparam declarations, functions, tasks, named blocks and
hierarchical references (a.b). Usage: python3 scripts/check_idents.py"""
import glob, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_rtl
from check_rtl import strip_comments, strip_strings, expand_includes, preprocess, ROOT

VKW = set("""module endmodule input output inout wire reg integer real time genvar
parameter localparam assign always initial begin end if else case casez casex endcase
default for while repeat forever posedge negedge or and not function endfunction task
endtask generate endgenerate fork join wait disable signed unsigned defparam""".split())


def check(path):
    raw = expand_includes(open(path).read())
    txt = strip_strings(strip_comments(preprocess(raw)))
    errs = []
    for m in re.finditer(r"\bmodule\s+(\w+)(.*?)\bendmodule\b", txt, re.S):
        name, body = m.group(1), m.group(2)
        body_nomac = re.sub(r"`(?:define|ifdef|ifndef|undef)\s+\w+[^\n]*", " ", body)
        body_nomac = re.sub(r"`\w+(?:\([^)]*\))?", " ", body_nomac)
        body_nomac = re.sub(r"\b\d+'[sS]?[bBoOdDhH][0-9a-fA-F_xXzZ?]+", " ", body_nomac)
        body_nomac = re.sub(r"\$\w+", " ", body_nomac)
        decl = {name}                      # a module may name its own scope ($dumpvars)
        # declarations: keyword [range] name, name2 ...
        for d in re.finditer(r"\b(?:input|output|inout|wire|reg|integer|genvar|real|time|parameter|localparam)\b", body_nomac):
            # take the text up to ';' (statement) or to the next port keyword in a header
            rest = body_nomac[d.end():]
            stop = len(rest)
            mm = re.search(r";|\b(?:input|output|inout)\b", rest)
            if mm: stop = mm.start()
            seg = re.sub(r"\[[^\]]*\]", " ", rest[:stop])
            depth, cur, parts = 0, "", []
            for ch in seg:                       # split on top-level commas
                if ch in "({": depth += 1
                if ch in ")}": depth -= 1
                if ch == "," and depth == 0: parts.append(cur); cur = ""
                else: cur += ch
            parts.append(cur)
            for part in parts:
                part = part.split("=")[0]
                ws = re.findall(r"[A-Za-z_]\w*", part)
                ws = [w for w in ws if w not in VKW]
                if ws: decl.add(ws[-1])
        # ANSI header port/param lists handled above via keywords; also comma-continued ports
        hdr = body_nomac.split(";", 1)[0]
        for w in re.findall(r"[A-Za-z_]\w*", re.sub(r"\[[^\]]*\]", " ", hdr)):
            decl.add(w)
        for d in re.finditer(r"\b(?:function|task)\s+(?:\[[^\]]*\]\s*)?(?:integer\s+)?(\w+)", body_nomac):
            decl.add(d.group(1))
        for d in re.finditer(r"\bbegin\s*:\s*(\w+)", body_nomac):
            decl.add(d.group(1))
        # instance names: Mod #(...) inst (   or Mod inst (
        for d in re.finditer(r"\b(\w+)\s*(?:#\s*\((?:[^()]|\([^()]*\))*\)\s*)?(\w+)\s*\(", body_nomac):
            if d.group(1) not in VKW:
                decl.add(d.group(2)); decl.add(d.group(1))
        # uses
        used = set()
        clean = re.sub(r"\.(\w+)\s*\(", "(", body_nomac)          # named port connections
        clean = re.sub(r"\b\w+(\.\w+)+", " ", clean)                # hierarchical refs
        clean = re.sub(r"\b\d+(\.\d+)?\b", " ", clean)
        for w in re.findall(r"\b[A-Za-z_]\w*\b", clean):
            if w not in VKW and w not in decl:
                used.add(w)
        for u in sorted(used):
            errs.append(f"{os.path.relpath(path, ROOT)}: module {name}: '{u}' used but not declared")
    return errs

for a in sys.argv[1:]:
    if a.startswith("-D"): check_rtl.DEFINES.add(a[2:])
args = [a for a in sys.argv[1:] if not a.startswith("-D")]
files = [os.path.abspath(a) for a in args] or sorted(glob.glob(os.path.join(ROOT, "rtl/**/*.v"), recursive=True) + glob.glob(os.path.join(ROOT, "tb/*.v")))
allerr = []
for f in files:
    allerr += check(f)
for e in allerr: print("  ?", e)
print("check_idents:", "PASS" if not allerr else f"{len(allerr)} findings (review; heuristic)")
