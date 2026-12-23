extends SceneTree
## Lane old-world: what happens to a grown v0.2.11 town on its first days in the next version. The same file runs in both
## checkouts (tools/cloud_old_world.sh copies it into the old one), so it only names scripts v0.2.11 has.
##   godot --headless --path . -s tools/old_world.gd -- --mode=make --world=a --out=/tmp/ow
##       makes world a / b / c / d and saves it as the game does: <out>/a.json
##   ... --mode=run --world=a --tag=old --in=/tmp/ow --days=6 [--reload=1]
##       loads it and plays on with nobody at the keys; one row per colony each half day -> <in>/a_old.json
##       --reload=1: on day 1 and 3 also saves, loads and plays both copies on (same hash?)
##   ... --mode=controls --world=c --tag=new --in=/tmp/ow
##       loads it and presses the ordinary orders: which ones change nothing?
## a first colony (scripted player, day 5) | b citizens town of ~60, no charter | c chartered town with companies,
## officials, a loan, contracts, soldiers, a wall | d two players, the second with a town, an outpost and a bridge.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Outposts = preload("res://sim/outposts.gd")
const Bridges = preload("res://sim/bridges.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const EC = preload("res://sim/econ/commands_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const S3P = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const R = Defs.Res
const HALF := Defs.DAY_TICKS / 2

var o := {"mode": "make", "world": "a", "tag": "new", "out": "/tmp/ow", "in": "/tmp/ow", "days": "6", "seed": "7",
	"reload": "0", "families": "120", "play": "0", "jobs": "0"}
var ev := {}            # event text -> times, since the last row
var us := PackedInt64Array()
var bad := 0            # presses whose question or order could not be asked
var news_at := {}       # pid -> econ news seq already printed

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			o[kv[0]] = kv[1]
	_go.call_deferred()

func _go() -> void:
	match String(o.mode):
		"make":
			_make()
		"run":
			_run()
		"controls":
			_controls()
	quit(0)

# --- Worlds ----------------------------------------------------------------------------------------------------------

func _make() -> void:
	var t0 := Time.get_ticks_msec()
	var s = null
	match String(o.world).left(1):   # "b2" = world b on another seed
		"a":
			s = _world_a(true)
		"e":
			s = _world_a(false)      # a first colony from before citizens
		"b":
			s = _fresh()
			_town(s, 7)
			_play(s, maxi(int(o.play), 4))
		"c":
			s = _world_c()
		"d":
			s = _world_d()
	if s == null:
		print("OW MAKE BAD %s" % o.world)
		return
	DirAccess.make_dir_recursive_absolute(String(o.out))
	var f := FileAccess.open("%s/%s.json" % [o.out, o.world], FileAccess.WRITE)
	f.store_string(SaveSystem.to_json(s, 1))
	f.close()
	for p in s.players:
		print("OW MADE %s pid=%d %s" % [o.world, p.pid, _brief(_row(s, p))])
	print("OW MAKE OK %s day=%d tick=%d hash=%d in %.0f s" % [o.world, s.day, s.tick, s.state_hash(),
		(Time.get_ticks_msec() - t0) / 1000.0])

## A new world as the title menu makes one (game/main.gd new_sim): citizens on, a biome world.
func _fresh():
	_flags(true)
	var s = Sim.new()
	s.new_game(int(o.seed), -1, -1, Sim.GEN_GAME)
	_flags(false)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	return s

func _flags(on: bool) -> void:
	Sim.citizens_new_worlds = on
	HostColony.jobs_new_worlds = on and int(o.jobs) == 1   # off by default before the charter (ui/ui_prefs.gd jobs)

func _play(s, days: int) -> void:
	for i in days * Defs.DAY_TICKS:
		s.step()
		if s.tick % 64 == 0:
			s.events.clear()

## The pacing tests' scripted player to the morning of day 5, plus a light keeper (tools/qa/soak.gd's): a house when beds
## run short, a farm when food does.
func _world_a(citizens: bool):
	_flags(citizens)
	var p = S3P.S3Player.new(int(o.seed), Defs.Difficulty.CHILL)
	_flags(false)
	var s = p.s
	while s.day < 5 or s.day_time < 3000:
		if s.tick % TB.THINK_TICKS == 0:
			p._think()
		p._hero()
		s.step()
		p._note()
		if s.tick % 64 == 0:
			s.events.clear()
		if s.tick % Defs.DAY_TICKS == 9000:
			_keeper(s, p)
		if s.game_over:
			return null
	return s

func _keeper(s, p) -> void:
	var c = s.colony
	var kind := ""
	if c.housing_capacity() - c.population() < 2:
		kind = "house"
	elif c.food_meals() < c.population() * 6:
		kind = "farm"
	if kind == "":
		return
	var at: Vector2i = p._spot(kind, c.home)
	if at.x >= 0:
		s.enqueue(Commands.place(s.tick, kind, at.x, at.y))

## The sandbox's Developed town (36 people) for the acting colony, `more` extra families of 3-4 with a house each, then
## the sandbox is switched off and the 9,999 of everything cut to a real town's stock. No charter.
func _town(s, more: int) -> void:
	var c = s.colony
	c.sandbox = true
	c.tech.unlock_all(false)
	Sandbox._build_citizens_town(s)
	var i: int = c.agents.size()
	var sizes := []
	var n := 0
	for k in more:
		sizes.append(4 if k % 2 == 0 else 3)
		n += int(sizes[k])
	if n > 0:
		c.add_colonists(n)
		var groups := []
		for sz in sizes:
			var g := []
			for _k in int(sz):
				if i < c.agents.size():
					g.append(int(c.agents[i].id))
					i += 1
			groups.append(g)
		c.cit_host.land_town(groups)
		for g in groups:
			_build(s, "house", int(c.cit.household_of(int(g[0]))))
		for k in ["farm", "forager", "farm"]:
			_build(s, k, int(c.cit.household_of(int(groups[k.length() % groups.size()][0]))))
	c.sandbox = false
	c.instant_build = false
	var want := []
	want.resize(Defs.RES_COUNT)
	want.fill(30)
	for r in [R.LOGS, R.STONE, R.PLANKS]:
		want[r] = 200
	want[R.FOOD] = 15 * c.population()     # three days of meals; the farms and bakery must carry it from there
	# Families keep what they hold, so the public share is what is cut.
	for r in Defs.RES_COUNT:
		var held := 0
		for h in c.cit.hh.ids():
			held += int(c.cit.hh.claim(h, r))
		want[r] = maxi(int(want[r]), held)
	DevCity._stock_to(s, want, false)

func _build(s, kind: String, hid: int) -> int:
	var c = s.colony
	var p: Vector2i = Sandbox._spot(s, kind, c.home)
	if p.x < 0:
		print("OW no spot for %s" % kind)
		return 0
	var id: int = c.place_checked(kind, p.x, p.y)
	if id != 0:
		if hid > 0 and DC.is_private(kind):
			c.building(id)["own"] = hid
		c.debug_complete(id)
	return id

## The Developed city (tools' own start): charter, companies, open exchange, defences. Then a player's orders.
func _world_c():
	var s = _fresh()
	var r: Dictionary = DevCity.setup_new(s, int(o.families), true)
	print("OW city people=%s missed=%s charter='%s' open_day=%s econ_days=%s ms=%s" % [r.get("people"), r.get("missed"),
		r.get("charter"), r.get("open_day"), r.get("econ_days"), r.get("ms")])
	var e = s.colony.econ
	if e == null or not e.chartered():
		return null
	_play(s, 1)
	for id in DE.ROLE_IDS.size():
		if id % 2 == 0:
			s.enqueue(EC.hire_official(s.tick, DE.ROLE_IDS[id], 0))
	var room := int(e.gov.debt_room())
	if room > 4:
		s.enqueue(EC.gov_borrow(s.tick, room / 4))
	s.enqueue(EC.auto_award(s.tick, true))
	_contract(s, "supply")
	_contract(s, "build")
	for b in s.colony.buildings:
		if String(b.kind) == "barracks" and b.done:
			s.enqueue(Commands.recruit(s.tick, int(b.id), "militia", 5))
			s.enqueue(Commands.recruit(s.tick, int(b.id), "archer", 3))
	for _i in 3:
		s.step()
	_say(s, "orders")
	print("OW c officials=%d loan=%d contracts=%d soldiers=%d walls=%d" % [_officials(e), int(e.ledger.loan(DE.ACC_GOV)),
		e.contracts.items.size(), 0 if s.colony.mil == null else s.colony.mil.heads(), s.colony.walls.size()])
	_play(s, int(o.play) if int(o.play) > 0 else 4)
	_contract(s, "supply")      # one more, open on the day of the save
	s.step()
	_say(s, "contract")
	return s

func _contract(s, kind: String) -> void:
	var e = s.colony.econ
	var room: int = int(e.ledger.bal(DE.ACC_GOV)) + int(e.gov.debt_room()) - int(e.contracts.committed())
	var spec := {"kind": kind, "budget": maxi(1, room / 10), "days": 20}
	if kind == "supply":
		spec["good"] = "planks"
		spec["qty"] = 40
	else:
		spec["bkind"] = "house"
	s.enqueue(EC.post_contract(s.tick, spec))

func _officials(e) -> int:
	var n := 0
	for r in DE.ROLE_IDS.size():
		n += int(e.officials.official_name(r) != "")
	return n

func _say(s, what: String) -> void:
	for x in s.events:
		print("OW ev %s: %s" % [what, str(x)])
	s.events.clear()

## Two players: the host with a town of 36, a second colony with the same, its outpost and a wooden bridge. Both present.
func _world_d():
	var s = _fresh()
	s.step()
	s.players[0].name = "Hosty"
	s.players[0].civ = "Hosts"
	var p1 = s.add_player("Sam", "Samland", 3)
	if p1 == null:
		return null
	for p in s.players:
		s._enter_player(p)
		_town(s, 0)
		p.explore.reveal_disc(s.world, s.colony.home.x, s.colony.home.y, 170)
	s._enter_player(p1)
	print("OW d outpost=%d bridge=%d" % [_outpost(s, p1), _bridge(s)])
	s._enter_player(s.players[0])
	_say(s, "d")
	_play(s, 3)
	return s

## An outpost outside the home land with narrow water on its claim (else the first outpost that fits).
func _outpost(s, p) -> int:
	var c = s.colony
	var why := {}
	var plain := Vector2i(-1, -1)
	for r in range(70, 161, 10):
		for k in 32:
			var x := posmod(c.home.x + int(round(cos(TAU * k / 32.0) * r)), Defs.WORLD_W)
			var y: int = c.home.y + int(round(sin(TAU * k / 32.0) * r))
			var w: String = s.placement_error_for("outpost", x, y, int(p.pid))
			if w != "":
				why[w] = int(why.get(w, 0)) + 1
				continue
			if plain.x < 0:
				plain = Vector2i(x, y)
			if _water_near(s.world, x, y, 30):
				return _put_outpost(c, x, y)
	if plain.x >= 0:
		return _put_outpost(c, plain.x, plain.y)
	print("OW no outpost: %s" % str(why))
	return 0

func _put_outpost(c, x: int, y: int) -> int:
	var id: int = c.place_checked("outpost", x, y)
	if id != 0:
		c.debug_complete(id)
	return id

func _water_near(w, cx: int, cy: int, r: int) -> bool:
	for dy in range(-r, r + 1, 3):
		for dx in range(-r, r + 1):
			if _gap(w, cx + dx, cy + dy, 0) > 0:
				return true
	return false

## Dry, 1-8 tiles of water, dry, in a row (ax 0) or a column: the step to the far bank, or 0.
func _gap(w, x: int, y: int, ax: int) -> int:
	if not w.passable(posmod(x, Defs.WORLD_W), y):
		return 0
	for n in range(1, 10):
		var px := posmod(x + (n if ax == 0 else 0), Defs.WORLD_W)
		var py := y + (n if ax == 1 else 0)
		if w.tile(px, py) != Defs.Terrain.WATER:
			return n if n > 1 and w.passable(px, py) else 0
	return 0

func _bridge(s) -> int:
	var c = s.colony
	var near := []
	for b in c.buildings:
		if String(b.kind) == "outpost":
			near.append([Vector2i(b.x, b.y), Defs.OUTPOST_R])
	near.append([c.home, Defs.COLONY_RADIUS])
	var why := {}
	for h in near:
		var r: int = h[1]
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				for ax in 2:
					var x := posmod(h[0].x + dx, Defs.WORLD_W)
					var y: int = h[0].y + dy
					var n := _gap(s.world, x, y, ax)
					if n == 0:
						continue
					var x2 := posmod(x + (n if ax == 0 else 0), Defs.WORLD_W)
					var y2 := y + (n if ax == 1 else 0)
					var w: String = Bridges.error(c, "bridge_wood", x, y, x2, y2)
					if w == "":
						var id: int = Bridges.place(c, "bridge_wood", x, y, x2, y2)
						if id != 0:
							c.debug_complete(id)
							return id
					why[w] = int(why.get(w, 0)) + 1
	print("OW no bridge: %s" % str(why))
	return 0

# --- Six days --------------------------------------------------------------------------------------------------------

func _load():
	var s = Sim.new()
	var why: String = SaveSystem.from_json(FileAccess.get_file_as_string("%s/%s.json" % [o.in, o.world]), s)
	if why != "":
		print("OW LOAD BAD %s %s: %s" % [o.world, o.tag, why])
		return null
	_keep(s)
	_posts(s, "load")
	_seated(s)
	_kept(s, "load")
	return s

## What the load did for companies with more people than posts (sim/econ/old_firms.gd): gone up a level, keeping posts.
func _seated(s) -> void:
	var was = JSON.parse_string(FileAccess.get_file_as_string("%s/%s.json" % [o.in, o.world]))
	for p in s.players:
		var e = p.colony.econ
		if int(p.pid) != 0 or e == null or not e.chartered():
			continue
		var fm = e.firms
		var wd = _find_firms(was)
		var kept = fm.get("kept")
		var up := []
		var over := []
		for fid in fm.n:
			var l0 := int(wd.level[fid]) if wd is Dictionary and fid < (wd.level as Array).size() else -1
			if l0 >= 0 and int(fm.level[fid]) != l0:
				up.append("%s L%d>%d" % [DE.SECTORS[int(fm.kind[fid])].kind, l0, int(fm.level[fid])])
			if kept is Dictionary and kept.has(fid):
				over.append("%s L%d %d of %d%s" % [DE.SECTORS[int(fm.kind[fid])].kind, int(fm.level[fid]), int(kept[fid][1]),
					int(fm.jobs_at(int(fm.kind[fid]), int(fm.level[fid]))), "" if int(fm.proj[fid]) < 0 else " building"])
		print("OW SEATED %s %s raised=%d kept=%d | %s | %s" % [o.world, o.tag, up.size(), over.size(), ", ".join(up), ", ".join(over)])

## The first econ.firms in a save, wherever this version keeps the first colony.
func _find_firms(v):
	if v is Dictionary:
		if v.has("firms") and v.firms is Dictionary and v.firms.has("level"):
			return v.firms
		for k in v:
			var r = _find_firms(v[k])
			if r != null:
				return r
	elif v is Array:
		for x in v:
			if x is Dictionary:
				var r2 = _find_firms(x)
				if r2 != null:
					return r2
	return null

## What loading alone changes: the saved file against the loaded world saved again, path by path.
func _keep(s) -> void:
	var was = JSON.parse_string(FileAccess.get_file_as_string("%s/%s.json" % [o.in, o.world]))
	var out := []
	_paths(was, JSON.parse_string(SaveSystem.to_json(s, 1)), "", out)
	print("OW KEEP %s %s differs=%d" % [o.world, o.tag, out.size()])
	for x in out.slice(0, 40):
		print("OW KEEP %s %s   %s" % [o.world, o.tag, x])

func _paths(a, b, at: String, out: Array) -> void:
	if typeof(a) != typeof(b):
		out.append("%s: %s -> %s" % [at, str(a).left(50), str(b).left(50)])
	elif a is Dictionary:
		for k in a:
			if b.has(k):
				_paths(a[k], b[k], "%s.%s" % [at, k], out)
			else:
				out.append("%s.%s: gone (was %s)" % [at, k, str(a[k]).left(60)])
		for k in b:
			if not a.has(k):
				out.append("%s.%s: new = %s" % [at, k, str(b[k]).left(60)])
	elif a is Array:
		if a.size() != b.size():
			out.append("%s: %d entries -> %d; %s -> %s" % [at, a.size(), b.size(), str(a).right(40), str(b).right(40)])
			return
		for i in a.size():
			_paths(a[i], b[i], "%s[%d]" % [at, i], out)
	elif a != b:
		out.append("%s: %s -> %s" % [at, str(a).left(50), str(b).left(50)])

func _staff(fm, fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += int(fm.workers_c[fid * DE.CLS_COUNT + c])
	return w

## Companies by building level: how many, the posts their level has, their staff, and the staff with no post.
func _posts(s, when: String) -> void:
	for p in s.players:
		var e = p.colony.econ
		if e == null or not e.chartered():
			continue
		var by := {}
		for fid in e.firms.n:
			if int(e.firms.status[fid]) != DE.FS_ACTIVE:
				continue
			var l := int(e.firms.level[fid])
			var r: Array = by.get(l, [0, 0, 0, 0])
			var w := _staff(e.firms, fid)
			var j: int = e.firms.jobs_at(int(e.firms.kind[fid]), l)
			by[l] = [r[0] + 1, r[1] + j, r[2] + w, r[3] + maxi(0, w - j)]
		var ks := by.keys()
		ks.sort()
		for l in ks:
			print("OW POSTS %s %s %s pid=%d level=%d companies=%d posts=%d staff=%d no_post=%d" % [o.world, o.tag, when, p.pid, l, by[l][0], by[l][1], by[l][2], by[l][3]])

## The companies that kept posts at the load, one line each a day (0 = the first colony): do its people work and get paid,
## and what would let it end. payroll = its last day of wages; short_paid = days in a row it could not pay them in full.
var kept0 := []
func _kept(s, when: String) -> void:
	var c = s.players[0].colony
	var e = c.econ
	if e == null or not e.chartered() or not e.firms.get("kept") is Dictionary:
		return
	var fm = e.firms
	var old = load("res://sim/econ/old_firms.gd")       # not in the old checkout, so by path and only here
	var lev = load("res://sim/levels.gd")
	if when == "load":
		kept0 = fm.kept.keys().map(func(f): return [f, fm.serial_of(f)])
	for x in kept0:
		var fid := int(x[0])
		if fm.serial_of(fid) != int(x[1]) or int(fm.status[fid]) == DE.FS_FREE:
			print("OW KEPT %s %s fid=%d gone" % [o.world, when, fid])
			continue
		var si := int(fm.kind[fid])
		var l := int(fm.level[fid])
		var w := _staff(fm, fid)
		var kind := String(DE.SECTORS[si].kind)
		var cell: int = old._site(c, e, fid)
		var b = c.econ_building_at(cell)
		var d: Dictionary = c.econ_desirability(cell, kind, l + 1) if cell >= 0 and l < fm.lv_max(si) else {}
		print("OW KEPT %s %s fid=%d %s st=%d L%d top=%d allowed=%d next_locked='%s' next_block='%s' next_score=%s/%s building=%d" % [o.world, when, fid, kind,
			int(fm.status[fid]), l, fm.lv_max(si), c.econ_level_max(kind), lev.level_unlocked(c, kind, l + 1) if l < fm.lv_max(si) else "top",
			d.get("block", ""), d.get("score", "-"), d.get("need", "-"), lev.lv(b) if b != null else -1]
			+ "  level_posts=%d kept=%s staff=%d makes=%d sells=%d stock=%d payroll=%d short_paid=%d profit=%d cash=%d loan=%d loss_q=%d util=%d grows=%s" % [
			fm.jobs_at(si, l), str(fm.kept[fid][1]) if fm.kept.has(fid) else "ended", w,
			int(fm.rate_mu[fid]) * DE.HOURS_PER_DAY / 1000, int(fm.sales_ema[fid]), int(fm.last_off[fid]) + int(fm.inv_out[fid]),
			int(fm.pay_d[fid]), int(fm.refused_d[fid]), int(fm.profit_ema[fid]), int(e.ledger.bal(DE.ACC_FIRM + fid)),
			int(e.ledger.loan(DE.ACC_FIRM + fid)), int(fm.loss_q[fid]), int(fm.util_ema[fid]), int(fm.proj[fid]) >= 0])

func _tick(s) -> void:
	var u := Time.get_ticks_usec()
	s.step()
	us.append(Time.get_ticks_usec() - u)
	for x in s.events:
		var k := str(x)
		ev[k] = int(ev.get(k, 0)) + 1
	s.events.clear()

func _run() -> void:
	var s = _load()
	if s == null:
		return
	print("OW RUN %s %s from day %d tick %d hash %d players %d" % [o.world, o.tag, s.day, s.tick, s.state_hash(), s.players.size()])
	for x in s.events:
		print("OW ev load: %s" % str(x))
	s.events.clear()
	var rows := []
	for p in s.players:
		news_at[int(p.pid)] = int(p.colony.econ.news.seq()) if p.colony.econ != null and p.colony.econ.chartered() else 0
		rows.append(_row(s, p))
	for h in int(o.days) * 2:
		ev = {}
		us.clear()
		for i in HALF:
			_tick(s)
		us.sort()
		var med: int = us[us.size() / 2]
		var worst: int = us[us.size() - 1]
		for p in s.players:
			var row := _row(s, p)
			row["half"] = h + 1
			row["med_us"] = med
			row["max_us"] = worst
			row["p99_us"] = us[int(us.size() * 0.99)]
			row["ev"] = ev if int(p.pid) == 0 else {}
			rows.append(row)
			print("OW %s %s half=%d pid=%d %s med=%d max=%d" % [o.world, o.tag, h + 1, p.pid, _brief(row), med, worst])
		if h % 2 == 1:
			_posts(s, "day+%d" % ((h + 1) / 2))
			_kept(s, "day+%d" % ((h + 1) / 2))
		if int(o.reload) == 1 and h in [1, 5]:
			_reload(s, (h + 1) / 2)
		var f := FileAccess.open("%s/%s_%s.json" % [o.in, o.world, o.tag], FileAccess.WRITE)
		f.store_string(JSON.stringify(rows))
		f.close()
	print("OW RUN OK %s %s day=%d hash=%d over=%s" % [o.world, o.tag, s.day, s.state_hash(), s.game_over])

## Save, load, compare; then a second copy of the same text and the first both play on (the running world is not touched).
func _reload(s, day: int) -> void:
	var text := SaveSystem.to_json(s, 1)
	var a = Sim.new()
	var why: String = SaveSystem.from_json(text, a)
	var same: bool = why == "" and a.state_hash() == s.state_hash()
	var text2 := SaveSystem.to_json(a, 1) if why == "" else ""
	var again := text2 == text
	if why == "" and not again:
		var out := []
		_paths(JSON.parse_string(text), JSON.parse_string(text2), "", out)
		print("OW RELOAD %s day+%d %d places differ%s" % [o.world, day, out.size(), " (only the order of the text)" if out.is_empty() else ""])
		for x in out.slice(0, 12):
			print("OW RELOAD %s   %s" % [o.world, x])
	var b = Sim.new()
	SaveSystem.from_json(SaveSystem.to_json(a, 1), b)
	for i in 900:
		a.step()
		b.step()
	print("OW RELOAD %s day+%d err='%s' same_hash=%s same_text=%s plays_on=%s size=%dKB" % [o.world, day, why, same, again,
		a.state_hash() == b.state_hash(), text.length() / 1024])

func _row(s, p) -> Dictionary:
	var c = p.colony
	var d := {"pid": int(p.pid), "day": s.day, "dt": s.day_time, "pop": c.population(), "hunger": c.hunger, "beds": c.housing_capacity(),
		"idle": c.idle_count(), "meals": c.food_meals(), "soldiers": 0 if c.mil == null else c.mil.heads(), "walls": c.walls.size(),
		"done": 0, "sites": 0, "stock": {}, "b": {}, "tech": c.tech.done.size(), "chartered": false}
	for r in Defs.RES_COUNT:
		if int(c.stock[r]) != 0:
			d.stock[String(Defs.Res.keys()[r])] = int(c.stock[r])
	for b in c.buildings:
		var k := String(b.kind)
		if int(b.get("lv", 0)) > 0:
			k += ":%d" % int(b.lv)
		if b.done:
			d.done += 1
		else:
			d.sites += 1
			k += "*"
		if b.has("up"):
			k += "^"
		d.b[k] = int(d.b.get(k, 0)) + 1
	if c.cit != null:
		var homeless := 0
		var hungry := 0
		for h in c.cit.hh.ids():
			if int(c.cit.hh.home[h]) == 0:
				homeless += c.cit.hh.members[h].size()
			hungry += int(c.cit.hh.hungry[h])
		d["homeless"] = homeless
		d["hh_hungry"] = hungry
		d["approval"] = c.cit.approval()
		d["families"] = c.cit.hh.count()
		d["crew"] = c.cit.crew_ids().size()
		d["pubfood"] = c.cit.public_stock(R.FOOD)
		var led := String(c.cit.check_ledger())
		if led != "":
			d["ledger_bad"] = led
	var e = c.econ
	if e != null and e.chartered():
		d.chartered = true
		var st := {}
		for fid in e.firms.n:
			var k: String = DE.FS_IDS[int(e.firms.status[fid])]
			if k != "free":
				st[k] = int(st.get(k, 0)) + 1
		var con := {}
		for it in e.contracts.items:
			var k := str(it.get("state", "?"))
			con[k] = int(con.get(k, 0)) + 1
		d["econ"] = {"treasury": e.indicator(DE.Ind.TREASURY), "gdp": e.indicator(DE.Ind.GDP_Y), "u_bp": e.indicator(DE.Ind.U_BP),
			"cpi": e.indicator(DE.Ind.CPI), "wage": e.indicator(DE.Ind.WAGE_INDEX), "money": e.indicator(DE.Ind.MONEY),
			"rate": e.indicator(DE.Ind.RATE_BP), "epop": e.indicator(DE.Ind.POP), "firms": st, "contracts": con,
			"loan": e.ledger.loan(DE.ACC_GOV), "officials": _officials(e), "listed": e.exchange.listed_ids().size(),
			"arrears": e.gov.arrears_owed(), "h": e.h}
		var texts := []
		for n in e.news.since(int(news_at.get(int(p.pid), 0))):
			texts.append(String(n.text))
			news_at[int(p.pid)] = int(n.seq) + 1
		d["news"] = texts
		var inv: Array = e.check_invariants()
		if not inv.is_empty():
			d["inv_bad"] = str(inv[0])
	return d

func _brief(d: Dictionary) -> String:
	var t := "day=%d pop=%d beds=%d homeless=%s hunger=%d hh_hungry=%s appr=%s idle=%d meals=%d built=%d sites=%d soldiers=%d walls=%d" % [d.day,
		d.pop, d.beds, d.get("homeless", "-"), d.hunger, d.get("hh_hungry", "-"), d.get("approval", "-"), d.idle, d.meals, d.done, d.sites, d.soldiers, d.walls]
	if d.has("econ"):
		t += " treasury=%d u_bp=%d firms=%s" % [d.econ.treasury, d.econ.u_bp, str(d.econ.firms)]
	return t

# --- Orders ----------------------------------------------------------------------------------------------------------

## Each ordinary order on the loaded world, one at a time: "same" in the last column = nothing in the colony moved.
func _controls() -> void:
	var s = _load()
	if s == null:
		return
	for i in 600:
		s.step()
	s.events.clear()
	var c = s.colony
	var e = c.econ if c.econ != null and c.econ.chartered() else null
	var spot: Vector2i = Sandbox._spot(s, "house", c.home)
	_press(s, "place house", Commands.place(s.tick, "house", spot.x, spot.y), func(): return c.buildings.size())
	spot = Sandbox._spot(s, "storage", c.home)
	_press(s, "place storage", Commands.place(s.tick, "storage", spot.x, spot.y), func(): return c.buildings.size())
	for b in c.buildings:
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if b.done and cap > 0 and int(b.get("own", 0)) == 0:
			_press(s, "workers %s" % b.kind, Commands.set_workers(s.tick, int(b.id), 0 if int(b.workers) > 0 else 1), func(): return int(b.workers))
			if c.cit != null:
				var fit := 0
				for a in c.agents:
					fit += int(int(a.get("gov", 0)) == 1 and c.cit_host.may_staff(a, b))
				print("OW CREW %s %s crew=%d may_work_there=%d jobs=%s" % [o.world, o.tag, c.cit.crew_ids().size(), fit, c.cit_jobs])
			break
	if c.cit != null:
		_press(s, "crew places", {"type": "cit_crew", "tick": s.tick, "slots": 5, "pay": 7}, func(): return "%d places at %d meals" % [c.cit.gov.crew_slots, c.cit.gov.crew_pay])
	if c.cit != null and c.cit.gov.get("laws") != null:
		print("OW laws %s" % str(c.cit.gov.laws).left(400))
	for id in ["mining", "roads", "work_orders", "logistics"]:
		if not c.tech.done.has(id):
			_press(s, "research %s" % id, Commands.research_set(s.tick, id), func(): return c.tech.current)
			break
	for b in c.buildings:
		if String(b.kind) == "barracks" and b.done:
			_press(s, "recruit", Commands.recruit(s.tick, int(b.id), "militia", 1), func(): return 0 if c.mil == null else c.mil.heads())
			break
	if e != null:
		_press(s, "tax", EC.set_tax(s.tick, "profit", 0, 1234), func(): return str(e.gov.tax))
		_press(s, "benefit", EC.set_benefit(s.tick, int(e.gov.benefit) + 777), func(): return e.gov.benefit)
		_press(s, "min wage", EC.set_min_wage(s.tick, int(e.gov.min_wage) + 777), func(): return e.gov.min_wage)
		_press(s, "borrow", EC.gov_borrow(s.tick, 100000), func(): return e.ledger.loan(DE.ACC_GOV))
		_press(s, "contract", EC.post_contract(s.tick, {"kind": "supply", "good": "planks", "qty": 5, "budget": 20000, "days": 10}), func(): return e.contracts.next_cid)
		_press(s, "subsidy", EC.set_subsidy(s.tick, "bread", 500), func(): return str(e.gov.subsidy))
		_press(s, "reserve", EC.set_reserve(s.tick, "planks", 55), func(): return str(e.gov.reserve))
	if ResourceLoader.exists("res://sim/levels.gd"):
		var seen := {}
		for b in c.buildings.duplicate():
			if not b.done or seen.has(b.kind):
				continue
			seen[b.kind] = true
			_press(s, "upgrade %s lv=%s own=%s" % [b.kind, b.get("lv", "-"), b.get("own", 0)],
				{"type": "upgrade", "tick": s.tick, "id": int(b.id), "to": int(b.get("lv", 1)) + 1, "by": 0}, func(): return str(b.get("up")))
	print("OW CONTROLS %s %s %s, %d could not be asked" % ["OK" if bad == 0 else "BAD", o.world, o.tag, bad])

func _press(s, name: String, cmd: Dictionary, read: Callable) -> void:
	var was = read.call()
	s.events.clear()
	s.enqueue(cmd)
	s.step()
	s.step()
	var now = read.call()
	if was == null or now == null:      # the question itself failed: a script error, never "SAME"
		bad += 1
		print("OW PRESS BAD %s %s | %s | the check could not read the world" % [o.world, o.tag, name])
		return
	print("OW PRESS %s %s | %s | %s | %s -> %s | %s" % [o.world, o.tag, name, "moved" if str(was) != str(now) else "SAME", str(was).left(40), str(now).left(40),
		str(s.events).left(220)])
