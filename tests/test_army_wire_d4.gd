extends RefCounted
## Army wire-d4 (Left 7): colony haulers restock army F_FIXED turret rows (supply key SUP_ROW + u) through supply.gd
## (find_request / claim / deliver, the colony's _supply_own picks this colony's rows), and a dry row re-arms when
## the rounds arrive (supply.deliver mirrors army.ammo[u]; fire() is true again). No rows = has_rows() false.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Commands = preload("res://sim/commands.gd")
const Core = preload("res://tests/test_army_core.gd")
const OA = preload("res://sim/army/orders_army.gd")

const SEED_S := 6161
const SUP_ROW := 1 << 30   # combat.gd SUP_ROW = supply.ROW_KEY

static func _solo(seed: int):
	var s = Sim.new()
	s.new_game(seed)
	for i in Defs.RES_COUNT:
		s.colony.stock[i] = 5000
	s.colony.cit = null
	return s

static func _roundtrip(t, s, what: String):
	var copy = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
	t.check(err == "", "%s: load error %s" % [what, err])
	t.check(copy.state_hash() == s.state_hash(), "%s: loaded hash != live hash" % what)
	return copy

## A passable, road-free, open tile 6..39 rows below the colony home with a clear line 6 tiles east (as
## test_army_wire_supply._free_near with open = true, w = 6).
static func _open_near_home(s) -> Vector2i:
	var c = s.colony
	var hm: Vector2i = c.home
	var hero: Vector2i = s.hero_tile()
	for dy in range(6, 40):
		for dx in range(-30, 30):
			var ok := true
			for ox in 6:
				var x := posmod(hm.x + dx + ox, Defs.WORLD_W)
				var y := hm.y + dy
				if y >= Defs.WORLD_H or not s.world.passable(x, y) or c.roads.has(Defs.tkey(x, y)) \
						or hero == Vector2i(x, y) or int(s.army.los.conceal(x, y)) != 0:
					ok = false
					break
			if ok and s.army.los.line(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy, posmod(hm.x + dx + 5, Defs.WORLD_W), \
					hm.y + dy, false):
				return Vector2i(posmod(hm.x + dx, Defs.WORLD_W), hm.y + dy)
	return Vector2i(-1, -1)

