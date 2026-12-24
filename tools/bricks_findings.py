#!/usr/bin/env python3
"""Do the tests of lane bricks-031 fail without its repairs? Takes one repair out at a time, runs test_bricks and expects a
FAIL of the test named with it, then puts it back. A test that is red to begin with proves nothing and counts as MISSED.
Run after an import, in a throwaway checkout: python3 tools/bricks_findings.py <godot binary>
CLEAN <file> ok|BAD, then one line each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

P = "sim/citizens/host_colony.gd"
C, G, O, K, H, V, D = "sim/colony.gd", "sim/econ/government.gd", "sim/econ/officials.gd", "ui/contract.gd", "ui/colony_hud.gd", "ui/inventory.gd", "sim/citizens/defs_cit.gd"
T = "test_bricks"
OLD = [
    ("1", "no charter, no companies to wait for", C, "\tif econ == null or not econ.chartered():\n\t\treturn WORKS_MAY\n\tif econ.firms.has_works", "\tif econ == null or not econ.chartered():\n\t\treturn WORKS_ASK\n\tif econ.firms.has_works", T, "test_bricks_before_the_charter"),
    ("2", "one of each", C, "\t\t\treturn WORKS_OURS if b.done else WORKS_SITE\n", "\t\t\tcontinue\n", T, "test_bricks_before_the_charter"),
    ("3", "an open level up asks the market", C, "\t\t_add_works_goods(out, Levels.step_cost(String(b.kind), int(b.up)), b.up_dl)\n", "\t\tpass\n", T, "test_bricks_a_level_up_asks"),
    ("4", "the state buys what the level ups lack", G, "ww = int(wants[r]) if not wants.is_empty() else 0", "ww = 0", T, "test_bricks_the_hour_asks"),
    ("5", "after a day of asking the town may", C, "return WORKS_WAIT if asked < Defs.DAY_TICKS else WORKS_MAY", "return WORKS_WAIT", T, "test_bricks_after_a_day"),
    ("6", "some came: the day starts again", C, "if not works_ask.has(kind) or have > int(works_ask[kind][1]):", "if not works_ask.has(kind):", T, "test_bricks_some_came"),
    ("7", "a company has one", C, "\tif econ.firms.has_works(kind):", "\tif false:", T, "test_bricks_a_company_has_one"),
    ("8", "the kiln's stone and coal are asked for", C, "out[int(row[0])] += int(row[1]) * PLANT_CRAFTS", "pass", T, "test_bricks_feeds_the_kiln"),
    ("8b", "a kiln that is waited for works past the kept stone", P, "\t\tif wanted:\n", "\t\tif false:\n", T, "test_bricks_past_the_reserve"),
    ("8e", "and its stone is carried in", P, "\t\tif not good_waited_for(b): ", "\t\tif true: ", T, "test_bricks_all_the_way"),
    ("8f", "a company that sells nothing stops nobody", C, "return WORKS_FIRM if asked < WORKS_FIRM_DAYS * Defs.DAY_TICKS else WORKS_MAY", "return WORKS_FIRM", T, "test_bricks_a_company_has_one"),
    ("8g", "the player hears it once", C, "[tick, have, int(works_ask[kind][2]) if works_ask.has(kind) else 0]", "[tick, have, 0]", T, "test_bricks_some_came"),
    ("8h", "a cancelled kiln stays away", C, "\t_works_dropped(b)\n\t_remove_building(b)\n\tif lost > 0:", "\t_remove_building(b)\n\tif lost > 0:", T, "test_bricks_minister_leaves_it"),
    ("8i", "a pulled down kiln stays away", C, "\t_works_dropped(b)\n\t_remove_building(b)\n\tvar got", "\t_remove_building(b)\n\tvar got", T, "test_bricks_minister_leaves_it"),
    ("8c", "a kiln is not built of its own bricks", "sim/levels.gd", 'if why == "" and needs_own_good(kind, level):', "if false:", T, "test_bricks_never_out_of_itself"),
    ("8d", "the menu starts the three at level 1", "ui/build_dock.gd", "\tif Defs.TOWN_MAKERS.has(fam):\n", "\tif false:\n", T, "scene_test_bricks_menus"),
    # (his own look at works_refused only saves the search for a place: the order itself is refused by the same rule)
    ("9", "the minister waits for the same day", C, "return WORKS_WAIT if asked < Defs.DAY_TICKS else WORKS_MAY", "return WORKS_MAY", T, "test_bricks_works_minister"),
    ("10", "the minister's day orders the kiln", O, "\t\t_works_own(e)\n", "", T, "test_bricks_works_minister_day"),
    ("11", "the asking is saved", C, 'out["works_ask"] = works_ask.duplicate(true)', "pass", T, "test_bricks_saved"),
    ("12", "the asking is in the hash", C, 'k.append("works_ask")', "pass", T, "test_bricks_saved"),
    ("13", "an old save starts asking by itself", G, "\t\t\thst.econ_works_asked(wants)\n", "\t\t\tpass\n", T, "test_bricks_old_save_comes_loose"),
    ("14", "the menus look again when the rule changes", V, "_tech_key(sim) * 512 + Contract.works_key(sim)", "_tech_key(sim) * 512", T, "scene_test_bricks_menus"),
    ("15", "a grey row says why", K, 'return works_text(sim, id) if Defs.is_town_plant(id) else ""', 'return ""', T, "scene_test_bricks_menus"),
    ("16", "the panel says what a level up waits for", H, '\t\tlines.append_array(Contract.wait_lines(c, Levels.step_cost(String(b.kind), int(b.up)), b.get("up_dl", []), "Level %d waits" % int(b.up)))\n', "\t\tpass\n", T, "test_bricks_the_panel_says_it"),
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
