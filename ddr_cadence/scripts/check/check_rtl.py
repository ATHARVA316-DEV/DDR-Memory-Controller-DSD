#!/usr/bin/env python3
"""
check_rtl.py - lightweight structural checker for the DDRSoC Verilog sources.

It is NOT a simulator or a full parser. It catches the integration mistakes
that most often break a team build before a simulator is even run:
  * unbalanced begin/end, case/endcase, module/endmodule, function, task,
    fork/join, generate blocks (after `include expansion)
  * instantiation of an unknown module
  * named port connections (.port(...)) that do not exist on the module
  * named parameter overrides (#(.P(...))) that do not exist on the module
  * required ports left unconnected in a named-port instance (warning)
  * one variable assigned in more than one always block (multi-driven:
    a simulation race and a synthesis error) - loop counters included
  * a memory array written inside an asynchronous-reset always block
    without being reset there (prevents RAM inference; reset becomes a
    data-path enable). Arrays fully reset in the reset branch are allowed.
Usage: python3 scripts/check_rtl.py [files...]   (default: rtl/**/*.v tb/*.v)
"""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFINES = set()
INC_DIRS = [os.path.join(ROOT, d) for d in ("rtl", "tb")]

KEYWORDS = {"module", "begin", "end", "if", "else", "case", "endcase", "always",
            "assign", "wire", "reg", "input", "output", "inout", "integer",
            "parameter", "localparam", "function", "task", "for", "while",
            "repeat", "forever", "initial", "generate", "endgenerate", "genvar",
            "fork", "join", "default", "posedge", "negedge", "or", "and", "not",
            "endmodule", "endfunction", "endtask", "wait", "disable", "casez",
            "casex", "signed", "real", "time", "defparam"}


def preprocess(text):
    """apply `ifdef/`ifndef/`else/`endif using `define in the text and -D options"""
    defs = set(DEFINES) | set(re.findall(r"^\s*`define\s+(\w+)", text, re.M))
    out, stack = [], []
    for line in text.split("\n"):
        t = line.strip()
        m = re.match(r"`(ifdef|ifndef)\s+(\w+)", t)
        if m:
            on = (m.group(2) in defs) == (m.group(1) == "ifdef")
            stack.append([on, all(x[0] for x in stack)])
            out.append(""); continue
        if t.startswith("`else"):
            stack[-1][0] = not stack[-1][0]; out.append(""); continue
        if t.startswith("`endif"):
            stack.pop(); out.append(""); continue
        live = all(x[0] for x in stack)
        out.append(line if live else "")
    return "\n".join(out)


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text


def strip_strings(text):
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', text)


def expand_includes(text, seen=None):
    seen = seen or set()

    def repl(m):
        name = m.group(1)
        for d in INC_DIRS:
            p = os.path.join(d, name)
            if os.path.exists(p):
                if p in seen:
                    return ""
                seen.add(p)
                return expand_includes(open(p).read(), seen)
        return ""
    return re.sub(r'`include\s+"([^"]+)"', repl, text)


def tokens(text):
    return re.findall(r"`?[A-Za-z_][A-Za-z0-9_$]*|\S", text)


def check_balance(path, text):
    errs = []
    toks = tokens(text)
    pairs = {"begin": "end", "case": "endcase", "casez": "endcase",
             "casex": "endcase", "module": "endmodule", "function": "endfunction",
             "task": "endtask", "fork": "join", "generate": "endgenerate"}
    closers = {v: k for k, v in pairs.items()}
    stack = []
    for t in toks:
        if t in pairs:
            stack.append(t)
        elif t in ("end", "endcase", "endmodule", "endfunction", "endtask",
                   "join", "endgenerate"):
            want = {"end": ("begin",), "endcase": ("case", "casez", "casex"),
                    "endmodule": ("module",), "endfunction": ("function",),
                    "endtask": ("task",), "join": ("fork",),
                    "endgenerate": ("generate",)}[t]
            if not stack or stack[-1] not in want:
                errs.append(f"{path}: unexpected '{t}' (open: {stack[-3:]})")
                return errs
            stack.pop()
    if stack:
        errs.append(f"{path}: unclosed {stack}")
    paren = text.count("(") - text.count(")")
    if paren:
        errs.append(f"{path}: parenthesis imbalance {paren:+d}")
    return errs


def parse_modules(text):
    """return {name: {'ports': set, 'params': set}} for ANSI-style headers"""
    mods = {}
    for m in re.finditer(r"\bmodule\s+(\w+)\s*(#\s*\((.*?)\)\s*)?\((.*?)\)\s*;", text, re.S):
        name, params_txt, ports_txt = m.group(1), m.group(3) or "", m.group(4)
        params = set(re.findall(r"\bparameter\s+(?:\[[^\]]*\]\s*)?(?:integer\s+)?(\w+)", params_txt))
        # parameters declared in a comma list after one 'parameter' keyword
        for chunk in params_txt.split(","):
            mm = re.match(r"\s*(?:parameter\s+)?(?:\[[^\]]*\]\s*)?(\w+)\s*=", chunk)
            if mm:
                params.add(mm.group(1))
        ports = []
        for chunk in re.split(r",", re.sub(r"\[[^\]]*\]", " ", ports_txt)):
            words = re.findall(r"\w+", chunk)
            words = [w for w in words if w not in ("input", "output", "inout", "wire",
                                                   "reg", "signed")]
            if words:
                ports.append(words[-1])
        mods[name] = {"ports": set(ports), "params": params}
    return mods


