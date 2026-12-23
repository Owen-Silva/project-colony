#!/usr/bin/env python3
"""Do the tests for the findings of the space reviews fail on the pieces as they were? (lane space-wire)
Puts one old behaviour back at a time, runs the finding's test file and expects a FAIL of that test, then takes the change
back. The old files themselves can't run these tests: they lack the calls. Run after an import, in a throwaway checkout:
  python3 tools/space_findings.py <godot binary>
One line each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

U, S, M, R, B = "sim/space/universe.gd", "sim/sim.gd", "sim/space/manifest.gd", "sim/space/rest.gd", "sim/space/books.gd"
W, F, Z, T = "test_space_wire", "test_space_flights", "test_space_rest", "test_space_town"
OLD = [
    ("1", "coming online stands the hero up wherever the word arrives", U, 'if ty == "player_online" and where(pid) != id:', "if false:", W, "test_spacewire_a_hero_is_in_one_place"),
    ("2", "a town takes orders only from a hero who is there", S, "if not players[by].present and not (afar.has(by) and OrderTable.of(ty) == OrderTable.TOWN):", "if not players[by].present:", W, "test_spacewire_orders_from_afar"),
    ("3", "a new planet lists nobody but player 0", U, "if id == HOME or s.players.size() >= home.players.size():", "if true:", W, "test_spacewire_one_player_list"),
    ("4", "a new planet keeps its hero 0", S, "\t_leave_map(players[0])\n", "", W, "test_spacewire_a_new_planet_is_empty_and_the_same_everywhere"),
    ("5 save", "ships are not saved", U, 'sp["fleet"] = f', "pass", W, "test_spacewire_saved_and_hashed"),
    ("5 hash", "ships and heroes are not in the hash", U, "return [_away_rows(), fleet.canonical(), Rest.texts(_orders), Rest.canonical(self)]", "return []", W, "test_spacewire_saved_and_hashed"),
    ("6 owner", "nobody asks whose ship it is", M, "if pid >= 0 and int(r.pid) != pid:", "if false:", F, "test_flights_only_the_owner"),
    ("6 sleep", "only the books say who may sleep", R, "static func why_awake(u, id: int) -> String:\n", "static func why_awake(u, id: int) -> String:\n\tif u.bodies.has(id):\n\t\treturn Books.refusal(u.bodies[id])\n", Z, "test_rest_who_keeps_it_awake"),
    ("7 lost", "a hero with no town can't come back from a lost ship", "sim/space/flights.gd", "\tif to < 0:\n\t\tto = u.HOME\n", "\tif to < 0:\n\t\treturn Manifest.E_PLAYER\n", F, "test_flights_lost_ship"),
    ("7 waking", "newcomers without free ground are dropped", B, "while c.agents.size() - came < more:", "while false:", Z, "test_rest_nobody_is_dropped_on_waking"),
    ("8", "a ship order a waking planet hands over is not saved", U, 'sp["orders"] = _orders.duplicate(true)', "pass", Z, "test_rest_an_order_is_kept_on_the_turn_it_wakes"),
    ("9 march", "a hero on another planet sends a march home", "sim/civs/civ_war.gd", "!= null and sim.online(pid) and", "!= null and sim.player(pid).present and", T, "test_town_a_march_arrives_while_he_is_away"),
    ("9 offline", "a town can be marched on while its owner is offline", "sim/civs/civ_war.gd", "!= null and sim.online(pid) and", "!= null and", T, "test_town_a_march_turns_back_when_he_goes_offline"),
    ("9 herds", "no animals come to a town whose hero is away", S, "(players[pid].present or afar.has(pid))", "players[pid].present", T, "test_town_its_animals_come_while_he_is_away"),
    ("10 war", "a planet at war falls asleep when its owner flies off", R, 'return why if why != "" or wanted_by(u, id).is_empty() else "a war"', "return why", Z, "test_rest_a_declared_war_starts_while_he_is_away"),
    ("10 back", "a war that fell asleep never goes on by itself", R, "n.war.any(func(pid): return u.online(pid) and", "n.war.any(func(pid): return false and u.online(pid) and", Z, "test_rest_a_war_waits_for_its_owner"),
    ("10 cap", "a war keeps its planet awake over the cap", R, "if yields(u, id) and _too_many(u, wanted_by(u, id)):", "if false:", Z, "test_rest_a_war_gives_way_to_a_cap"),
]
if len(sys.argv) > 2:
    OLD = [o for o in OLD if o[0].split()[0] in sys.argv[2:]]


def run(test):
    env = dict(os.environ, COLONY_TEST_ONLY=test, COLONY_TEST_LOCK="0")
    r = subprocess.run([sys.argv[1], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], env=env, capture_output=True, text=True, errors="replace", timeout=1500)
    return r.stdout + r.stderr


bad = 0
for n, what, path, now, old, test, name in OLD:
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
    hit = [l for l in fails if name in l]
    ran = re.findall(r"\d+ passed, \d+ failed", log)
    ok = bool(hit) and bool(ran) and "Parse Error" not in log
    bad += not ok
    print("FINDING %s %s %s (%s): %s | %s" % (n, "caught" if ok else "MISSED", name, what, ran[-1] if ran else "no summary", "; ".join(hit or fails[:3])))
print("FINDINGS %s %d of %d caught" % ("BAD" if bad else "OK", len(OLD) - bad, len(OLD)))
sys.exit(1 if bad else 0)
