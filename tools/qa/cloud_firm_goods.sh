#!/usr/bin/env bash
# Lane firm-goods, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# repair broken one part at a time ("base" = as it was). Breaks this checkout, puts the file back each time.
# Judge by "FIRM GOODS quick files=N bad=0" and "FIRM GOODS RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_firm_goods.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-40a62610674dfe7388fadad81fbee89eca5a7100}" || { echo "FIRM GOODS BAD parse"; exit 1; }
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
    print("\n".join(re.findall(r"^(?: *FAIL .*|  \[.*|GROW.*|RESCAP.*|.*(?:SCRIPT ERROR|Parse Error).*)", out, re.M)[:30]))
    return not (got.endswith(" 0 failed") and not got.startswith("0 ") and errors(out) == 0)
FILES = os.environ.get("FILES") or "test_firm_gone,test_firm_goods,test_site_queue,test_econ_l5,test_econ_levels,test_state_firm,test_savefix,test_levels_b2,test_levels,test_home_planks,test_reserve_cap,test_cit_home_growth,test_brick_first,test_bricks,test_fs_econ,test_fs_fix_econ,test_econ_l4,test_econ_l4_contracts,test_econ_market,test_econ_owed,test_econ_l7,test_panel1222,test_econ_ui,test_uifix_screens,test_econ_l3,test_firm_grow,test_charter_grace,test_net_growth"
FILES = FILES.split(",")
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, FILES))
print("FIRM GOODS quick files=%d bad=%d" % (len(FILES), bad))
# The red proof: each part of the repair taken out by itself.
K = "sim/econ/construction.gd"
PUT, BOOK = "m._fill(py, g, x)", "capex -= x * pr"
Q = "test_firm_goods"
def q(*names): return ["test_firmgoods_" + n for n in names]
F, W = "sim/econ/firms.gd", "test_firm_gone"
def w(*names): return ["test_firmgone_" + n for n in names]
CASES = [
    ("base", K, "\t\t\tif x > 0:", "\t\t\tif false:", Q, q("work_beside_a_site", "line_beside_bought_goods", "short_hour", "builder_with_own_site", "the_town_too", "real_hours")),
    ("lost", K, PUT, "pass", Q, q("work_beside_a_site", "line_beside_bought_goods", "short_hour", "builder_with_own_site", "the_town_too", "real_hours")),
    ("twice", K, PUT, "m._fill(py, g, 2 * x)", Q, q("work_beside_a_site", "line_beside_bought_goods", "short_hour", "builder_with_own_site", "the_town_too", "real_hours")),
    ("all_is_building", K, BOOK, "pass", Q, q("work_beside_a_site", "builder_with_own_site")),
    ("A_contract", F, "\te.contracts.firm_gone(fid)\n", "", W, w("contract_fails_at_once", "replacement_pays_nothing")),
    ("A_bids", F, "\tm.drop_bids(acct)\n", "", W, w("contract_fails_at_once", "open_bids_with_money")),
    ("A_payee", "sim/econ/contracts.gd", "e.gov.pay_bill(_payee(e, it), x,", "e.gov.pay_bill(DE.ACC_FIRM + int(it.fid), x,", W, w("late_pay")),
    ("B_lost", F, "\t\t\tm.supply_add(acct, g, x)\n", "\t\t\tpass\n", W, w("goods_sold_before_it_closes", "goods_sold_after_it_closed", "inputs_and_open_bids")),
    ("B_number", F, "\tm.hand_over(acct, owner_pool[fid])", "\tpass", W, w("goods_sold_after_it_closed")),
    ("B_made", "sim/econ/market.gd", "\t\tadded_d[g] -= x\n", "", W, w("goods_sold_after_it_closed")),
    ("C_band", "sim/econ/government.gd", "/ div if _past_band(stock, tgt) else 0", "/ div if stock > tgt else 0", "test_home_planks", ["test_homepl_claim", "test_homepl_band", "test_homepl_home_grows"]),
    ("E_turn", K, "if late >= 0 and late % DE.HOURS_PER_DAY == 0:", "if late >= 0:", W, w("stall_turn", "stall_same_after_load")),
    ("F_offer", "sim/econ/contracts.gd", "it.bids = it.bids.filter(func(b): return int(b.fid) != fid)", "pass", W, w("offer_ends")),
    ("G_look", "sim/econ/contracts.gd", "\t\t\tif int(it.kind) == 1:\n\t\t\t\t_look(e, it)\n", "", W, w("finished_job_is_paid", "work_since_the_last_look")),
    ("G_full", "sim/econ/contracts.gd", "\t\t\tif not full:\n", "\t\t\tif true:\n", W, w("finished_job_is_paid")),
    ("H_state", F, "\tm.hand_over(acct, DE.ACC_GOV, gov_bp[fid])", "\tpass", W, w("state_goods")),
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
print("FIRM GOODS RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
