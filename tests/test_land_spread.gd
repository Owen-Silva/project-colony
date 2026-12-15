extends RefCounted
## v0.2.3 JOINSPREAD: a mid-game join's landing pick spread over ticks (Player.spread_step, a fixed work budget per
## step). The spread search must land on the one-shot pick_landing's site exactly, count the same steps whatever this
## machine had cached before (lockstep: every peer stops on the same tick), and finish the same after a save made
## mid-search is loaded into a fresh world.

const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const CAP := 200000   # steps: a search that never answers fails instead of hanging the suite

## Run search `ls` to its answer; returns [site, steps this call].
func _run(s, ls: Dictionary, budget: int) -> Array:
	var n := 0
	while n < CAP:
		n += 1
		var got := Player.spread_step(s, ls, budget)
		if got != Player.SPREAD_WAIT:
			return [got, n]
	return [Player.SPREAD_WAIT, n]

func _game(sd: int):
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	return s

## 40 seed/player pairs (seeds 1-13 x joiners 1-3, and seed 130's first joiner, the slowest pick): the spread search
## (default budget) == pick_landing, joiner after joiner (each lands where the one-shot pick put it).
func test_land_spread_same_as_one_shot(t) -> void:
	var was: bool = Player.land_water_on
	Player.land_water_on = true
	var pairs := 0
	var bad := 0
	var most := 0
	var cases: Array = []
	for sd in range(1, 14):
		cases.append([sd, 3])
	cases.append([130, 1])
	for c: Array in cases:
		var sd: int = c[0]
		var a = _game(sd)   # spread, caches cold
		var b = _game(sd)   # one-shot
		for pid in range(1, int(c[1]) + 1):
			var r := _run(a, Player.spread_new(pid), Player.spread_budget)
			var want := Player.pick_landing(b, pid)
			pairs += 1
			most = maxi(most, int(r[1]))
			if r[0] != want:
				bad += 1
				print("  land_spread: seed %d p%d spread %s in %d steps, one-shot %s" % [sd, pid, r[0], r[1], want])
			if want.x < 0:
				break
			a.add_player("P%d" % pid, "Free Folk", pid % 8, want)
			b.add_player("P%d" % pid, "Free Folk", pid % 8, want)
	Player.land_water_on = was
	print("  land_spread: %d pairs, most steps %d (budget %d)" % [pairs, most, Player.spread_budget])
	t.check(pairs >= 40 and bad == 0, "spread pick == one-shot pick on %d seed/player pairs (%d differ)" % [pairs, bad])

## Lockstep: the steps a search takes and the units it counts depend on the world alone, never on what this machine
## had cached (a peer that already picked here, or one that loaded the save cold). Small budgets, many steps.
func test_land_spread_steps_cache_free(t) -> void:
	var bad := 0
	for c: Array in [[3, 1, 300], [7, 1, 150], [130, 1, 700], [5, 2, 400]]:
		var sd: int = c[0]
		var pid: int = c[1]
		var bud: int = c[2]
		var cold = _game(sd)
		var warm = _game(sd)
		for q in range(1, pid):   # earlier joiners first, on both
			var at := Player.pick_landing(cold, q)
			cold.add_player("P%d" % q, "Free Folk", q % 8, at)
			warm.add_player("P%d" % q, "Free Folk", q % 8, at)
		var lc := Player.spread_new(pid)
		var rc := _run(cold, lc, bud)
		var want := Player.pick_landing(warm, pid)   # warms World chunks and the mildness tables
		var lw := Player.spread_new(pid)
		var rw := _run(warm, lw, bud)
		if rc[0] != want or rw[0] != want or rc[1] != rw[1] or int(lc["units"]) != int(lw["units"]):
			bad += 1
			print("  land_spread: seed %d p%d budget %d: cold %s %d steps %d units, warm %s %d steps %d units, one-shot %s" % [
					sd, pid, bud, rc[0], rc[1], lc["units"], rw[0], rw[1], lw["units"], want])
		elif int(rc[1]) < 3:
			bad += 1
			print("  land_spread: seed %d p%d budget %d: only %d steps (want a spread search)" % [sd, pid, bud, rc[1]])
	t.check(bad == 0, "spread steps and units are cache-free and the site == one-shot (%d differ)" % bad)

