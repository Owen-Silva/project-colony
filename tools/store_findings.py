#!/usr/bin/env python3
"""Do the tests of lane store-fix fail without its repairs? Takes one repair out at a time, runs the test file and expects
a FAIL of the test named with it, then puts it back. A test that is red to begin with proves nothing and counts as MISSED.
Run after an import, in a throwaway checkout: python3 tools/store_findings.py <godot binary>
CLEAN <file> ok|BAD, then one line each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

C, H, K, P, D = "sim/citizens/citizens.gd", "sim/citizens/households.gd", "sim/colony.gd", "sim/citizens/host_colony.gd", "sim/citizens/defs_cit.gd"
T = "test_store_fix"
OLD = [
    ("1a", "a dead family's number waits for the market", H, "if alive[h] == 0 and not _in_market(h):", "if alive[h] == 0:", T, "test_newcomers_do_not_get_a_dead_familys_goods"),
    ("1b", "it waits after a load too", C, "\thh.market_ids = _mk_ids.duplicate() if _mk_state != 0 else PackedInt32Array()\n", "", T, "test_newcomers_do_not_get_a_dead_familys_goods"),
    ("1c", "with the market over it is free", C, "\t_mk_to = PackedInt32Array()\n\thh.market_ids = PackedInt32Array()\n\t_short", "\t_mk_to = PackedInt32Array()\n\t_short", T, "test_newcomers_do_not_get_a_dead_familys_goods"),
    ("1d", "whose goods they are is in the hash", C, "\t\tout.append([\"mk\", Array(_mk_ids), Array(_mk_to)])\n", "\t\tpass\n", T, "test_whose_goods_lie_in_the_market_is_in_the_hash"),
    ("2a", "a public site out of reach keeps its goods", P, "\t\t\t\tif rem > 0 and far:\n\t\t\t\t\t_need_far[q] = int(_need_far.get(q, 0)) + rem\n", "\t\t\t\tif rem > 0 and far:\n\t\t\t\t\tpass\n", T, "test_the_store_keeps_goods_for_a_public_site_out_of_reach"),
    ("2b", "a level up out of reach too", P, "\t\t\t\t\t_need_far[q] = int(_need_far.get(q, 0)) + left\n", "\t\t\t\t\tpass\n", T, "test_the_store_keeps_goods_for_a_public_site_out_of_reach"),
    ("3a", "a load not yet picked up is not on the way", P, "\t\tn -= _still_held(_agent(aid), bid, r)\n", "\t\tpass\n", T, "test_a_picked_out_load_counts_once"),
    ("3b", "nor one an ordered builder goes for", P, "\t\t\t\t\tn -= _still_held(w, bid, r)\n", "\t\t\t\t\tpass\n", T, "test_a_picked_out_load_counts_once"),
    ("4a", "the goods go back to the family", K, "deposit(r, b.delivered[r], back)", "deposit(r, b.delivered[r])", T, "test_a_cancelled_site_gives_the_family_its_goods_back"),
    ("4b", "what does not fit pays the debt", K, "\t\t\tcit.site_lost(own, r, b.delivered[r] - put)\n", "\t\t\tpass\n", T, "test_a_cancelled_site_gives_the_family_its_goods_back"),
    ("5", "a family does not pay with what its site needs", C, "\t\t\t\tpurse[r] = clampi(held(hid, r) - keep, 0, purse[r])\n", "\t\t\t\tpass\n", T, "test_a_family_never_buys_its_own_offer_back"),
    ("6a", "a load in hand goes to the heir", P, "\t\t\ta[\"co\"] = heir\n", "\t\t\tpass\n", T, "test_a_load_on_its_way_home_goes_to_the_new_family"),
    ("6b", "an errand too", P, "\t\t\ta.task[\"co\"] = heir\n", "\t\t\tpass\n", T, "test_a_load_on_its_way_home_goes_to_the_new_family"),
    ("9a", "goods in the market go to the heir", C, "\t_mk_heir(hid, heir)            #", "\t#", T, "test_goods_in_the_market_go_to_the_new_family"),
    ("9b", "and on to the heir's heir", C, "\t\t\t_mk_to[j + 1] = heir\n", "\t\t\tpass\n", T, "test_goods_in_the_market_go_to_the_new_family"),
    ("9c", "through a save", C, "_mk_to = PackedInt32Array(_ints(mt, mt.size()))", "_mk_to = PackedInt32Array()", T, "test_goods_in_the_market_go_to_the_new_family"),
    ("9d", "the heir is in the hash", C, "Array(_mk_ids), Array(_mk_to)])", "Array(_mk_ids)])", T, "test_the_heir_of_market_goods_is_in_the_hash"),
    ("9e", "the charter pays the heir", K, "cz._mk_owner(int(cz._mk_ids[i]))", "int(cz._mk_ids[i])", T, "test_the_charter_counts_market_goods_as_the_heirs"),
    ("7a", "buyers are shared out over ticks", C, "\t\tif left <= 0:              # the other buyers: next tick\n", "\t\tif false:\n", T, "test_the_stores_sale_is_spread_over_ticks"),
    ("7b", "loans too", C, "\t\tif left <= 0:              # the other loans: next tick\n", "\t\tif false:\n", T, "test_the_stores_sale_is_spread_over_ticks"),
    ("7c", "who asked for credit is in the save", C, "PackedInt32Array(_ints(sl[4], sl[4].size()))", "PackedInt32Array()", T, "test_the_stores_sale_is_spread_over_ticks"),
    ("7d", "the running sale is in the hash", C, "\t\tout.append([\"sale\", _sale_save()[\"mk_sale\"]])\n", "\t\tpass\n", T, "test_the_running_sale_is_in_the_hash_and_the_save"),
    ("7e", "a family pays with what it still has", C, "\t\t\tpurse[r] = mini(purse[r], held(hid, r))      # it may have used some since\n", "", T, "test_a_family_pays_only_with_what_it_still_has"),
    ("7f", "the spare is looked at again", C, "\t\t\t\tspare[r] = mini(spare[r], now[r])\n", "\t\t\t\tpass\n", T, "test_the_store_keeps_its_floor_between_ticks"),
    ("7g", "who asked is looked at again", C, "if again and not (_store_buyer(hid) and hh.debt[hid] == 0 and DC.is_business(hh.plan_kind[hid])):", "if false:", T, "test_no_second_debt_between_ticks"),
    ("8", "a rounded worth says about", D, "\"\" if v % one == 0 else \"about \"", "\"\"", T, "test_a_rounded_worth_says_about"),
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