## A player-0 gun_turret row at tile `at`, drained dry the way combat leaves it (supply 0, army.ammo 0).
static func _dry_row(s, at: Vector2i) -> int:
	var u: int = s.army.spawn("gun_turret", AD.player_faction(0), at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	if u < 0:
		return u
	var sp = s.army.supply
	var k: int = SUP_ROW + u
	for i in int(s.army.ammomax[u]):
		sp.fire(k, s.tick)
	s.army.ammo[u] = 0
	return u

## Steps s until row key k holds rounds again (max n ticks); returns the ticks taken, -1 never.
static func _until_restocked(s, k: int, n: int) -> int:
	var sp = s.army.supply
	for i in n:
		s.step()
		if sp.turret_amount(k, "ammo") > 0:
			return i + 1
	return -1

func test_wd4_no_rows_zero_paths(t) -> void:
	var s = _solo(SEED_S)
	var sp = s.army.supply
	t.check(not sp.has_rows(), "a new game tracks no army turret row")
	t.check(sp.own_row_request(0, "ammo") == -1 and sp.row_pid(SUP_ROW) == -1, "row queries answer none")
	t.check(sp.row_tile(SUP_ROW) == Vector2i(-1, -1) and sp.fill_bp(SUP_ROW, "ammo") == 10001, "untracked key")
	var u: int = s.army.spawn("archer", AD.player_faction(0), s.colony.home.x * AD.SUB, s.colony.home.y * AD.SUB)
	t.check(u >= 0 and not sp.has_rows(), "a mobile row is no supply turret")

func test_wd4_row_restock_rearms(t) -> void:
	var s = _solo(SEED_S)
	var at := _open_near_home(s)
	if at.x < 0:
		t.check(false, "no open run near home")
		return
	var sp = s.army.supply
	var u := _dry_row(s, at)
	t.check(u >= 0, "turret row spawned")
	if u < 0:
		return
	var k: int = SUP_ROW + u
	t.check(sp.has_rows() and sp.has_turret(k), "the row is a supply turret (has_rows)")
	t.check(sp.row_pid(k) == 0 and sp.row_tile(k) == at, "owner pid 0, tile %s (want %s)" % [str(sp.row_tile(k)), str(at)])
	t.check(sp.turret_amount(k, "ammo") == 0 and not sp.can_fire(k) and not sp.fire(k, s.tick), "dry: fire() false")
	t.check(sp.find_request("ammo") == k and sp.own_row_request(0, "ammo") == k, "its restock request is open")
	t.check(s.colony._supply_own(k) == k, "the colony takes its own row's request")
	t.check(sp.own_row_request(1, "ammo") == -1, "not another player's")
	# a bandit row drained lower than ours is the sim-wide first, but never this colony's job
	var ub: int = s.army.spawn("gun_turret", AD.Faction.BANDIT, posmod(at.x + 150, Defs.WORLD_W) * AD.SUB, at.y * AD.SUB)
	if ub >= 0:
		var kb: int = SUP_ROW + ub
		for i in int(s.army.ammomax[ub]):
			sp.fire(kb, s.tick)
		t.check(sp.row_pid(kb) == -1, "a bandit row has no pid")
		t.check(s.colony._supply_own(kb) == k, "a bandit row's request goes to our row instead (%d)" % s.colony._supply_own(kb))
		s.army.kill(ub)
		t.check(not sp.has_turret(kb), "killed row untracked")
	var took := _until_restocked(s, k, 6000)
	var got: int = sp.turret_amount(k, "ammo")
	t.check(took > 0 and got > 0, "a hauler restocked the army row (%d rounds after %d ticks)" % [got, took])
	t.check(int(s.army.ammo[u]) == got, "re-armed: army.ammo mirrors the delivery (%d / %d)" % [int(s.army.ammo[u]), got])
	t.check(got % Defs.ARMY_ROUNDS_PER_CRATE == 0 or got == int(s.army.ammomax[u]), "crates -> rounds (%d)" % got)
	t.check(sp.can_fire(k), "can_fire again")
	var copy = _roundtrip(t, s, "after a row restock")
	t.check(copy.army.supply.turret_amount(k, "ammo") == got and int(copy.army.ammo[u]) == got, "the loaded row keeps it")
	# the re-armed row shoots: a fixed bandit target 4 tiles east on the open line spends its rounds
	var tx: int = posmod(at.x + 4, Defs.WORLD_W)
	var v: int = s.army.spawn("arc_turret", AD.Faction.BANDIT, tx * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	t.check(v >= 0, "target spawned")
	var before: int = sp.turret_amount(k, "ammo")
	for i in 150:
		s.step()
		if not s.army.is_live(u):
			break
	var after: int = sp.turret_amount(k, "ammo")
	t.check(after < before, "the re-armed row fires again (%d -> %d rounds)" % [before, after])
	if s.army.is_live(u):
		t.check(int(s.army.ammo[u]) == after, "the shot mirror holds (%d / %d)" % [int(s.army.ammo[u]), after])

func test_wd4_row_restock_twin_and_save_mid_haul(t) -> void:
	var s = _solo(SEED_S)
	var q = _solo(SEED_S)
	var at := _open_near_home(s)
	if at.x < 0:
		t.check(false, "no open run near home")
		return
	var u := _dry_row(s, at)
	var uq := _dry_row(q, at)
	t.check(u >= 0 and u == uq, "twin rows")
	if u < 0:
		return
	var k: int = SUP_ROW + u
	var sp = s.army.supply
	var claimed := false
	for i in 3000:
		s.step()
		q.step()
		if int(sp.claimed_by(k, "ammo")) >= 0:
			claimed = true
			break
	t.check(claimed, "a hauler claimed the row's request")
	t.check(s.state_hash() == q.state_hash(), "twins equal while hauling")
	var copy = _roundtrip(t, s, "mid haul")
	var took := _until_restocked(s, k, 6000)
	t.check(took > 0, "delivered (%d ticks)" % took)
	for i in took:
		copy.step()
		q.step()
	t.check(copy.army.supply.turret_amount(k, "ammo") == sp.turret_amount(k, "ammo"), "the loaded game delivers the same")
	t.check(int(copy.army.ammo[u]) == int(s.army.ammo[u]) and int(s.army.ammo[u]) > 0, "the loaded row re-arms too")
	t.check(copy.state_hash() == s.state_hash() and q.state_hash() == s.state_hash(), "loaded, twin and live hashes equal")

func test_wd4_row_killed_mid_haul(t) -> void:
	var s = _solo(SEED_S)
	var at := _open_near_home(s)
	if at.x < 0:
		t.check(false, "no open run near home")
		return
	var u := _dry_row(s, at)
	if u < 0:
		t.check(false, "no row")
		return
	var k: int = SUP_ROW + u
	var sp = s.army.supply
	var r: int = Defs.ARMY_JOB_RES["ammo"]
	var res0: int = s.colony.stock_reserved[r]
	for i in 3000:
		s.step()
		if int(sp.claimed_by(k, "ammo")) >= 0:
			break
	t.check(int(sp.claimed_by(k, "ammo")) >= 0, "claimed")
	s.army.kill(u)
	t.check(not sp.has_turret(k) and not sp.has_rows(), "the dead row is untracked")
	for i in 900:
		s.step()
	var stuck := 0
	for a in s.colony.agents:
		var tk = a.get("task")
		if typeof(tk) == TYPE_DICTIONARY and String(tk.get("k", "")) == "arm" and int(tk.get("j", -1)) == k:
			stuck += 1
	t.check(stuck == 0, "no colonist still hauls to the dead row (%d)" % stuck)
	t.check(int(s.colony.stock_reserved[r]) <= res0, "the crates' reservation is released (%d, was %d)" \
			% [int(s.colony.stock_reserved[r]), res0])

# --- Left 8 (a): raids H10, a player joins while a raid party is in flight -------------------------------------

## The lockstep join (net/lockstep.gd _round_trip): the host applies player_join, then every machine reloads the
## world from the host's JSON at the same tick. With a raid party on the map the snapshot loads to the live hash,
## carries the party rows, and the joiner's copy stays equal to the unbroken host run.
func test_wd4_join_snapshot_raid_in_flight(t) -> void:
	var s = Sim.new()
	s.new_game(9001)
	s.enqueue({"type": "difficulty", "value": 2, "tick": 0})
	var cap: int = Defs.DAY_TICKS * 5
	while s.raids.parties.is_empty() and s.tick < cap:
		s.step()
	if s.raids.parties.is_empty():
		t.check(false, "a party materialized within 5 days")
		return
	var rid: int = s.raids.party_raids()[0]
	var n0: int = s.players.size()
	var jc: Dictionary = Commands.player_join(s.tick, n0, "Late", "Folk", 2)
	jc["by"] = -1   # the host's system list
	s.enqueue(jc)
	s.step()
	t.check(s.players.size() == n0 + 1, "the joiner landed (%d players)" % s.players.size())
	t.check(not s.raids.raid_info(rid).is_empty() and not s.raids.parties.is_empty(), "the raid is in flight at the join")
	var text: String = SaveSystem.to_json(s, 1)
	var host = Sim.new()
	var join = Sim.new()
	var e1: String = SaveSystem.from_json(text, host)
	var e2: String = SaveSystem.from_json(text, join)
	t.check(e1 == "" and e2 == "", "the snapshot loads (%s / %s)" % [e1, e2])
	t.check(host.state_hash() == s.state_hash() and join.state_hash() == s.state_hash(), "join snapshot hash == live hash")
	t.check(join.raids.parties == s.raids.parties and join.players.size() == n0 + 1, "party rows and the joiner loaded")
	for k in 900:
		s.step()
		join.step()
		if k % 30 == 0 and s.state_hash() != join.state_hash():
			t.check(false, "joiner diverged from the host at tick %d" % s.tick)
			return
	t.check(s.state_hash() == join.state_hash(), "host and joiner equal 900 ticks after the join")

# --- Left 8 (b): orders O5, the derived fast-path flags any_queued / posted -----------------------------------

## orders.any_queued (an order was pushed) and orders.posted (a post was set) are derived, never saved or hashed:
## false on a fresh army and after from_dict({}); set by a push / a post; a load recomputes them from what it loaded
## (orders.from_dict re-pushes the saved queue rows, army.gd from_dict scans the squads' posts).
func test_wd4_orders_fast_path_flags(t) -> void:
	var a = Core._arena()
	var o = a.orders
	t.check(not o.any_queued and not o.posted, "fresh army: both false")
	var m: int = Core._squad_of(a, 0, "militia", 6, Core.BX - 10, Core.BY, 3)
	t.check(not o.any_queued and not o.posted, "a spawned squad sets neither")
	# a move: pushed (any_queued), started at once, no post until it finishes
	t.check(o.apply_order(a, OA.order(0, [m], "move", Core.BX - 4, Core.BY), 0) == "", "move accepted")
	t.check(o.any_queued and not o.posted and o.queue_len(m) == 1, "a push sets any_queued only")
	t.check(int(a.squads.post_x[m]) < 0, "a running move has no post")
	# save / load with only the queued (running) move: no post anywhere
	var b = Core._arena()
	b.from_dict(Core._json_roundtrip(a.to_dict()))
	t.check(not b.orders.posted, "queued-only load: posted false")
	t.check(b.orders.any_queued and b.orders.queue_len(m) == 1, "queued-only load: the queue row re-pushes (any_queued)")
	t.check(b.canonical() == a.canonical(), "queued-only load: same army hash words")
	# a hold sets a post at once
	t.check(o.apply_order(a, OA.order(0, [m], "hold", Core.BX - 6, Core.BY), 0) == "", "hold accepted")
	t.check(o.posted and int(a.squads.post_x[m]) >= 0, "a hold sets posted (post_x %d)" % int(a.squads.post_x[m]))
	var c = Core._arena()
	c.from_dict(Core._json_roundtrip(a.to_dict()))
	t.check(c.orders.posted, "posted-squad load: posted true")
	t.check(c.canonical() == a.canonical(), "posted-squad load: same army hash words")
	# from_dict({}) clears both
	o.from_dict({})
	t.check(not o.any_queued and not o.posted, "from_dict({}): both false")
	# a game with no post and an emptied queue loads with both false
	var e = Core._arena()
	var me: int = Core._squad_of(e, 0, "militia", 4, Core.BX + 6, Core.BY, 2)
	t.check(me >= 0 and e.to_dict().get("orders", {}).is_empty(), "no order: nothing saved")
	var f = Core._arena()
	f.from_dict(Core._json_roundtrip(e.to_dict()))
	t.check(not f.orders.any_queued and not f.orders.posted, "no-order load: both false")
