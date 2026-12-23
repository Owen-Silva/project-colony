#!/usr/bin/env python3
"""Are two save files the same world? python3 save_same.py <a.json> <b.json>   (or --selftest)
Every key is compared but the top one "saved_at": SaveSystem.to_json writes the clock there, so two saves made in
different seconds are never the same bytes. Prints the first differing paths; exit 0 = same."""
import json
import sys


def diff(a, b, path, out):
    if len(out) >= 12:
        return
    if isinstance(a, dict) and isinstance(b, dict):
        for k in list(a) + [k for k in b if k not in a]:
            if k not in a or k not in b:
                out.append("%s/%s only in %s" % (path, k, "a" if k in a else "b"))
            else:
                diff(a[k], b[k], "%s/%s" % (path, k), out)
    elif isinstance(a, list) and isinstance(b, list) and len(a) == len(b):
        for i in range(len(a)):
            diff(a[i], b[i], "%s[%d]" % (path, i), out)
    elif type(a) is not type(b) or a != b:
        out.append("%s %s | %s" % (path, str(a)[:60], str(b)[:60]))


def check(a, b):
    out = []
    diff({k: v for k, v in a.items() if k != "saved_at"}, {k: v for k, v in b.items() if k != "saved_at"}, "", out)
    if not out and [k for k in a] != [k for k in b]:
        out.append("top keys in another order")
    return out


def selftest():
    w = {"saved_at": 1, "info": {"d": 2}, "sim": {"tick": 5, "b": [{"id": 1}, {"id": 2}]}}
    same = json.loads(json.dumps(w))
    same["saved_at"] = 99
    assert check(w, same) == []
    for change in (lambda s: s["sim"].update(tick=6), lambda s: s["sim"]["b"].pop(), lambda s: s["sim"]["b"][1].update(id=3),
                   lambda s: s["info"].update(saved_at=1), lambda s: s.pop("info"), lambda s: s["sim"].update(tick=5.0)):
        o = json.loads(json.dumps(same))
        change(o)
        assert check(w, o), "a difference was not seen"
    print("SAVE_SAME selftest OK")


if sys.argv[1:] == ["--selftest"]:
    selftest()
    sys.exit(0)
a, b = (json.load(open(p, encoding="utf-8")) for p in sys.argv[1:3])
bad = check(a, b)
print("same but for the clock (saved_at %s | %s)" % (a.get("saved_at"), b.get("saved_at")) if not bad else "DIFFERS: " + "; ".join(bad))
sys.exit(1 if bad else 0)
