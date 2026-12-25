#!/usr/bin/env python3
"""Red proofs for soldiers dropped from orbit: puts one old line back at a time and runs the tests that guard it.
Cloud only (it edits the tree, and puts it back): [PART=1/3] python3 tools/qa/red_orbit_drops.py <godot> [name ...]
A rule is proved when a named test fails in words, with no script error. Judge by "RED PROOFS OK|BAD"."""
import os, re, subprocess, sys

DROPS, ARMY, REL = "sim/space/drops.gd", "sim/army/army.gd", "sim/army/relations.gd"
SIM, UNI, MAN = "sim/sim.gd", "sim/space/universe.gd", "sim/space/manifest.gd"
CENSUS, SUP, REST = "sim/space/census.gd", "sim/army/supply.gd", "sim/space/rest.gd"
SAVE = "sim/save_system.gd"
SCREEN = "ui/army_screen.gd"
FLIGHTS, ORBIT, ROUTES = "sim/space/flights.gd", "sim/space/orbit.gd", "sim/space/routes.gd"
J = "test_orbit_joined"
T = "test_orbit_drops"
C = "test_orbit_craft"
O = "test_orbit"
VIEW, SHIP = "game/space_view.gd", "game/ship_view.gd"
V, S = "test_space_view", "test_space_ship_view"
# name, [(file, line, old line, how often)], test file, tests
RULES = [
    ("a button builds its kind", [(SIM, 'cmd.get("on", true), cmd.get("kind", 0))', 'cmd.get("on", true))', 1)], J, ["joined_each_button_builds_its_kind"]),
    ("up from the ground", [(ORBIT, "\t\treturn Flights.up_error(u, pid, cmd)\n", "\t\treturn E_BUSY\n", 1)], J, ["joined_up_from_the_ground"]),
    ("one on its way down may come back up", [(ORBIT, '(r.has("stay") or r.has("down"))', 'r.has("stay")', 1)], J, ["joined_one_count_of_eight"]),
    ("one told to come has its place", [(ORBIT, "int(r.ph) == Ships.Ph.ORBIT and int(r.get(\"go\", r.to)) == to", "int(r.ph) == Ships.Ph.ORBIT and int(r.to) == to", 1)], J, ["joined_one_count_of_eight"]),
    ("the launchers stay silent", [(ORBIT, "for i in s.defences.sky_shots(pid, s.tick):", "for i in 0:", 1)], J, ["joined_launcher_shoots_at_the_attacker"]),
    ("the guns on the way down stay silent", [(DROPS, "clampi(sim.defences.fall_guns(foe, at.x, at.y, sim.tick), 0, GUNS)", "0", 1)], J, ["joined_guns_shoot_at_who_comes_down"]),
    ("the pickup asks the soldiers' own rules", [(ORBIT, "\treturn Drops.up_error(s, pid, row, r.load) if", "\treturn E_BUSY if", 1)], "test_orbit", ["orbit_join_pickup"]),
    ("the pickup takes them aboard", [(ORBIT, "Drops.lift(s, pid, Drops.row_at(s, pid, int(cmd.x), int(cmd.y)), r.load)", '""', 1)], "test_orbit", ["orbit_join_pickup"]),
    ("the pickup takes another landing than he named", [(DROPS, "if int(r.pid) == pid and int(r.x) == posmod(x, Defs.WORLD_W) and int(r.y) == y:", "if int(r.pid) == pid:", 1)], "test_orbit", ["orbit_picks_up_whom_he_named"]),
    ("a refused way home loses them", [(DROPS, "\tif why == \"\":\n\t\tr.erase(\"goods\")", "\tif true:\n\t\tr.erase(\"goods\")", 1)], J, ["joined_a_town_that_refuses_them"]),
    ("an attack from orbit is no war on the ground", [(ORBIT, "\t\ts.relations.came_down(by, foe, u.online(by), s.tick)\n", "\t\treturn\n", 1)], J, ["joined_a_shell_lands_without_him", "joined_the_war_ends_with_the_later"]),
    ("the last man takes the attack's war with him", [(DROPS, " \\\n\t\t\t\tand (sim.sky == null or not sim.sky.strikes(int(sim.sky_id), int(r.pid), int(r.foe))):", ":", 1)], J, ["joined_a_shell_lands_without_him", "joined_the_war_ends_with_the_later"]),
    ("the end of the attack takes the men's war with it", [(ORBIT, "elif on and not (s.drops != null and s.drops.rows.any(func(q): return int(q.pid) == by and int(q.foe) == foe)):", "elif on:", 1)], J, ["joined_the_war_ends_with_the_later"]),
    ("the attack ends and the war stays", [(ORBIT, "\t\ts.relations.came_gone(by, foe)\n", "\t\tpass\n", 1)], J, ["joined_the_war_ends_with_the_later", "joined_over_while_it_sleeps"]),
    ("a warning is a war", [(ORBIT, "return int(r.rest) == 0 and _ran(r)", "return int(r.rest) == 0 and int(r.end) > 0", 1)], J, ["joined_a_warning_is_no_war"]),
    ("a planet wakes into a war that is over", [(REST, "\tOrbit.grounds(u, id)\n", "", 1)], J, ["joined_over_while_it_sleeps"]),
    ("the view of the orbit asks about ships that are up already", [(UNI, "if not mine.is_empty() and Orbit.blocked(self, {\"pid\": pid, \"to\": body, \"ph\": Ships.Ph.WAY, \"t1\": tick})", "if mine.any(func(r): return Orbit.blocked(self, r))", 1)], J, ["joined_a_blockade_is_seen_from_above"]),
    ("a platform has no Go up", [("ui/pad_panel.gd", "\tfor b: Button in [load_btn, where_btn, launch_btn]:\n", "\tfor b: Button in [load_btn, where_btn, launch_btn, up_btn]:\n", 1)], J, ["joined_go_up_button"]),
    ("Go up does nothing", [("game/space_ui.gd", "\t\t\t_go_up(pad)\n", "\t\t\tpass\n", 1)], J, ["joined_go_up_button"]),
    ("Go up says nothing of the room up there", [("game/space_ui.gd", 'f["up_why"] = main.uni.orbit_why(main.me, _up(pad))', 'f["up_why"] = ""', 1)], J, ["joined_go_up_button"]),
    ("Send up looks for the ship at home", [("ui/orbit_view.gd", 'up["body"] = body ', "pass ", 1)], J, ["joined_send_up_away_from_home"]),
    ("every ship on a pad is called a rocket", [("sim/space/pad.gd", "return String(NAMES[kind_of(b)]).to_lower()", 'return "rocket"', 1)], J, ["joined_pad_words_by_kind"]),
    ("the sky launcher is drawn as a landmine", [("game/army_view.gd", "\telif kd == Walls.SKY_LAUNCHER:\n\t\td = 8\n", "", 1)], "test_navy_hooks", ["hooks_mod_cells_navy"]),
    ("the check of a shot goes by the army's note of the tick", [(ORBIT, "if _era(s, int(row.foe)) <= _era(s, pid) - Combat.ERA_GAP:", "if not s.army._era_ok(AD.player_faction(pid), int(row.foe), Combat.ERA_GATED):", 1)],
        J, ["joined_a_look_changes_no_order"]),
    ("a landing order is a way out of the attack", [(FLIGHTS, "\t\tif int(r.ph) == Ships.Ph.ORBIT:\n\t\t\tu.orbit.leaves(u, r)\n", "", 1)],
        "test_orbit", ["orbit_landing_is_no_way_out"]),
    ("the way down and back up wipes who was attacked", [("sim/space/ship.gd", 'if not (hunted and k == "fled"):', "if true:", 1)],
        "test_orbit", ["orbit_landing_is_no_way_out"]),
    ("flying off at once is a way out of the attack", [(FLIGHTS, "\tif int(r.ph) == Ships.Ph.ORBIT:\n\t\tu.orbit.leaves(u, r)\n\tvar fled", "\tvar fled", 1)],
        "test_orbit", ["orbit_landing_is_no_way_out"]),
    ("flying off on the way down wipes who was attacked", [(FLIGHTS, 'r["fled"] = fled ', "pass ", 1)], "test_orbit", ["orbit_landing_is_no_way_out"]),
    ("nobody shoots at a ship that waits to come down", [("sim/space/orbit.gd", "\t\t\t\t_late_in(late, s, _over(s, now), now)\n", "\t\t\t\tpass\n", 1)],
        "test_orbit", ["orbit_landing_is_no_way_out"]),
    ("on the ground and still a target", [(FLIGHTS, '\tr.erase("fled")\n', "", 1), (ORBIT, '\ts.t1 = u.tick\n\ts.erase("fled")\n', "\ts.t1 = u.tick\n", 1)],
        "test_orbit", ["orbit_pulled_out_then_gone"]),
    ("a landing order lands at once out of the fire", [(FLIGHTS, "\t\tif u.orbit.held(u, r) > 0:\n\t\t\treturn\n", "", 1)],
        "test_orbit", ["orbit_down_out_of_the_fire", "orbit_down_out_of_the_fire_in_real_steps"]),
    ("each ship that waits looks through the fleet", [(FLIGHTS, "_arrive(u, r, seen)", "_arrive(u, r)", 1), (REST, "if needs(u, r, id, seen):", "if needs(u, r, id):", 1)],
        "test_orbit", ["orbit_bench_waiting"]),
    ("a pass keeps an answer that is old", [(FLIGHTS, "\tseen.clear() ", "\tpass ", 1)], "test_orbit", ["orbit_closed_in_the_middle_of_a_pass"]),
    ("it waits though nobody shoots any more", [(ORBIT, "\t\t\treturn int(s.fled) / FLED - u.tick\n\treturn 0\n", "\t\t\tpass\n\treturn int(s.fled) / FLED - u.tick\n", 1)],
        "test_orbit", ["orbit_down_out_of_the_fire"]),
    ("a dead target's place is not read", [(ARMY, "!= AD.St.FIGHT or v < 0 or state[v] == AD.St.FREE:", "!= AD.St.FIGHT or v < 0:", 2),
        (ARMY, "if v >= 0 and state[v] != AD.St.FREE:\n\t\t\t\tvar dvx", "if v >= 0:\n\t\t\t\tvar dvx", 1)],
        "test_army_dead_target", ["front_after_the_target_fell"]),
    ("a tile of two sides", [(ARMY, "if o != 0 and ((o >> 16) != fac + 1 or _mix.has(k)):", "if false:", 1)],
        "test_army_dead_target", ["two_sides_on_one_tile", "the_first_one_there_falls"]),
    ("rounds in the packs are the armoury's", [(CENSUS, "if src >= Supply.SRC_ARMS else", "if false else", 1)], T, ["rounds_come_from_the_armoury"]),
    ("an empty supply forgets who is gone", [(SUP, "\tif nh == 0:\n\t\t_forget_late()\n", "", 1)], "test_army_supply", ["army_supply_empty_forgets_the_rows_of_the_gone"]),
    ("home at once in its own town", [(MAN, "\tA._sup_home(sq, int(sim.tick)) ", "\tpass ", 1)], "test_space_ship", ["full_ship_late_game"]),
    ("out of town is not home", [(MAN, "if Defs.tile_dist(tiles[0], c.home) <= Defs.COLONY_RADIUS:", "if true:", 1)], T, ["own_town_there"]),
    ("room is what they would pack", [(CENSUS, "if home and g >= 2:", "if false:", 1)], T, ["rounds_come_from_the_armoury"]),
    ("a player with no town gives orders", [(SIM, " or (ty in SOLDIER_CMDS and _has_men(who))", "", 1)], T, ["twelve_men_without_a_town"]),
    ("no town here = in the field", [(ARMY, "\t\telif p != null:\n\t\t\tinside = false\n", "", 1)], T, ["they_live_on_what_they_carry"]),
    ("they eat what they robbed", [(DROPS, "\t\t\teat(sim, r)\n", "\t\t\tpass\n", 1)], T, ["day_change_sends_home"]),
    ("a guard order on landing", [(DROPS, "\t_stand_guard(sim, pid, fresh, spot)\n", "", 1)], T, ["first_order_and_a_new_town"]),
    ("a new town is left alone", [(DROPS, "if foe >= 0 and sim.relations.protected(", "if false and sim.relations.protected(", 1)], T, ["first_order_and_a_new_town"]),
    ("unit number 0", [(DROPS, "var last := -1 ", "var last := 0 ", 1)], T, ["unit_number_0"]),
    ("the day change sends home", [(UNI, "\tDrops.day(self)\n", "\tpass\n", 1)], T, ["day_change_sends_home"]),
    ("not before a day has gone by", [(DROPS, "< Defs.DAY_TICKS:\n\t\t\treturn false", "< 0:\n\t\t\treturn false", 1)], T, ["day_change_sends_home"]),
    ("who is in the game is not left behind", [(DROPS, "\t\tif sim.online(int(r.pid)):\n\t\t\tcontinue\n", "", 1)], T, ["left_behind"]),
    ("nobody is hurt while out of the game", [(REL, "return not came_pair(a, b) or (cols[a * K_N + K_ONLINE] == 1 and cols[b * K_N + K_ONLINE] == 1)", "return true", 1),
        (REL, " or (came != 0 and cols[p * K_N + K_ONLINE] == 0 and _came_foe(p))", "", 1)], T, ["only_the_two", "away_20000_ticks"]),
    ("a third town is not drawn in", [(REL, "(came & _came_bit(a, b)) != 0) or (live(a) and _ok(b) and (came & _came_bit(b, a)) != 0)", "came != 0) or (live(a) and _ok(b) and came != 0)", 1)], T, ["only_the_two"]),
    ("PvP off only stops it", [(REL, "\t\tarmed_at = t + NOTICE_TICKS\n\t_note_war()", "\t\tarmed_at = t + NOTICE_TICKS\n\tif not now_on:\n\t\tcame = 0\n\t\t_came_tidy()\n\t_note_war()", 1)], T, ["war_goes_on_after_a_peace"]),
    ("landed while PvP is off", [(REL, "\tif a == b or not _ok(a) or not _ok(b):\n\t\treturn\n\tif cols", "\tif a == b or not _ok(a) or not _ok(b) or not pvp_on():\n\t\treturn\n\tif cols", 1)], T, ["war_goes_on_after_a_peace"]),
    ("a pact only stops it", [(REL, "\treturn {\"did\": \"accept\", \"kind\": kind}", "\tcame_gone(a, b)\n\tcame_gone(b, a)\n\treturn {\"did\": \"accept\", \"kind\": kind}", 1)], T, ["war_goes_on_after_a_peace"]),
    ("no shield over walls at peace", [(REL, "== 0 and _came_foe(p))", "== 0 and came_any(p))", 1)], T, ["war_goes_on_after_a_peace"]),
    ("an offer waits for who has nobody down", [(REL, "\tif came_any(p):\n\t\treturn true\n\tif pacts.is_empty()", "\tif came_any(p) or true:\n\t\treturn came_any(p)\n\tif pacts.is_empty()", 1)], T, ["an_offer_waits_when_nobody_is_down"]),
    ("the town they came for falls", [(REL, "\tclear_bld_colony(pid)\n\t_n_on -= 1\n", "\tclear_bld_colony(pid)\n\t_n_on -= 1\n\tfor q in PLAYERS:\n\t\tcame &= ~(_came_bit(pid, q) | _came_bit(q, pid))\n", 1)], T, ["the_town_they_came_for_falls"]),
    ("the rows are in the save", [(SIM, 'd["drops"] = drops.to_dict()', "pass", 1)], T, ["saved_in_the_fight"]),
    ("the rows are in the hash", [(SIM, "a.append(drops.canonical())", "pass", 1)], T, ["saved_in_the_fight"]),
    ("the war is in the save", [(REL, 'd["came"] = came', "pass", 1)], T, ["saved_in_the_fight"]),
    ("the war is in the hash", [(REL, "\tif came != 0:                                # orbit-3", "\tif false:                                # orbit-3", 1)], T, ["saved_in_the_fight"]),
    ("the row knows who fell", [(SIM, "and drops.on_dead(u):", "and false:", 1)], T, ["knocked_out_and_dead"]),
    ("they rob for the ship", [(SIM, "(pa.colony == null and not relations.came_any(att))", "pa.colony == null", 2)], T, ["robbed_goods"]),
    ("guns stay silent for who is out of the game", [(DROPS, " or not sim.online(pid) or not sim.online(foe)", "", 1)], T, ["guns_on_the_way_down"]),
    ("the fall kills nobody", [(DROPS, "maxi(1, int(v.unit.hp) - ", "maxi(-999999, int(v.unit.hp) - ", 1)], T, ["guns_on_the_way_down"]),
    ("the food in the packs goes up once", [(DROPS, "f[1] = int(f[1]) - _share(A, sq, int(f[1]), by[sq].size())", "pass", 1)], T, ["down_up_home"]),
    ("a waking planet knows who left", [(UNI, "if s.relations != null and s._keeps_clock(pid):", "if p.colony != null:", 1)], T, ["waking_planet_knows_who_left"]),
    ("awake while soldiers from orbit are down", [(REST, "if Drops.keep_awake(u, id):", "if false:", 1)], T, ["planet_stays_awake_for_them"]),
    ("no town and not in the game: it may sleep", [(DROPS, " and (u.online(int(r.pid)) or home_of(u, int(r.pid), id) >= 0))", ")", 1)], T, ["planet_stays_awake_for_them"]),
    ("it wakes when he is back", [(REST, "Drops.wake_for(s, at_war(s))", "at_war(s)", 1)], T, ["planet_stays_awake_for_them"]),
    ("a sleeping town takes them in", [(DROPS, "\t\t\t\t\tu.open_body(to)\n", "\t\t\t\t\tpass\n", 1)], T, ["home_to_a_sleeping_town"]),
    ("a man's record is in the hash", [(DROPS, "return [u] + RECORD.map(func(k: String): return _flat(r.men[u].get(k))))]", "return [u])]", 1)], T, ["hash_holds_the_whole_record"]),
    ("a ship takes no more than it has room for", [(DROPS, "return out.slice(0, maxi(0, room))", "return out", 1)], T, ["pick_up_loses_nobody"]),
    ("the corners of the landing ground count", [(DROPS, "Defs.tile_dist(Vector2i(int(sim.army.x[u]) / AD.SUB, int(sim.army.y[u]) / AD.SUB), Vector2i(x, y)) <= LIFT_NEAR", "Vector2i(Defs.wrap_dx(int(sim.army.x[u]) / AD.SUB, x), int(sim.army.y[u]) / AD.SUB - y).length_squared() <= LIFT_NEAR * LIFT_NEAR", 1)], T, ["pick_up_loses_nobody"]),
    ("lost on its way down: back where it left", [(FLIGHTS, "pid, int(r.from if going else r.to))", "pid, int(r.to if int(r.ph) == Ships.Ph.ORBIT else r.from))", 1)], C, ["craft_a_ship_lost_as_it_comes_down"]),
    ("a fighter on its pad is an old save", [(SAVE, 'and _craft_on_pads(p.colony.buildings)))', 'and false))', 1)], C, ["craft_on_a_pad_is_a_save_of_its_own", "craft_of_its_own_wherever_it_is"]),
    ("a fighter on its pad can't be loaded", [(SAVE, ' or _craft_in(d["sim"]))', ")", 1)], C, ["craft_on_a_pad_is_a_save_of_its_own", "craft_of_its_own_wherever_it_is"]),
    ("a fighter in the list is an old save", [(SAVE, "int(r.kind) != Ships.Kind.TRANSPORT or int(r.ph)", "int(r.ph)", 1)], C, ["craft_of_its_own_wherever_it_is"]),
    ("only a town at home counts", [(ORBIT, "u.online(b) and _at_war(u, a, b)", "u.online(b) and u.home.relations.can_damage(a, b, u.tick)", 1)], O, ["orbit_a_town_on_any_planet_will_do", "orbit_no_home_town_same_rules"]),
    ("the ships of who has no town at home don't shoot", [(ORBIT, "if _at_war(u, by, foe)", "if u.home.relations.can_damage(by, foe, u.tick)", 2)], O, ["orbit_a_town_on_any_planet_will_do"]),
    ("no town anywhere, no true sentence", [(ORBIT, "\tif not _settled(u, pid):\n\t\treturn E_NO_TOWN\n\tif not _settled(u, foe):\n\t\treturn E_HOMELESS\n", "", 1)], O, ["orbit_a_town_on_any_planet_will_do"]),
    ("war without any town", [(ORBIT, " and _settled(u, a) and _settled(u, b)", "", 1)], O, ["orbit_a_town_on_any_planet_will_do"]),
    ("a clock that nobody keeps shelters", [(ORBIT, " and (rel.is_on(pid) or rel.keeps_clock(pid))", "", 1)], O, ["orbit_no_home_town_same_rules"]),
    ("a fighter is told to bring colonists", [(FLIGHTS, "return E_FIGHTER_TOWN if kind == Ships.Kind.FIGHTER and why == Manifest.E_FOUND else why", "return why", 1)], C, ["craft_a_fighter_starts_no_town"]),
    ("a fighter lands where its town fell", [(FLIGHTS, " and int(r.kind) == Ships.Kind.TRANSPORT and not r.has(\"down\"):", " and not r.has(\"down\"):", 1)], C, ["craft_a_fighter_starts_no_town"]),
    ("an empty cargo ship waits for a town", [(FLIGHTS, " and int(r.kind) == Ships.Kind.TRANSPORT and not r.has(\"down\"):", " and false:", 1)], C, ["craft_a_fighter_starts_no_town"]),
    ("every ship is told what only fits a fighter", [(FLIGHTS, "return E_FIGHTER_TOWN if kind == Ships.Kind.FIGHTER and why", "return E_FIGHTER_TOWN if why", 1)], C, ["craft_a_fighter_starts_no_town"]),
    ("the map tells a fighter to bring colonists", [(UNI, "return Flights.for_kind(int(r.kind), Flights.place_on(s, int(r.pid), r.load, x, y))", "return Flights.place_on(s, int(r.pid), r.load, x, y)", 1)], C, ["craft_a_fighter_starts_no_town"]),
    ("a refused shot costs a round", [(ORBIT, "\tvar no := refusal(u, pid, cmd)\n\tif no != \"\":\n\t\tFlights.refuse(", "\tvar no := refusal(u, pid, cmd)\n\tif String(cmd.type) == \"orbit_fire\" and not u.fleet.ship(int(cmd.ship)).is_empty():\n\t\tu.fleet.ship(int(cmd.ship))[\"sh\"] = int(u.fleet.ship(int(cmd.ship)).get(\"sh\", 0)) + 1\n\tif no != \"\":\n\t\tFlights.refuse(", 1)], O, ["orbit_no_shot_is_wasted"]),
    ("goods alone hang over a fallen town", [(FLIGHTS, 'if not Routes.on(r) and not r.has("down") and Manifest.no_founder', "if not Routes.on(r) and Manifest.no_founder", 1)], C, ["craft_goods_alone_go_back_up"]),
    ("two shots at one place", [(ORBIT, "\treturn E_TWICE if u.orbit.marks.any(func(m): return MARKS.all(func(k): return k == \"foe\" or int(m[k]) == int(shot[k]))) else \"\"\n\nstatic func _shot(", "\treturn \"\"\n\nstatic func _shot(", 1)], O, ["orbit_no_shot_is_wasted"]),
    ("shoots first and stays safe", [(ORBIT, "\tif not back:\n\t\t_gives_up(u, id, a, b)\n", "", 1)], O, ["orbit_who_shoots_first_is_safe_no_more", "orbit_who_shoots_first_loses_the_new_town"]),
    ("his new town on the planet stays safe", [(ORBIT, "for s in [u.home, u.bodies.get(id)]:", "for s in [u.home]:", 1)], O, ["orbit_who_shoots_first_loses_the_new_town"]),
    ("a shot from orbit costs no protection", [(ORBIT, "\t\t\tif not u.orbit.strikes(int(m.body), foe, by):\n\t\t\t\t_gives_up(u, int(m.body), by, foe)\n", "", 1)], O, ["orbit_who_shoots_first_loses_the_new_town"]),
    ("a landing from orbit costs no protection", [(ORBIT, "\t\tif no == \"\" and not u.orbit.strikes(int(f.body), int(r.foe), int(r.pid)):\n\t\t\t_gives_up(u, int(f.body), int(r.pid), int(r.foe))\n", "", 1)], O, ["orbit_who_shoots_first_loses_the_new_town"]),
    ("a sleeping planet keeps who shot safe", [(ORBIT, "if u.asleep(id) and a in u.naps[id][\"new\"]:", "if false:", 1)], O, ["orbit_a_blockade_over_a_sleeping_new_town"]),
    ("safe again as the planet wakes", [(REST, "\t_old_towns(u, got.sim, n[\"new\"])\n", "", 1)], O, ["orbit_a_blockade_over_a_sleeping_new_town"]),
    ("the pad does not see the kind change", [(VIEW, "\treturn 10000 * Pad.kind_of(b) + 1000 *", "\treturn 1000 *", 1)], V, ["pad_view_fighter_and_platform"]),
    ("every kind is a rocket on the pad", [(VIEW, "\t\t\t_show(r.rk, ship[0])\n", "\t\t\t_show(r.rk, \"rocket\")\n", 1)], V, ["pad_view_fighter_and_platform"]),
    ("a small ship grows as tall as the rocket", [(VIEW, "\treturn 0 if p >= 100 else ship[2] - (ship[2] - ship[1]) * p / 100", "\treturn 0 if p >= 100 else FOOT_ROW - (FOOT_ROW - NOSE_ROW) * p / 100", 1)], V, ["pad_view_fighter_and_platform"]),
    ("every kind flies as a rocket", [(SHIP, "\tvar pic: String = ship_of(row)[0] + ", "\tvar pic: String = \"rocket\" + ", 1)], S, ["ship_view_each_kind_goes_up", "ship_view_each_kind_in_the_open"]),
    ("three flames under one engine", [(SHIP, " if ship_of(r.row)[0] == \"rocket\" else ONE_FLAME", "", 1)], S, ["ship_view_each_kind_goes_up"]),
    ("up into orbit over my planet looks like a landing", [(SHIP, " and not up.has(id):", ":", 1)], S, ["ship_view_orbit_is_not_the_ground"]),
    ("out of orbit looks like a launch", [(SHIP, "\t\t\t_from.erase(id)              # it", "\t\t\tpass              # it", 1)], S, ["ship_view_orbit_is_not_the_ground"]),
    ("the rocket's place to press for all", [(SHIP, "var body := Rect2(-40, -200, 80, 212) if ship[0] == \"rocket\" else Rect2(-ship[3], -ship[2], ship[3] * 2, ship[2] + 12)", "var body := Rect2(-40, -200, 80, 212)", 1)], S, ["ship_view_each_kind_in_the_open"]),
    ("an empty ship is gone without a launch", [(SHIP, "\t\t\t\t_left_pad(r, body)\n", "\t\t\t\tpass\n", 1)], S, ["ship_view_an_empty_one_goes_up"]),
    ("the order asks for a town", [(SIM, '\n\t"pact"]  ', "]  ", 1)], T, ["the_pact_order_without_a_town"]),
    ("the players list asks for a town", [("ui/players_panel.gd", "not r.may_deal(me, pid):", "not r.live(me) or not r.live(pid):", 1)], "test_pacts_ui", ["pacts_ui_soldiers_only"]),
    ("the desk asks for a town", [("ui/diplo_screen.gd", "\tvar no_pact := _fallen(pid) and not _pact_afar(pid, v)\n", "\tvar no_pact := not pid in LettersView.recipients(sim, me)\n", 1)], "test_diplo_screen", ["peace_without_a_town"]),
    ("a fallen colony still deals", [("ui/diplo_screen.gd", "not sim.relations.men_between(me, p))", "not sim.relations.may_deal(me, p))", 1)], "test_diplo_screen", ["they_leave_mid_thread"]),
    ("the desk says no colony", [("ui/diplo_screen.gd", "not LettersView.has_colony(sim, p) and v.is_empty():", "not LettersView.has_colony(sim, p):", 1)], "test_diplo_screen", ["peace_without_a_town"]),
    ("a peace made there is not seen", [(ORBIT, "\tif _peace(u, by, foe):\n", "\tif false:\n", 1)], J, ["joined_a_peace_made_there_counts"]),
    # Two players with a town at home are answered by the home's can_damage, which knows their pact; this line decides for the others.
    ("a peace made there does not stop harm", [(ORBIT, " and not _peace(u, a, b)", "", 1)], O, ["orbit_no_home_town_same_rules"]),
    ("a peace made there does not stop orders", [(ORBIT, "\tif not may_fight(u, pid, foe):\n", "\tif false:\n", 1)], J, ["joined_a_peace_made_there_counts"]),
    ("a planet falls asleep and forgets its peace", [(REST, "\t\tu.naps[id][\"pact\"] = kept\n", "\t\tpass\n", 1)], "test_one_peace", ["one_peace_over_while_it_slept"]),
    ("a save forgets a sleeping planet's peace", [(REST, "\t\tif e[1].has(\"pact\"):\n", "\t\tif false:\n", 1)], "test_one_peace", ["one_peace_over_while_it_slept"]),
    ("a fighter flies a cargo route", [(ROUTES, "\t\t\treturn F.E_FIGHTER\n", "\t\t\tpass\n", 1)], J, ["joined_a_route_is_for_ships_that_carry"]),
    ("a platform flies a cargo route", [(ROUTES, "\t\t\treturn F.E_PLATFORM\n", "\t\t\tpass\n", 1)], J, ["joined_a_route_is_for_ships_that_carry"]),
    ("a ship on its route goes up into orbit", [(FLIGHTS, "\tif Routes.on(g.r):\n\t\treturn Routes.E_BUSY             # up there", "\tif false:\n\t\treturn Routes.E_BUSY             # up there", 1)], J, ["joined_a_route_and_the_orbit"]),
    ("a route starts in orbit", [(ROUTES, "if not r.is_empty() and (int(r.ph) == Ships.Ph.ORBIT or r.has(\"stay\")):", "if false:", 1)], J, ["joined_a_route_and_the_orbit"]),
    ("a ship on its route turns back into orbit", [(ROUTES, "\t\tr.erase(\"down\")", "\t\tpass", 1)], J, ["joined_a_route_and_the_orbit"]),
    ("a route says nothing of the blockade", [(ROUTES, "\tif u.orbit.blocked(u, r):\n\t\treturn _stuck(", "\tif false:\n\t\treturn _stuck(", 1)], J, ["joined_a_blockade_stops_a_route"]),
    ("a load wipes the clock of who is away", [(REL, "\t_pact_derive(false) ", "\t_pact_derive() ", 1)], "test_pacts", ["pacts_a_load_keeps_the_clocks"]),
    ("the treaty ends with the town", [(UNI, "if not r._elsewhere(pid) and not r.came_any(pid):", "if true:", 1)], J, ["joined_a_peace_without_a_town"]),
    ("the treaty outlives the last man", [(UNI, "\t\t\t\tr.clear_pacts(pid)\n", "\t\t\t\tpass\n", 1)], J, ["joined_a_peace_without_a_town"]),
    ("a shell from orbit hurts everybody he fights", [("sim/army/combat.gd", "if not on or (only >= 0 and AD.is_player(g) and AD.faction_pid(g) != only):", "if not on:", 1)], "test_orbit_ground", ["orbit_ground_shell_hurts_who_it_was_meant_for"]),
    ("the shell forgets whom it was meant for", [("sim/army/combat.gd", "-2 - foe if foe >= 0 else -1, px", "-1, px", 1)], "test_orbit_ground", ["orbit_ground_shell_hurts_who_it_was_meant_for"]),
    ("the ship does not say whom it shoots at", [(ORBIT, "s.tick, SHELL_DMG * 1000, foe)", "s.tick, SHELL_DMG * 1000)", 1)], O, ["orbit_a_shot_belongs_to_its_fight"]),
    ("the network does not compare the launchers", [("net/lockstep.gd", "hash(s.defences.canonical()) if", "0 if", 1)], J, ["joined_the_network_sees_all_of_it"]),
    ("the network does not compare who came down", [("net/lockstep.gd", "hash(s.drops.canonical()) if", "0 if", 1)], J, ["joined_the_network_sees_all_of_it"]),
    ("goods are lost without a word", [(DROPS, "\tif lost > 0:\n", "\tif false:\n", 1)], T, ["robbed_goods_a_full_ship_leaves"]),
    ("goods that stay with the others count as lost", [(DROPS, "\t\t\tif r.men.keys().all(func(u: int) -> bool: return us.has(u)):\n", "\t\t\tif true:\n", 1)], T, ["robbed_goods_a_full_ship_leaves"]),
    ("the button does not say what stays", [("ui/orbit_view.gd", "\t\tif n > 0:\n\t\t\tp.tip +=", "\t\tif false:\n\t\t\tp.tip +=", 1)], "test_orbit_view", ["orbit_view_lift_says_what_stays"]),
    ("an older save says nobody is new", [(REST, 'e[1].get("new", books.towns.map(func(t): return int(t.pid)))', 'e[1].get("new", [])', 1)], O, ["orbit_an_older_save_does_not_know_who_is_new"]),
    ("the save leaves out that nobody is new", [(REST, '\t\t\te[1]["new"] = u.naps[e[0]]["new"].duplicate()', '\t\t\tif not u.naps[e[0]]["new"].is_empty():\n\t\t\t\te[1]["new"] = u.naps[e[0]]["new"].duplicate()', 1)], O, ["orbit_an_older_save_does_not_know_who_is_new"]),
    ("Land asks about an empty ship as nobody else does", [("ui/orbit_view.gd", "Routes.BARE if load_.is_empty() else load_, PROBE", "load_, PROBE", 1)], "test_orbit_view", ["orbit_view_land_empty", "orbit_view_land_why"]),
    ("the planet's name is cut in half by its ships", [("ui/space_map.gd", "\tif inside != (need > have):\n", "\tif false:\n", 1)], "test_orbit_view", ["orbit_view_map_on_a_phone"]),
    ("Land asks a fighter for a colonist", [("ui/orbit_view.gd", "\treturn Flights.for_kind(int(r.kind), no)\n", "\treturn no\n", 1)], "test_orbit_view", ["orbit_view_land_empty"]),
    ("no town, no Army screen", [(SCREEN, "_colony() == null and _my_squads().is_empty(), 1, panel", "_colony() == null, 1, panel", 1)], J, ["joined_army_screen_without_a_town"]),
    ("raids are offered without a town", [(SCREEN, "T_RECRUIT: town, T_RAIDS: town,", "T_RECRUIT: town, T_RAIDS: true,", 1)], J, ["joined_army_screen_without_a_town"]),
    ("men without a town can be discharged", [(SCREEN, "\t\tif c == null:\n\t\t\tpass\n\t\telif _confirm == s:", "\t\tif _confirm == s:", 1)], J, ["joined_army_screen_without_a_town"]),
    ("a foe without a town is gone", [(SCREEN, "if not rel.has_town(p) and not rel.may_deal(me, p):", "if not rel.has_town(p):", 1)], J, ["joined_the_army_screen_names_the_foe"]),
    ("after Drop my eyes stay in the sky", [("game/space_ui.gd", "\talarm.tell(all)\n\t_follow_drop()\n", "\talarm.tell(all)\n", 1)], "test_orbit_view", ["orbit_view_drop_takes_my_eyes"]),
    ("my eyes do not wait for the fall", [("game/space_ui.gd", "\t\t\t_paint_ahead(to)\n\t\treturn\n\tvar hero", "\t\t\t_paint_ahead(to)\n\tvar hero", 1)], "test_orbit_view", ["orbit_view_drop_takes_my_eyes"]),
    ("the ground opens and my eyes leave it", [("game/space_ui.gd", "var busy: bool = picker.is_open() or load_screen", "var busy: bool = load_screen", 1)], "test_orbit_view", ["orbit_view_drop_takes_my_eyes"]),
    ("soldiers without a place take my eyes", [("game/space_ui.gd", "r.is_empty() or int(r.soldiers) > 0)", "r.is_empty())", 1)], "test_orbit_view", ["orbit_view_drop_leaves_my_eyes"]),
    ("lost soldiers take my eyes", [("game/space_ui.gd", "not looks or r.is_empty() or int(r.soldiers) > 0", "not looks or int(r.get(\"soldiers\", 0)) > 0", 1)], "test_orbit_view", ["orbit_view_drop_leaves_my_eyes"]),
    ("my eyes are taken from another planet", [("game/space_ui.gd", "not looks or r.is_empty()", "r.is_empty()", 1)], "test_orbit_view", ["orbit_view_drop_leaves_my_eyes"]),
    ("my eyes leave my hero in flight", [("game/space_ui.gd", "or hero < 0 or hero == to", "or hero == to", 1)], "test_orbit_view", ["orbit_view_drop_leaves_my_eyes"]),
    ("a landing counts as a drop", [("game/space_ui.gd", " and not what.get(\"land\", false)", "", 1)], "test_orbit_view", ["orbit_view_drop_leaves_my_eyes"]),
    ("any empty pad will do", [(SHIP, "\t\tif went > last:", "\t\tif went > from:", 1)], S, ["ship_view_an_empty_one_goes_up"]),
    ("a squad through with its orders is left out of the save", [("sim/army/orders_army.gd", "or sn[sq] >= 0 or qfac[sq] >= 0:", "or sn[sq] >= 0:", 1)], "test_army_orders", ["orders_save_after_the_last_one"]),
    ("a ship out of orbit is not seen coming down", [(SHIP, "\t\tif fell and int(p.body) == body:\n", "\t\tif false:\n", 1)], S, ["ship_view_out_of_orbit_it_comes_down"]),
    ("an empty ship out of orbit is not seen coming down", [(SHIP, "\t\t\t\t_given_back(id, _high[id])\n", "\t\t\t\tpass\n", 1)], S, ["ship_view_out_of_orbit_it_comes_down"]),
    ("nobody looks for the empty ship once more", [(SHIP, "\treturn busy() or not _high.is_empty()\n", "\treturn busy()\n", 1)], S, ["ship_view_out_of_orbit_it_comes_down"]),
    ("the pad shows the ship that is still in the air", [(SHIP, "\t\tmain.colony_view.space_view.coming(b, true)\n", "", 1)], S, ["ship_view_out_of_orbit_it_comes_down"]),
    ("a lost ship comes down", [(SHIP, "if not _full.has(pad) and Pad.state(b)", "if Pad.state(b)", 1)], S, ["ship_view_a_lost_ship_does_not_come_down"]),
    ("the pad stays empty when I look away", [(SHIP, "\tif r.has(\"b\"):\n\t\t_show_on_pad(r)\n", "", 1)], S, ["ship_view_a_landing_cut_short"]),
    ("a card lies on the alarm", [("ui/hud.gd", "\t\tif is_instance_valid(orbit_card) and orbit_card.is_visible_in_tree():\n", "\t\tif false:\n", 1)], "test_orbit_view", ["orbit_view_banner_and_card"]),
    ("answers on a phone are no higher", [("ui/mp_confirm.gd", "LandingPicker.thumb(b) * scale", "0.0", 1)], "test_orbit_view", ["orbit_view_question_buttons"]),
    ("the map draws a rocket for every kind", [("ui/space_map.gd", "Art.craft(int(s.get(\"kind\", 0)))", "Art.craft(0)", 1)], "test_orbit_view", ["orbit_view_each_kind_its_icon"]),
    ("the map: a name lies on a ship", [("ui/space_map.gd", "\t\tships.append(box)\n", "", 1)], "test_space_map", ["space_map_names_off_the_ships"]),
    ("the map: a moved name lies on a world", [("ui/space_map.gd", "(dots + worlds).filter(", "dots.filter(", 1)], "test_space_map", ["space_map_names_off_the_ships"]),
    ("the map: a time lies on a moon", [("ui/space_map.gd", "dots + worlds if m[1] < 0 else dots", "dots", 1)], "test_space_map", ["space_map_names_off_the_ships"]),
    ("the map: a crowd leaves a name without a place", [("ui/space_map.gd", "found = _nearest(m[4], w, names, dots + worlds)", "pass", 1)], "test_space_map", ["space_map_names_off_the_ships"]),
    ("the map: a name with no room is left out", [("ui/space_map.gd", "\t\tif not found.has_area() and m.size() > 4:\n", "\t\tif false:\n", 1)], "test_space_map", ["space_map_names_off_the_ships"]),
    ("one icon for every kind", [("ui/space_map_art.gd", "\tvar k := clampi(kind, 0, CRAFT.size() - 1)\n", "\tvar k := 0\n", 1)], "test_orbit_view", ["orbit_view_each_kind_its_icon"]),
    ("the hoses end beside the fighter", [("game/art/space_art.gd", "\"pad.fuel.fighter\": [Vector2i(-8, -44), Vector2i(8, -30)", "\"pad.fuel.fighter\": [Vector2i(-16, -60), Vector2i(30, -40)", 1)], V, ["pad_hoses_end_on_the_ship"]),
    ("the town's news lies over the ships", [("ui/hud.gd", "\treturn news_off.is_valid() and news_off.call()\n", "\treturn false\n", 1)], "test_orbit_view", ["orbit_view_news_waits"]),
    ("news over the landing window", [("game/space_ui.gd", "return orbit.root.visible or picker.root.visible", "return orbit.root.visible", 1)], "test_orbit_view", ["orbit_view_news_waits"]),
    ("news stays when the screen opens", [("ui/hud.gd", "\t\t\t_say.push_front(_toast_news)     # it was up when the screen opened\n", "\t\t\tpass\n", 1)], "test_orbit_view", ["orbit_view_news_waits"]),
    ("the PAUSED line lies on the travel map", [("game/space_ui.gd", "for scr in [load_screen, space_map, picker, flight, route_screen, orbit]:\n\t\tvar r: Control", "for scr in [load_screen, picker, flight, route_screen, orbit]:\n\t\tvar r: Control", 1)], "test_orbit_view", ["orbit_view_map_clears_the_hud"]),
    ("the alarm card lies on the travel map", [("ui/hud.gd", "box.visible = _status_off.is_empty() and open_screen_rects().is_empty() and not", "box.visible = not", 1)], "test_orbit_view", ["orbit_view_map_clears_the_hud"]),
    ("news words hang out of their box", [("ui/hud.gd", "\t\t\t_toast_label.update_minimum_size()\n\t\t\t_toast_label.size = Vector2.ZERO        # = as big as its words\n", "\t\t\tpass\n", 1)], "test_ui_left", ["ui_left_short_news_words_in_their_box"]),
    ("a phone says point", [("ui/orbit_view.gd", "\tvar t := TAP if Picker.thumb(root) > 0 else POINT\n", "\tvar t := POINT\n", 1)], "test_orbit_view", ["orbit_view_no_pointing_on_a_phone"]),
    ("tap words: the travel map says click", [("ui/space_map.gd", "if Picker.thumb(root) > 0\n", "if false\n", 1)], "test_orbit_view", ["orbit_view_tap_on_a_phone"]),
    ("tap words: the landing window says click", [("ui/landing_picker.gd", "move the view\" if t > 0 else", "move the view\" if false else", 1)], "test_orbit_view", ["orbit_view_tap_on_a_phone"]),
    ("tap words: a button for every ship", [("ui/space_map.gd", "\t\t\t\tif of in shown:\n", "\t\t\t\tif false:\n", 1)], "test_orbit_view", ["orbit_view_map_one_button_a_planet"]),
    ("tap words: the picked planet has two", [("ui/space_map.gd", "var shown := [selected] if orbit_btn.visible else []", "var shown := []", 1)], "test_orbit_view", ["orbit_view_map_one_button_a_planet"]),
    ("the orbit screen leaves its worker behind",[("ui/orbit_view.gd", "func _exit_tree() -> void:\n\tArt.settle()\n", "func _exit_tree() -> void:\n\tpass\n", 1)], "test_space_map", ["space_planets_no_worker_left_behind"]),
    ("drop places: a founder's places for soldiers", [("game/space_ui.gd", "DropSearch.new(main.uni, to, main.me, _find(to)) if drop else _find(to)", "_find(to)", 1)], "test_orbit_view", ["orbit_view_drop_places"]),
    ("drop places: under trees", [("game/drop_search.gd", "if world.tile(at.x + ox, at.y + oy) == Defs.Terrain.FOREST or not", "if not", 1)], "test_orbit_view", ["orbit_view_drop_places"]),
    ("drop places: a town nobody has seen is told", [("game/drop_search.gd", "\t\tif me.explore.is_explored(at.x, at.y):\n", "\t\tif true:\n", 1)], "test_orbit_view", ["orbit_view_drop_places"]),
    ("drop places: my own pick has no words", [("ui/landing_picker.gd", "(_search.line(spot) if _search.has_method(\"line\") else \"\")", "\"\"", 1)], "test_orbit_view", ["orbit_view_drop_places"]),
    ("the flight screen leaves its worker behind",[("ui/flight_screen.gd", "func _exit_tree() -> void:\n\tArt.settle()\n", "func _exit_tree() -> void:\n\tpass\n", 1)], "test_space_map", ["space_planets_no_worker_left_behind"]),
]


