#!/usr/bin/env bash
# Lane net-slices, cloud only: each new slice line taken out ALONE must turn its test red, and so must a part of the world
# added without a slice. Breaks this checkout and puts the file back after each case. Judge by
# "NET SLICES RED PROOFS red=N of N, script errors 0" and "whole: N passed, 0 failed".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/red_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
python3 -u - <<'PY'
import subprocess, os, re
L, C, S, R = "net/lockstep.gd", "sim/colony.gd", "sim/sim.gd", "sim/army/raids.gd"
P = "sim/player.gd"
Z = "sim/citizens/citizens.gd"
E = "sim/econ/econ.gd"
H = "sim/citizens/host_colony.gd"
WHOLE = {p: open(p, encoding="utf-8", newline="").read() for p in (L, C, S, R, P, Z, E, H)}
# SPACE: the whole-world hash holds what a seat keeps as well, so that line goes out together with the slice's.
DIG = (S, '\t\ta.append(["dig", h.dig])', "\t\tpass")
POSTS = (H, '\t\tout.append(["posts", _posts_rows()])', "\t\tpass")
SKIP = (H, '\t\tout.append(["commons_skip", _commons_skip])', "\t\tpass")
ALSO = {"dig": DIG, "posts": POSTS, "skip": SKIP, "saved_posts": POSTS}
T = "test_net_slices_all_"
G2 = "test_net_slices_saved_"
MOVES = T + "every_part_moves_its_slice"
W = "walls.n > 0 or walls.nav_version != 0 or walls.broken != 0"
def run(name, only="test_net_slices_all"):
    out = subprocess.run([os.environ["G"], "--headless", "--path", ".", "-s", "tests/run_tests.gd"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=900, env=dict(os.environ, COLONY_TEST_LOCK="0", COLONY_TEST_ONLY=only)).stdout.decode("utf-8", "replace")
    open(os.environ["OUT"] + "/" + name + ".log", "w").write(out)
    return out
# name, file, text, text instead, test that must fail, words its message must hold
CASES = [
    ("defences", L, "return hash(s.defences.canonical()) if s.defences != null and not s.defences.is_empty() else 0", "return 0", MOVES, "defences: w:defences moves"),
    ("defences_unseen", L, "return hash(s.defences.canonical()) if s.defences != null and not s.defences.is_empty() else 0", "return 0", T + "found_and_repaired_defences", "a trap: named"),
    ("raids", L, "if not ra.is_empty(): wa", "if false: wa", MOVES, "raids: w:war moves"),
    ("civ_war", L, "if s.civ_war != null and s.civ_war.has_state(): wa", "if false: wa", MOVES, "civ_war: w:war moves"),
    ("town_fight", L, "if s.town_fight != null and s.town_fight.has_state(): wa", "if false: wa", MOVES, "town_fight: w:war moves"),
    ("letters", L, "if s.letters != null and s.letters.has_state(): tr", "if false: tr", MOVES, "letters: w:traffic moves"),
    ("transport", L, "if s.transport != null and s.transport.has_state(): tr", "if false: tr", MOVES, "transport: w:traffic moves"),
    ("joining", L, "if not s.joining.is_empty(): ru", "if false: ru", MOVES, "joining: w:rules moves"),
    # space: a taken town, soldiers on their way down from orbit, a world begun without a colony, a planet whose last town is gone
    ("held_towns", L, "if s.held_towns != null and s.held_towns.has_state(): wa", "if false: wa", MOVES, "held_towns: w:war moves"),
    ("held_towns_unseen", L, "if s.held_towns != null and s.held_towns.has_state(): wa", "if false: wa", T + "found_and_repaired_war", "town"),
    ("land_rules", L, "if not s.land_rules.is_empty(): ru", "if false: ru", MOVES, "land_rules: w:rules moves"),
    ("ids", L, "if s.ids_kept() > 0:\n\t\t\t\tck", "if false:\n\t\t\t\tck", T + "ids_of_an_empty_planet", "only w:clock moves"),
    ("supply", L, "if am.is_empty() and s.army != null:", "if false:", MOVES, "supplies without soldiers"),
    ("walls_key", C, "\tif " + W + ":   # lane net-slices: as to_dict()\n\t\tk.append(\"walls\")\n", "", T + "every_colony_key", "canonical_keys() misses"),
    ("walls_part", C, "\t\t\"walls\":\n\t\t\tif " + W + ":\n\t\t\t\tv = walls.to_dict()\n", "", T + "every_colony_key", "canonical_part() misses"),
    ("words", L, "\t\t\"w:traffic\": return \"the world (letters, ships and planes)\"\n", "", T + "words", "w:traffic in plain words"),
    ("a_new_part", S, "\tif not joining.is_empty():\n\t\ta.append(_joining_state())", "\tif forgotten_part != 0:\n\t\ta.append(forgotten_part)\n\tif not joining.is_empty():\n\t\ta.append(_joining_state())", T + "every_part_is_listed", "forgotten_part"),
    ("a_new_key", C, "out[\"walls\"] = walls.to_dict()", "out[\"walls\"] = walls.to_dict()\n\tout[\"forgotten_key\"] = 1", T + "every_colony_key", "forgotten_key"),
    # Not only "it moves": without its line a difference is never found.
    ("letters_unseen", L, "if s.letters != null and s.letters.has_state(): tr", "if false: tr", T + "found_and_repaired_traffic", "a letter: named"),
    ("raids_unseen", L, "if not ra.is_empty(): wa", "if false: wa", T + "found_and_repaired_war", "a raid: named"),
    ("pinned_unseen", R, "\tif not pinned or is_empty():\n\t\treturn []", "\tif true:\n\t\treturn []", T + "found_and_repaired_pinned_camps", "a sleeping camp: named"),
    ("next_event", R, "launched, called_off, _next_world, _next_event,\n", "launched, called_off, _next_world,\n", T + "found_and_repaired_pinned_camps", "the next event: named"),
    ("search_itself", L, ', s.joining.map(func(j): return Player.spread_contents(j["ls"]))])', "])", T + "the_search_itself", "a remembered answer moves w:rules"),
    ("search_order", P, "\t(d[\"memo\"] as Array).sort()\n", "", T + "the_search_itself", "found in another order"),
    ("dig", L, "\tif p.hero.dig >= 0:", "\tif false:", T + "found_and_repaired_seat", "a dig: named"),
    ("founded", L, "\tif p.founded >= 0:", "\tif false:", T + "found_and_repaired_seat", "when his town began: named"),
    ("posts", L, "\tif not h.posts.is_empty():", "\tif false:", T + "found_and_repaired_seat", "a job left open: named"),
    ("skip", L, "\tif not h._commons_skip.is_empty():", "\tif false:", T + "found_and_repaired_seat", "a plant left alone: named"),
    ("econ_whole", C, "v = econ.to_dict() if hi < 0 else econ.piece(lo)", "v = econ.to_dict()", T + "the_economy_comes_in_pieces", "not its piece 0 alone"),
    ("econ_piece_lost", E, "return 1 + (MOD_KEYS.size() + PIECE_MODS - 1) / PIECE_MODS", "return (MOD_KEYS.size() + PIECE_MODS - 1) / PIECE_MODS", T + "the_economy_comes_in_pieces", "together they are the save's words"),
    ("econ_turn_lost", L, " + (Econ.pieces() - 1 if k.has(\"econ\") else 0)", "", T + "the_economy_comes_in_pieces", "each has its turn"),
    ("econ_count", L, "\t\t\tif ks.has(\"econ\"):\n\t\t\t\tn += Econ.pieces() - 1\n", "", T + "the_economy_comes_in_pieces", "counts them too"),
    ("econ_handover", E, "\telif not cit_hand.is_empty():\n\t\td[\"cit\"] = cit_hand.duplicate(true)\n", "", T + "the_economy_comes_in_pieces", "together they are the save's words"),
    # The guard over the save: a value saved and in no slice is named.
    ("saved_posts", L, "\tif not h.posts.is_empty():", "\tif false:", G2 + "every_key", "citizens.host.posts"),
    ("saved_founded", L, "\tif p.founded >= 0:", "\tif false:", G2 + "every_key", "players.*.founded"),
    ("saved_founded_alone", L, "\tif p.founded >= 0:", "\tif false:", G2 + "a_world_of_one", "founded: p0 shows it"),
    ("saved_seen", L, '\tif p.explore != null:\n\t\ta.append(["seen", p.explore._b_count, p.explore._a_count, p.explore._next_seen])\n', "", G2 + "every_key", "explore.counts.0"),
    ("saved_hh", Z, "\t\thh.rest_words(),\n", "", G2 + "every_key", "citizens.hh.alive"),
    ("saved_barter", Z, "\t\tbarter.rest_words(),\n", "", G2 + "every_key", "citizens.barter.news"),
    ("saved_planner", Z, "\t\tplanner.rest_words(),\n", "", G2 + "every_key", "citizens.planner.bids"),
    ("saved_land", Z, "planner.rest_words(),\n\t\tland.rest_words()]", "planner.rest_words()]", G2 + "every_key", "citizens.land.acc"),
    ("saved_books", Z, "_short, _log, ks.map(", "_short, ks.map(", G2 + "every_key", "citizens.log"),
    # A key the save writes only sometimes: one it always writes is in every world, so in the test's world too.
    ("saved_new_key", S, "\td[\"colony_weather\"] = fields\n", "\td[\"colony_weather\"] = fields\n\tif tick < 0:\n\t\td[\"forgotten_key\"] = 1\n", G2 + "the_world_has_every_key", "forgotten_key"),
    ("transport_unseen", L, "if s.transport != null and s.transport.has_state(): tr", "if false: tr", T + "found_and_repaired_traffic", "a barge: named"),
]
ONLY = [x for x in os.environ.get("CASE", "").split(",") if x]      # CASE=name,name: only these
assert all(x in [c[0] for c in CASES] for x in ONLY), ONLY
CASES = [c for c in CASES if not ONLY or c[0] in ONLY]
out = run("whole")
print("whole:", (re.findall(r"\d+ passed, \d+ failed", out) or ["NO SUMMARY"])[-1])
print("\n".join(re.findall(r"^NET SLICES .*", out, re.M)))
print("\n".join(re.findall(r"^ *FAIL .*|^  \[.*|.*(?:SCRIPT ERROR|Parse Error|Error calling method).*", out, re.M)[:30]))
red = bad = 0
for name, p, a, b, test, words in CASES:
    whole = WHOLE[p]
    assert whole.count(a) == 1, (name, whole.count(a))
    new = whole.replace(a, b)
    if name == "a_new_part":
        assert new.count("\nfunc state_array() -> Array:\n") == 1
        new = new.replace("\nfunc state_array() -> Array:\n", "\nvar forgotten_part := 0\n\nfunc state_array() -> Array:\n")
    open(p, "w", encoding="utf-8", newline="").write(new)
    also = ALSO.get(name)
    if also:
        assert also[0] != p and WHOLE[also[0]].count(also[1]) == 1, (name, also[1])
        open(also[0], "w", encoding="utf-8", newline="").write(WHOLE[also[0]].replace(also[1], also[2]))
    out = run(name, "test_net_slices_saved" if test.startswith(G2) else "test_net_slices_all")
    for q in {p} | ({also[0]} if also else set()):
        open(q, "w", encoding="utf-8", newline="").write(WHOLE[q])
    err = len(re.findall("SCRIPT ERROR|Parse Error|Error calling method", out))
    said = [x for x in re.findall(r"\[[^\]]*%s\] (.*)" % test, out) if words in x]
    ok = re.search(r"^ *FAIL .*%s( |$)" % test, out, re.M) is not None and bool(said) and err == 0
    red += ok
    bad += err
    print("RED  " if ok else "GREEN (bad)", name, test, "errors", err, "|", (said or [""])[0][:220])
print("NET SLICES RED PROOFS red=%d of %d, script errors %d" % (red, len(CASES), bad))
PY
