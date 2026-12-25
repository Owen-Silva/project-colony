#!/usr/bin/env python3
"""Do the tests of lanes stone-dry (1-37) coal-way (C1-C25) and ore-way (O1-O13), way-out (W1-W14), way-words (B1-B12), small-10 (B13) and closed-off (K1-K18) fail without their repairs? Takes one repair out at a time, runs its test file and expects
a FAIL of the test named with it, then puts it back. A test that is red to begin with proves nothing and counts as MISSED.
Run after an import, in a throwaway checkout: python3 tools/stone_findings.py <godot binary>
CLEAN <file> ok|BAD, then one line each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

C, P, S, D = "sim/colony.gd", "sim/citizens/host_colony.gd", "ui/survival_hud.gd", "ui/build_dock.gd"
T = "test_stone_dry"
A = "sim/way_ahead.gd"
Q, H = "sim/shut_in.gd", "ui/colony_hud.gd"
OLD = [
    ("1", "an empty quarry is said without a crew", C, "\t\t\t_check_exhausted(b, some)\n\t\t\tif int(b.get(\"dry\", 0)) != 0 and", "\t\t\tif int(b.get(\"dry\", 0)) != 0 and", T, "test_empty_quarry_without_a_crew_says_so_once"),
    ("2", "no 'another one' without a place", C, "\t\t_dry_line(b, _dry_end(found))", "\t\t_dry_line(b, _dry_end(true))", T, "test_empty_quarry_with_no_rock_near_home"),
    ("3", "the last worker goes free", C, "\t\t\t\tset_workers(int(b.id), 0)\n\tif endless()", "\t\t\t\tpass\n\tif endless()", T, "test_empty_quarry_lets_its_crew_go"),
    ("4", "the early warning", C, "\t\tif daily and int(produced[R.STONE]) > 0:", "\t\tif false:", T, "test_warning_before_the_rock_is_gone"),
    ("5", "rock enough: nothing noted", C, "\t\tif int(l[3]) >= ROCK_LOW:", "\t\tif false:", T, "test_rich_town_keeps_no_trace"),
    ("6", "rock again: the note goes", C, "\t\trock.erase(\"none\")\n", "\t\tpass\n", T, "test_place_comes_back"),
    ("7", "the store's line", S, "c.rock.has(\"none\") and idle == 0", "false and idle == 0", T, "test_store_line_says_the_same"),
    ("8", "the way out at 0 stone", C, "\tout[R.STONE] = 0\n\treturn out\n", "\treturn base\n", T, "test_outpost_in_logs_only_when_there_is_no_other_way"),
    ("9", "only when the store lacks the stone", C, "or not rock.has(\"none\") or _town_held(R.STONE) >= int(base[R.STONE]):", "or not rock.has(\"none\"):", T, "test_outpost_in_logs_only_when_there_is_no_other_way"),
    ("10", "the site keeps its price", C, "\t\tb.cost = outpost_cost() ", "\t\tpass # ", T, "test_outpost_in_logs_is_finished_with_logs_alone"),
    ("11", "the citizens' side reads the site's own price", P, "\tvar cost: Array = Levels.cost_of(b)   # its own", "\tvar cost: Array = d.cost   # its own", T, "test_outpost_in_logs_cancelled_gives_the_logs_back"),
    ("12", "the kept list follows the building list", C, "\tif _quar_key != key:", "\tif _quar_key == -1:", T, "test_kept_quarries_are_the_towns_quarries"),
    ("13", "the note is saved", C, "\t\tout[\"rock\"] = rock.duplicate(true)", "\t\tpass # ", T, "test_note_is_saved_and_a_loaded_town_goes_on_the_same"),
    ("14", "the note is in the hash", C, "\t\t\tif not rock.is_empty():\n\t\t\t\tv = rock", "\t\t\tif false:\n\t\t\t\tv = rock", T, "test_note_is_saved_and_a_loaded_town_goes_on_the_same"),
    ("15", "a line that waits is saved", C, "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n", "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n\trock.erase(\"say\")\n", T, "test_saved_in_the_middle_of_a_look"),
    ("16", "the price before the click", D, "\t\t_sync_outpost(sim)\n", "\t\tpass\n", T, "scene_test_price_and_reason_before_the_click"),
    ("17", "none seen: explore", C, "\tn[\"out\"] = int(at >= 0)\n", "\tn[\"out\"] = 1\n", T, "test_way_out_says_explore_until_rock_is_seen"),
    ("18", "looked at again every day", C, "\t\trock.erase(\"ops\") ", "\t\tpass # ", T, "test_way_out_says_explore_until_rock_is_seen"),
    ("19", "only rock he has seen", C, "seen[ci] = 1 if ex.is_explored(x0 + i % w, y0 + i / w) else 2", "seen[ci] = 1", T, "test_rock_in_the_dark_is_not_told"),
    ("20", "seen: no 'explore'", C, "\tn[\"out\"] = int(at >= 0)\n", "\tn[\"out\"] = 0\n", T, "test_way_out_names_the_rock_already_seen"),
    ("21", "the early warning's step", C, "[int(rock.get(\"out\", 2))]", "[2]", T, "test_early_warning_says_the_true_step"),
    ("22", "no outpost left to build", C, "\tif Outp.at_cap(self):\n\t\tvar spent", "\tif false:\n\t\tvar spent", T, "test_way_out_when_no_outpost_may_be_built"),
    ("23", "looked at again when an outpost is begun", C, "int(rock.get(\"ops\", -1)) != op_count()", "not rock.has(\"ops\")", T, "test_begun_outpost_is_looked_past"),
    ("24", "the look farther out is saved", C, "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n", "\trock = d.rock if typeof(d.get(\"rock\")) == TYPE_DICTIONARY else {}\n\trock.erase(\"look\")\n", T, "test_saved_in_the_middle_of_the_look_farther_out"),
    ("25", "an old save gets the answer", C, "\telif _out_due():\n\t\t_out_start()\n", "\telif false:\n\t\t_out_start()\n", T, "test_old_save_without_the_answer"),
    # the site's own rule comes first and the way there after it: either of them alone keeps such a place out
    ("26", "a place nobody gets to is none", C, ("if Outp.site_reach_error(self, Outp.KIND, p.x, p.y, s) == \"\" and ", "\t\t\tif _site_way(p, s):\n"), ("if ", "\t\t\tif true:\n"), T, "test_rock_nobody_gets_to_is_not_told"),
    ("27", "a poor place is none", C, "const OUT_STONE := ROCK_LOW / 4 ", "const OUT_STONE := 48 ", T, "test_poor_rock_farther_out_is_not_told"),
    ("28", "a boulder's stone counts", C, "\t\t\t\t\ton[i] = each\n", "\t\t\t\t\ton[i] = 2\n", T, "test_poor_rock_farther_out_is_not_told"),
    ("29", "the nearest blocks first", C, "\t\t\t\t\t_out_ring.append(i)\n", "\t\t\t\t\t_out_ring.append(_out_ring.size())\n", T, "test_nearest_rock_farther_out_is_asked_for_first"),
    ("30", "a site given up ends the old answer", C, "\t_rock_again(b)\n\n# --- Tick", "\n# --- Tick", T, "test_a_site_given_up_ends_the_old_answer"),
    ("31", "the warning beside a working outpost", C, "\t\telif found:                      # an outpost's quarry works already\n", "\t\telif false:\n", T, "test_early_warning_with_an_outpost_at_work"),
    ("32", "an outpost without rock is no way", C, " and not _op_bare(int(e.bid)):", ":", T, "test_outpost_without_rock_is_not_the_way"),
    ("33", "rock across a river doesn't count", C, " and _out_stone(p, ex) >= OUT_STONE:", ":", T, "test_rock_split_by_a_river_is_not_told"),
    ("34", "the rest of a refused place's block", C, "\tif i > 255 or l.size() >= 4 + OUT_GROUNDS:", "\tif true:", T, "test_a_refused_place_leaves_the_rest_of_its_block"),
    ("35", "not the same ground again", C, "\t\tif vain:\n", "\t\tif false:\n", T, "test_a_refused_place_leaves_the_rest_of_its_block"),
    ("36", "the place is told", C, "\t\tn[\"ox\"] = int(best[at])\n", "\t\tn[\"ox\"] = 0\n", T, "test_way_out_names_the_rock_already_seen"),
    ("37", "one town a tick", C, "\t\tif port_host.look_tick == tick:\n", "\t\tif false:\n", T, "test_two_towns_look_in_turns"),
    ("C1", "the one warning", C, "\t\tn[\"told\"] = 1\n\tif n.has(\"say\"):", "\t\tpass\n\tif n.has(\"say\"):", "test_coal_way", "test_warned_once_with_the_other_deposit_at_home"),
    ("C2", "the free deposit at home is told", C, "\t\t\t\t\t\t\telif l.size() == 6:\n\t\t\t\t\t\t\t\tl.append_array", "\t\t\t\t\t\t\telif false:\n\t\t\t\t\t\t\t\tl.append_array", "test_coal_way", "test_warned_once_with_the_other_deposit_at_home"),
    ("C3", "warned below 600", C, "\"low\": 600}", "\"low\": 601}", "test_coal_way", "test_warned_below_600"),
    ("C4", "coal enough: no note", C, "\tif not n.has(\"low\"):\n\t\tways.erase(what)", "\tif false:\n\t\tways.erase(what)", "test_coal_way", "test_town_with_coal_enough_keeps_no_trace"),
    ("C5", "explore first, then what is seen", C, "if ex.seen_block(q.x * c, q.y * c):", "if false:", "test_coal_way", "test_explore_then_the_coal_seen_then_the_outposts_mine"),
    ("C6", "only coal he has seen", C, ["if not d.tiles.any(func(t): return ex.is_explored(t.x, t.y)) or Outp", "\t\tif free and _way_seen_at(p, size) and not _enclosed("], ["if Outp", "\t\tif free and not _enclosed("], "test_coal_way", "test_coal_beside_seen_ground_is_not_told"),
    ("C7", "the outpost's coal is told", C, "\t\tif next > 0:\n\t\t\tl[1] = next", "\t\tif false:\n\t\t\tl[1] = next", "test_coal_way", "test_explore_then_the_coal_seen_then_the_outposts_mine"),
    ("C8", "an outpost's mine still digs", C, "\tif int(l[5]) > 0 and not n.has(\"say\"):", "\tif false:", "test_coal_way", "test_explore_then_the_coal_seen_then_the_outposts_mine"),
    ("C9", "coal nobody gets to is not counted", C, "\t\t\t\t\t\tif placement_error(k, p.x, p.y) == \"\" and Industry", "\t\t\t\t\t\tif Industry", "test_coal_way", "test_coal_nobody_gets_to_is_not_counted"),
    ("C10", "no mine researched: no warning", C, "n.has(\"look\") or not tech.kind_unlocked(k):", "n.has(\"look\"):", "test_coal_way", "test_no_warning_without_mines_or_in_a_sandbox"),
    ("C11", "a sandbox: no warning", C, "\tif endless() or tick / 30 % 25 != (pid + 12) % 25:", "\tif tick / 30 % 25 != (pid + 12) % 25:", "test_coal_way", "test_no_warning_without_mines_or_in_a_sandbox"),
    ("C12", "no outpost told at the most", C, "\tif Outp.at_cap(self):\n\t\tvar spent", "\tif false:\n\t\tvar spent", "test_coal_way", "test_no_outpost_is_told_when_none_may_be_built"),
    ("C13", "a place that is taken is not told for long", C, "or placement_error(k, int(n.x), int(n.y)) != \"\")))", "))) ", "test_coal_way", "test_a_place_that_is_taken_is_not_told_for_long"),
    ("C14", "a used-up deposit names the way", C, "\t\t_event(line if warn or way == \"\" else line + \" \" + way)", "\t\t_event(line)", "test_coal_way", "test_the_last_deposit_at_home_ends"),
    ("C15", "a sandbox keeps the old words", C, "\tif endless() or not WAYS.has(ore):", "\tif not WAYS.has(ore):", "test_coal_way", "test_a_sandbox_keeps_the_old_words"),
    ("C18", "the note is loaded", C, "\tways = d.ways if typeof", "\tways = {} if typeof", "test_coal_way", "test_the_note_is_saved_and_compared"),
    ("C19", "the note is compared", C, "\t\tk.append(\"ways\")", "\t\tpass", "test_coal_way", "test_the_note_is_saved_and_compared"),
    ("C20", "one town a tick", C, "\t\telif _my_turn():", "\t\telif _my_turn() or true:", "test_coal_way", "test_two_towns_look_for_stone_and_coal_in_turns"),
    ("C16", "a mine's last coal goes to the shared line", "sim/industry.gd", "\t\t\t\t\t\tc.deposit_ended(r)", "\t\t\t\t\t\tc._event(\"A deposit is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund), then build on another deposit.\")", "test_coal_way", "test_a_mine_digs_the_last_coal_of_its_deposit"),
    ("C17", "the generator says no coal in the store", "ui/colony_hud.gd", "if int(b.get(\"own\", 0)) != 0 or not d.has(\"craft\"):", "if true:", "test_coal_way", "test_words_of_a_generator_without_coal"),
    ("C24", "why it stands still comes first", "ui/colony_hud.gd", "\t\twhy.append(dry)\n", "\t\tlines.append(dry)\n", "test_coal_way", "test_words_of_a_generator_without_coal"),
    ("C25", "the card names the research", C, "\tvar w := \"\" if _way_note(r).is_empty() else _way_line(r)", "\tvar w := \"\" if _way_note(r).is_empty() else way_out(r)", "test_coal_way", "test_words_of_a_generator_without_coal"),
    ("C21", "the used-up mine says the town's way", "ui/colony_hud.gd", "\tvar way: String = c.way_card(good) if c.WAYS.has(good) else \"\"", "\tvar way := \"\"", "test_coal_way", "test_words_of_a_used_up_mine"),
    ("C23", "a mine at home is no outpost's mine", C, "\t\t\t\t\telif Defs.tile_dist(Vector2i(int(b.x), int(b.y)), home) > Defs.COLONY_RADIUS:", "\t\t\t\t\telse:", "test_coal_way", "test_explore_then_the_coal_seen_then_the_outposts_mine"),
    ("C22", "not to be built twice", C, "\t\tif _dug(k).has(int(n.dep)):", "\t\tif false:", "test_coal_way", "test_warned_once_with_the_other_deposit_at_home"),
    ("O1", "iron ore has the warning", C, "\tR.IRON_ORE: {\"kind\": \"mine\", \"what\": \"iron ore\", \"dep\": Defs.Deposit.IRON, \"low\": 200},\n", "", "test_ore_way", "test_warned_below_200"),
    ("O2", "warned below 200", C, "\"low\": 200}", "\"low\": 201}", "test_ore_way", "test_warned_below_200"),
    ("O3", "the smelter's ore counts too", "ui/colony_hud.gd", "\t\tins = [[Industry.waiting_for(b), 1]] if", "\t\tins = [] if", "test_ore_way", "test_a_steel_mill_waits_for_coal"),
    ("O4", "a family's shop buys its goods", "ui/colony_hud.gd", "if int(b.get(\"own\", 0)) != 0 or not d.has(\"craft\"):", "if not d.has(\"craft\"):", "test_ore_way", "test_no_ore_line_only_when_it_stands_still"),
    ("O5", "ore on hand: it runs", "ui/colony_hud.gd", "c._town_held(r) <= 0 and int(b.inp[r]) + int(b.inp_inc[r]) < int(p[1]) * bt", "c._town_held(r) <= 0", "test_ore_way", "test_no_ore_line_only_when_it_stands_still"),
    ("O6", "another reason stands alone", "ui/colony_hud.gd", "or not st in [\"\", \"worn\", \"low power\"]", "or false", "test_ore_way", "test_no_ore_line_only_when_it_stands_still"),
    ("O7", "the last batch is still in the fire", "ui/colony_hud.gd", "a.task.get(\"k\", \"\") == \"craft\" and int(a.task.get(\"b\", 0)) == int(b.id)", "false", "test_ore_way", "test_no_ore_line_only_when_it_stands_still"),
    ("O8", "the mine nobody has built", C, "if at == 1 else \"\"", "if false else \"\"", "test_ore_way", "test_a_mine_nobody_has_built"),
    ("O9", "the research a mine needs", C, "\tif not tech.kind_unlocked(k):\n\t\treturn \"Research %s first.\"", "\tif false:\n\t\treturn \"Research %s first.\"", "test_ore_way", "test_a_mine_nobody_has_built"),
    ("O10", "a mine that still digs", C, "\t\tif id >= 0 and int(world.deposit(id).kind) == int(WAYS[r].dep) and deposit_left(id) > 0:\n", "\t\tif false:\n", "test_ore_way", "test_a_mine_nobody_has_built"),
    ("O11", "a place nobody can build on is not told", C, "\t\t\tif placement_error(k, p.x, p.y) == \"\" and Industry.mine_deposit(self, p.x, p.y, size, 1 << int(d.kind)) == int(d.id):\n\t\t\t\tif _way_seen_at(p, size):", "\t\t\tif true:\n\t\t\t\tif _way_seen_at(p, size):", "test_ore_way", "test_a_mine_behind_a_wall_is_not_told"),
    ("O12", "the empty mine's line comes first", "ui/colony_hud.gd", ["\"Status: \" + status_words(c, b, st) if st == \"deposit used up\" else no_ore_line(c, b, d, st)", "why.append(\"Status: \" + status_words(c, b, st))"], ["no_ore_line(c, b, d, st)", "lines.append(\"Status: \" + status_words(c, b, st))"], "test_ore_way", "test_the_card_of_an_empty_mine"),
    ("O13", "worn is still said", "ui/colony_hud.gd", "\t\tif st == \"worn\":", "\t\tif false:", "test_ore_way", "test_no_ore_line_only_when_it_stands_still"),
    ("W1", "a way too long is refused", C, "\t\t\tif _site_way(p, s):\n", "\t\t\tif true:\n", "test_way_out", "test_too_long_a_way_is_not_named"),
    ("W2", "a quarry has a place beside it", C, "\t\t\tif _quarry_beside(p, ex):\n", "\t\t\tif true:\n", "test_way_out", "test_an_outpost_without_a_place_for_its_quarry_is_not_named"),
    ("W3", "the place with the most to dig", C, "\t\tif at < 0 or int(best[i + 2]) > int(best[at + 2]):", "\t\tif at < 0:", "test_way_out", "test_the_richer_of_two_places_is_named"),
    ("W4", "the first good place is not the end of the look", C, "\treturn units >= enough\n", "\treturn true\n", "test_way_out", "test_a_poor_deposit_gives_way_to_a_richer_one"),
    ("W5", "how far a better one is looked for", C, "+ OUT_ON)\n", "+ 2 * OUT_ON)\n", "test_way_out", "test_how_far_a_better_place_is_looked_for"),
    ("W6", "all land seen: not 'explore'", C, "\tif e == 2:\n\t\tn[\"all\"] = 1\n", "\tif false:\n\t\tn[\"all\"] = 1\n", "test_way_out", "test_all_land_seen_and_nobody_sells"),
    ("W7", "unseen land nobody gets to", C, "\t\tif dark and (not _cut_off(p.x, p.y, Vector2i.ONE) or not CrewSail.home_ports(self).is_empty()):\n", "\t\tif dark:\n", "test_way_out", "test_unseen_land_counts_only_if_one_gets_there"),
    ("W8", "who sells it", C, "\t\tn[\"buy\"] = _way_seller(r)\n", "\t\tn[\"buy\"] = 0\n", "test_way_out", "test_all_land_seen_and_somebody_sells"),
    ("W9", "an outpost whose quarry is dry is spent", C, "(_op_bare(id) or (mined.has(id)", "(false or (mined.has(id)", "test_way_out", "test_the_used_up_outpost_is_the_one_to_give_up"),
    ("W10", "one whose quarry digs is not", C, "\t\tif e.done and not busy.has(id) and (_op_bare(id) or (mined.has(id) and not rock.has(\"low\"))) and", "\t\tif e.done and", "test_way_out", "test_the_used_up_outpost_is_the_one_to_give_up"),
    ("W11", "one whose mine is used up is spent", C, "(_op_bare(id) or (mined.has(id) and not rock.has(\"low\")))", "_op_bare(id)", "test_way_out", "test_the_outpost_with_a_used_up_mine_is_the_one_to_give_up"),
    ("W12", "a mine too long a way off", C, "\t\tif _cut_off(m.x, m.y, size) if i == -2 else not _site_way(m, size):\n", "\t\tif _cut_off(m.x, m.y, size):\n", "test_way_out", "test_coal_behind_too_long_a_way_is_not_named"),
    ("W13", "a refused place is forgotten", C, "\tif int(n.get(\"ox\", -1)) == x and int(n.get(\"oy\", -1)) == y:\n", "\tif false:\n", "test_way_out", "test_a_named_place_that_is_refused_is_forgotten"),
    ("W14", "coal: all land seen", C, "\t\tn[\"look\"] = [WAY_EDGE, 0, 0, 0, 0, 0]\n\t\treturn false\n", "\t\treturn true\n", "test_way_out", "test_all_land_seen_and_no_coal_left"),
    ("W17", "the look takes no walk from the people", C, "\t\treturn Pathfind.find(world, start, goals, center(b), Pathfind.MAX_EXPAND * fw, false, false) != null", "\t\t_paths_left = maxi(0, _paths_left - fw)\n\t\treturn Pathfind.find(world, start, goals, center(b), Pathfind.MAX_EXPAND * fw, false, false) != null", "test_way_out", "test_a_look_takes_no_walk_from_the_people"),
    ("W18", "one look's search a tick over all goods", C, "\t\tif port_host.look_tick == tick:\n\t\t\treturn false\n", "", "test_way_out", "test_a_look_takes_no_walk_from_the_people"),
    ("X1", "way ahead: the ground is compared", A, "\t\tif now != j.raw[ck] and not _same_walk(now, j.raw[ck]):\n\t\t\treturn false\n", "", "test_way_cheap", "test_the_map_changes_while_it_waits"),
    ("X2", "way ahead: the buildings are compared", A, "\t\tif blk.get(ck, none) != j.blk[ck]:\n\t\t\treturn false\n", "", "test_way_cheap", "test_the_map_changes_while_it_waits"),
    ("X3", "way ahead: the count of nodes ends it", A, "\t\tif expanded > most:\n", "\t\tif expanded > most + 40:\n", "test_way_cheap", "test_the_same_answer_everywhere"),
    ("X4", "way ahead: no way between two corners", A, "\t\t\t\tif not (open[i & 1] and open[2 + (i - 4 >> 1)]):\n", "\t\t\t\tif not (open[i & 1] or open[2 + (i - 4 >> 1)]):\n", "test_way_cheap", "test_the_same_answer_everywhere"),
    ("X5", "way ahead: the area it stays in", A, "\tif reg.size.x == 0 or x0 < lo", "\tif true or x0 < lo", "test_way_cheap", "test_the_same_answer_everywhere"),
    ("X6", "way ahead: one piece a tick", C, "\tif h.ahead_tick == tick or (h.ahead_kind", "\tif (h.ahead_kind", "test_way_cheap", "test_towns_that_look_at_once"),
    ("X7", "way ahead: the place for the outpost too", C, "\t\t\t\te[3] = e[2] - 1\n", "\t\t\t\tpass\n", "test_way_cheap", "test_the_same_game_without_it_coal"),
    ("X8", "way ahead: a wrong answer changes the game", C, "\t\t\t\treturn known == 1\n", "\t\t\t\treturn known == 0\n", "test_way_cheap", "test_the_same_game_without_it_rock"),
    ("X9", "way ahead: the land is asked again after a building", C, "\tif e != null and e[5] == rect and _still(e, 0):\n\t\tif reach_verify and", "\tif e != null and e[5] == rect:\n\t\tif reach_verify and", "test_way_cheap", "test_the_land_is_asked_again_after_a_wall"),
    ("X10", "way ahead: the wait gets all of it ready", C, "\t\te[2] = at + 1\n", "\t\te[2] = at + 1 if at < 3 else ROCK_READY\n", "test_way_cheap", "test_a_second_look_is_ready_too"),
    ("X11", "way ahead: a second wait for the same place", C, " or left > e[5]:", ":", "test_way_cheap", "test_a_second_look_is_ready_too"),
    ("X12", "way ahead: the ground of a refused place", C, "\t\t\t\te[2] = 12                    # refused without a search\n", "\t\t\t\te[2] = ROCK_READY\n", "test_way_cheap", "test_after_a_refused_place_all_is_ready"),
    ("X13", "way ahead: the kept sums are of these very tiles", C, "\tif e != null and e[0] == on and e[1] == near:\n", "\tif e != null:\n", "test_way_cheap", "test_the_rock_goes_while_it_waits"),
    ("X14", "way ahead: a place's own tiles are no shore", C, " > s[b + 2 * v + 2] - s[b + 2 * v] - s[b + 2] + s[b]", " > 0", "test_way_cheap", "test_the_shore_from_sums"),
    ("X15", "way ahead: the one asked sooner goes first", A, "_aside.size() < ASIDE_MOST or", "", "test_way_cheap", "test_the_one_asked_sooner_goes_first"),
    ("X16", "way ahead: a search that waits keeps its own arrays", A, "\t_g = a[1]\n", "\t_g = a[1]\n\t_g.fill(0)\n", "test_way_cheap", "test_the_one_asked_sooner_goes_first"),
    ("X17", "way ahead: the way is there before the steps after it", C, "left - (ROCK_READY - 3))", "left + 60)", "test_way_cheap", "test_after_a_refused_place_all_is_ready"),
    ("X18", "way ahead: is the mine cut off", C, "if world.way_ahead.warmed != tick and _ahead_turn():", "if false:", "test_way_cheap", "test_a_mines_questions_are_ready"),
    ("X19", "way ahead: nothing more in a tick that made ground ready", C, "\tif world.way_ahead.warmed == tick:\n\t\treturn\n\tif not _ahead_turn():", "\tif not _ahead_turn():", "test_way_cheap", "test_a_mines_questions_are_ready"),
    ("X20", "way ahead: searches and questions take turns", C, "h.ahead_tick == tick or (h.ahead_kind == kind and h.ahead_want[1 - kind] == tick - 1):", "h.ahead_tick == tick:", "test_way_cheap", "test_questions_and_searches_take_turns"),
    ("X21", "way ahead: the outpost's place is asked beside the mine's way", C, "if j.state == WayAhead.NO or j.ready < 0 or", "if j.state != WayAhead.YES or", "test_way_cheap", "test_a_mines_questions_are_ready"),
    ("X22", "way ahead: the way to the outpost's place is worked out too", C, "if j.state == WayAhead.NO or j.ready < 0 or", "if true or j.state == WayAhead.NO or j.ready < 0 or", "test_way_cheap", "test_towns_that_look_for_two_goods"),
    ("K1", "closed-off: a closed yard", Q, "\t\tif way != SHUT:\n\t\t\treturn way\n", "\t\tif true:\n\t\t\treturn OPEN\n", "test_closed_off", "test_a_yard"),
    ("K14", "closed-off: a pole on the one dry tile, water beyond", Q, "\t\tif way != SHUT:\n", "\t\tif true:\n", "test_closed_off", "test_water_keeps_its_words"),
    ("K15", "closed-off: the town's mark goes, the line goes", H, " or mark != _way_mark or", " or", "test_integ4", "scene_test_panel_shows_the_red_line"),
    ("K16", "closed-off: said with the other reasons", H, "\tif al == SHUT_LINE:\n", "\tif false:\n", "test_closed_off", "scene_test_card_says_it_with_the_other_reasons"),
    ("K17", "closed-off: no second quarry", H, "\t\tif l != ROCK_FAR:\n", "\t\tif true:\n", "test_closed_off", "scene_test_card_says_it_with_the_other_reasons"),
    ("K18", "closed-off: nor from the helper", "ui/helper/world_snapshot.gd", "\t\t\t\tif l != ColonyHud.ROCK_FAR or ShutIn.status(c, sb) != \"shut in\":", "\t\t\t\tif true:", "test_closed_off", "scene_test_card_says_it_with_the_other_reasons"),
    ("K2", "closed-off: buildings on every side", Q, "\treturn NOT_KNOWN if _walk(c, ground, true, FAR) == SHUT else SHUT\n", "\treturn NOT_KNOWN\n", "test_closed_off", "test_storage_in_use"),
    ("K3", "closed-off: the town's old mark is no red line", Q, "\tif way != OPEN or st", "\tif true or st", "test_closed_off", "test_storage_in_use"),
    ("K4", "closed-off: water keeps its words", Q, "\treturn NOT_KNOWN if _walk(c, ground, true, FAR) == SHUT else SHUT\n", "\treturn SHUT\n", "test_closed_off", "test_water_keeps_its_words"),
    ("K5", "closed-off: asking writes nothing", Q, "\tvar w = c.world\n\tvar free", "\tb[\"unreach\"] = 0\n\tvar w = c.world\n\tvar free", "test_closed_off", "test_the_game_is_the_same"),
    ("K6", "closed-off: the news line", C, "\tif int(b.dry) == 2 and ShutIn.shut_in(self, b):", "\tif false:", "test_closed_off", "test_woodcutter"),
    ("K7", "closed-off: the shortage line", S, "\tif shut:\n", "\tif false:\n", "test_closed_off", "test_woodcutter"),
    ("K8", "closed-off: the helper says the same", "ui/helper/world_snapshot.gd", "\tvar st := ShutIn.status(c, b)\n", "\tvar st := String(c.building_status(b))\n", "test_closed_off", "test_storage_in_use"),
    ("K9", "closed-off: the open card asks again", H, "Time.get_ticks_msec() - _way_at >= WAY_MS:", "false:", "test_closed_off", "scene_test_card_follows_within_a_second"),
    ("K10", "closed-off: but not at every refresh", H, "Time.get_ticks_msec() - _way_at >= WAY_MS:", "true:", "test_closed_off", "scene_test_card_follows_within_a_second"),
    ("K11", "closed-off: the card's words", H, "\tif st == \"shut in\":\n", "\tif false:\n", "test_closed_off", "test_shelter"),
    ("K12", "closed-off: trees nobody can walk to keep their words", Q, "\t\treturn st                        # a way in", "\t\tpass                             # a way in", "test_closed_off", "test_trees_out_of_reach"),
    ("K13", "closed-off: one free side is a way in", Q, "\tif not free.is_empty():\n", "\tif free.size() > 1:\n", "test_closed_off", "test_one_free_side"),
    ("B1", "an outpost's empty mine is said", C, "\tif not idle.is_empty():\n", "\tif false:\n", "test_way_words", "test_b1_an_outposts_empty_mine_is_said"),
    ("B2", "why it is empty", C, "\t\tif int(cit_host.held.get(int(b.id), 1)) <= 0:\n\t\t\twhy = ", "\t\tif false:\n\t\t\twhy = ", "test_way_words", "test_b1_why_the_outposts_quarry_is_empty"),
    ("B3", "where the unseen land begins is kept", C, "\tif e == 3:\n", "\tif false:\n", "test_way_words", "test_b2_explore_names_a_direction_for_coal"),
    ("B4", "and said", C, "\t\t\tif n.has(\"ex\"):", "\t\t\tif false:", "test_way_words", "test_b2_explore_names_a_direction_for_rock"),
    ("B5", "also in the early warning", C, "\" to find rock for it.%s\" if rock.has(\"ex\")", "\" to find rock for it.%s\" if false", T, "test_early_warning_says_the_true_step"),
    ("B6", "unseen coal is not told", C, "\t\t\t\t\t\t\tif not seen:\n", "\t\t\t\t\t\t\tif false:\n", "test_way_words", "test_b3_coal_nobody_has_seen_is_not_named"),
    ("B7", "nor on the card", C, "\tif at == 2:\n", "\tif false:\n", "test_way_words", "test_b3_the_card_names_only_coal_he_has_seen"),
    ("B8", "no second quarry while the first has room", S, "\tif works > 0 and posts:\n", "\tif false:\n", "test_way_words", "test_b5_no_second_quarry_while_the_first_has_room"),
    ("B9", "no mine's place in the dark", C, "if free and _way_seen_at(p, size) and not _enclosed", "if free and not _enclosed", "test_way_words", "test_d_a_place_for_a_mine_in_the_dark_is_not_named"),
    ("B10", "the unseen land itself is kept", C, "\t\tvar at := _edge_dark(int(l[2]))\n", "\t\tvar at := _edge_at(int(l[2]))\n", "test_way_words", "test_b2_explore_names_a_direction_for_coal"),
    ("B11", "land seen meanwhile is not named", C, "\t\tif dark and (not _cut_off", "\t\tif (not _cut_off", "test_way_words", "test_e_land_seen_during_the_look_is_not_named"),
    ("B12", "the crew kept free is not promised", C, "\t\t\tif said.begins_with(\"Free crew\"):\n", "\t\t\tif false:\n", "test_way_words", "test_b1_why_the_outposts_quarry_is_empty"),
    ("B13", "the skill an empty mine needs", C, "\t\t\telif said.begins_with(def(b.kind).name + \" needs \"):", "\t\t\telif false:", "test_way_words", "test_b1_an_outposts_empty_mine_says_what_it_needs"),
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


if len(sys.argv) > 2:                    # only the rows of this test file
    OLD = [o for o in OLD if o[5] == sys.argv[2]]
if os.environ.get("ROWS"):                # only these rows: ROWS="26 W1"
    OLD = [o for o in OLD if o[0] in os.environ["ROWS"].split()]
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
    pairs = [(now, old)] if isinstance(now, str) else list(zip(now, old))
    times = [src.count(p[0]) for p in pairs]
    if times != [1] * len(pairs):
        print("FINDING %s MISSED: the line to change is there %s times in %s" % (n, times, path))
        bad += 1
        continue
    changed = src
    for p in pairs:
        changed = changed.replace(p[0], p[1])
    open(path, "w", encoding="utf-8", newline="\n").write(changed)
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
