extends SceneTree
## Navy N2: 2-peer lockstep check for ships (the cross-OS pattern of tools/cloud_lockstep_xplat.sh /
## tools/cloud_army_pvp_xplat.sh: record on Linux, commit the fixture, replay on Linux and Windows and compare).
## Peers A and B run the same scripted input stream from tick 0, as two lockstep peers do (the input lands on the
## same tick on both); peer C joins at tick JOIN from A's save (a JSON round trip, like a late join / reload).
## Every EVERY ticks all live peers must hash the same (Army.canonical() through FNV-1a 32). Ship orders go straight
## to Army.sail / board (the army_sail / army_board command routing is lane N5's).
## Script: 10 squads x 4 ships on octagon rings (diagonal legs), two landing craft with 8 riflemen beaching on the
## south shore, squad 3 re-routed mid-voyage (reversed ring), squad 5 stopped then sailing again, a bandit pair
## sailing across the fleet, one bandit sunk (wreck at sea).
##   godot --headless --path . -s tools/qa/ship_xplat.gd -- [--out=path.json] [--fixture=res://tools/qa/ship_xplat.json]
## Prints SHIPX lines, then ONE verdict line: "SHIP XPLAT ok os=<os> peers=3 checked=N diff=0 fixture=<match|none>
## end=<hash>" or "SHIP XPLAT FAIL os=<os> <reasons>".

const Sim = preload("res://sim/sim.gd")
const Sea = preload("res://tools/qa/ship_sea.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")

const TICKS := 1800
const EVERY := 30
const JOIN := 600
const BX := Sea.BX
const BY := Sea.BY
const P := AD.Faction.PLAYER
const BANDIT := AD.Faction.BANDIT

var why: PackedStringArray = []
var facts := {}

func _initialize() -> void:
	# A recording starts in a world with the shared clock and the old storms, whatever a new world of the game starts with.
	Sim.sun_new_worlds = false
	Sim.weather_new_worlds = false
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var osn := OS.get_name().to_lower()
	var t0 := Time.get_ticks_msec()
	var pa = Sea.army(Sea.world())
	var pb = Sea.army(Sea.world())
	var pc = null
	var hashes: Array = []
	var checked := 0
	var diff := 0
	for tick in TICKS + 1:
		_inputs(pa, tick)
		_inputs(pb, tick)
		if pc != null:
			_inputs(pc, tick)
		if tick == JOIN:
			pc = Sea.army(Sea.world())
			pc.from_dict(JSON.parse_string(JSON.stringify(pa.to_dict())))
			for m in ["fl", "isq0", "isq1", "bsq"]:
				pc.set_meta(m, pa.get_meta(m))
		if tick % EVERY == 0:
			var ha := Sea.fnv(pa.canonical())
			var hb := Sea.fnv(pb.canonical())
			var hc := Sea.fnv(pc.canonical()) if pc != null else ha
			checked += 1
			if ha != hb or ha != hc:
				diff += 1
				if diff <= 5:
					print("SHIPX tick=%d DIFF a=%d b=%d c=%d" % [tick, ha, hb, hc])
			hashes.append([tick, ha])
			if tick % 300 == 0:
				print("SHIPX tick=%d hash=%d routes=%d cargo=%d live=%d" % [tick, ha, pa.ships.route.size(),
					pa.ships.cargo.size(), _live(pa)])
		if tick < TICKS:
			pa.tick(null)
			pb.tick(null)
			if pc != null:
				pc.tick(null)
			if not pa.veh.queue.is_empty():
				facts["queued_ticks"] = int(facts.get("queued_ticks", 0)) + 1
	_facts(pa)
	print("SHIPX facts %s" % JSON.stringify(facts))
	print("SHIPX peers checked=%d diff=%d ms=%d" % [checked, diff, Time.get_ticks_msec() - t0])
	if diff > 0:
		why.append("peer_diff=%d" % diff)
	if int(facts.get("refused", 0)) > 0:
		why.append("refused=%d" % int(facts["refused"]))
	if int(facts.get("landed", 0)) != 8:
		why.append("landed=%d" % int(facts.get("landed", 0)))
	if int(facts.get("wrecks", 0)) < 1:
		why.append("no_wreck")
	if int(facts.get("aground", 0)) > 0:
		why.append("aground=%d" % int(facts["aground"]))
	var end_h: int = hashes[hashes.size() - 1][1]
	var out := String(args.get("out", ""))
	if out != "":
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_string(JSON.stringify({"ticks": TICKS, "every": EVERY, "join": JOIN, "hashes": hashes, "facts": facts}))
		f.close()
		print("SHIPX wrote %s" % out)
	var fx := String(args.get("fixture", ""))
	var fxs := "none"
	if fx != "":
		var fd = JSON.parse_string(FileAccess.get_file_as_string(fx)) if FileAccess.file_exists(fx) else null
		if typeof(fd) != TYPE_DICTIONARY:
			why.append("fixture_missing")
		else:
			var fh: Array = fd["hashes"]
			var bad := 0
			for i in mini(fh.size(), hashes.size()):
				if int(fh[i][0]) != int(hashes[i][0]) or int(fh[i][1]) != int(hashes[i][1]):
					bad += 1
					if bad <= 3:
						print("SHIPX fixture DIFF tick=%d want=%d got=%d" % [int(fh[i][0]), int(fh[i][1]), int(hashes[i][1])])
			if fh.size() != hashes.size():
				bad += 1
			fxs = "match" if bad == 0 else "diff=%d" % bad
			if bad > 0:
				why.append("fixture_" + fxs)
	if why.is_empty():
		print("SHIP XPLAT ok os=%s peers=3 checked=%d diff=0 fixture=%s end=%d" % [osn, checked, fxs, end_h])
	else:
		print("SHIP XPLAT FAIL os=%s %s" % [osn, " ".join(why)])
	quit()

