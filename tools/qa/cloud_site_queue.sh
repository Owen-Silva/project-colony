#!/usr/bin/env bash
# Lane site-queue, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# repair broken one part at a time ("base" = as it was). Breaks this checkout, puts the file back each time.
# Judge by "SITE QUEUE quick files=N bad=0" and "SITE QUEUE RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_site_queue.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-aa5992c41}" || { echo "SITE QUEUE BAD parse"; exit 1; }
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
FILES = os.environ.get("FILES") or "test_site_queue,test_levels_b2,test_levels,test_home_planks,test_reserve_cap,test_cit_home_growth,test_brick_first,test_bricks,test_fs_econ,test_fs_fix_econ,test_econ_l4,test_econ_l4_contracts,test_econ_market,test_econ_owed,test_econ_l7,test_panel1222,test_econ_ui,test_uifix_screens,test_econ_l3,test_firm_grow,test_charter_grace,test_net_growth"
FILES = FILES.split(",")
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, FILES))
print("SITE QUEUE quick files=%d bad=%d" % (len(FILES), bad))
# The red proof: each part of the repair taken out by itself.
K, M, I = "sim/econ/construction.gd", "sim/econ/market.gd", "sim/industry.gd"
Q, L = "test_site_queue", "test_levels_b2"
PRE = "test_sitequeue_"
def q(*names): return [PRE + n for n in names]
ERRORS_WANTED = ["plant_think"]   # (the fault itself is a script error)
CASES = [
    ("base", M, "econ().construction.line_up(g, buyers, qty, cats, given)", "[]", Q, q("sawmill_first", "kiln_first_for_bricks", "nearly_done_first", "ties", "others_keep_their_share", "little_cash", "feeds_the_maker", "save_load")),
    ("no_maker_first", K, "fronts[si] = 0 if _makes_for(si, g) else 1", "fronts[si] = 1", Q, q("sawmill_first", "kiln_first_for_bricks", "feeds_the_maker")),
    ("feeder_always", K, "< LINE_FEED_BP:", "< 0:", Q, q("feeds_the_maker")),
    ("no_least_first", K, "for k in 4:", "for k in [0, 2, 3]:", Q, q("nearly_done_first")),
    ("only_who_asks", K, "elif bool(p.approved) and int(mt[1]) > int(mt[2]):", "elif int(mt[3]) > 0:", Q, q("sawmill_first")),
    ("no_cash_cap", K, "x = clampi(int(e.ledger.bal(py)) / pr - w, 0, x)", "pass", Q, q("little_cash")),
    ("cash_twice", K, "/ pr - w, 0, x)", "/ pr, 0, x)", Q, q("little_cash")),
    ("contract_in_line", K, "if int(mt[3]) > 0:\n\t\t\t\t\tother[py] = true", "pass", Q, q("contractor")),
    ("input_in_line", K, "if cats[j] != DE.CAT_CONSTRUCTION:\n\t\t\tother[buyers[j]] = true", "pass", Q, q("own_need_beside_a_site")),
    ("not_told", K, "_bidders.append(int(line[i][3]) * PY_SPAN + py)", "pass", Q, q("sawmill_first")),
    ("wants_more", K, "q.insert(at, 0)", "q.insert(at, int(won[py]))", Q, q("sawmill_first")),
    ("not_rebuilt", K, "if _goods_out(p):\n\t\t\t\tbids.append", "if false:\n\t\t\t\tbids.append", Q, q("save_load")),
    ("plant_think", I, "if not d.has(\"craft\"):   # lane", "if false:   # lane", L, ["test_lvb2_plant_without_fuel_keeps_its_workers"]),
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
print("SITE QUEUE RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