def find_instances(text, known):
    """yield (module, instance, param_names, port_names, positional) """
    body = text
    for mname in known:
        for m in re.finditer(r"(?<![\w.`])" + re.escape(mname) + r"\s*(#\s*\()?", body):
            start = m.end()
            params = set()
            if m.group(1):
                depth, i = 1, start
                while depth and i < len(body):
                    depth += {"(": 1, ")": -1}.get(body[i], 0)
                    i += 1
                params = set(re.findall(r"\.(\w+)\s*\(", body[start:i - 1]))
                start = i
            mi = re.match(r"\s*(\w+)\s*\(", body[start:])
            if not mi:
                continue
            inst = mi.group(1)
            if inst in KEYWORDS:
                continue
            j = start + mi.end()
            depth, k = 1, j
            while depth and k < len(body):
                depth += {"(": 1, ")": -1}.get(body[k], 0)
                k += 1
            conn = body[j:k - 1]
            ports = set(re.findall(r"(?<![\w])\.(\w+)\s*\(", conn))
            positional = not ports and conn.strip() != ""
            yield mname, inst, params, ports, positional


def always_blocks(body):
    """yield (header, text) for every always block, by begin/end matching"""
    for m in re.finditer(r"\balways\b\s*@\s*(\([^)]*\)|\*)", body):
        rest = body[m.end():]
        mb = re.match(r"\s*begin\b", rest)
        if not mb:                       # single statement: up to the next ';'
            yield m.group(1), rest[:rest.index(";") + 1]
            continue
        depth, k = 0, 0
        for t in re.finditer(r"\b(begin|end|case|casez|casex|endcase|fork|join)\b", rest):
            w = t.group(1)
            if w in ("begin", "case", "casez", "casex", "fork"): depth += 1
            else: depth -= 1
            if depth == 0:
                k = t.end(); break
        yield m.group(1), rest[:k]


def check_drivers(path, text):
    errs = []
    for m in re.finditer(r"\bmodule\s+(\w+)(.*?)\bendmodule\b", text, re.S):
        mod, body = m.group(1), m.group(2)
        arrays = set(re.findall(r"\breg\b[^;]*?(\w+)\s*\[[^\]]*:[^\]]*\]\s*;", body))
        arrays |= set(re.findall(r"(\w+)\s*\[\s*0\s*:\s*[^\]]+\]", body))
        owner = {}
        for idx, (hdr, blk) in enumerate(always_blocks(body)):
            assigned = set(re.findall(r"(?<![\w.])(\w+)\s*(?:\[[^\]]*\]\s*)*<?=(?!=)", blk))
            assigned -= {"if", "for", "while", "case"}
            for v in assigned:
                if v in owner and owner[v] != idx:
                    errs.append(f"{path}: module {mod}: '{v}' assigned in more than one always block")
                owner.setdefault(v, idx)
            if "negedge" in hdr or "posedge rst" in hdr:
                mr = re.search(r"if\s*\(\s*!\s*\w*rst\w*\s*\)\s*begin\b", blk)
                rst_branch = ""
                if mr:                                   # text of the reset branch
                    d, q = 1, mr.end()
                    for t in re.finditer(r"\b(begin|end)\b", blk[mr.end():]):
                        d += 1 if t.group(1) == "begin" else -1
                        if d == 0:
                            rst_branch = blk[mr.end():mr.end() + t.start()]; break
                for a in arrays:
                    is_reset = re.search(r"(?<![\w.])" + re.escape(a) + r"\s*\[", rst_branch)
                    if is_reset:
                        continue                         # fully reset register array: fine
                    if re.search(r"(?<![\w.])" + re.escape(a) + r"\s*\[[^\]]*\]\s*(\[[^\]]*\]\s*)?<=", blk):
                        errs.append(f"{path}: module {mod}: memory '{a}' written inside an async-reset always block")
    return sorted(set(errs))


def main(argv):
    for a in argv[1:]:
        if a.startswith("-D"): DEFINES.add(a[2:])
    argv = [argv[0]] + [a for a in argv[1:] if not a.startswith("-D")]
    files = [os.path.abspath(a) for a in argv[1:]] or sorted(
        glob.glob(os.path.join(ROOT, "rtl/**/*.v"), recursive=True) + glob.glob(os.path.join(ROOT, "tb/*.v")))
    errors, warnings = [], []
    modules = {}
    texts = {}
    for f in files:
        raw = open(f).read()
        txt = strip_strings(strip_comments(preprocess(expand_includes(raw))))
        texts[f] = txt
        errors += check_balance(os.path.relpath(f, ROOT), txt)
        if "/rtl/" in f or f.endswith("_all.v"):
            errors += check_drivers(os.path.relpath(f, ROOT), txt)
        for name, info in parse_modules(txt).items():
            if name in modules:
                errors.append(f"{os.path.relpath(f, ROOT)}: module {name} defined twice")
            modules[name] = info
    for f, txt in texts.items():
        rel = os.path.relpath(f, ROOT)
        for mname, inst, params, ports, positional in find_instances(txt, modules):
            info = modules[mname]
            for p in params - info["params"]:
                errors.append(f"{rel}: {mname} {inst}: unknown parameter .{p}")
            for p in ports - info["ports"]:
                errors.append(f"{rel}: {mname} {inst}: unknown port .{p}")
            if positional:
                warnings.append(f"{rel}: {mname} {inst}: positional port list")
            elif ports:
                missing = info["ports"] - ports
                if missing:
                    warnings.append(f"{rel}: {mname} {inst}: unconnected ports {sorted(missing)}")
    print(f"check_rtl: {len(files)} files, {len(modules)} modules")
    for w in warnings:
        print("  warning:", w)
    for e in errors:
        print("  ERROR:", e)
    print("check_rtl:", "PASS" if not errors else f"FAIL ({len(errors)} errors)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