func _live(a) -> int:
	var c := 0
	for u in a.n:
		if a.is_live(u):
			c += 1
	return c

## The scripted inputs for `tick` (the same on every peer). Squad ids are kept as metas on each peer's army
## (squads.create hands out the same ids on every peer; the joiner copies them from the peer it loaded).
func _inputs(a, tick: int) -> void:
	if tick == 0:
		var fl: Array = []
		for s in 10:
			fl.append(Sea.fleet(a, s))
		for s in 10:
			_sail(a, fl[s], Sea.ring(s))
		# two landing craft, four riflemen each, from the south shore round to a beach further east
		for j in 2:
			var csq: int = a.squads.create(P)
			var cx := BX - 50 + j * 6
			var c: int = a.spawn_ship("landing_craft", P, cx, BY + 39, csq)
			var isq: int = a.squads.create(P)
			for k in 4:
				a.spawn("rifleman", P, (cx - 1 + k) * AD.SUB + AD.SUB / 2, (BY + 41) * AD.SUB + AD.SUB / 2, isq)
			var got: int = a.board(c, isq)
			if got != 4:
				facts["board_short"] = int(facts.get("board_short", 0)) + 4 - got
			_sail(a, csq, [Vector2i(cx, BY + 39), Vector2i(cx, BY + 33), Vector2i(BX + 50 + j * 6, BY + 33),
				Vector2i(BX + 50 + j * 6, BY + 40)], Vector2i(BX + 50 + j * 6, BY + 41))
			a.set_meta("isq%d" % j, isq)
		a.set_meta("fl", fl)
	elif tick == 450:
		_sail(a, a.get_meta("fl")[3], Sea.ring(3, true))
	elif tick == 600:
		# a bandit pair crossing the fleet's lanes from the east
		var bsq: int = a.squads.create(BANDIT)
		a.spawn_ship("patrol_boat", BANDIT, BX + 80, BY - 2, bsq)
		a.spawn_ship("patrol_boat", BANDIT, BX + 80, BY + 2, bsq)
		_sail(a, bsq, [Vector2i(BX + 80, BY), Vector2i(BX + 45, BY), Vector2i(BX + 40, BY - 33), Vector2i(BX - 70, BY - 33)])
		a.set_meta("bsq", bsq)
	elif tick == 900:
		a.set_order(a.get_meta("fl")[5], AD.Op.HOLD, BX, BY)
	elif tick == 1000:
		_sail(a, a.get_meta("fl")[5], Sea.ring(5))
	elif tick == 1300:
		var bsq: int = a.get_meta("bsq")
		if a.squads.is_live(bsq):
			var u: int = a.squads.members[bsq][0]
			for i in 200:
				if not a.is_live(u):
					break
				a.damage(u, a.hpmax[u])

func _sail(a, sq: int, pts: Array, beach: Vector2i = Vector2i(-1, -1)) -> void:
	var m: String = a.sail(sq, pts, beach)
	if m != "":
		facts["refused"] = int(facts.get("refused", 0)) + 1
		print("SHIPX refused sq=%d '%s'" % [sq, m])

func _facts(a) -> void:
	var landed := 0
	var aground := 0
	for j in 2:
		var isq: int = a.get_meta("isq%d" % j)
		if a.squads.is_live(isq):
			for u in a.squads.members[isq]:
				if a.is_live(u) and not a.ships.riding.has(u) and a.los.tile(a.x[u] >> 8, a.y[u] >> 8) != Defs.Terrain.WATER:
					landed += 1
	for u in a.n:
		if a.is_live(u) and a.mover[u] == AD.Mover.SHIP and (a.flags[u] & AD.F_LANDING) == 0 \
				and a.los.tile(a.x[u] >> 8, a.y[u] >> 8) != Defs.Terrain.WATER:
			aground += 1
	facts["landed"] = landed
	facts["aground"] = aground
	facts["wrecks"] = a.veh.wreck_n()
	facts["routes"] = a.ships.route.size()
	facts["ships"] = _ships(a)

func _ships(a) -> int:
	var c := 0
	for u in a.n:
		if a.is_live(u) and a.mover[u] == AD.Mover.SHIP:
			c += 1
	return c
