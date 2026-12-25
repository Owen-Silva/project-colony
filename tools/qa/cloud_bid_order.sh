#!/usr/bin/env bash
# Lane bid-order, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# repair broken one part at a time ("base" = as it was). Breaks this checkout, puts the file back each time.
# Judge by "BID ORDER quick files=N bad=0" and "BID ORDER RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_bid_order.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-all}" || { echo "BID ORDER BAD parse"; exit 1; }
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
    print("\n".join(re.findall(r"^(?: *FAIL .*|  \[.*|GROW.*|RESCAP.*|SITEQUEUE.*|.*(?:SCRIPT ERROR|Parse Error).*)", out, re.M)[:30]))
    return not (got.endswith(" 0 failed") and not got.startswith("0 ") and errors(out) == 0)
FILES = os.environ.get("FILES") or "test_bid_order,test_site_queue,test_firm_goods,test_firm_gone,test_state_goods,test_econ_l3,test_econ_l4,test_econ_owed,test_econ_market,test_lockstep,test_save_safe,test_savefix,test_save_thread,test_world_backups,test_server_backup,test_small_rules,test_controls_home,test_uifix2,test_levels_b2"
FILES = FILES.split(",")
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, FILES))
print("BID ORDER quick files=%d bad=%d" % (len(FILES), bad))
# The red proof: each part of the repair taken out by itself.
K = "sim/econ/construction.gd"
Q = "test_bid_order"
PRE = "test_bidorder_"
def q(*names): return [PRE + n for n in names]
ERRORS_WANTED = []
OLD = re.search(r"\tfor i in _cb_pid\.size\(\):\n\t\tvar p = _by_pid\.get\(_cb_pid\[i\]\)\n\t\tif p != null and _live\(p\):\n\t\t\t_distress.*?key % PY_SPAN\)\n", open(K, encoding="utf-8").read(), re.S).group(0)
LOOP = "\t\tif p != null and _live(p) and _goods_out(p):\n\t\t\t_distress"
CASES = [
    ("base", K, OLD, "\tfor py in _cb_py:\n\t\t_distress_if_short(e, py)\n\tfor key in _bidders:\n\t\t_distress_if_short(e, key % PY_SPAN)\n", Q, q("one_added_by_the_line", "one_left_with_nothing", "a_site_given_up", "every_slot_of_the_hour")),
    ("no_order", K, "\tids.sort()\n\tfor key in ids:\n\t\tvar p = _by_pid.get(key / PY_SPAN)\n" + LOOP, "\tfor key in ids:\n\t\tvar p = _by_pid.get(key / PY_SPAN)\n" + LOOP, Q, q("one_added_by_the_line")),
    ("with_nothing", K, LOOP, LOOP.replace(" and _goods_out(p)", ""), Q, q("one_left_with_nothing", "every_slot_of_the_hour")),
    ("dead_goods", K, LOOP, LOOP.replace(" and _live(p)", ""), Q, q("a_site_given_up")),
    ("dead_hours", K, OLD.split("\tvar ids")[0], "\tfor py in _cb_py:\n\t\t_distress_if_short(e, py)\n", Q, q("a_site_given_up")),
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
    if name in ERRORS_WANTED:
        print("  (%s: %d script errors, that was the fault)" % (name, err))
        err = 0 if err > 0 else 1
    ok = set(tests) <= set(fell) and err == 0
    red += ok
    errs += err
    print("RED  " if ok else "GREEN (bad)", name, "wanted", tests, "fell", sorted(set(fell)), "errors", err, (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
    print("\n".join(re.findall(r"^(?:  \[.*)", out, re.M)[:8]))
print("BID ORDER RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
