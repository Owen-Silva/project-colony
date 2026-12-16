extends RefCounted
## fix13 (rc-review-player #2, #4): a mid-game join's spread landing search is part of the lockstep state hash while
## a colony is on its way (two peers whose searches drifted must not hash equal), and the landing pick's last-resort
## scan (Player._land_scan's any-biome pass) is work-budgeted like the rest of JOINSPREAD: it stops between tiles,
## carries on next step (also after a save), and lands on the same tile as one unbudgeted call.

const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")

const CAP := 200000   # steps: a search that never answers fails instead of hanging the suite

func _game(sd: int):
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	return s

## #2: two peers on the same tick whose spread searches stand at different points (different step budgets) must not
## hash equal; any change to the queued search (its work count) changes the hash; the hash with nobody joining is the
## plain one (no "joining" canonical).
func test_join_hash_covers_joining(t) -> void:
	var was_b: int = Player.spread_budget
	var was_w: bool = Player.land_water_on
	Player.land_water_on = true
	var a = _game(3)
	var b = _game(3)
	for i in 20:
		a.step()
		b.step()
	var h_none: bool = a.state_hash() == b.state_hash() and a.joining.is_empty()
	a.enqueue_net(Commands.player_join(a.tick, 1, "Guest", "Free Folk", 1, true))
	b.enqueue_net(Commands.player_join(b.tick, 1, "Guest", "Free Folk", 1, true))
	for i in 3:
		Player.spread_budget = 300
		a.step()
		Player.spread_budget = 200
		b.step()
	Player.spread_budget = was_b
	var queued: bool = a.joining.size() == 1 and b.joining.size() == 1 and a.tick == b.tick
	var ua: int = int(a.joining[0]["ls"]["units"]) if queued else -1
	var ub: int = int(b.joining[0]["ls"]["units"]) if queued else -1
	var drift: bool = queued and a.state_hash() != b.state_hash()
	var bump := false
	if queued:
		var h0: int = a.state_hash()
		a.joining[0]["ls"]["units"] = ua + 1
		var h1: int = a.state_hash()
		a.joining[0]["ls"]["units"] = ua
		bump = h1 != h0 and a.state_hash() == h0
	Player.land_water_on = was_w
	print("  join_fix13 hash: queued=%s units %d vs %d drift_differs=%s bump_differs=%s none_equal=%s" % [
			queued, ua, ub, drift, bump, h_none])
	t.check(queued and ua != ub, "both peers still searching on the same tick, at different work counts")
	t.check(drift, "peers whose spread searches drifted hash differently (the joining queue is in the state hash)")
	t.check(bump, "a change to the queued search's state changes the hash, and undoing it restores it")
	t.check(h_none, "nobody joining: the two worlds hash equal (no joining canonical)")

## Drive Player._land_scan as spread_step would (fresh per-step caches and budget) until it answers.
## Returns [site, steps, ls]; save_at > 0: after that many steps, the search goes through a JSON save and load.
func _drive_scan(s, ls: Dictionary, homes: Array, roads: Array, ai: PackedInt32Array, budget: int,
		save_at: int = 0) -> Array:
	var n := 0
	var got := Player.SPREAD_WAIT
	while n < CAP:
		n += 1
		Player._lctx = Player._land_ctx_new()
		Player._ls = ls
		Player._ls_left = budget
		Player._ls_b0 = budget
		Player._ls_abort = false
		got = Player._land_scan(s, homes, roads, ai)
		var ab: bool = Player._ls_abort
		Player._ls = null
		Player._ls_abort = false
		Player._lctx = {}
		if not ab:
			return [got, n, ls]
		if n == save_at:
			ls = Player.spread_from_save(JSON.parse_string(JSON.stringify(Player.spread_to_save(ls))))
	return [Player.SPREAD_WAIT, n, ls]

## Every memoised site search in ls answers "nothing found", so _land_scan falls through to its last-resort scan.
func _fail_memo(ls: Dictionary) -> void:
	for mk in ls["memo"].keys():
		ls["memo"][mk] = [Vector2i(-1, -1), Vector2i(-1, -1), Vector2i(-1, -1), -1]

## #4: with every candidate's site search failed (memo forced) and roads over all but the last candidate's square
## (so the scan walks ~11 squares of tiles first), the last-resort scan under a small budget takes several steps,
## and lands where one unbudgeted run lands, also when the search is saved and loaded mid-scan.
func test_join_last_resort_scan_budgeted(t) -> void:
	var was_w: bool = Player.land_water_on
	Player.land_water_on = true
	var big := 1 << 40
	var cases := 0
	var differ := 0
	var multi := 0
	var most := 0
	for sd in [1, 3, 7, 11]:
		var s = _game(sd)
		if s.world.gen_ver < 2 or s.world.gen.home_land < 0:
			continue
		var homes: Array = [s.player(0).colony.home]
		var roads: Array = [s.player(0).colony.roads]
		var ai := PackedInt32Array()
		var caps := PackedInt32Array()
		Player._land_ai(s.civs, ai, caps)
		# fill the memo with every scanned candidate's site search, each forced to fail
		var ls := Player.spread_new(1)
		var keys := -1
		var guard := 0
		while ls["memo"].size() != keys and guard < 40:
			guard += 1
			keys = ls["memo"].size()
			_fail_memo(ls)
			_drive_scan(s, ls, homes, roads, ai, big)
			_fail_memo(ls)
		var mk: Array = ls["memo"].keys()
		var block := {}
		for i in maxi(mk.size() - 1, 0):
			var c: Vector3i = mk[i]
			for oy in range(-Player.LAND_SITE_R - 1, Player.LAND_SITE_R + 2):
				for ox in range(-Player.LAND_SITE_R - 1, Player.LAND_SITE_R + 2):
					block[Defs.tkey(posmod(c.x + ox, Defs.WORLD_W), c.y + oy)] = true
		var rds: Array = roads + [block]
		ls.erase("sc")
		var one := _drive_scan(s, ls.duplicate(true), homes, rds, ai, big)
		var small := _drive_scan(s, ls.duplicate(true), homes, rds, ai, 40)
		var saved := _drive_scan(s, ls.duplicate(true), homes, rds, ai, 40, 3)
		var dflt := _drive_scan(s, ls.duplicate(true), homes, rds, ai, Player.SPREAD_BUDGET)
		cases += 1
		most = maxi(most, int(small[1]))
		if int(small[1]) > 1 and int(dflt[1]) > 1:
			multi += 1
		var same: bool = small[0] == one[0] and saved[0] == one[0] and dflt[0] == one[0] \
				and int(saved[1]) == int(small[1]) and not (small[2] as Dictionary).has("sc")
		if not same:
			differ += 1
		print("  join_fix13 scan: seed %d cands %d site %s one-call steps %d, budget 40: %s in %d steps (saved: %s in %d), default: %s in %d" % [
				sd, mk.size(), one[0], one[1], small[0], small[1], saved[0], saved[1], dflt[0], dflt[1]])
	Player.land_water_on = was_w
	t.check(cases >= 3, "last-resort scan cases run (%d)" % cases)
	t.check(differ == 0, "budgeted last-resort scan == one unbudgeted run, also across a save (%d differ)" % differ)
	t.check(multi == cases, "the last-resort scan spreads over several steps (%d of %d cases, most %d steps)" % [multi, cases, most])