def read(p):
    with open(p, encoding="utf-8", newline="") as f:
        return f.read()


def write(p, s):
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(s)


ENOUGH = 180   # seconds for one rule: the longest takes 22, and one that hangs must not eat the run


def check(rule):
    """'' or why the rule cannot be put back."""
    for p, new, old, n in rule[1]:
        if read(p).replace("\r\n", "\n").count(new) != n:
            return "%s has %d of: %s" % (p, read(p).replace("\r\n", "\n").count(new), new)
    src = read("tests/%s.gd" % rule[2])
    for t in rule[3]:
        if not re.search(r"(?m)^func (scene_)?test_%s\(" % t, src):
            return "no test_%s" % t
    return ""


def prove(godot, rule):
    name, edits, f, tests = rule
    tf = "tests/%s.gd" % f
    kept = {p: read(p) for p in {e[0] for e in edits} | {tf}}
    hung = False
    try:
        for p, new, old, _ in edits:
            write(p, read(p).replace("\r\n", "\n").replace(new, old))
        write(tf, re.sub(r"(?m)^func (?:scene_)?test_(\w+)\(", lambda m: m.group(0) if m.group(1) in tests else "func left_out_%s(" % m.group(1), kept[tf]))
        r = subprocess.run([godot, "--headless", "--path", ".", "-s", "tests/run_tests.gd"], env=dict(os.environ, COLONY_TEST_ONLY=f + ".gd"),
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=ENOUGH)
        log = r.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired as e:                 # what it said before it hung is kept: did the tests end?
        log, hung = (e.stdout or b"").decode("utf-8", "replace") + "\nno end after %d s" % ENOUGH, True
    finally:
        for p, s in kept.items():
            write(p, s)
    said = [l.strip()[:220] for l in log.splitlines() if l.startswith("  [")]
    err = re.search(r"SCRIPT ERROR|Parse Error|Error calling", log)
    m = re.search(r"(\d+) passed, (\d+) failed", log)
    red = bool(m and int(m.group(2)) > 0 and said and not err and not hung)
    print("== %s: %s (%s%s)" % (name, "RED" if red else "NOT RED", m.group(0) if m else "no summary", (", script error" if err else "") + (", hung" if hung else "")), flush=True)
    for l in said[:2]:
        print("     " + l)
    if not red:
        print("\n".join("     | " + l[:200] for l in log.splitlines()[-8:]))
    return red


def main():
    bad = [(r[0], check(r)) for r in RULES if check(r)]
    for n, why in bad:
        print("CANNOT: %s: %s" % (n, why))
    if len(sys.argv) < 2 or bad:
        print("RED PROOFS %s" % ("BAD" if bad else "listed: %d, no godot given" % len(RULES)))
        return 1 if bad else 0
    todo = [r for r in RULES if len(sys.argv) == 2 or any(a in r[0] for a in sys.argv[2:])]
    part, of = (int(x) for x in os.environ.get("PART", "1/1").split("/"))      # PART=2/3: the second third, for the runner's hour
    todo = todo[part - 1::of]
    got = [prove(sys.argv[1], r) for r in todo]
    print("RED PROOFS %s: %d of %d" % ("OK" if got and all(got) else "BAD", sum(got), len(got)))
    return 0 if got and all(got) else 1


sys.exit(main())
