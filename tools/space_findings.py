#!/usr/bin/env python3
"""Do the tests for the findings of the space reviews fail on the pieces as they were? (lane space-wire)
Puts one old behaviour back at a time, runs the finding's test file and expects a FAIL of that test, then takes the change
back. The old files themselves can't run these tests: they lack the calls. Every test must first pass on the files as they
are: one that is red without the change proves nothing and counts as MISSED. Run after an import, in a throwaway checkout:
  python3 tools/space_findings.py <godot binary>
One line per test file: CLEAN <file> ok|BAD, then one each: FINDING <n> caught|MISSED <test>; the last line is FINDINGS OK or FINDINGS BAD."""
import os, re, subprocess, sys

U, S, M, R, B = "sim/space/universe.gd", "sim/sim.gd", "sim/space/manifest.gd", "sim/space/rest.gd", "sim/space/books.gd"
N, W, F, Z, T, A, H = "test_no_colony_player", "test_space_wire", "test_space_flights", "test_space_rest", "test_space_town", "test_space_apart", "test_space_ahead"
J = "test_space_join"
FL, RL, RA, SH, CW = "sim/space/flights.gd", "sim/army/relations.gd", "sim/army/raids.gd", "sim/space/ship.gd", "sim/civs/civ_war.gd"
OLD = [
    ("1", "coming online stands the hero up wherever the word arrives", U, 'if ty == "player_online" and where(pid) != id:', "if false:", W, "test_spacewire_a_hero_is_in_one_place"),
    ("2", "a town takes orders only from a hero who is there", S, "if not players[by].present and not (afar.has(by) and OrderTable.of(ty) == OrderTable.TOWN):", "if not players[by].present:", W, "test_spacewire_orders_from_afar"),
    ("3", "a new planet lists nobody but player 0", U, "if id == HOME or s.players.size() >= home.players.size():", "if true:", W, "test_spacewire_one_player_list"),
    ("4", "a new planet keeps its hero 0", S, "\t_leave_map(players[0])\n", "", W, "test_spacewire_a_new_planet_is_empty_and_the_same_everywhere"),
    ("5 save", "ships are not saved", U, 'sp["fleet"] = f', "pass", W, "test_spacewire_saved_and_hashed"),
    ("5 hash", "ships and heroes are not in the hash", U, "var out := [_away_rows(), fleet.canonical(), Rest.texts(_orders), Rest.canonical(self)]", "var out := []", W, "test_spacewire_saved_and_hashed"),
    ("6 owner", "nobody asks whose ship it is", M, "if pid >= 0 and int(r.pid) != pid:", "if false:", F, "test_flights_only_the_owner"),
    ("6 sleep", "only the books say who may sleep", R, "static func why_awake(u, id: int) -> String:\n", "static func why_awake(u, id: int) -> String:\n\tif u.bodies.has(id):\n\t\treturn Books.refusal(u.bodies[id])\n", Z, "test_rest_who_keeps_it_awake"),
    ("7 lost", "a hero with no town can't come back from a lost ship", "sim/space/flights.gd", "\tif to < 0:\n\t\tto = u.HOME\n", "\tif to < 0:\n\t\treturn Manifest.E_PLAYER\n", F, "test_flights_lost_ship"),
    ("7 waking", "newcomers without free ground are dropped", B, "while c.agents.size() - came < more:", "while false:", Z, "test_rest_nobody_is_dropped_on_waking"),
    ("8", "a ship order a waking planet hands over is not saved", U, 'sp["orders"] = _orders.duplicate(true)', "pass", Z, "test_rest_an_order_is_kept_on_the_turn_it_wakes"),
    ("9 march", "nobody arms against a town whose hero is on another planet", CW, "!= null and sim.online(pid) and", "!= null and sim.player(pid).present and", T, "test_town_a_war_starts_while_he_is_away"),
    ("9 offline", "a town can be marched on while its owner is offline", CW, "!= null and sim.online(pid) and", "!= null and", T, "test_town_who_may_be_attacked"),
    ("9 turn", "a hero on another planet sends a march home", CW, "!= null and not sim.raids", "!= null and sim.player(pid).present and not sim.raids", T, "test_town_a_march_arrives_while_he_is_away"),
    ("9 pull", "pulling the plug in space ends an attack at once", CW, "!= null and not sim.raids", "!= null and sim.online(pid) and not sim.raids", T, "test_town_a_quick_leave_in_space_stops_nothing"),
    ("9 clock", "who goes offline in space gets no shield at home", S, 'raids.set_presence(pid_on, ty == "player_online", tick)', "pass", T, "test_town_a_march_turns_back_when_he_goes_offline"),
    ("9 herds", "no animals come to a town whose hero is away", S, "(players[pid].present or afar.has(pid))", "players[pid].present", T, "test_town_its_animals_come_while_he_is_away"),
    ("10 war", "a planet at war falls asleep when its owner flies off", R, 'return why if why != "" or wanted_by(u, id).is_empty() else "a war"', "return why", Z, "test_rest_a_declared_war_starts_while_he_is_away"),
    ("10 back", "a war that fell asleep never goes on by itself", R, "n.war.any(func(pid): return u.online(pid) and", "n.war.any(func(pid): return false and u.online(pid) and", Z, "test_rest_a_war_waits_for_its_owner"),
    ("10 cap", "a war keeps its planet awake over the cap", R, "if yields(u, id) and _too_many(u, wanted_by(u, id)):", "if false:", Z, "test_rest_a_war_gives_way_to_a_cap"),
    ("r2", "a lone player's hero is on two planets after a load", S, 'd["absent"] = true   # SPACE', "pass   # SPACE", A, "test_apart_a_solo_hero_is_in_one_place"),
    ("r3", "Hard: a dead town on another planet strands the hero", U, "bodies[id].kept[pid] = true", "pass", A, "test_apart_hard_a_dead_town_is_not_the_end"),
    ("r3 end", "Hard: nobody is ever defeated", U, "if lives[pid] != NOWHERE and lives[pid] != id:", "if lives[pid] != id:", A, "test_apart_hard_the_last_town_is_the_end"),
    ("r4", "a town founded for a player who left has no shelter", M, "sim.relations.shelter(p.pid, sim.tick)", "pass", A, "test_apart_a_town_founded_for_a_player_who_left"),
    ("r4 raids", "bandits do not know of that shelter", RA, "cols[o + K_OFF_SINCE] = -1 if online or off_since < -OFFLINE_GRACE_TICKS else off_since", "cols[o + K_OFF_SINCE] = -1 if online or off_since < 0 else off_since", A, "test_apart_a_town_founded_for_a_player_who_left"),
    ("r5", "a pad eats the way home", FL, '\tif to != u.HOME:\n\t\tr["fuel"] = 1\n', '\tif to != u.HOME and pad <= 0:\n\t\tr["fuel"] = 1\n', A, "test_apart_a_pad_keeps_the_way_home"),
    ("r6", "a shield of the moment hides a war from a sleeping planet", R, "s.relations.at_odds(a, b, s.tick)", "s.relations.pair_war(a, b, s.tick)", A, "test_apart_a_war_is_not_lost_in_sleep"),
    ("r7", "a late town is as old as its owner's first day", M, "p.founded = sim.tick", "pass", A, "test_apart_a_late_town_keeps_its_protection"),
    ("r7 save", "the day a town began is not saved", S, 'd["founded"] = p.founded   # SPACE', "pass   # SPACE", A, "test_apart_a_late_town_keeps_its_protection"),
    ("r8", "waiting ships are put in order every turn", SH, "if _seen != rows:", "if true:", A, "test_apart_waiting_ships_are_put_in_order_once"),
    ("r9", "places on another player's land are shown", U, "and Landing.report(s, at.x, at.y, p).ok:", "and true:", A, "test_apart_the_places_shown_are_free"),
    ("r8 stale", "a change deep in a ship is not in the hash", SH, "if _seen != rows:", "if _seen.size() != rows.size():", A, "test_apart_waiting_ships_are_put_in_order_once"),
    ("r10", "the worker makes another planet than the landing turn does", U, "Sim.ground_near(Sim.planet_ground(from, params), at)", "Sim.ground_near(Sim.planet_ground(from + 1, params), at)", H, "test_ahead_the_same_with_and_without_the_worker"),
    ("r11", "a planet does not hear that a player left the game", U, "now.append(where(pid) * 2 + int(online(pid)))", "now.append(where(pid) * 2)", A, "test_apart_a_town_founded_for_a_player_who_left"),
    ("t1", "the trips test calls every refused order that waited a change", "tests/test_space_trips.gd", '_known().hash["orders that wait"] = hash(Rest.texts([]))', "pass", "test_space_tripcheck", "test_tripcheck_a_refused_order_that_waited"),
    ("j1", "a new planet's town fights know no towns", S, "\ttown_fight.bind(civs)   # war-l4, SPACE\n", "", J, "test_join_a_town_fight_on_a_new_planet"),
    ("j2", "a hero who flew off ends his soldiers' fight", "sim/civs/civ_war.gd", "!= null and sim.online(pid) and", "!= null and sim.player(pid).present and", J, "test_join_a_town_fight_goes_on_without_the_hero"),
    ("j3 hud", "the hero card asks a town that is not there for its goods", "ui/survival_hud.gd", "\telif c != null:\n\t\t_show_short(c, sim)\n", "\telif true:\n\t\t_show_short(c, sim)\n", "test_space_banner", "scene_test_banner_home_in_danger"),
    ("j3 cancel", "the cancel key cancels on a planet where I have no town", "game/main.gd", "if selected_id != 0 and my_colony() != null:", "if selected_id != 0:", "test_space_banner", "scene_test_banner_home_in_danger"),
    ("j4 rows", "a planet sleeps in the middle of a fight in a town", R, "if not s.town_fight.rows.is_empty():", "if false:", J, "test_join_what_a_town_fight_keeps_awake"),
    ("j4 bags", "a planet sleeps while soldiers carry goods home", R, "for b in s.town_fight.bags:", "for b in []:", J, "test_join_what_a_town_fight_keeps_awake"),
    ("j5", "the calm after a knock-out stays at the home of a hero who flew off", "sim/creatures.gd", "if not sim.players[pid].present:   # SPACE: his place", "if false:   # SPACE: his place", J, "test_join_the_calm_goes_with_the_hero"),
    ("t2", "the trips test looks for a town's order on the ships' list", "tests/test_space_trips.gd", "([1, 0] if String(cmd.type) in ms[0].SHIP_ORDERS else [0, 1])", "[1, 0]", "test_space_tripcheck", "test_tripcheck_a_town_order_that_waited"),
    ("t3", "a town's order is lost when its planet wakes", R, "if _road_ok(u, got.sim, cmd):", "if _road_ok(u, got.sim, cmd) and String(cmd.type) in u.SHIP_ORDERS:", "test_space_tripcheck", "test_tripcheck_a_town_order_wakes_and_is_done"),
    ("t4", "the trips test calls every town order a change", "tests/test_space_trips.gd", '_known().hash["planet %d" % body] = _idle_hash(s)', "pass", "test_space_tripcheck", "test_tripcheck_a_town_order_that_waited"),
    ("h1", "a town he keeps takes no orders from afar", "sim/space/order_table.gd", ' "held_town": TOWN,', "", "test_space_held", "test_held_orders_from_afar"),
    ("h2 awake", "a ban sends towns home on the home planet only", U, '"pvp",\n\t"towns_home"]', '"pvp"]', "test_space_held", "test_held_a_ban_reaches_every_planet"),
    ("h2 asleep", "a ban never reaches a planet that sleeps", U, "		Rest.towns_home(self, pid)\n", "		pass\n", "test_space_held", "test_held_a_ban_reaches_every_planet"),
    ("h3", "a town he keeps gives no air on a toxic planet", S, "if held_towns != null and held_towns.air_near(", "if false and held_towns.air_near(", "test_space_held", "test_held_a_town_gives_air"),
    ("h3 broken", "a broken house still gives air", "sim/civs/held_towns.gd", "and not sim.town_fight.solid.fell(sid, Defs.tkey(int(b[1]), int(b[2]))):", "and true:", "test_space_held", "test_held_a_town_gives_air"),
    ("t5", "the trips test does not book what a town used asleep when its player comes back", "tests/test_space_trips.gd", "before = Census.add(before, _news_of(id, slept[id]))", "pass", "test_space_tripcheck", "test_tripcheck_a_player_back_on_a_sleeping_planet"),
    ("c1", "who is born or comes while a planet sleeps is dated from its first day", S, "p.colony.tick = maxi(0, tick - 1)", "pass", "test_space_books", "test_the_ages_of_who_came_asleep"),
    ("n1", "a player without a town names and steers other players' ships", M, "if pid >= 0 and int(r.pid) != pid:", "if false:", N, "test_space_orders_without_a_colony_beside_ships"),
    ("n2", "a player without a town unloads other players' ships", FL, "if int(r.pid) == pid and int(r.ph) == Ships.Ph.LOADING and int(r.from) == body and", "if int(r.ph) == Ships.Ph.LOADING and int(r.from) == body and", N, "test_space_orders_without_a_colony_beside_ships"),
    ("n3", "a refused ship order says nothing", FL, 'if why != "":\n\t\trefuse(u, pid, body, why)', "if false:\n\t\trefuse(u, pid, body, why)", N, "test_space_orders_without_a_colony"),
    # the space opening (lane space-open, items 2 to 5 and 7)
    ("o2a", "a rocket with no pad stays whole for ever", "sim/space/flights.gd", 'if int(r.get("pad", 0)) < 0 and int(r.get("apart", 0)) == 0:', 'if false:', "test_space_flights", "test_flights_a_ship_off_a_pad_is_taken_apart"),
    ("o2b", "its last parts are lost when the town has no room", "sim/space/flights.gd", "\t\tif left > 0:\n\t\t\treturn\n", "", "test_space_flights", "test_flights_parts_wait_for_room"),
    ("o3", "a lost pad takes the way home with it", "sim/space/flights.gd", 'if b == null and int(r.get("fuel", 0)) > 0:', 'if false:', "test_space_flights", "test_flights_a_lost_pad_leaves_the_way_home"),
    ("o4a", "Launch does not say who stays behind", "game/space_ui.gd", "_ask_stay(int(_ship(pad).id), here(), goal(), _launch.bind(pad, here()))", "_launch(pad, here())", "test_space_orders_ui", "scene_test_space_stay_behind"),
    ("o4b", "Send home does not say who stays behind", "game/space_ui.gd", "\t\telif _can_go_back(r):\n\t\t\t_ask_stay(id, int(r.to), _back(r), func(): send_home(Commands.space_launch(main.uni.tick, -id, _back(r), -1, -1)))", "\t\telif _can_go_back(r):\n\t\t\tsend_home(Commands.space_launch(main.uni.tick, -id, _back(r), -1, -1))", "test_space_orders_ui", "scene_test_space_stay_behind"),
    ("o5", "the load window does not say what is short", "ui/load_screen.gd", "\t_short = short_line(plan)\n", "", "test_space_orders_ui", "scene_test_space_pack_says_short"),
    ("o7", "no goal card for faster research", "sim/goals.gd", "\tif econ != null and econ.chartered():\n\t\treturn 4\n", "", "test_goals", "scene_test_goals_faster_research_by_the_choose_button"),
    # the second repair round of the wiring (lane space-wire-2)
    ("w1", "the fuel a crew pumped in is lost when the ship flies on its own", "sim/space/pad.gd", "var left := _hand_back(c, b, fuel_in(b))", "var left := _hand_back(c, b, 0)", "test_space_held", "test_held_pumped_fuel_comes_back"),
    ("w2 one", "of two lines from another planet only the last is shown", "game/planet_view.gd", "\t\t\t\t_late.append(line)", "\t\t\t\t_late = [line]", "test_space_orders_ui", "scene_test_space_news_from_everywhere"),
    ("w2 list", "lines from another planet are not in the list of messages", "game/planet_view.gd", "main.helper.events.feed(main.sim, main.me, s, from)", "pass", "test_space_orders_ui", "scene_test_space_news_from_everywhere"),
    ("w2 over", "a line covered at once is never read", "game/planet_view.gd", "\t\t\t_late.push_front(_said)\n", "", "test_space_orders_ui", "scene_test_space_news_from_everywhere"),
    ("w3", "a deal is answered for a town that sleeps", "net/lockstep.gd", 'if t == "deal" and body != 0 and on == null and', 'if false and t == "deal" and body != 0 and on == null and', "test_space_held", "test_held_a_deal_is_not_taken_asleep"),
    ("w4", "nobody hears that his order came to nothing while he was out", FL, "\t\tu.left[pid] = 0                 # it waited", "\t\tpass                 # it waited", "test_space_held", "test_held_an_order_of_one_who_left"),
    ("w4 save", "a save forgets who is to be told", U, 'sp["left"] = _left_rows()', "pass", "test_space_held", "test_held_an_order_of_one_who_left"),
    ("w4 early", "it is said before he can read it", FL, "const BACK_WAIT := 90 ", "const BACK_WAIT := -1 ", "test_space_held", "test_held_an_order_of_one_who_left"),
    ("w5", "a banned player's hero stands where his ship lands", FL, "var on: bool = u.online(pid)", "var on: bool = true", "test_space_net", "test_spacenet_a_ban_in_mid_flight"),
    # the town builds its electronics plant and alloy foundry (lane space-plants)
    ("p1 row", "the two plants are not in the build menu", "ui/contract.gd", "\tout.append_array(Defs.catalog_town_plants())   # Industry, after the material works\n", "", "test_space_plants", "scene_test_space_plants_menu"),
    ("p1 early", "the menu shows them before the charter", "ui/contract.gd", "\tif Defs.is_town_plant(id):\n\t\treturn is_unlocked(sim, id)\n", "", "test_space_plants", "scene_test_space_plants_menu"),
    ("p1 gate", "an order for one is taken without the research", "sim/colony.gd", " or Defs.is_town_plant(kind)) \\", ") \\", "test_space_plants", "scene_test_space_plants_menu"),
    ("p1 craft", "nobody works in one", "sim/defs.gd", "\telif TOWN_PLANTS.has(kind):\n\t\td = BUILDINGS_LEVELS[kind]\n", "", "test_space_plants", "test_space_plants_craft"),
    ("p1 firm", "a company puts one on the map", "sim/colony.gd", " or Defs.is_town_plant(base):", ":", "test_space_plants", "test_space_plants_only_the_player"),
    ("p1 picture", "the menu row has no picture", "ui/inventory.gd", "if tex == null and Defs.is_town_plant(id) and", "if false and", "test_space_plants", "scene_test_space_plants_pictures"),
    ("p1 map", "its place on the map has no picture", "game/art/levels_atlas.gd", "return plain if art.has(plain) or not LL.NEW_L1.has(kind) else \"site/2x2\"", "return plain", "test_space_plants", "scene_test_space_plants_pictures"),
    ("p2 hours", "glass, electronics and alloy have no hour at the state office", "sim/econ/government.gd", "for r in range(sl % DE.HOURS_PER_DAY, Defs.RES_COUNT, DE.HOURS_PER_DAY):", "for r in [sl % DE.HOURS_PER_DAY]:", "test_space_plants", "test_space_plants_office_hours"),
    ("p2 ask", "the state office does not hear what a plant needs", "sim/econ/government.gd", "ww = int(wants[r]) if not wants.is_empty() else 0", "ww = 0", "test_space_plants", "test_space_plants_town_asks"),
    ("p2 fetch", "what the town bought for a plant never arrives", "sim/econ/government.gd", "\t\t\t\t_store(e.market, hst, r, wg, gw)", "\t\t\t\tpass", "test_space_plants", "test_space_plants_town_asks"),
    ("p2 keep", "the town sells the electronics its rocket needs", "sim/colony.gd", "out[r] = maxi(out[r], int(made[r]))", "pass", "test_space_plants", "test_space_plants_town_asks"),
    ("p2 home", "a plant sent home goes on asking", "sim/colony.gd", " or _sent_home(b):", ":", "test_space_plants", "test_space_plants_town_asks"),
    ("p2 pad", "a rocket on order asks for nothing", "sim/colony.gd", "elif b.kind == Pad.KIND and Pad.busy(b):", "elif false:", "test_space_plants", "test_space_plants_pad_asks"),
    # half the crew stood free for a site that waits for goods nobody makes (lane space-open)
    ("k1 hold", "an open site holds half the crew whatever it waits for", "sim/citizens/host_colony.gd", "if _public_site_open() and (not _space_town() or _public_site_work()):", "if _public_site_open():", "test_space_hold", "test_crew_works_while_a_site_waits_for_glass"),
    ("k1 store", "goods in the store hold nobody for the site", "sim/citizens/host_colony.gd", "avail_up(b, r) if up else avail_for(b, r)) > 0:", "0) > 0:", "test_space_hold", "test_crew_works_while_a_site_waits_for_glass"),
    ("k1 build", "nobody is held to build a site that has it all", "sim/citizens/host_colony.gd", "\treturn not waits", "\treturn false", "test_space_hold", "test_a_site_hands_can_serve_still_holds_half"),
    # the ground against ships overhead, and shells from above (lane orbit-4)
    ("o4 reload", "a launcher needs no time to reload", "sim/army/defences.gd", "\t\tt_ready[i] = now + G_CD[GUN_SKY]\n", "", "test_orbit_ground", "test_orbit_ground_rounds_and_reload"),
    ("o4 rounds", "a shot at the sky costs no round", "sim/army/defences.gd", " or not radar_near(t_key[i], pid) or not _spend(i, now):", " or not radar_near(t_key[i], pid):", "test_orbit_ground", "test_orbit_ground_rounds_and_reload"),
    ("o4 radar", "a launcher shoots without a radar post", "sim/army/defences.gd", " or not radar_near(t_key[i], pid) or not _spend(i, now):", " or not _spend(i, now):", "test_orbit_ground", "test_orbit_ground_needs_radar"),
    ("o4 map", "a launcher aims at soldiers on the map", "sim/army/defences.gd", "\tif cm == 0:\n\t\treturn -1            # the sky launcher: nothing on the map is ever its target\n\tvar rng: int = _reach(i, g)\n", "\tif cm == 0:\n\t\tcm = _ALL_BUT_PLANE\n\tvar rng: int = maxi(_reach(i, g), 10 * AD.SUB)\n", "test_orbit_ground", "test_orbit_ground_never_aims_at_the_map"),
    ("o4 owner", "another player's launcher shoots for you", "sim/army/defences.gd", "if t_pid[i] != pid or now < t_ready[i] or", "if now < t_ready[i] or", "test_orbit_ground", "test_orbit_ground_counts_own_launchers"),
    ("o4 down", "a launcher that is knocked down still shoots", "sim/army/defences.gd", " or _gun(i) != GUN_SKY or not _piece_ok(i):", ":", "test_orbit_ground", "test_orbit_ground_knocked_down"),
    ("o4 rebuilt", "a launcher another player built on the tile shoots for the old owner", "sim/army/defences.gd", " or _gun(i) != GUN_SKY or not _piece_ok(i):", " or _gun(i) != GUN_SKY:", "test_orbit_ground", "test_orbit_ground_knocked_down"),
    ("o4 five", "more than five guns count against one fall", "sim/army/defences.gd", "if guns >= FALL_GUNS_MAX:", "if false:", "test_orbit_ground", "test_orbit_ground_fall_guns_five_at_most"),
    ("o4 fall rounds", "a gun that shoots at a fall spends no round", "sim/army/defences.gd", "if dx * dx + dy * dy <= rng * rng and _spend(i, now):", "if dx * dx + dy * dy <= rng * rng:", "test_orbit_ground", "test_orbit_ground_fall_guns"),
    ("o4 fall kind", "every big gun shoots at a fall", "sim/army/defences.gd", "_gun(i) != GUN_AA or", "_gun(i) < GUN_AA or", "test_orbit_ground", "test_orbit_ground_fall_guns"),
    ("o4 fall owner", "the guns of a player who is not attacked count", "sim/army/defences.gd", "if t_pid[i] != pid or _gun(i) != GUN_AA", "if _gun(i) != GUN_AA", "test_orbit_ground", "test_orbit_ground_fall_guns"),
    ("o4 fall radar", "an AA gun without radar reaches as far", "sim/army/defences.gd", "var rng: int = _reach(i, GUN_AA)", "var rng: int = G_RNG[GUN_AA]", "test_orbit_ground", "test_orbit_ground_fall_guns"),
    ("o4 fall down", "an AA gun another player built on the tile counts for the old owner", "sim/army/defences.gd", "_gun(i) != GUN_AA or not _piece_ok(i) or", "_gun(i) != GUN_AA or", "test_orbit_ground", "test_orbit_ground_knocked_down"),
    ("o4 own", "a shell hurts the shooter's own soldiers", "sim/army/combat.gd", "var hm: int = spatial.fpres & HOSM[fa]     # only hostile", "var hm: int = spatial.fpres     # only hostile", "test_orbit_ground", "test_orbit_ground_shell_hits_soldiers"),
    ("o4 war", "a shell does not ask the war rule", "sim/army/combat.gd", "if PVPF[fa * AD.FACTION_MAX + faction[w]] != 0 and not _pvp_lands(fa, AD.faction_pid(faction[w]), kf):", "if false:", "test_orbit_ground", "test_orbit_ground_shell_asks_the_war_rule"),
    ("o4 era", "a shell does not ask the era rule", "sim/army/combat.gd", "not _pvp_lands(fa, AD.faction_pid(faction[w]), kf):", "not _pvp_lands(fa, AD.faction_pid(faction[w]), 0):", "test_orbit_ground", "test_orbit_ground_shell_era_rule"),
    ("o4 turret", "a shell from above hurts a gun turret", "sim/army/combat.gd", "var skf := AD.F_FIXED if above or K_CLS", "var skf := AD.F_FIXED if K_CLS", "test_orbit_ground", "test_orbit_ground_shell_never_hits_buildings"),
    ("o4 wall", "a shell from above hurts a wall", "sim/army/combat.gd", "if (shells[b + SH_FL] & 1) != 0 and los != null", "if los != null", "test_orbit_ground", "test_orbit_ground_shell_never_hits_buildings"),
    ("o4 left shooter", "the shell of a player who left still hits", "sim/army/combat.gd", "if above and AD.faction_pid(fa) >= 0 and not _in_game(AD.faction_pid(fa)):", "if false:", "test_orbit_ground", "test_orbit_ground_shell_when_a_player_left"),
    ("o4 left target", "a shell hits the soldiers of a player who left", "sim/army/combat.gd", "if above and AD.faction_pid(faction[w]) >= 0 and not", "if false and not", "test_orbit_ground", "test_orbit_ground_shell_when_a_player_left"),
    ("o4 nobody", "a shell stays in the air for ever where no soldier is", "sim/army/combat.gd", "\tif live == 0:\n\t\treturn               # nobody to hit", "\tif false:\n\t\treturn               # nobody to hit", "test_orbit_ground", "test_orbit_ground_shell_with_nobody_there"),
]
if len(sys.argv) > 2:
    OLD = [o for o in OLD if o[0].split()[0] in sys.argv[2:]]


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
