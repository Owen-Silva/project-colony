#!/usr/bin/env python3
"""Do the tests of lane stone-dry fail without its repairs? Takes one repair out at a time, runs test_stone_dry and expects
a FAIL of the test named with it, then puts it back. A test that is red to begin with proves nothing and counts as MISSED.
Run after an import, in a throwaway checkout: python3 tools/stone_findings.py <godot binary>
CLEAN <file> ok|BAD, then one line each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

C, P, S, D = "sim/colony.gd", "sim/citizens/host_colony.gd", "ui/survival_hud.gd", "ui/build_dock.gd"
T = "test_stone_dry"
OLD = [
    ("1", "an empty quarry is said without a crew", C, "\t\t\t\t_check_exhausted(b)\n\t\t\t\tif int(b.workers) > 0 and", "\t\t\t\tif int(b.workers) > 0 and", T, "test_empty_quarry_without_a_crew_says_so_once"),
    ("2", "no 'another one' without a place", C, "\t\t_dry_line(b, _dry_end(found))", "\t\t_dry_line(b, _dry_end(true))", T, "test_empty_quarry_with_no_rock_near_home"),
    ("3", "the last worker goes free", C, "\t\t\t\t\tset_workers(int(b.id), int(b.workers) - 1)\n\tif sandbox", "\t\t\t\t\tpass\n\tif sandbox", T, "test_empty_quarry_lets_its_crew_go"),
    ("4", "the early warning", C, "\t\tif daily and int(produced[R.STONE]) > 0:", "\t\tif false:", T, "test_warning_before_the_rock_is_gone"),
    ("5", "rock enough: nothing noted", C, "\t\tif int(l[3]) >= ROCK_LOW:", "\t\tif false:", T, "test_rich_town_keeps_no_trace"),
    ("6", "rock again: the note goes", C, "\t\trock.erase(\"none\")\n", "\t\tpass\n", T, "test_place_comes_back"),
    ("7", "the store's line", S, "c.rock.has(\"none\") and idle == 0", "false and idle == 0", T, "test_store_line_says_the_same"),
    ("8", "the way out at 0 stone", C, "\tout[R.STONE] = 0\n\treturn out\n\n## Why that price", "\treturn base\n\n## Why that price", T, "test_outpost_in_logs_only_when_there_is_no_other_way"),
    ("9", "only when the store lacks the stone", C, "or not rock.has(\"none\") or _town_held(R.STONE) >= int(base[R.STONE]):", "or not rock.has(\"none\"):", T, "test_outpost_in_logs_only_when_there_is_no_other_way"),
    ("10", "the site keeps its price", C, "\t\tb.cost = outpost_cost() ", "\t\tpass # ", T, "test_outpost_in_logs_is_finished_with_logs_alone"),
    ("11", "the citizens' side reads the site's own price", P, "\tvar cost: Array = Levels.cost_of(b)   # its own", "\tvar cost: Array = d.cost   # its own", T, "test_outpost_in_logs_cancelled_gives_the_logs_back"),
    ("12", "the kept list follows the building list", C, "\tif _quar_key != key:", "\tif _quar_key == -1:", T, "test_kept_quarries_are_the_towns_quarries"),
    ("13", "the note is saved", C, "\t\tout[\"rock\"] = rock.duplicate(true)", "\t\tpass # ", T, "test_note_is_saved_and_a_loaded_town_goes_on_the_same"),
    ("14", "the note is in the hash", C, "\t\t\tif not rock.is_empty():\n\t\t\t\tv = rock", "\t\t\tif false:\n\t\t\t\tv = rock", T, "test_note_is_saved_and_a_loaded_town_goes_on_the_same"),
    ("15", "a line that waits is saved", C, "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n", "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n\trock.erase(\"say\")\n", T, "test_saved_in_the_middle_of_a_look"),
    ("16", "the price before the click", D, "\t\t_sync_outpost(sim)\n", "\t\tpass\n", T, "scene_test_price_and_reason_before_the_click"),
    ("17", "none seen: explore", C, "\trock[\"out\"] = 0\n\treturn true\n", "\trock[\"out\"] = 1\n\treturn true\n", T, "test_way_out_says_explore_until_rock_is_seen"),
    ("18", "looked at again every day", C, "\t\trock.erase(\"ops\") ", "\t\tpass # ", T, "test_way_out_says_explore_until_rock_is_seen"),
    ("19", "only rock he has seen", C, "\t\t\t\tif ex.is_explored(x0 + i % w, y0 + i / w):", "\t\t\t\tif true:", T, "test_rock_in_the_dark_is_not_told"),
    ("20", "seen: no 'explore'", C, "\t\t\trock[\"out\"] = 1\n", "\t\t\trock[\"out\"] = 0\n", T, "test_way_out_names_the_rock_already_seen"),
    ("21", "the early warning's step", C, "[int(rock.get(\"out\", 2))]", "[2]", T, "test_early_warning_says_the_true_step"),
    ("22", "no outpost left to build", C, "\tif Outp.at_cap(self):\n\t\treturn \"your", "\tif false:\n\t\treturn \"your", T, "test_way_out_when_no_outpost_may_be_built"),
    ("23", "looked at again when an outpost is begun", C, "int(rock.get(\"ops\", -1)) != op_count()", "not rock.has(\"ops\")", T, "test_begun_outpost_is_looked_past"),
    ("24", "the look farther out is saved", C, "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n", "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n\trock.erase(\"look\")\n", T, "test_saved_in_the_middle_of_the_look_farther_out"),
    ("25", "an old save gets the answer", C, "\telif _out_due():\n\t\t_out_start()\n", "\telif false:\n\t\t_out_start()\n", T, "test_old_save_without_the_answer"),
    ("26", "a place nobody gets to is none", C, "if Outp.site_reach_error(self, Outp.KIND, p.x, p.y, s) == \"\" and ", "if ", T, "test_rock_nobody_gets_to_is_not_told"),
    ("27", "a poor place is none", C, "const OUT_STONE := ROCK_LOW / 4 ", "const OUT_STONE := 48 ", T, "test_poor_rock_farther_out_is_not_told"),
    ("28", "a boulder's stone counts", C, "\t\t\t\t\ton[i] = each\n", "\t\t\t\t\ton[i] = 2\n", T, "test_poor_rock_farther_out_is_not_told"),
    ("29", "the nearest blocks first", C, "\t\t\t\t\t_out_ring.append(i)\n", "\t\t\t\t\t_out_ring.append(_out_ring.size())\n", T, "test_nearest_rock_farther_out_is_asked_for_first"),
    ("30", "a site given up ends the old answer", C, "\t_rock_again(b)\n\n# --- Tick", "\n# --- Tick", T, "test_a_site_given_up_ends_the_old_answer"),
    ("31", "the warning beside a working outpost", C, "\t\telif found:                      # an outpost's quarry works already\n", "\t\telif false:\n", T, "test_early_warning_with_an_outpost_at_work"),
    ("32", "an outpost without rock is no way", C, " and not _op_bare(int(e.bid)):", ":", T, "test_outpost_without_rock_is_not_the_way"),
    ("33", "rock across a river doesn't count", C, " and _out_stone(p, ex) >= OUT_STONE:", ":", T, "test_rock_split_by_a_river_is_not_told"),
    ("34", "the rest of a refused place's block", C, "\t\tif i > 255 or l.size() == 4 + OUT_GROUNDS:", "\t\tif true:", T, "test_a_refused_place_leaves_the_rest_of_its_block"),
    ("35", "not the same ground again", C, "\t\tif vain:\n", "\t\tif false:\n", T, "test_a_refused_place_leaves_the_rest_of_its_block"),
    ("36", "the place is told", C, "\t\t\t\trock[\"ox\"] = p.x\n", "\t\t\t\trock[\"ox\"] = 0\n", T, "test_way_out_names_the_rock_already_seen"),
    ("37", "one town a tick", C, "\t\tif port_host.look_tick == tick:\n", "\t\tif false:\n", T, "test_two_towns_look_in_turns"),
    ("38", "a crew nobody needs stays", C, "if int(b.workers) > 0 and _place_waits(b):", "if int(b.workers) > 0:", T, "test_empty_quarry_keeps_its_crew_without_another_place"),
    ("39", "a site's free hands come first", S, "\tvar spare := -staff_keep()\n", "\tvar spare := 0\n", T, "test_who_leaves_an_empty_quarry"),
]


def run(test):
    env = dict(os.environ, COLONY_TEST_ONLY=test, COLONY_TEST_LOCK="0")
    try:
        r = subprocess.run([sys.argv[1], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], env=env, capture_output=True, text=True, errors="replace", timeout=600)
    except subprocess.TimeoutExpired:
        return "TIMEOUT: no end after 600 s"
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
