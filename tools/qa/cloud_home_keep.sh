#!/usr/bin/env bash
# Lane home-keep, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# rule broken three ways, "base" = the whole reserve counts. The rule moved into Government.reserve_kept with lane
# reserve-cap (it was a line of cit_growth_offer). Breaks this checkout, puts the file back.
# Judge by "HOME KEEP quick files=N bad=0" and "HOME KEEP RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_home_keep.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-bd015683bab7c3ec5d2c61e90768fa4a5e6cea68}" || { echo "HOME KEEP BAD parse"; exit 1; }
python3 -u - <<'PY'
import subprocess, os, re, sys
from concurrent.futures import ThreadPoolExecutor
P = "sim/econ/government.gd"
WHOLE = open(P, encoding="utf-8", newline="").read()
def run(name, only):
    home = os.environ["OUT"] + "/home_" + name
    os.makedirs(home, exist_ok=True)
    try:
        out = subprocess.run([os.environ["G"], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            timeout=1200, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY=only, XDG_DATA_HOME=home)).stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", "replace") + "\nTIMEOUT"
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out)
    return out
def errors(out):
    return len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
def quick(f):
    out = run(f, f)
    got = (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1]
    print("QUICK", f, got, "errors", errors(out))
    print("\n".join(re.findall(r"^(?: *FAIL .*|  \[.*|GROW.*|.*(?:SCRIPT ERROR|Parse Error).*)", out, re.M)[:30]))
    return not (got.endswith(" 0 failed") and not got.startswith("0 ") and errors(out) == 0)
FILES = ["test_cit_home_growth", "test_brick_first", "test_bricks", "test_fs_econ", "test_fs_fix_econ", "test_econ_l4"]
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, FILES))
bad += quick("test_cit_births_fix")          # it times a step: nothing may run beside it
FILES.append("test_cit_births_fix")
print("HOME KEEP quick files=%d bad=%d" % (len(FILES), bad))
RULE = "return mini(n, int(hst.econ_build_floor(r))) if _is_bres(r) else n"
FULL, FLOOR = "test_grow_real_town_signed_full", "test_grow_real_floor"
CASES = [("base", "return n", [FULL, FLOOR]), ("no_reserve", "return int(hst.econ_build_floor(r)) if _is_bres(r) else n", [FLOOR]),
    ("no_floor", "return 0 if _is_bres(r) else n", [FLOOR])]
assert WHOLE.count(RULE) == 1, WHOLE.count(RULE)
red = errs = 0
for name, rule, tests in CASES:
    open(P, "w", encoding="utf-8", newline="").write(WHOLE.replace(RULE, rule))
    out = run("red_" + name, "test_cit_home_growth")
    open(P, "w", encoding="utf-8", newline="").write(WHOLE)
    err = errors(out)
    fell = re.findall(r"^ *FAIL .*:(test_\w+)", out, re.M)
    ok = set(tests) <= set(fell) and err == 0
    red += ok
    errs += err
    print("RED  " if ok else "GREEN (bad)", name, "wanted", tests, "fell", fell, "errors", err, (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
    print("\n".join(re.findall(r"^(?:  \[.*|GROW.*)", out, re.M)[:14]))
print("HOME KEEP RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
