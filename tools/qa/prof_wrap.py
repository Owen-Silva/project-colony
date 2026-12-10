#!/usr/bin/env python3
"""Lane cit-idle-perf (2026-12-10): wrap GDScript functions with usec timers, for throwaway cloud checkouts only.

Usage: python3 tools/qa/prof_wrap.py <min_body_lines> <file.gd> [<file.gd> ...]

Every top-level `func NAME(args) [-> T]:` / `static func ...` with a one-line signature and a body of at least
min_body_lines lines is renamed NAME__pw and a wrapper with the original signature is appended: it times the call
(Time.get_ticks_usec) and adds it to tools/qa/profd.gd under "<file stem>.<NAME>" (inclusive time, call count).
Never commit a wrapped sim file: the cloud script wraps copies inside its own worktrees.
"""
import re
import sys

SIG = re.compile(r"^(static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\((.*)\)\s*(->\s*([A-Za-z0-9_\[\]., ]+))?\s*:\s*(#.*)?$")
SKIP = {"_init", "_ready", "_process", "_physics_process", "_notification", "_to_string", "_get", "_set",
        "_get_property_list", "_initialize", "_finalize"}


def split_args(s):
    out, depth, cur = [], 0, ""
    for ch in s:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return out


def wrap(path, min_body):
    stem = path.replace("\\", "/").split("/")[-1].replace(".gd", "")
    lines = open(path, encoding="utf-8").read().split("\n")
    n = len(lines)
    wrappers = []
    count = 0
    for i in range(n):
        m = SIG.match(lines[i])
        if not m:
            continue
        static, name, args, _, ret = m.group(1), m.group(2), m.group(3), m.group(4), m.group(5)
        if name in SKIP or "..." in args:
            continue
        j = i + 1
        body = 0
        while j < n:
            ln = lines[j]
            if ln.strip() == "" or ln.lstrip().startswith("#"):
                j += 1
                continue
            if not ln.startswith(("\t", " ")):
                break
            body += 1
            j += 1
        if body < min_body:
            continue
        names = []
        for a in split_args(args):
            a = a.strip()
            nm = re.split(r"[:=]", a, 1)[0].strip()
            names.append(nm)
        lines[i] = lines[i].replace("func " + name + "(", "func " + name + "__pw(", 1)
        call = "%s__pw(%s)" % (name, ", ".join(names))
        hdr = "%sfunc %s(%s)%s:" % ("static " if static else "", name, args, (" -> " + ret.strip()) if ret else "")
        key = "%s.%s" % (stem, name)
        w = [hdr, "\tvar _pw_t := Time.get_ticks_usec()"]
        returns_value = any(re.match(r"^\s*return\s+\S", ln) for ln in lines[i + 1:j])
        if (ret and ret.strip() == "void") or (not ret and not returns_value):
            w += ["\t" + call, "\t_PWD.add(&\"%s\", Time.get_ticks_usec() - _pw_t)" % key]
        else:
            w += ["\tvar _pw_r = " + call, "\t_PWD.add(&\"%s\", Time.get_ticks_usec() - _pw_t)" % key, "\treturn _pw_r"]
        wrappers.append("\n".join(w))
        count += 1
    lines.append("")
    lines.append("const _PWD = preload(\"res://tools/qa/profd.gd\")")
    for w in wrappers:
        lines.append("")
        lines.append(w)
    lines.append("")
    open(path, "w", encoding="utf-8").write("\n".join(lines))
    print("prof_wrap %s: %d functions wrapped" % (path, count))


if __name__ == "__main__":
    mb = int(sys.argv[1])
    for p in sys.argv[2:]:
        wrap(p, mb)
