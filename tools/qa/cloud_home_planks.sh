#!/usr/bin/env bash
# Lane home-planks, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# repair broken one part at a time ("base" = as it was). Breaks this checkout, puts the file back each time.
# Judge by "HOME PLANKS quick files=N bad=0" and "HOME PLANKS RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_home_planks.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-a18500f09}" || { echo "HOME PLANKS BAD parse"; exit 1; }
python3 -u - <<'PY'
import subprocess, os, re, sys
from concurrent.futures import ThreadPoolExecutor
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
    print("\n".join(re.findall(r"^(?: *FAIL .*|  \[.*|GROW.*|RESCAP.*|HOMEPLANKS.*|.*(?:SCRIPT ERROR|Parse Error).*)", out, re.M)[:30]))
    return not (got.endswith(" 0 failed") and not got.startswith("0 ") and errors(out) == 0)
FILES = os.environ.get("FILES") or "test_home_planks,test_reserve_cap,test_cit_home_growth,test_brick_first,test_bricks,test_fs_econ,test_fs_fix_econ,test_econ_l4,test_econ_l4_contracts,test_econ_market,test_econ_owed,test_econ_l7,test_panel1222,test_econ_ui,test_uifix_screens,test_econ_l3,test_firm_grow,test_charter_grace,test_net_growth"
FILES = FILES.split(",")
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, FILES))
print("HOME PLANKS quick files=%d bad=%d" % (len(FILES), bad))
# The red proof: each part of the repair taken out by itself.
G, H = "sim/econ/government.gd", "sim/citizens/host_colony.gd"
NEW, GROW = "test_home_planks", "test_cit_home_growth"
CUT = "mini(int(waits[r]), int(e.gov.office_above(e, c, r)))"
CASES = [
    ("base", H, CUT, "int(waits[r])", NEW, ["test_homepl_claim", "test_homepl_home_grows"]),
    ("no_claim", H, CUT, "0", NEW, ["test_homepl_claim", "test_homepl_home_grows", "test_homepl_no_reserve"]),
    ("all_above", H, CUT, "int(e.gov.office_above(e, c, r))", NEW, ["test_homepl_claim", "test_homepl_no_reserve"]),
    ("office_sells_reserve", G, "return maxi(reserve[r] * div, want)", "return want", NEW, ["test_homepl_office_sells_nothing_under_its_number", "test_homepl_claim"]),
    ("office_sells_works_goods", G, "return maxi(reserve[r] * div, want)", "return reserve[r] * div", NEW, ["test_homepl_claim"]),
]
if os.environ.get("RED") == "0":
    CASES = []
red = errs = 0
for name, path, old, broken, only, tests in CASES:
    whole = open(path, encoding="utf-8", newline="").read()
    assert whole.count(old) == 1, (name, whole.count(old))
    open(path, "w", encoding="utf-8", newline="").write(whole.replace(old, broken))
    out = run("red_" + name, only)
    open(path, "w", encoding="utf-8", newline="").write(whole)
    err = errors(out)
    fell = re.findall(r"^ *FAIL .*:(test_\w+)", out, re.M)
    ok = set(tests) <= set(fell) and err == 0
    red += ok
    errs += err
    print("RED  " if ok else "GREEN (bad)", name, "wanted", tests, "fell", sorted(set(fell)), "errors", err, (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
    print("\n".join(re.findall(r"^(?:  \[.*)", out, re.M)[:8]))
print("HOME PLANKS RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
