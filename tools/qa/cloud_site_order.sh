#!/usr/bin/env bash
# Lane site-order, cloud only: parse check, the quick round (each test file in its own process), then the red proof: the
# repair broken one part at a time ("base" = as it was). Breaks this checkout, puts the file back each time.
# Judge by "SITE ORDER quick files=N bad=0" and "SITE ORDER RED PROOFS red=N of N, script errors 0".
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "keep_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_site_order.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/keep_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${BASE:-eaacf400712481b00dcf7825e3584a00ea5244cf}" || { echo "SITE ORDER BAD parse"; exit 1; }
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
FILES = os.environ.get("FILES") or "test_site_oldest,test_site_finish,test_site_crew,test_small7_age,test_small7_firms,test_cit_births_fix,test_firm_gone,test_firm_goods,test_econ_l5,test_econ_levels,test_site_queue,test_levels_b2,test_levels,test_home_planks,test_reserve_cap,test_cit_home_growth,test_brick_first,test_bricks,test_fs_econ,test_fs_fix_econ,test_econ_l4,test_econ_l4_contracts,test_econ_market,test_econ_owed,test_econ_l7,test_panel1222,test_econ_ui,test_uifix_screens,test_econ_l3,test_firm_grow,test_charter_grace,test_net_growth"
FILES = FILES.split(",")
ALONE = [f for f in FILES if re.search(r"^\d+ %s\.gd alone" % f, open("tests/shard_times.txt").read(), re.M)]   # (they check a time budget)
with ThreadPoolExecutor(4) as pool:
    bad = sum(pool.map(quick, [f for f in FILES if f not in ALONE]))
