#!/usr/bin/env bash
# Lane lockstep-xplat: same command stream -> same state hashes on every OS / CPU. Downloads Godot 4.7.2 for the
# runner (Linux x86_64, Windows win64 console exe under Git Bash, macOS universal), imports, then:
#   MODE=replay (default): tools/lockstep_replay.gd on each of FIXTURES (default the five committed fixtures:
#     tools/fixtures/lockstep_xplat.json = seed 11 balance player, tools/fixtures/lockstep_xplat_town.json = the
#     sandbox town driven by two lockstep bots, tools/fixtures/lockstep_xplat_army.json = the N=1 army fixture: walls,
#     a gate, a tower, squads with patrol / guard / focus / engage, a bandit band, tools/fixtures/lockstep_xplat_cit_town.json = a citizens town (8 families) that signs the charter at tick 54000 (lane charter-handover), tools/fixtures/lockstep_xplat_transport.json = ports, a ship line, a plane line, a plane letter and a refused ship letter (lane v023-k, tools/transport_xplat_fixture.gd); FIXTURE=one overrides), RUNS times each, all in parallel (default 2:
#     same-OS repeatability), EVERY (1800) ticks per checkpoint, optional DENSE=A-B:M. Logs
#     xplat_out/<os>_<fixture name>_run<N>.log (full, with the per-part lines); per fixture prints the XPLAT
#     tick/rec/end lines of run 1, "XPLAT [<name>] runs equal: yes|NO", checkpoints and "XPLAT [<name>] ok|BAD"; then
#     "script errors: N" and "XPLAT ok" (every fixture ok) / "XPLAT BAD".
#   MODE=record (Linux): tools/lockstep_record.gd (START=survival|town, default survival) for each seed in SEEDS
#     (default "11"), MINUTES (150) game minutes,
#     in parallel, on this tree (fixture xplat_out/fixture_<seed>.json.gz) AND on a copy whose sim/colony.gd only gains
#     a static counter of idle-budget hits (exact idle_budget_hits; its hashes must equal the real tree's), then
#     replays each fixture here (JSON round trip vs the recorder's own hashes). Prints REC end + REC dawns (call drops
#     at pop >= 40 and their exact idle-budget hits, from the count copy) + XPLAT end/match lines. Fixture file:
#     xplat_out/fixture_<seed>.json.gz (survival) or fixture_town_<seed>.json.gz.
# Run from the repo root. Results: grep "^XPLAT\|^REC" in the log; full logs are the artifacts.
# Linux:   cloudtest --committed --timeout 60 --artifacts "xplat_out/**" -- "bash tools/cloud_lockstep_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 60 --artifacts "xplat_out/**" -- "bash tools/cloud_lockstep_xplat.sh"
# Record:  cloudtest --committed --timeout 120 --artifacts "xplat_out/**" -- "MODE=record SEEDS='3 11 14' MINUTES=480 bash tools/cloud_lockstep_xplat.sh"
#   (made the committed fixture: seed 11, 480 game min; gunzip xplat_out/fixture_11.json.gz to tools/fixtures/lockstep_xplat.json)
# Town:    cloudtest --committed --timeout 120 --artifacts "xplat_out/**" -- "MODE=record START=town SEEDS=11 MINUTES=150 bash tools/cloud_lockstep_xplat.sh"
#   (made the committed tools/fixtures/lockstep_xplat_town.json with SEEDS='11 3' MINUTES=200: seed 3, 360000 ticks,
#   51055 cmds, pop 36 -> 93; = fixture_town_3.json.gz unzipped, plus the count copy's exact "drops" / end idle counts).
#   Re-recorded 12-09 after merging main 73666a3 (v0.1.5 + charter + tradeperf changed the game): seed 11 480 min
#   (fixture_11), town seed 3 200 min = count_town_3.json.gz (51054 cmds, pop 36 -> 99); recorder_match diff=0 both)
#   Re-recorded 12-10 on army-int after wire-b2 raids + stone_gate fix (wire-d6, run 20261210-140750-6869d9): seed 11
#   480 min = fixture_11 (12773 cmds, end hash 1348778201, pop 20), town seed 3 200 min = count_town_3.json.gz (51054
#   cmds, end hash 841247872, pop 36 -> 98); recorder_match diff=0 both, count copy same hashes both)
#   Re-recorded 12-10 on lane/v020-int 60ef27e7 (rc2 v0.1.10 + army-int + goal-cards, run 20261210-161353-731635):
#   seed 11 480 min = fixture_11 (12773 cmds, end hash 1348778201, pop 20; byte-identical to the army-int file),
#   town seed 3 200 min = count_town_3.json.gz (51054 cmds, end hash 745731348, pop 98), army = end hash 2959945038
#   at tick 9000; recorder_match diff=0 all three, script errors 0)
#   Re-recorded 12-10 on lane/v021-tech (v0.2.1: the sandbox now unlocks the 16 modern tech nodes too, run
#   20261210-201657-3d99f6): town seed 3 200 min = count_town_3.json.gz (51054 cmds, end hash 2653343472, pop 98),
#   army = end hash 3929138251 at tick 9000 (both start from a sandbox town); seed 11 fixture unchanged (not sandbox);
#   recorder_match diff=0 both, count copy same hashes, script errors 0)
#   Re-recorded 12-10 on lane/v021-modern 18f8bb53 (cit_town only; it was recorded on v020-int d90b7605 before
#   v021-tech's sandbox unlock, run 20261210-215114-820290): MODE=record START=cit_town SEEDS=11 MINUTES=60 =
#   fixture_cit_town_11.json.gz (end hash 577737832 at tick 108000, pop 45); recorder_match diff=0; the other three
#   fixtures replayed ok in the same run)
#   Re-recorded 12-10 on lane/v021-modern 58163aa3 (L3 modern resources/deposits + L18 + forward-merge of v020-int
#   7a62a3fc, run 20261210-222448-22b2eb), all four in one run: seed 11 480 min = fixture_11 (12636 cmds, end hash
#   1006339759, pop 20); START=town seed 3 200 min = count_town_3 (51054 cmds, end hash 3179989964, pop 98);
#   START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 767964738, pop 45); army = end hash 3360088904 at
#   tick 9000; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-11 on lane/v021-crew a3787313 (crew takes army jobs first + bug 14 settlers skip unreachable
#   tiles, run 20261211-100503-0e3f82), three of four (survival fixture_11 unchanged): START=town seed 3 200 min =
#   count_town_3 (50866 cmds, end hash 4099161410, pop 91); START=cit_town seed 11 60 min = fixture_cit_town_11
#   (end hash 611631564, pop 37); army = end hash 2235879456 at tick 9000; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-11 on lane/v021-ladder c9c6e0db (army re-picks staggered by unit id, run 20261211-121452-8392e8),
#   all four in one run: seed 11 480 min = fixture_11 (12750 cmds, end hash 1928533220, pop 20; byte-identical to the
#   file in the tree); START=town seed 3 200 min = count_town_3 (50866 cmds, end hash 4099161410, pop 91);
#   START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 611631564, pop 37; byte-identical); army = end hash
#   2524564848 at tick 9000; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-11 on lane/v021-ladder2 4a80821a (kill re-thinks staggered over 3 ticks, blocked rows retry every
#   2nd tick, closing rows act every 3rd tick; run 20261211-135358-0936e8), all four in one run: seed 11 480 min =
#   fixture_11 (12750 cmds, end hash 1928533220, pop 20; army part hashes differ from minute 153); START=town seed 3
#   200 min = fixture_town_3 (50866 cmds, end hash 4099161410, pop 91; army part differs from minute 124);
#   START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 611631564, pop 37; byte-identical); army = end hash
#   284236576 at tick 9000; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-11 on lane/v021-ladder3 623f9d87 (per-tick pick budget of 32 look re-picks, hot rows walking in
#   act every 3rd tick; run 20261211-145530-97c4fc), all four in one run: seed 11 480 min = fixture_11 (end hash
#   1928533220, pop 20; byte-identical); START=town seed 3 200 min = fixture_town_3 (end hash 4099161410, pop 91;
#   byte-identical); START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 611631564, pop 37;
#   byte-identical); army = end hash 1506364057 at tick 9000; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-11 on lane/v021-ladder4 2676422f (morale on a 2 s phase by unit id; run 20261211-172026-9151cb),
#   all four in one run: seed 11 480 min = fixture_11 (12735 cmds, end hash 2629725571, pop 20); START=town seed 3
#   200 min = fixture_town_3 (50866 cmds, end hash 919654596, pop 91); START=cit_town seed 11 60 min =
#   fixture_cit_town_11 (end hash 4146338052, pop 37); army = end hash 735763414 at tick 9000; recorder_match diff=0
#   on all, script errors 0)
#   Re-recorded 12-14 on lane/v023-freight1 04a6fa94 (freight = 22nd good in the chartered economy; run
#   20261214-221651-88c210): START=town seed 3 200 min = fixture_town_3 (end hash 1676604923, pop 91); START=cit_town
#   seed 11 60 min = fixture_cit_town_11 (end hash 3840220020, pop 37); army = end hash 421148533 at tick 9000;
#   transport town seed 14 (end hash 2313716391); seed-11 fixture unchanged (still matched); recorder_match diff=0
#   on all, script errors 0)
#   Re-recorded 12-15 on lane/v023-freight3 ad5b654f (transport only: chartered-town ships now link to freight lines
#   and burn fuel; run 20261215-082923-a70c65): town seed 14, same 28 cmds, burned 227 -> 281, end hash 1361370841;
#   recorder_match diff=0, replay ok, script errors 0)
#   Re-recorded 12-15 on lane/v024-levels-b 8a7cca0a (RES_COUNT 22 -> 27: every colony per-good array gains 5 zero
#   slots, so every hash moves; the command streams are byte-identical; run 20261215-083831-d0b341): seed 11 480 min =
#   fixture_11 (12735 cmds, end hash 2623385310, pop 20), START=town seed 3 200 min = fixture_town_3 (50866 cmds, end
#   hash 4103805856, pop 91), START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 1947933773, pop 37), army
#   = end hash 2706715481 at tick 9000, transport town seed 14 = end hash 47852347; recorder_match diff=0 on all,
#   script errors 0)
#   Re-recorded 12-16 on lane/v024-int 6647073f (merge of v022-int 1460a848 + v024-levels-b; run
#   20261216-070050-6ca986): all fixtures re-recorded with the levels-b recipe; only transport changed: town seed 14,
#   same 28 cmds, burned 281 (freight3 fuel) with the 27-good padding, end hash 2477158471; survival / town / cit_town
#   / army / pvp byte-identical to levels-b's; recorder_match diff=0 on all, guide_test 4 passed, script errors 0)
#   Re-recorded 12-16 on lane/v024-lv-c c071e1c7 (LV-C: econ goods 22 -> 28 with the level goods, level-table
#   multipliers, building levels in the economy; run 20261216-090610-badf15): START=town seed 3 200 min =
#   fixture_town_3 (50866 cmds, end hash 3776370449, pop 91), START=cit_town seed 11 60 min = fixture_cit_town_11
#   (end hash 136392471, pop 37; first diff after the charter), army = end hash 1171120784 at tick 9000, transport
#   town seed 14 (28 cmds, end hash 1689500671); command streams byte-identical, only hashes moved; survival
#   fixture_11 and pvp unchanged (still matched); recorder_match diff=0 on all, guide_test 4 passed, script errors 0)
#   Re-recorded 12-16 on lane/v024-merge-cd 0566f03d (charter firms capped at their building's level, the 9-day
#   grace and the post-grace taper / wind-down; run 20261216-112628-7f7736): only START=cit_town seed 11 60 min =
#   fixture_cit_town_11 moved (end hash 1447310995 at tick 108000, pop 37; same cmds; first diff at tick 55800, 1800
#   ticks after the charter at 54000); survival / town / army / transport / pvp unchanged; recorder_match diff=0)
#   Re-recorded 12-16 on lane/v024-wire b9432040 (lv-cit's unlock_all TRANSPORT_NODES, the citizen upgrade pass and
#   3x3 plots, plus place-at-level / grow_anchor; the merge had kept fit's town / cit_town / army fixtures; runs
#   20261216-131505-480a7b, -131520-b8d9e9, -131535-c84159): START=town seed 3 200 min = fixture_town_3 (50866 cmds,
#   end hash 1130014147, pop 91), START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 119259275, pop 37),
#   army = end hash 249107524 at tick 9000; command streams byte-identical, only hashes moved; recorder_match diff=0
#   on all, script errors 0)
#   Re-recorded 12-16 on lane/fs-econ-2 b3286675 (lane fs-econ: the charter keeps the store's building materials,
#   the first entry round at day 3 and the state posting back yielded public jobs; run 20261216-121013-91f236):
#   only START=cit_town seed 11 60 min = fixture_cit_town_11 moved (end hash 3093844342 at tick 108000, pop 37; same
#   cmds; first diff at tick 55800, 1800 ticks after the charter at 54000); recorder_match diff=0, script errors 0)
#   Re-recorded 12-16 on lane/fs-econ-3 0898211f (the CPI prices a basket good at its last household sale, carried
#   forward (stats.cpx + cpx_r ring); a chartered citizens town keeps the state's reserve and open public site need
#   out of workshop draws (avail_for); run 20261216-165728-51185e): the sandbox/town starts are chartered at tick 0,
#   so all four chartered fixtures moved from their first sample, same cmds: START=town seed 3 200 min =
#   fixture_town_3 (end hash 1508401844, pop 91; count copy same hashes); START=cit_town seed 11 60 min =
#   fixture_cit_town_11 (end hash 3188597171, pop 37; first diff at tick 55800, 1800 after the charter); army = end
#   hash 1565576633 at tick 9000; transport town seed 14 (28 cmds, end hash 2046549557); seed-11 survival fixture
#   unchanged; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-17 on lane/fs-rc e3c6c29c (fs-fix-econ 466f8072 + fs-fix-ui c02637d4 merged; fs-fix-econ's econ
#   fixes had already moved the four chartered fixtures on its own branch; run 20261217-015820-f157fc), same cmds:
#   town seed 3 end hash 2214384835 (pop 91; count copy same hashes); cit_town seed 11 end hash 3245695563 (pop 37);
#   army end hash 3703182841 at tick 9000; transport town seed 14 (28 cmds) end hash 316803646; survival unchanged;
#   recorder_match diff=0 on all four, script errors 0)
#   Re-recorded 12-18 on lane/navy-n13 2d5efae0 (navy-n9 + main v0.2.5 merged: unlock_all(true) now opens the
#   navy/transport tech, plus the haul stall fix (5n+1 rows) in sim/industry.gd _haul_row; head with sim/tech.gd
#   and sim/industry.gd at 52ce4540 replays all four at diff=0, run 50306565643), same cmds: town seed 3 end hash
#   213342931 (pop 91; count copy same hashes); cit_town seed 11 end hash 4227396894 (pop 37); army end hash
#   635932697 at tick 9000; transport town seed 14 (28 cmds) end hash 220644990; survival and PVP unchanged;
#   recorder_match diff=0 on all four, script errors 0)
#   Re-recorded 12-21 on lane/perf-late f6207a3d (transport only: the delivered-freight log keeps the newest delivery
#   of each line and the hash counts every delivery (freight_count), so transport.canonical() changed; run
#   20261221-203136-678952): town seed 14, same 28 cmds, same facts (burned 281, fseq 271), end hash 1047255570; per
#   sample only d.transport + the last state_array element (transport.canonical) moved; survival, town, cit_town,
#   army, PVP, ship, navy, air unchanged; recorder_match diff=0, script errors 0)
#   Re-recorded 12-16 on lane/v024-carry 0f995e91 (merge of fs-final c7c4ea4b into v024-simp: the v0.2.4 levels sim
#   plus fs-econ-3 / fs-perf; both sides had moved the chartered fixtures; runs 20261216-193058-d54430, -193114-b000dd,
#   -193129-541242, -193144-7fc78a): START=town seed 3 200 min = fixture_town_3 (50866 cmds, end hash 3254363427,
#   pop 91), START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 555980020, pop 37), army = end hash
#   2742235255 at tick 9000, transport town seed 14 (28 cmds, end hash 1396394504; guide.js / GUIDE.md regenerated
#   byte-identical, guide_test 4 passed); command streams byte-identical, only hashes moved; survival fixture_11
#   (end hash 2623385310) and pvp on/off re-recorded byte-identical; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-21 on lane/lv-port c1e4dfa9 (merge of v024-carry 977a57cd, the building levels, onto main
#   ac6a368d: navy/air/look; runs 20261221-195233-2672ae, -195248-09eb86, -195303-c8fa23, -195318-d01f09,
#   -195348-10b4f4): START=town seed 3 200 min = fixture_town_3 (50866 cmds, end hash 209637248, pop 91),
#   START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 3826204125, pop 37), army = end hash 399146444 at
#   tick 9000, transport town seed 14 (28 cmds, end hash 1811397457; guide.js regenerated: the merge had kept main's
#   guide.js next to the merged GUIDE.md, guide_test 4 passed); command streams byte-identical to the old fixtures,
#   only hashes moved; survival fixture_11 end hash 2623385310 unchanged (part hashes re-recorded); recorder_match
#   diff=0 on all, script errors 0)
#   Re-recorded 12-21 on lane/wave-a 4366942f (building levels + main-next's freight count in the transport hash; run
#   20261222-012244-ac3869), transport only: town seed 14 (28 cmds, end hash 2180852979). Command stream and facts are
#   the same as in both parents' files; against lane/lv-port's file only the transport part moved. The other four
#   replayed ok unchanged in the same run; recorder_match diff=0, script errors 0)
#   Re-recorded 12-22 on lane/wave-a2 43e559c8 (runs 20261222-030222-b43fa9, 20261222-030251-a0d4fe, 20261222-030317-2ea500,
#   transport 20261222-023504-700669): lane econ-food's rules moved the four chartered fixtures. The News module saves
#   the food watch (food_r, food_low) from the first day of every charter; in a citizens town the food a family buys is
#   its own, and the state office trades stored meals at the market's rate. Proof it was only that merge: each merge
#   commit of the branch replayed (run 20261222-030200-a8dea6): towers-grow's still matches the old files, econ-food's
#   8641695f gives the new hashes, play-fix, pacts-3, notable and the tip give the same. START=town seed 3 200 min
#   = fixture_town_3 (50866 cmds, end hash 259184321, pop 91), START=cit_town seed 11 60 min = fixture_cit_town_11
#   (end hash 771501273, pop 37), army = end hash 2816847680 at tick 9000, transport town seed 14 (28 cmds, end hash
#   4117746694). Command streams identical, only hashes moved; survival fixture_11 and pvp on/off replayed ok
#   unchanged; recorder_match diff=0 on all, script errors 0)
#   Re-recorded 12-22 on lane/econ-levels cda7a875c (run 20261222-090120-4280be), cit_town only: after the charter,
#   crew whose food crate has no berries left near it look round their own home (host_colony.gd _crew_food_home).
#   Proof it was only that commit: its parent 63e95fe3e replays the old file ok on Linux and Windows (runs
#   20261222-082733-6339a1, 20261222-082749-d58feb), cda7a875c gives the new hash on both (20261222-085429-5bc747,
#   20261222-085445-6ed534). START=cit_town seed 11 60 min = fixture_cit_town_11 (end hash 3832949689, pop 37).
#   Command stream identical, only hashes moved, from the first sample after the charter; survival, town, army and
#   transport replayed ok unchanged; recorder_match diff=0, script errors 0)
#   Re-recorded 12-22 on lane/join-4 d4b471bc8 (run 20261223-005645-b5807d), cit_town only: hand gathering skips a bush
#   nobody can reach, and crew berries go to the public stores (a237c87f4). Proof it was only that commit: the old file
#   replays ok on its parent 622c768c3 and differs from a237c87f4 on, with one and the same new hash there, at
#   a442a6a8b, 71aa94869 and 65fb7d6ea (run 20261223-005728-a9752d). START=cit_town seed 11 60 min =
#   fixture_cit_town_11 (end hash 1434599152, pop 37). recorder_match diff=0, script errors 0)
#   Re-recorded 12-23 on lane/join-5b a72cba77d, town and cit_town (Linux and Windows replays gave the same new hashes,
#   runs 20261223-202313-d81e7f, 20261223-202329-f8b5db; recorder_match diff=0 on both, script errors 0):
#   - START=town seed 3 200 min (run 20261223-202346-5ce29b) = fixture_town_3 (end hash 243383673, pop 92), 185 of 200
#     rows. Rule 36d39fe5d: night stalkers leave a hero alone for 30 s after a knock-out. Row 1 (tick 1800) differs only
#     in hero_guard and the hero's health, rows 2 to 16 are the old ones, from tick 30600 the night creatures and the
#     dice go another way; the player's 23 gather commands out of 50866 that aim 1 unit beside follow from that.
#   - START=cit_town seed 11 60 min (run 20261223-202402-5bac57) = fixture_cit_town_11 (end hash 80659746, pop 37), only
#     the last row (tick 108000). Rule 64d4f777c (entry.gd _clear_run): one quarter after the charter the entry pass
#     waits at stage 1, where the last quarter's leftover numbers are no longer saved or hashed. Commands identical.
#   survival, army and transport replayed ok unchanged.
#   Re-recorded 12-24 on lane/v031-join 7b19eb070 (v0.3.1's rules; run 20261224-092849-daa797): town seed 3 200 min (end hash
#   1568526049), army (1806614412 at tick 9000), cit_town seed 11 60 min (3122715026), transport town seed 14
#   (4210000067). Moved between 986feb97a and 5e460aafb, by nothing after it. The old files replayed there with the same
#   hashes on Linux and Windows (20261224-092849-daa797, 20261224-092911-6a1477). Command streams identical, only hashes
#   moved; recorder_match diff=0, script errors 0; survival and pvp on/off replayed ok unchanged.
#   Re-recorded 12-24 on lane/space-join 3552d82c7 (v0.3.1 with space, run 20261224-100838-52a968), cit_town only: 12 of
#   60 rows, the end hash 3122715026 and every command are the same. bd45ef9f1 puts the town's open public jobs and the
#   bushes it leaves alone in the hash, only while there are any; without those two entries all 60 rows were equal
#   (20261224-081114-716bfa). recorder_match diff=0, script errors 0; the others replayed ok unchanged.
#   Re-recorded 12-24 on lane/v032-join 6aa16787d (v0.3.2's rules; run 20261224-202547-bf3683): town seed 3 200 min (end hash
#   725013865), army (4208995627 at tick 9000), cit_town seed 11 60 min (3341920785), transport town seed 14 (1136640489).
#   The old files played back at each merge (run 20261224-210025-ae2926) moved at: bffbabac2 stone-dry (army, transport,
#   town), d4f6adfcb rock-path (town again), and between ecbbfd27b and 06d2ed4c1 (births, reach-3, births-fix: cit_town).
#   No later merge moves them. The town's recorder also gives other commands now, so its new end hash is not the old
#   file's played back (1020726622). recorder_match diff=0, script errors 0; survival, letters, navy, ship and air
#   replayed ok unchanged.
#   Re-recorded 12-25 on lane/space-032 784e7b3fc (v0.3.2 with space, run 20261225-000347-6b8a43), cit_town only: 12 of 60
#   rows, the end hash 3341920785 and every command are the same. The reason is bd45ef9f1 again (above): without its
#   entries v0.3.2's own file plays here with diff=0 (20261224-234633-7da6a1). recorder_match diff=0, script errors 0;
#   survival, town, army, transport and pvp on/off replayed ok unchanged (20261224-232935-437586).
#   Re-recorded 12-25 on lane/v034-join aa2dbe573 (run 20261225-181333-55c6c0), cit_town seed 11 60 min only (end hash
#   197388941, pop 37), all 60 rows from tick 1800. Rule a885a0bb4 (closed-in): a person shut in between buildings, here
#   inside a warehouse, walks out over them. Commands identical; recorder_match diff=0, script errors 0; survival, town,
#   army and transport replayed ok unchanged.
# Army:   cloudtest --committed --timeout 60 --artifacts "xplat_out/**" -- "MODE=army_record bash tools/cloud_lockstep_xplat.sh"
#   (MODE=army_record: tools/army_xplat_fixture.gd --scenario=army -> xplat_out/lockstep_xplat_army.json, replayed
#   here; copy it to tools/fixtures/ to commit. Regenerate after the army wiring changes the game.)
# macOS (no cloudtest): .github/workflows/lockstep-xplat.yml, push a ci/lockstep-xplat* branch (all three OSes).
set -u
MODE=${MODE:-replay}
RUNS=${RUNS:-2}
EVERY=${EVERY:-1800}
DENSE=${DENSE:-}
FIXTURES=${FIXTURE:-res://tools/fixtures/lockstep_xplat.json res://tools/fixtures/lockstep_xplat_town.json res://tools/fixtures/lockstep_xplat_army.json res://tools/fixtures/lockstep_xplat_cit_town.json res://tools/fixtures/lockstep_xplat_transport.json}
START=${START:-survival}
PFX=""
[ "$START" = "town" ] && PFX="town_"
[ "$START" = "cit_town" ] && PFX="cit_town_"
SEEDS=${SEEDS:-11}
MINUTES=${MINUTES:-150}
OUT=xplat_out
mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "XPLAT BAD"; exit 1 ;;
esac
# XPLAT_GODOT=<binary>: use this Godot; the tree is already imported (after tools/cloud_suite.sh in the same job).
[ -z "${XPLAT_GODOT:-}" ] || G=$XPLAT_GODOT
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "XPLAT BAD"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "XPLAT BAD"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G"
git log --oneline -1 2>/dev/null
# Hang guard (L11-fix): a parse error in a script a runner loads stops it before quit(), and headless Godot then idles
# until the cloud job times out (gate run 48719070686 sat 60 min). gd_run <log> <godot args...> runs Godot with its
# output in <log>, kills it at the first "Parse Error"/"Compile Error" line (or after GD_MAX_MIN minutes) and says so.
# Passing runs never print those lines (any SCRIPT ERROR already fails the check), so they are unchanged.
GD_MAX_MIN=${GD_MAX_MIN:-45}
gd_run() {
	local log=$1 pid n=0
	shift
	"$G" "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 2
		n=$((n + 2))
		if grep -q "Parse Error\|Compile Error" "$log" 2>/dev/null; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL parse error, Godot killed: $log"
			grep -m3 -A2 "Parse Error\|Compile Error" "$log"
			break
		fi
		if [ "$n" -ge $((GD_MAX_MIN * 60)) ]; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL no exit after $GD_MAX_MIN min, Godot killed: $log"
			break
		fi
	done
	wait "$pid" 2>/dev/null
	return 0
}
if [ -z "${XPLAT_GODOT:-}" ]; then
	bash tools/godot_import.sh "$G" . "$OUT/import_$OSN.log" || { echo "XPLAT BAD"; exit 1; }
fi

if [ "$MODE" = "army_record" ]; then
	ABS=$(pwd)
	gd_run "$OUT/army_record.log" --headless --path . -s tools/army_xplat_fixture.gd -- --scenario=army \
		--out="$ABS/$OUT/lockstep_xplat_army.json"
	grep -h "^GEN" "$OUT/army_record.log"
	gd_run "$OUT/army_replay.log" --headless --path . -s tools/lockstep_replay.gd -- \
		--fixture="$ABS/$OUT/lockstep_xplat_army.json" --every=300 --parts=0
	grep -h "^XPLAT end\|^XPLAT recorder_match\|XPLAT rec tick=[0-9]* DIFF" "$OUT/army_replay.log" | head -5
	ERRS=$(cat "$OUT/army_record.log" "$OUT/army_replay.log" | grep -c "SCRIPT ERROR")
	echo "script errors: $ERRS"
	grep -h -A3 "SCRIPT ERROR" "$OUT/army_record.log" "$OUT/army_replay.log" | head -20
	exit 0
fi

if [ "$MODE" = "record" ]; then
	ABS=$(pwd)
	rm -rf ../count_src && mkdir ../count_src
	tar --exclude=./xplat_out --exclude=./.godot -cf - . | (cd ../count_src && tar -xf -)
	# The counter: one static var + one increment where Colony._think returns because the idle budget is used up.
	sed -i 's/^\tif _idle_left == 0:$/\tif _idle_left == 0:\n\t\tidle_hits_dbg += 1/' ../count_src/sim/colony.gd
	printf '\nstatic var idle_hits_dbg := 0   # lockstep-xplat count copy only\n' >> ../count_src/sim/colony.gd
	grep -n -A1 "if _idle_left == 0:" ../count_src/sim/colony.gd
	bash tools/godot_import.sh "$G" ../count_src "$OUT/import_count.log" || { echo "XPLAT BAD"; exit 1; }
	for sd in $SEEDS; do
		gd_run "$OUT/record_$sd.log" --headless --path . -s tools/lockstep_record.gd -- --mp --seed="$sd" --minutes="$MINUTES" \
			--every="$EVERY" --start="$START" --out="$ABS/$OUT/fixture_$PFX$sd.json.gz" &
		(cd ../count_src && G="$ABS/$G" gd_run "$ABS/$OUT/count_$sd.log" --headless --path . -s tools/lockstep_record.gd -- --mp \
			--seed="$sd" --minutes="$MINUTES" --every="$EVERY" --start="$START" --out="$ABS/$OUT/count_$PFX$sd.json.gz") &
	done
	wait
	for sd in $SEEDS; do
		gd_run "$OUT/replay_$sd.log" --headless --path . -s tools/lockstep_replay.gd -- --mp \
			--fixture="$ABS/$OUT/fixture_$PFX$sd.json.gz" --every="$EVERY" &
	done
	wait
	for sd in $SEEDS; do
		echo "== seed $sd"
		grep -h "^REC types" "$OUT/record_$sd.log"
		grep -h "^REC end\|^REC charter" "$OUT/record_$sd.log" "$OUT/count_$sd.log"
		grep -h "^REC dawn" "$OUT/count_$sd.log"
		A=$(grep "^REC tick=\|^REC end" "$OUT/record_$sd.log" | sed -E 's/.*hash=([0-9-]+).*/\1/' | tr '\n' ' ')
		B=$(grep "^REC tick=\|^REC end" "$OUT/count_$sd.log" | sed -E 's/.*hash=([0-9-]+).*/\1/' | tr '\n' ' ')
		[ -n "$A" ] && [ "$A" = "$B" ] && echo "REC count copy same hashes: yes" || echo "REC count copy same hashes: NO ($A | $B)"
		grep -h "^XPLAT end\|^XPLAT recorder_match\|XPLAT rec tick=[0-9]* DIFF" "$OUT/replay_$sd.log" | head -5
		ls -l "$OUT/fixture_$PFX$sd.json.gz" | awk '{print "fixture bytes", $5}'
	done
	ERRS=$(cat "$OUT"/record_*.log "$OUT"/count_*.log "$OUT"/replay_*.log | grep -c "SCRIPT ERROR")
	echo "script errors: $ERRS"
	exit 0
fi

for fx in $FIXTURES; do
	tag=$(basename "$fx"); tag=${tag%.gz}; tag=${tag%.json}
	i=1
	while [ "$i" -le "$RUNS" ]; do
		gd_run "$OUT/${OSN}_${tag}_run$i.log" --headless --path . -s tools/lockstep_replay.gd -- --mp --fixture="$fx" \
			--every="$EVERY" ${DENSE:+--dense=$DENSE} &
		i=$((i + 1))
	done
done
wait
ALL=ok
for fx in $FIXTURES; do
	tag=$(basename "$fx"); tag=${tag%.gz}; tag=${tag%.json}
	L="$OUT/${OSN}_${tag}"
	echo "== fixture $tag"
	grep -h "^XPLAT start\|^XPLAT tick=\|^XPLAT rec \|^XPLAT end\|^XPLAT recorder_match\|^XPLAT note\|^XPLAT error" "${L}_run1.log"
	EQ=yes
	i=2
	while [ "$i" -le "$RUNS" ]; do
		a=$(grep "^XPLAT tick=\|^XPLAT parts\|^XPLAT end" "${L}_run1.log" | sed 's/ ms=.*//' | cksum)
		b=$(grep "^XPLAT tick=\|^XPLAT parts\|^XPLAT end" "${L}_run$i.log" | sed 's/ ms=.*//' | cksum)
		[ "$a" = "$b" ] || EQ=NO
		grep -h "^XPLAT end" "${L}_run$i.log"
		i=$((i + 1))
	done
	echo "XPLAT [$tag] runs equal: $EQ (runs=$RUNS os=$OSN)"
	E=$(cat "${L}"_run*.log | grep -c "SCRIPT ERROR")
	CP=$(grep -c "^XPLAT tick=" "${L}_run1.log")
	MATCH=$(grep "^XPLAT recorder_match" "${L}_run1.log")
	echo "XPLAT [$tag] checkpoints: $CP script errors: $E"
	if [ "$E" = "0" ] && [ "$EQ" = "yes" ] && [ "$CP" -gt 0 ] && echo "$MATCH" | grep -q " diff=0 "; then
		echo "XPLAT [$tag] ok"
	else
		echo "XPLAT [$tag] BAD"
		ALL=BAD
	fi
done
ERRS=$(cat "$OUT/${OSN}"_*_run*.log | grep -c "SCRIPT ERROR")
echo "script errors: $ERRS"
echo "XPLAT $ALL"
