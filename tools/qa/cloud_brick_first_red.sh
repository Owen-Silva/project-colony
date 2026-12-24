#!/usr/bin/env bash
# Lane brick-first, cloud only: each rule taken out ALONE must turn its test red. Breaks this checkout and puts the file
# back after each case. Judge by "BRICK FIRST RED PROOFS red=N of N, script errors 0" and "whole: N passed, 0 failed".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 - <<'PY'
import subprocess, os, re
H, T, P, B, V = "sim/citizens/host_colony.gd", "ui/contract.gd", "ui/colony_hud.gd", "ui/bldg_crew.gd", "sim/econ/government.gd"
WHOLE = {p: open(p, encoding="utf-8", newline="").read() for p in (H, T, P, B, V)}
def run(name):
    out = subprocess.run([os.environ["G"], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=900, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY="test_brick_first")).stdout.decode("utf-8", "replace")
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out)
    return out
CASES = [
    ("carried", H, "keep += maxi(_state_keep(r), _makers_keep(b, r))", "keep += _state_keep(r)", "test_brick_first_mason_leaves_the_stone"),
    ("sent_home", H, "\t\t\tk = maxi(k, _makers_keep(b, ri))\n", "\t\t\tpass\n", "test_brick_first_mason_leaves_the_stone"),
    ("site_line", H, "var line: int = k + _site_need(0, ri)", "var line: int = k + _site_need(0, ri) if k > 0 or wanted else 0", "test_brick_first_site_at_reserve_zero"),
    ("own_good", H, "return 0 if n <= 0 or _good_short(b) else n", "return n", "test_brick_first_cut_stone_missing_too"),
    ("in_the_kiln", H, "\t\t\t\t\thas[int(row[0])] = int(has.get(int(row[0]), 0)) + int(b.inp[int(row[0])])\n", "\t\t\t\t\thas[int(row[0])] = 0\n", "test_brick_first_mason_leaves_the_stone"),
    ("made_already", H, "\t\t\t\tmiss -= int(b.out[good])\n", "", "test_brick_first_mason_leaves_the_stone"),
    ("may_make", H, "b.kind != kind or not _may_make(b)", "b.kind != kind", "test_brick_first_only_for_a_kiln_that_can_work"),
    ("empty_kiln", H, "return int(b.workers) > 0 or int(held.get(int(b.id), 1)) > 0", "return int(b.workers) > 0", "test_brick_first_only_for_a_kiln_that_can_work"),
    ("stale", H, "\t\t_mk_tick = -1\n", "", "test_brick_first_mason_leaves_the_stone"),
    ("before_charter", H, "\tif cit.chartered:\n\t\t# Lane fs-econ-3", "\tif true:\n\t\t# Lane fs-econ-3", "test_brick_first_before_the_charter"),
    ("words", T, "\treturn \"Leaves the %s", "\treturn \"\" if true else \"Leaves the %s", "test_brick_first_words"),
    ("words_kept_anyway", H, " or (kept > 0 and cit.held(0, r) <= kept)", "", "test_brick_first_words"),
    ("panel_words", P, "if kept != \"\" and Contract.left_for(c, b) != \"\":", "if false:", "test_brick_first_words"),
    ("card_words", B, "(AT_SAVED % _saved if _left == \"\" else _left)", "AT_SAVED % _saved", "test_brick_first_card"),
    ("floor", V, "maxi(int(ps[r]), floor_of[r])", "int(ps[r])", "test_brick_first_floor_at_signing"),
]
CASES = [c for c in CASES if c[2] in WHOLE[c[1]] or c[0] != "floor"]      # the side without the floor has no such line
out = run("whole")
print("whole:", (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
print("\n".join(re.findall(r"^BRICKFIRST .*", out, re.M)))
print("\n".join(re.findall(r"^ *FAIL .*|^  \[.*|.*(?:SCRIPT ERROR|Parse Error).*", out, re.M)[:30]))
red = bad = 0
for name, p, a, b, test in CASES:
    whole = WHOLE[p]
    assert whole.count(a) == 1, (name, whole.count(a))
    open(p, "w", encoding="utf-8", newline="").write(whole.replace(a, b))
    out = run(name)
    open(p, "w", encoding="utf-8", newline="").write(whole)
    err = len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
    ok = re.search(r"^ *FAIL .*:(scene_)?%s( |$)" % test, out, re.M) is not None and err == 0
    red += ok
    bad += err
    said = re.findall(r"\[[^\]]*%s\] (.*)" % test, out)
    print("RED  " if ok else "GREEN (bad)", name, test, "errors", err, "|", (said or [""])[0][:200])
print("BRICK FIRST RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