bad += sum([quick(f) for f in ALONE])
print("SITE ORDER quick files=%d bad=%d" % (len(FILES), bad))
# The red proof: each part of the repair taken out by itself.
K, F = "sim/econ/construction.gd", "sim/econ/firms.gd"
H, AGE, HIRE = "sim/citizens/host_colony.gd", "test_small7_age", "test_small7_firms"
Q = "test_site_crew"
PRE = "test_sitecrew_"
def q(*names): return [PRE + n for n in names]
B, FIN = "sim/econ/bank.gd", "test_site_finish"
def fin(*names): return ["test_sitefin_" + n for n in names]
OLD = "test_site_oldest"
def old1(*names): return ["test_siteold_" + n for n in names]
ERRORS_WANTED = []
CASES = [
    ("base", F, "if e.construction.waits_for_goods(proj[fid]):", "if false:", Q, q("goes_home", "comes_back", "save_load")),
    ("waits_borrow", F, " or e.construction.waits_for_goods(proj[fid]):", ":", Q, q("waiting_borrows")),
    ("school_age", H, """int(a.get("born", 0)) - (int(c.families.rest_left) if c.families != null else 0)}""", """int(a.get("born", 0))}""", AGE, ["test_small7_school_age_while_away"]),
    ("shed_forgets", H, "\tfor i in _shed_at.get(bid, []):", "\tfor i in []:", HIRE, ["test_small7_same_people_let_go"]),
    ("shed_stale", H, "\t_shed_i = -1\n\t_shed_at.clear()\n", "", HIRE, ["test_small7_same_people_let_go"]),
    ("shed_not_free", H, "\t_fs_from = mini(_fs_from, i)              #", "\t#", HIRE, ["test_small7_same_people_let_go"]),
    ("shed_each_alone", H, "\tif _shed_i < 0:\n", "\t_shed_at.clear()\n\tif true:\n", HIRE, ["test_small7_one_walk_to_let_go"]),
    ("never_back", F, "\telse:\n\t\t_post_crew(e, fid, crew_n[fid], false)", "", Q, q("comes_back", "save_load")),
    ("other_cause", F, "_post_crew(e, fid, 0, false, DE.Cause.SHORTAGE)", "_post_crew(e, fid, 0, false)", Q, q("goes_home")),
    ("at_once", K, "econ().h - int(p.last_h) >= CREW_WAIT_H", "true", Q, q("goes_home", "who_waits")),
    ("never_again", F, "\t\tcrew_n[fid] = back\n", "\t\treturn\n", Q, q("paid_again", "not_before", "paid_again_save_load")),
    ("too_soon", F, "_crew_wages(e, back) * CREW_BACK_D", "_crew_wages(e, back)", Q, q("not_before")),
    ("no_work", K, "return int(p.crew) if int(p.done_mh) < int(p.work_h) * 1000 * maxi(_mat_frac(p), MAT_HEADSTART_BP) / DE.BP else 0", "return int(p.crew)", Q, q("not_before")),
    ("work_left", K, "return int(p.done_mh) >= int(p.work_h) * 1000 * maxi(_mat_frac(p), MAT_HEADSTART_BP) / DE.BP and", "return", Q, q("who_waits")),
    ("goods_there", K, "or not bool(p.approved) or _mat_frac(p) >= DE.BP:", "or not bool(p.approved):", Q, q("who_waits")),
    ("no_permit", K, "or not bool(p.approved) or _mat_frac(p) >= DE.BP:", "or _mat_frac(p) >= DE.BP:", Q, q("who_waits")),
    ("fin_crew_site", F, "\t\t_last_hours(e, fid)\n\t\tvar back", "\t\tvar back", FIN, fin("own_crew", "once", "value", "save_load")),
    ("fin_growing", F, "\tif proj[fid] >= 0:\n\t\t_last_hours(e, fid)\n", "", FIN, fin("growing")),
    ("fin_crew_back", F, "mini(_crew_wages(e, back) * CREW_BACK_D, e.construction.remaining_cost(proj[fid]))", "_crew_wages(e, back) * CREW_BACK_D", FIN, fin("own_crew")),
    ("fin_kept", F, " + e.construction.finish_kept(proj[fid])", "", FIN, fin("kept")),
    ("fin_goods", K, "_mat_frac(p) < DE.BP or econ()", "econ()", FIN, fin("goods_missing")),
    ("fin_idle", K, " or econ().h - int(p.last_h) < CREW_WAIT_H", "", FIN, fin("not_while_working")),
    ("fin_once", K, ' or p.has("fin"):', ":", FIN, fin("once")),
    ("fin_value", B, "mini(project_limit(value), _room(e.ledger))", "_room(e.ledger)", FIN, fin("value")),
    ("fin_shut_out", B, " or _shut_out(e, acct - DE.ACC_FIRM):", ":", FIN, fin("shut_out")),
    ("old_first", K, "-1 if int(p.pid) == oldest else int(fronts[si])", "int(fronts[si])", OLD, old1("goes_first", "one_at_a_time", "every_good", "save_load")),
    ("old_age", K, "if h0 > till or (best", "if (best", OLD, old1("not_a_day_before")),
    ("old_order", K, "h0 > best_h or (h0 == best_h and pid > best)", "false", OLD, old1("same_age", "then_the_next")),
    ("old_order_2", K, "h0 > best_h or (h0 == best_h and pid > best)", "true", OLD, old1("one_at_a_time")),
    ("old_cash", K, "if miss > 0 and int(e.ledger.bal(py)) >= cost:", "if miss > 0:", OLD, old1("without_cash")),
    ("old_done", K, "if miss > 0 and int(e.ledger.bal(py)) >= cost:", "if int(e.ledger.bal(py)) >= cost:", OLD, old1("then_the_next")),
    ("old_permit", K, "if not _live(p) or not bool(p.approved):", "if not _live(p):", OLD, old1("no_permit")),
    ("old_public", K, "\t\tif py != int(p.owner) or py < DE.ACC_FIRM:\n\t\t\tcontinue\n\t\tvar miss", "\t\tvar miss", OLD, old1("public")),
]
if os.environ.get("RED") == "0":
    CASES = []
red = errs = 0
whole = {}
for f in sorted({c[4] for c in CASES}):
    out = run("red_unbroken_" + f, f)
    whole[f] = errors(out) == 0 and (re.findall(r"\d+ passed, \d+ failed", out) or [""])[-1].endswith(" 0 failed")
    print("UNBROKEN", f, "green" if whole[f] else "NOT GREEN: no red below counts")
for name, path, old, broken, only, tests in CASES:
    text = open(path, encoding="utf-8", newline="").read()
    assert text.count(old) == 1, (name, text.count(old))
    open(path, "w", encoding="utf-8", newline="").write(text.replace(old, broken))
    out = run("red_" + name, only)
    open(path, "w", encoding="utf-8", newline="").write(text)
    err = errors(out)
    fell = re.findall(r"^ *FAIL .*:(test_\w+)", out, re.M)
    if name in ERRORS_WANTED:
        print("  (%s: %d script errors, that was the fault)" % (name, err))
        err = 0 if err > 0 else 1
    ok = set(tests) <= set(fell) and err == 0
    ok = ok and whole[only]       # a test that falls without the break as well proves nothing
    red += ok
    errs += err
    print("RED  " if ok else "GREEN (bad)", name, "wanted", tests, "fell", sorted(set(fell)), "errors", err, (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
    print("\n".join(re.findall(r"^(?:  \[.*)", out, re.M)[:8]))
print("SITE ORDER RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), errs))
sys.exit(0 if bad == 0 and red == len(CASES) else 1)
PY