## A save made mid-search (JSON, as the save file holds it) loads into a fresh world and finishes on the same site
## in the same total steps as the search that never stopped; also with the save taken inside a site search.
func test_land_spread_save_load_mid_search(t) -> void:
	var bad := 0
	var mid_site := 0
	for c: Array in [[3, 1, 250], [130, 1, 600], [9, 1, 200]]:
		var sd: int = c[0]
		var pid: int = c[1]
		var bud: int = c[2]
		var s = _game(sd)
		var whole := _run(s, Player.spread_new(pid), bud)
		for cut: int in [1, maxi(1, int(whole[1]) / 2), maxi(1, int(whole[1]) - 1)]:
			var a = _game(sd)
			var ls := Player.spread_new(pid)
			var early := Vector2i(-9, -9)
			for i in cut:
				var g := Player.spread_step(a, ls, bud)
				if g != Player.SPREAD_WAIT:
					early = g
					break
			if early != Vector2i(-9, -9):
				bad += 1
				print("  land_spread: seed %d: answered before step %d" % [sd, cut])
				continue
			if (ls["cur"] as Dictionary).has("r"):
				mid_site += 1
			var txt := JSON.stringify(Player.spread_to_save(ls))
			var back = JSON.parse_string(txt)
			var ls2 := Player.spread_from_save(back)
			if JSON.stringify(Player.spread_to_save(ls2)) != txt:
				bad += 1
				print("  land_spread: seed %d cut %d: the search does not round-trip" % [sd, cut])
			var b = _game(sd)   # the loading peer: fresh world, cold caches
			var rest := _run(b, ls2, bud)
			if rest[0] != whole[0] or cut + int(rest[1]) != int(whole[1]):
				bad += 1
				print("  land_spread: seed %d cut %d: loaded %s in %d+%d steps, whole %s in %d" % [sd, cut, rest[0], cut,
						rest[1], whole[0], whole[1]])
	t.check(bad == 0 and mid_site > 0, "a mid-search save loads and lands the same (%d differ, %d cut inside a site)" % [
			bad, mid_site])

## The one-shot pick is untouched by the spread code: pick_landing with no search running counts nothing and the
## spread statics are clear after a spread step.
func test_land_spread_statics_clear(t) -> void:
	var s = _game(2)
	var ls := Player.spread_new(1)
	Player.spread_step(s, ls, 50)
	var ok: bool = Player._ls == null and not Player._ls_abort
	var p := Player.pick_landing(s, 1)
	var q := Player.pick_landing(_game(2), 1)
	t.check(ok and p == q and p.x >= 0, "spread statics clear after a step; pick_landing unchanged (%s, %s)" % [p, q])

## Sim: a spread player_join (the host's mid-game join) keeps the world running while the search runs a step a tick,
## lands the colony where the one-shot pick would on the tick it answers, writes "joining" only while someone is on
## the way, and a save made mid-search loads into a fresh world that stays in step (same hash every tick) and lands
## the same colony on the same tick. A plain player_join (fixtures, replays) still lands in its own command.
func test_land_spread_sim_join(t) -> void:
	var was_b: int = Player.spread_budget
	var was_w: bool = Player.land_water_on
	Player.land_water_on = true
	Player.spread_budget = 300
	var c = _game(3)
	for i in 20:
		c.step()
	var plain: bool = not c.to_dict().has("joining")
	var h0: int = c.state_hash()
	c.enqueue_net(Commands.player_join(c.tick, 1, "Guest", "Free Folk", 1))   # plain: lands in its command
	c.step()
	var plain_lands: bool = c.players.size() == 2 and c.joining.is_empty()
	var a = _game(3)
	for i in 20:
		a.step()
	var same0: bool = a.state_hash() == h0
	a.enqueue_net(Commands.player_join(a.tick, 1, "Guest", "Free Folk", 1, true))
	var b = null
	var n := 0
	var in_step := true
	var had_key := false
	var said := false
	while a.players.size() < 2 and n < 20000:
		a.step()
		n += 1
		if n == 1:
			for e in a.events:
				said = said or String(e.get("msg", e) if e is Dictionary else e).contains("on the way")
		if n == 5:
			had_key = a.to_dict().has("joining") and a.arriving(1) and a.next_pid() == 2
			b = Sim.new()
			SaveSystem.from_json(SaveSystem.to_json(a, 1), b)
			in_step = b.state_hash() == a.state_hash()
		elif b != null:
			b.step()
			in_step = in_step and b.state_hash() == a.state_hash()
	var home_ok: bool = a.players.size() == 2 and c.players.size() == 2 \
			and a.player(1).colony.home == c.player(1).colony.home
	var b_ok: bool = b != null and b.players.size() == 2 and b.player(1).colony.home == a.player(1).colony.home
	var gone: bool = not a.to_dict().has("joining")
	Player.spread_budget = was_b
	Player.land_water_on = was_w
	print("  land_spread sim: landed after %d ticks (budget 300) plain=%s key=%s said=%s step=%s home=%s b=%s gone=%s" % [
			n, plain, had_key, said, in_step, home_ok, b_ok, gone])
	t.check(plain and same0 and plain_lands, "no join: no \"joining\" key, hashes as before; a plain join lands at once")
	t.check(n > 5 and had_key and said and home_ok and gone, "spread join: on the way (saved, said), lands on the one-shot site")
	t.check(b_ok and in_step, "a save made mid-search loads and stays in step to the same landing")
