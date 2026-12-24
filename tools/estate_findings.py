#!/usr/bin/env python3
"""Do the tests of lane estate-fix fail without its repairs? Takes one repair out at a time, runs the test file and expects
a FAIL of the test named with it, then puts it back. A test that is red to begin with proves nothing and counts as MISSED.
Run after an import, in a throwaway checkout: python3 tools/estate_findings.py <godot binary>
CLEAN <file> ok|BAD, then one line each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

C, H, K, P, D = "sim/citizens/citizens.gd", "sim/citizens/households.gd", "sim/colony.gd", "sim/citizens/host_colony.gd", "sim/citizens/defs_cit.gd"
T = "test_estate_fix"
U, S = "sim/citizens/housing.gd", "sim/citizens/storage.gd"
OLD = [
    ("1", "goods in the market are out of a raid's reach", K, "\t\tgot = mini(got, int(stock[r]) - int(cit.in_market(r)))", "\t\tpass", T, "test_a_raid_leaves_what_lies_in_the_market"),
    ("2a", "a dead landlord's spare house", U, "\t\t\telse:\n\t\t\t\t_remove(i)\n", "\t\t\telse:\n\t\t\t\tpass\n", T, "test_newcomers_do_not_get_a_dead_landlords_house"),
    ("2b", "a dead tenant's lease", U, "\t\tif tenant[i] == hid:\n\t\t\ttenant[i] = 0\n", "\t\tif tenant[i] == hid:\n", T, "test_newcomers_do_not_get_a_dead_tenants_house"),
    ("2c", "a dead family's home plan", U, "\tvar j := _pfind(hid)\n\tif j >= 0:\n\t\t_premove(j)\n", "", T, "test_newcomers_do_not_get_a_dead_tenants_house"),
    ("2d", "a dead family's storage", C, "\t\thh.stores.on_family_end(self, hid)\n", "\t\tpass\n", T, "test_newcomers_do_not_get_a_dead_familys_storage"),
    ("3", "a dead carrier's load", K, "\t_release(a)\n\t_load_left(a)\n", "\t_release(a)\n", T, "test_a_dead_carriers_load_is_not_lost"),
    ("4a", "an heir takes the plan over", C, "\t\t_plan_over(hid, heir)\n", "\t\tpass\n", T, "test_an_heir_goes_on_with_the_building_plan"),
    ("4b", "a home that is no better is built to sell", U, "(j >= 0 and p_spec[j] == 1) or not better", "j >= 0 and p_spec[j] == 1", T, "test_an_heir_with_a_home_goes_on_with_a_home"),
    ("4c", "an inherited site's goods", C, "\tfor bid in sites:\n", "\tfor bid in PackedInt32Array([hh.plan_site[hid]]):\n", T, "test_an_inherited_sites_goods_do_not_pay_the_debt"),
    ("5a", "a bounty's load in hand", P, "\t\t\ta[\"co\"] = _bounty_heir(co, hid, heir)\n", "\t\t\tpass\n", T, "test_a_bounty_load_is_the_heirs"),
    ("5b", "a bounty's load to come", P, "\t\t\ta.task[\"co\"] = _bounty_heir(int(a.task.co), hid, heir)\n", "\t\t\tpass\n", T, "test_a_bounty_load_is_the_heirs"),
    ("6", "the food reserve at the store", C, "\t\t\tif r == Defs.Res.FOOD:      # lane estate-fix", "\t\t\tif false:      # lane estate-fix", T, "test_the_store_leaves_a_family_its_food"),
    ("9a", "goods in the market pay a dead family's debt", C, "\tif heir > 0 and (_mk_state == 1 or _mk_state == 2):\n", "\tif false:\n", T, "test_a_dead_familys_market_goods_pay_its_debt_first"),
    ("9b", "that debt is in the save", C, "\t\t_mk_debt.append(_ints(row, row.size()))\n", "\t\tpass\n", T, "test_a_dead_familys_market_goods_pay_its_debt_first"),
    ("9c", "that debt is let off by the charter", C, "\tfor row in _mk_debt:\n\t\tv += int(row[1])\n\t_mk_debt = []\n", "", T, "test_the_charter_lets_that_debt_off"),
    ("7", "half-made offers in the hash", C, "\tif _mk_state == 1:                         # lane estate-fix", "\tif false:                         # lane estate-fix", T, "test_the_hash_sees_half_made_offers"),
    ("2e", "an heir lets the house on", U, "\t\t\t\towner[i] = heir\n", "\t\t\t\t_remove(i)\n", T, "test_an_heir_gets_the_rent_of_a_let_house"),
]


def run(test):
    env = dict(os.environ, COLONY_TEST_ONLY=test, COLONY_TEST_LOCK="0")
    r = subprocess.run([sys.argv[1], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], env=env, capture_output=True, text=True, errors="replace", timeout=1500)
    return r.stdout + r.stderr


def red(log, name):
    """the lines that say this test failed"""
    return [l.strip()[:220] for l in log.splitlines() if "FAIL" in l and re.search(name + r"\b", l)]


def said(log, name=""):
    """the checks that failed, in their own words (of test `name`, or of all)"""
    return [l.strip()[:260] for l in log.splitlines() if re.match(r"  \[\S*%s\] " % name, l)]


def summary(log):
    return re.findall(r"\d+ passed, \d+ failed", log)


bad = 0
clean = {}
for test in sorted({o[5] for o in OLD}):
    log = clean[test] = run(test)
    broke = [l.strip()[:220] for l in log.splitlines() if "Parse Error" in l or "SCRIPT ERROR" in l or "Error calling method" in l]
    fails = [l.strip()[:220] for l in log.splitlines() if "FAIL" in l]
    ok = bool(summary(log)) and not broke and " 0 failed" in summary(log)[-1]
    print("CLEAN %s %s: %s %s" % (test, "ok" if ok else "BAD", (summary(log) or ["no summary"])[-1], "; ".join((broke + fails + said(log))[:8])), flush=True)
for n, what, path, now, old, test, name in OLD:
    first = clean[test]
    if red(first, name) or not summary(first) or "Parse Error" in first or not re.search(r"PASS \S*:%s\b" % name, first):
        print("FINDING %s MISSED %s: this test is not green without the change, it proves nothing" % (n, name), flush=True)
        bad += 1
        continue
    src = open(path, encoding="utf-8", newline="").read()
    if src.count(now) != 1:
        print("FINDING %s MISSED: the line to change is there %d times in %s" % (n, src.count(now), path))
        bad += 1
        continue
    open(path, "w", encoding="utf-8", newline="\n").write(src.replace(now, old))
    try:
        log = run(test)
    finally:
        open(path, "w", encoding="utf-8", newline="\n").write(src)
    fails = [l.strip()[:220] for l in log.splitlines() if "FAIL" in l]
    hit = red(log, name)
    ran = summary(log)
    ok = bool(hit) and bool(ran) and "Parse Error" not in log
    bad += not ok
    print("FINDING %s %s %s (%s): %s | %s" % (n, "caught" if ok else "MISSED", name, what, ran[-1] if ran else "no summary", "; ".join((said(log, name) or hit or fails)[:3])), flush=True)
print("FINDINGS %s %d of %d caught" % ("BAD" if bad else "OK", len(OLD) - bad, len(OLD)))
sys.exit(1 if bad else 0)
