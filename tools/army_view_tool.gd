extends SceneTree
## Lane army-view: proof shots and a frame-cost bench of game/army_view.gd in the running game.
## Cloud: tools/cloud_army_view.sh (shots at 1280x720 and 1920x1080) and tools/cloud_army_view_ab.sh (A/B bench).
## Runs on 8f58332c too (copied into a clone for the A/B), so it preloads nothing from the lane: the view is
## main.get("army_view") (null there).
##   shots: godot --path . --resolution 1280x720 -s tools/army_view_tool.gd --no-title -- --shots --out=shots/av --tag=1280x720
##   bench: godot --path . --resolution 1280x720 -s tools/army_view_tool.gd --no-title -- --avbench=empty|battle|big [--off] [--secs=20] [--tag=A]
## (--avbench, not --bench: main.gd reads --bench=N as its own 10 s bench and quits.)
## World: seed 4242 (--wseed), Chill, PRE_TICKS stepped headless. Walls are paid from the stock: the tool tops it
## up around each wall command and puts it back (no STORAGE FULL banner over the shots).
## Shots frame each scene with the free camera (command mode, as a player watches a battle), centred on the
## scene's own squads every frame; the hero stays home, out of the action.
## The TOOL sets each scene up on its own live test sim (spawns, orders, walls, hp, a forced raid); the view never
## writes the sim. Shots, each scene built just before the camera goes there, each at 1x and ZOOM_IN:
##   march (two squads in column on the move), fight (militia + archers vs bandit thugs, archers, a boss),
##   gate (palisade + stone runs, towers, a damaged gate and pieces), turrets (gun turrets on a wall vs bandits),
##   beasts (brutes + swarmers vs militia), pvp (a second player's squads vs mine at war: their colour, red ring),
##   raid_march (a forced raid's column on the march + the cue; also 0.5x), raid_arrive (the party at its approach
##   edge, walking in, + the cue). Prints "AVT SHOT <png> ..." per shot and "AVT SHOTS errors: N".
## Bench: frame ms = wall time between SceneTree _process calls (vsync off, max_fps 0); view us = the view's own
## update_view (army_view.last_usec, read every frame). empty = the cit bench pan (2x east, then command mode 0.5x
## west); battle = 6 squads x 12 + a wall with gate, tower and 2 gun turrets, camera fixed at 1x; big = 1200 units
## (50 squads a side) closing, camera fixed at 0.5x. --off detaches the view (army_view.main = null) in the same
## world, so the view's whole cost (CPU + draw) = on - off.
## Prints "AVT RESULT tag=.. case=.. off=.. frames=N avg_ms=.. p99_ms=.. view_us=.. worst_us=.. units=N drawn=N".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Commands = preload("res://sim/commands.gd")
const Player = preload("res://sim/player.gd")
const Rel = preload("res://sim/army/relations.gd")
const Explore = preload("res://sim/explore.gd")
const Hud = preload("res://ui/survival_hud.gd")

const PRE_TICKS := 2 * 60 * Defs.TICK_RATE
const PAN_TPS := 1.5
const ZOOM_IN := 2.5
const SETTLE_S := 2.5

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("AVT error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var mode := "shots"
var kase := "empty"
var off := false
var tag := "x"
var out := "shots/av"
var wseed := 4242
var secs := 20.0
var whot := false            # --walkin --hot: every squad HOT (army.lod_force), so every row steps every tick
var wstand := 0               # --walkin --stand=N: the squads stand N ticks, then get their order (stand-then-walk)
var swim := false            # --swim: only the swim lane's scenes (a painted river and lake, the hero and squads in them)
var _errs := Errs.new()
var _t := 0.0
var _boot := true
var _jobs: Array = []        # [{"name": String, "setup": Callable|null, "settle": float, "zoom": float}]
var _j := -1
var _used: Array = []        # Rect2i boxes already given to a scene
var _home := Vector2i.ZERO
var _rid := -1
var _hold := Vector2i(-1, -1)   # bench: tile the hero is held on (the camera follows him)
var _focus := Vector2i(-1, -1)  # shots: the scene's tile; the free camera centres on its squads near it
var _sqs := PackedInt32Array()  # shots: the squads of the current scene
var _ok := true
# bench
var _phase := 0
var _last := 0
var _frames := PackedFloat64Array()
var _vus := 0
var _vn := 0
var _vworst := 0
var _x0 := 0
var _y0 := 0

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a == "--shots":
			mode = "shots"
		elif a == "--walkin":
			mode = "walkin"
		elif a == "--swim":
			mode = "shots"
			swim = true
		elif a.begins_with("--avbench="):
			mode = "bench"
			kase = a.substr(10)
		elif a == "--off":
			off = true
		elif a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--wseed="):
			wseed = a.substr(8).to_int()
		elif a == "--hot":
			whot = true
		elif a.begins_with("--stand="):
			wstand = a.substr(8).to_int()
		elif a.begins_with("--secs="):
			secs = a.substr(7).to_float()
	Engine.max_fps = 0
	if mode == "bench":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	else:
		DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _av():
	return main.get("army_view")

# --- world + scene helpers -------------------------------------------------------------------------------

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	s = Sim.new()
	s.new_game(wseed)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	if mode == "shots":
		s.add_player("Sam", "Free Folk", 1)   # the pvp shot: a second player's squads in their own colour
	for i in PRE_TICKS:
		s.step()
	_home = s.colony.home
	if swim:
		_swim_paint()   # before the attach, so the chunk images are drawn with the water in them
	main._attach(s)
	# Shots: hide the "Choose a goal" strip (a shot-only edit, as tools/qa/goal_shots.gd does) so it covers no army.
	var g = s.players[int(main.me)].goals
	if g != null:
		g.dismissed = true
	var al = main.get_node_or_null("Alerts")
	if al != null and "goal_ui" in al and al.goal_ui != null:
		al.goal_ui.refresh()
	# Shot-only: the waypoint pins are laid out around the hero, not the free camera (pre-existing mapfog bug,
	# reported, not this lane's file), so in a framed army shot "Home" lands on whatever wall is at that spot.
	if "wp_markers" in main and main.wp_markers != null:
		main.wp_markers.visible = false
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	var av = _av()
	if off and av != null:
		av.main = null
	print("AVT world tag=%s mode=%s case=%s seed %d tick %d players %d home %s camps %d view %s off %s, %d ms" % [tag,
		mode, kase, wseed, s.tick, s.players.size(), _home, s.raids.camp_count(), av != null, off,
		Time.get_ticks_msec() - t0])

func _pin_light() -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = Defs.DAY_TICKS * 3 / 10

func _goto(tx: int, ty: int, z: float) -> void:
	s.hero_x = posmod(tx, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = ty * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(z)
	main._reset_view()

## Shots: the free camera on tile (tx, ty) at zoom z (no enter tween, so the zoom holds).
func _frame(tx: int, ty: int, z: float) -> void:
	_focus = Vector2i(tx, ty)
	_sqs = PackedInt32Array()
	_centre(Vector2(float(tx), float(ty)))
	main.command._z_t = 1.0
	main._set_zoom(z)

func _centre(t: Vector2) -> void:
	var tp := float(Defs.TILE_PX)
	main.command.centre_on(Vector2(fposmod(t.x, float(Defs.WORLD_W)) * tp + tp * 0.5, t.y * tp + tp * 0.5))

## Each shot frame: the camera on the mean position of the scene's live units (else the scene's tile).
func _track() -> void:
	if _focus.x < 0 and _focus.y < 0:
		return
	var a = s.army
	var w := float(Defs.WORLD_W)
	var sx := 0.0
	var sy := 0.0
	var n := 0
	for u in int(a.n):
		var st := int(a.state[u])
		if st == AD.St.FREE or st == AD.St.DOWNED or not _sqs.has(int(a.squad[u])):
			continue
		sx += fposmod(float(a.x[u]) / AD.SUB - float(_focus.x) + w * 0.5, w) - w * 0.5
		sy += float(a.y[u]) / AD.SUB - float(_focus.y)
		n += 1
	var c := Vector2(float(_focus.x), float(_focus.y))
	if n > 0:
		c += Vector2(sx / n, sy / n)
	_centre(c)

func _pass(tx: int, ty: int) -> bool:
	return ty >= 1 and ty < Defs.WORLD_H - 1 and s.world.passable(posmod(tx, Defs.WORLD_W), ty)

## Open ground for a shot: passable and no forest (tall canopies hide the units walking under them).
func _open(tx: int, ty: int) -> bool:
	return _pass(tx, ty) and s.world.tile(posmod(tx, Defs.WORLD_W), ty) != Defs.Terrain.FOREST

## Top-left tile of a w x h box (rings rmin..rmax round home) with at least `need` % passable tiles and clear of
## the boxes given out before (3-tile margin). (-1, -1) when none. Shots first look for a box on open ground
## (no forest in it or in the 2 rows under it, whose canopies would cover it); the bench keeps the plain test.
func _find(w: int, h: int, rmin: int, rmax: int, need: int = 100) -> Vector2i:
	if mode != "bench":
		var o := _find_in(w, h, rmin, rmax, need, true)
		if o.x >= 0 or o.y >= 0:
			return o
	return _find_in(w, h, rmin, rmax, need, false)

func _find_in(w: int, h: int, rmin: int, rmax: int, need: int, open: bool) -> Vector2i:
	for r in range(rmin, rmax + 1, 2):
		for k in range(-r, r + 1, 2):
			for side in 4:
				var cx := _home.x + (k if side < 2 else (r if side == 2 else -r))
				var cy := _home.y + ((r if side == 0 else -r) if side < 2 else k)
				var bx := cx - w / 2
				var by := cy - h / 2
				var box := Rect2i(bx - 3, by - 3, w + 6, h + 6)
				var clash := false
				for u in _used:
					if (u as Rect2i).intersects(box):
						clash = true
						break
				if clash or by < 2 or by + h >= Defs.WORLD_H - 2:
					continue
				var bad := 0
				var lim := w * h * (100 - need) / 100
				for yy in h + (2 if open else 0):
					for xx in w:
						if not (_open(bx + xx, by + yy) if open else _pass(bx + xx, by + yy)):
							bad += 1
					if bad > lim:
						break
				if bad <= lim:
					_used.append(Rect2i(bx, by, w, h))
					return Vector2i(bx, by)
	print("AVT no open %dx%d box round home (r %d..%d)" % [w, h, rmin, rmax])
	_ok = false
	return Vector2i(-1, -1)

## n units of `kind` in a block centred on (cx, cy), `cols` wide, 1 tile apart (only on passable tiles).
func _squad(fac: int, kind: String, n: int, cx: int, cy: int, cols: int, sq: int = -1) -> int:
	var a = s.army
	if sq < 0:
		sq = a.squads.create(fac)
	if not _sqs.has(sq):
		_sqs.append(sq)
	var placed := 0
	var i := 0
	while placed < n and i < n * 3:
		var tx := cx - cols / 2 + i % cols
		var ty := cy + i / cols
		i += 1
		if not _pass(tx, ty):
			continue
		a.spawn(kind, fac, posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
		placed += 1
	return sq

func _order(sq: int, op: int, tx: int, ty: int, stance: int, form: int = AD.Form.LINE) -> void:
	s.army.squads.stance[sq] = stance
	s.army.squads.form[sq] = form
	s.army.set_order(sq, op, posmod(tx, Defs.WORLD_W), ty)

func _wall(x: int, y: int, x2: int, y2: int, kind: String) -> void:
	var keep = s.colony.stock          # walls are paid from the stock: top it up for the command, then put it back
	var st = keep.duplicate()
	for i in st.size():
		st[i] = maxi(int(st[i]), 5000)
	s.colony.stock = st
	var c := Commands.wall(s.tick, posmod(x, Defs.WORLD_W), y, posmod(x2, Defs.WORLD_W), y2, kind)
	s.enqueue(c)
	s.apply_due()
	s.colony.stock = keep

## Knock a placed piece down to pct % of its hp (the damage stages).
func _hurt(x: int, y: int, pct: int) -> void:
	var w = s.colony.walls
	var tx := posmod(x, Defs.WORLD_W)
	if w.piece_at(tx, y) < 0:
		print("AVT no wall piece at %d,%d to damage" % [tx, y])
		return
	var hm: int = w.hpmax_at(tx, y)
	w.damage(tx, y, hm - hm * pct / 100)

# --- scenes (the tool mutates its own test sim; the view only reads) ----------------------------------------

func _sc_march() -> void:
	var b := _find(30, 10, 12, 44)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 6, b.y + 3, 1.0)
	var m := _squad(AD.Faction.PLAYER, "militia", 10, b.x + 3, b.y + 2, 2)
	var r := _squad(AD.Faction.PLAYER, "archer", 8, b.x + 2, b.y + 4, 2)
	_order(m, AD.Op.MOVE, b.x + 28, b.y + 2, AD.Stance.DEFENSIVE, AD.Form.COLUMN)
	_order(r, AD.Op.MOVE, b.x + 27, b.y + 4, AD.Stance.DEFENSIVE, AD.Form.COLUMN)

## Vehicles (96 x 64 cells, ground point (48, 56)) beside soldiers: tanks, an APC and guns of mine on the move,
## bandit technicals closing.
func _sc_vehicles() -> void:
	var b := _find(30, 12, 12, 90)      # wide search: the near ring is taken by the other scenes or forest
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 10, b.y + 5, 1.0)
	var tk := _squad(AD.Faction.PLAYER, "light_tank", 2, b.x + 4, b.y + 2, 2)
	_squad(AD.Faction.PLAYER, "heavy_tank", 1, b.x + 4, b.y + 4, 1, tk)
	var ap := _squad(AD.Faction.PLAYER, "apc", 1, b.x + 3, b.y + 6, 1)
	_squad(AD.Faction.PLAYER, "armored_car", 1, b.x + 5, b.y + 6, 1, ap)
	var gn := _squad(AD.Faction.PLAYER, "cannon", 2, b.x + 2, b.y + 8, 2)
	_squad(AD.Faction.PLAYER, "militia", 6, b.x + 6, b.y + 8, 3)
	var bt := _squad(AD.Faction.BANDIT, "bandit_technical", 2, b.x + 22, b.y + 4, 2)
	_order(tk, AD.Op.MOVE, b.x + 16, b.y + 3, AD.Stance.DEFENSIVE, AD.Form.COLUMN)
	_order(ap, AD.Op.MOVE, b.x + 15, b.y + 6, AD.Stance.DEFENSIVE, AD.Form.COLUMN)
	_order(bt, AD.Op.MOVE, b.x + 10, b.y + 4, AD.Stance.AGGRESSIVE)
	_order(gn, AD.Op.MOVE, b.x + 6, b.y + 9, AD.Stance.DEFENSIVE)

## v0.2.1: every new soldier kind (2 each, one row per era), the guns the vehicles scene leaves out, and the modern
## bandits facing them (they walk left, so the mirrored row shows).
func _sc_modern() -> void:
	var b := _find(30, 14, 12, 120)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 12, b.y + 6, 1.0)
	var rows := [["axeman", "crossbowman", "rifler", "dragoon", "grenadier"],
		["trooper", "machine_gunner", "sniper", "rocket_soldier", "engineer"]]
	for r in rows.size():
		for i in rows[r].size():
			_squad(AD.Faction.PLAYER, rows[r][i], 2, b.x + 2 + i * 3, b.y + 1 + r * 3, 2)
	_squad(AD.Faction.PLAYER, "mortar", 1, b.x + 2, b.y + 8, 1)
	_squad(AD.Faction.PLAYER, "artillery", 1, b.x + 5, b.y + 8, 1)
	_squad(AD.Faction.PLAYER, "sp_artillery", 1, b.x + 9, b.y + 8, 1)
	var bm := _squad(AD.Faction.BANDIT, "bandit_musket", 2, b.x + 24, b.y + 2, 2)
	var bb := _squad(AD.Faction.BANDIT, "bandit_bomber", 2, b.x + 24, b.y + 5, 2)
	var bg := _squad(AD.Faction.BANDIT, "bandit_gunner", 2, b.x + 24, b.y + 8, 2)
	_order(bm, AD.Op.MOVE, b.x + 20, b.y + 2, AD.Stance.DEFENSIVE)
	_order(bb, AD.Op.MOVE, b.x + 20, b.y + 5, AD.Stance.DEFENSIVE)
	_order(bg, AD.Op.MOVE, b.x + 20, b.y + 8, AD.Stance.DEFENSIVE)

func _sc_fight() -> void:
	var b := _find(26, 12, 12, 44)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 13, b.y + 4, 1.0)
	var m := _squad(AD.Faction.PLAYER, "militia", 12, b.x + 7, b.y + 3, 4)
	var r := _squad(AD.Faction.PLAYER, "archer", 8, b.x + 3, b.y + 3, 4)
	var t := _squad(AD.Faction.BANDIT, "bandit_thug", 10, b.x + 20, b.y + 3, 4)
	_squad(AD.Faction.BANDIT, "bandit_boss", 1, b.x + 20, b.y + 6, 1, t)
	var ba := _squad(AD.Faction.BANDIT, "bandit_archer", 6, b.x + 24, b.y + 3, 3)
	_order(m, AD.Op.ENGAGE, b.x + 18, b.y + 4, AD.Stance.AGGRESSIVE)
	_order(r, AD.Op.HOLD, b.x + 3, b.y + 3, AD.Stance.AGGRESSIVE)
	_order(t, AD.Op.ENGAGE, b.x + 8, b.y + 4, AD.Stance.AGGRESSIVE)
	_order(ba, AD.Op.HOLD, b.x + 24, b.y + 3, AD.Stance.AGGRESSIVE)

func _sc_gate() -> void:
	var b := _find(18, 9, 10, 40)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 8, b.y + 4, 1.0)
	var y1 := b.y + 2
	var y2 := b.y + 6
	_wall(b.x + 1, y1, b.x + 1, y1, "tower")
	_wall(b.x + 2, y1, b.x + 7, y1, "palisade")
	_wall(b.x + 8, y1, b.x + 8, y1, "gate")
	_wall(b.x + 9, y1, b.x + 14, y1, "palisade")
	_wall(b.x + 15, y1, b.x + 15, y1, "tower")
	_wall(b.x + 3, y2, b.x + 7, y2, "stone_wall")
	_wall(b.x + 8, y2, b.x + 8, y2, "stone_gate")
	_wall(b.x + 9, y2, b.x + 13, y2, "stone_wall")
	_hurt(b.x + 8, y1, 35)    # the damaged gate
	_hurt(b.x + 5, y1, 20)
	_hurt(b.x + 15, y1, 40)
	_hurt(b.x + 8, y2, 45)
	_hurt(b.x + 11, y2, 30)
	print("AVT gate scene: %d wall pieces" % s.colony.walls.size())

func _sc_turrets() -> void:
	var b := _find(16, 13, 10, 40)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 8, b.y + 5, 1.0)
	var y := b.y + 7
	_wall(b.x + 2, y, b.x + 4, y, "palisade")
	_wall(b.x + 5, y, b.x + 5, y, "gun_turret")
	_wall(b.x + 6, y, b.x + 9, y, "palisade")
	_wall(b.x + 10, y, b.x + 10, y, "gun_turret")
	_wall(b.x + 11, y, b.x + 13, y, "palisade")
	var t := _squad(AD.Faction.BANDIT, "bandit_thug", 8, b.x + 8, b.y + 1, 4)
	var ba := _squad(AD.Faction.BANDIT, "bandit_archer", 4, b.x + 8, b.y, 4)
	_order(t, AD.Op.ENGAGE, b.x + 7, y - 1, AD.Stance.AGGRESSIVE)
	_order(ba, AD.Op.ENGAGE, b.x + 8, y - 3, AD.Stance.AGGRESSIVE)
	_sqs = PackedInt32Array()   # the camera holds on the wall and its turrets
	var ex = s.players[int(main.me)].explore
	var was: bool = ex == null or ex.is_live(b.x + 8, b.y + 1)
	_sight(b.x + 8, b.y + 4)
	print("AVT turret scene: turrets %d box %s home %s hero %s live before %s after %s" % [_turrets(), b, _home,
		s.hero_tile(), was, ex == null or ex.is_live(b.x + 8, b.y + 1)])

func _sc_beasts() -> void:
	var b := _find(22, 10, 12, 44)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 11, b.y + 3, 1.0)
	var m := _squad(AD.Faction.PLAYER, "militia", 10, b.x + 5, b.y + 2, 4)
	var br := _squad(AD.Faction.BEAST, "brute", 2, b.x + 16, b.y + 2, 2)
	var sw := _squad(AD.Faction.BEAST, "swarmer", 10, b.x + 18, b.y + 4, 5)
	_order(m, AD.Op.HOLD, b.x + 5, b.y + 2, AD.Stance.AGGRESSIVE)
	_order(br, AD.Op.ENGAGE, b.x + 6, b.y + 3, AD.Stance.AGGRESSIVE)
	_order(sw, AD.Op.ENGAGE, b.x + 6, b.y + 4, AD.Stance.AGGRESSIVE)

func _sc_pvp() -> void:
	if s.players.size() < 2:
		print("AVT pvp: no second player")
		return
	var b := _find(22, 10, 12, 44)
	if b.x < 0 and b.y < 0:
		return
	_frame(b.x + 10, b.y + 3, 1.0)
	_war()
	var f1: int = Player.faction_of(1)
	var m := _squad(AD.Faction.PLAYER, "militia", 8, b.x + 5, b.y + 2, 4)
	var r := _squad(AD.Faction.PLAYER, "archer", 6, b.x + 3, b.y + 5, 3)
	var e := _squad(f1, "swordsman", 8, b.x + 16, b.y + 2, 4)
	var er := _squad(f1, "rider", 4, b.x + 18, b.y + 5, 2)
	_order(m, AD.Op.ENGAGE, b.x + 14, b.y + 3, AD.Stance.AGGRESSIVE)
	_order(r, AD.Op.HOLD, b.x + 3, b.y + 5, AD.Stance.AGGRESSIVE)
	_order(e, AD.Op.ENGAGE, b.x + 7, b.y + 3, AD.Stance.AGGRESSIVE)
	_order(er, AD.Op.ENGAGE, b.x + 7, b.y + 5, AD.Stance.AGGRESSIVE)
	var rel = s.relations
	print("AVT pvp: faction %d war %s hostile to mine %s shield %d/%d" % [f1, rel.war(s.tick),
		rel.hostile(AD.Faction.PLAYER, f1, s.tick), rel.shield_state(0, s.tick), rel.shield_state(1, s.tick)])

## The pvp shot's war (tool only, on its test sim): both colonies live and online, no return shield, PvP on and armed.
func _war() -> void:
	var rel = s.relations
	if not rel.pvp_setting:
		rel.pvp_setting = true
	rel.armed_at = mini(int(rel.armed_at), s.tick)
	for pid in 2:
		rel.ensure_colony(pid, 0)
		rel.set_presence(pid, true, s.tick)
	var cols: PackedInt64Array = rel.cols
	for pid in 2:
		cols[pid * Rel.K_N + Rel.K_BACK_UNTIL] = -Rel.NEVER
	rel.cols = cols

## A forced raid on my colony (the tool calls the raid scheduler's own launch; protection lifted on this test sim),
## stepped to the middle of its march.
func _sc_raid_march() -> void:
	var rz = s.raids
	var cx := posmod(_home.x + 92, Defs.WORLD_W)
	var cy := clampi(_home.y + 6, 10, Defs.WORLD_H - 11)
	var c: int = rz.add_camp(cx, cy, 0, s.tick)
	if c < 0:
		print("AVT raid: add_camp failed")
		_ok = false
		return
	var cols: PackedInt64Array = rz.cols
	cols[Raids.K_PROT_FROM] = s.tick - Raids.PROTECTION_TICKS - 10   # my slot (pid 0): protection over
	rz.cols = cols
	rz._launch(c, 0, 12, s.tick, 0, 0, 0, 0, 0, 10000)
	rz._recompute_next()
	_rid = int(rz.next_raid_id) - 1
	var info: Dictionary = rz.raid_info(_rid)
	var half: int = (int(info.arrive) - s.tick) / 2
	for i in half:
		s.step()
	var p := _raid_pos()
	_frame(p.x, p.y, 1.0)
	_sqs = rz.party_squads(_rid)
	print("AVT raid %d: camp %d at %d,%d units %d launch %d arrive %d now %d column at %s state %d" % [_rid, c, cx, cy,
		int(info.units), int(info.launch), int(info.arrive), s.tick, p, int(rz.raid_info(_rid).state)])

func _raid_pos() -> Vector2i:
	var info: Dictionary = s.raids.raid_info(_rid)
	var f: Array = info.from
	var e: Array = info.edge
	var k := clampf(float(s.tick - int(info.launch)) / maxf(1.0, float(int(info.arrive) - int(info.launch))), 0.0, 1.0)
	var dx := float(posmod(int(e[0]) - int(f[0]) + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2)
	return Vector2i(int(f[0]) + int(dx * k), int(lerpf(float(f[1]), float(e[1]), k)))

func _sc_raid_wide() -> void:
	if _rid < 0:
		return
	var p := _raid_pos()
	var dx := posmod(_home.x - p.x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	_frame(p.x + dx / 2, (p.y + _home.y) / 2, 0.5)

func _sc_raid_arrive() -> void:
	if _rid < 0:
		return
	var guard := 0
	while int(s.raids.raid_info(_rid).state) == Raids.RS_MARCH and guard < 3000:
		s.step()
		guard += 1
	var info: Dictionary = s.raids.raid_info(_rid)
	var e: Array = info.edge
	_sqs = s.raids.party_squads(_rid)
	# The party lands 60 tiles out, in fog (foreign units are hidden off live tiles): walk it in until the colony sees it.
	var walk := 0
	while not _party_seen() and walk < 2400 and int(s.raids.raid_info(_rid).get("state", -1)) != Raids.RS_LEAVING:
		s.step()
		walk += 1
	var fx := _party_mean()
	_frame(fx.x, fx.y, 1.0)
	_sqs = s.raids.party_squads(_rid)
	print("AVT raid %d arrived after %d more ticks: state %d squads %d edge %s; in sight after %d more (seen %s) at %s" % [
		_rid, guard, int(info.state), _sqs.size(), e, walk, _party_seen(), fx])

## Any live party unit on a tile my colony sees right now.
func _party_seen() -> bool:
	var ex = s.players[int(main.me)].explore
	var a = s.army
	for u in int(a.n):
		var st := int(a.state[u])
		if st == AD.St.FREE or st == AD.St.DOWNED or not _sqs.has(int(a.squad[u])):
			continue
		if ex == null or ex.is_live(int(a.x[u]) / AD.SUB, int(a.y[u]) / AD.SUB):
			return true
	return false

## The party's mean tile (wrap-aware), else the raid's edge point.
func _party_mean() -> Vector2i:
	var a = s.army
	var w := float(Defs.WORLD_W)
	var ox := -1.0
	var sx := 0.0
	var sy := 0.0
	var n := 0
	for u in int(a.n):
		var st := int(a.state[u])
		if st == AD.St.FREE or st == AD.St.DOWNED or not _sqs.has(int(a.squad[u])):
			continue
		var ux := float(a.x[u]) / AD.SUB
		if ox < 0.0:
			ox = ux
		sx += ox + fposmod(ux - ox + w * 0.5, w) - w * 0.5
		sy += float(a.y[u]) / AD.SUB
		n += 1
	if n == 0:
		var e: Array = s.raids.raid_info(_rid).get("edge", [_home.x, _home.y])
		return Vector2i(int(e[0]), int(e[1]))
	return Vector2i(posmod(int(sx / n), Defs.WORLD_W), int(sy / n))

# --- shots ---------------------------------------------------------------------------------------------------

func _plan() -> void:
	if swim:
		for x in [["swim_squad", _sc_swim_squad, 0.6], ["swim_bank", _sc_swim_bank, 4.0], ["swim_hero", _sc_swim_hero, 1.5],
				["swim_drown", _sc_swim_drown, 2.0]]:
			_jobs.append({"name": "%s_1x" % x[0], "setup": x[1], "settle": float(x[2]), "zoom": 1.0})
			_jobs.append({"name": "%s_z" % x[0], "setup": null, "settle": 0.6 if x[0] == "swim_squad" else 0.9,
				"zoom": ZOOM_IN})
		return
	var sc := [["march", _sc_march, 2.5], ["fight", _sc_fight, 4.0], ["gate", _sc_gate, 2.0],
		["turrets", _sc_turrets, 3.0], ["beasts", _sc_beasts, 3.0], ["pvp", _sc_pvp, 3.5],
		["raid_march", _sc_raid_march, 2.5], ["raid_arrive", _sc_raid_arrive, 2.0], ["vehicles", _sc_vehicles, 3.0],
		["modern", _sc_modern, 2.5]]
	for x in sc:
		_jobs.append({"name": "%s_1x" % x[0], "setup": x[1], "settle": float(x[2]), "zoom": 1.0})
		_jobs.append({"name": "%s_z" % x[0], "setup": null, "settle": 0.9, "zoom": ZOOM_IN})
		if x[0] == "raid_march":
			_jobs.append({"name": "raid_wide", "setup": _sc_raid_wide, "settle": 1.5, "zoom": 0.5})

func _shots_step(d: float) -> bool:
	if _j >= _jobs.size():
		var av = _av()
		print("AVT SHOTS errors: %d%s view worst %d us" % [_errs.count + (0 if _ok else 1), "" if _ok else " (setup failed)",
			av.worst_usec if av != null else -1])
		return true
	_pin_light()
	_track()   # the free camera stays on the scene's squads (the hero stays home)
	var job: Dictionary = _jobs[_j]
	if _t > float(job.settle) and _shutter(String(job.name)):
		_shot(String(job.name))
		_next()
	return false

## Turret shots hold the shutter (up to HOLD_S more) for the frame a turret fired on: the flash lives 90 ms, so a
## blind capture on software GL (100-300 ms frames) mostly misses it. The tool runs before the nodes each frame, so a
## count that moved since the last tool frame was spawned and drawn in the frame the capture reads.
const HOLD_S := 4.0
var _tfx := -1

func _shutter(name: String) -> bool:
	var av = _av()
	if av != null and name.begins_with("swim_squad"):
		# Swim: the shutter waits (up to HOLD_S more) for a good share of the squad to be in the river.
		return _wet_share() >= 0.4 or _t > float(_jobs[_j].settle) + HOLD_S
	if av == null or not name.begins_with("turrets"):
		return true
	var f: int = av.turret_fired
	var fired := _tfx >= 0 and f != _tfx
	_tfx = f
	var job: Dictionary = _jobs[_j]
	if not fired and _t <= float(job.settle) + HOLD_S:
		return false
	var d = s.defences
	var ammo := PackedInt32Array()
	for k in d.t_key:
		ammo.append(int(d.supply.turret_amount(k, "ammo")) if d.supply != null else -1)
	print("AVT turret shutter %s: fired %s count %d tick %d ready %s tgt %s ammo %s" % [name, fired, f, s.tick,
		d.t_ready, d.t_tgt, ammo])
	return true

## Shot-only: a vision source on a scene the hero and colonists do not see (only they and buildings light the
## mapfog; soldiers, walls and turrets do not), so the view shows its enemies. Dropped when the next scene starts.
var _vsrc := Vector3i(-1, -1, 0)

func _sight(tx: int, ty: int) -> void:
	var ex = s.players[int(main.me)].explore
	if ex == null:
		return
	var c := Vector3i(posmod(tx, Defs.WORLD_W) / Explore.CELL, clampi(ty, 0, Defs.WORLD_H - 1) / Explore.CELL,
		Explore.COLONIST_VISION)
	ex._move(_vsrc, c)
	_vsrc = c
	ex._settle(s.world)

func _next() -> void:
	_j += 1
	_t = 0.0
	_tfx = -1
	if _j < _jobs.size():
		var job: Dictionary = _jobs[_j]
		if job.setup != null:
			if _vsrc.x >= 0:
				var ex = s.players[int(main.me)].explore
				ex._move(_vsrc, Vector3i(-1, -1, 0))
				ex._settle(s.world)
				_vsrc = Vector3i(-1, -1, 0)
			job.setup.call()
		main._set_zoom(float(job.zoom))

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("av_%s_%s.png" % [name, tag])
	img.save_png(p)
	var av = _av()
	var a = s.army
	var fac := PackedInt32Array()
	fac.resize(4)
	for u in int(a.n):
		if int(a.state[u]) != AD.St.FREE:
			var f: int = int(a.faction[u])
			fac[mini(f, 3)] += 1
	if swim:
		var full := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS
		print("AVT SWIM %s wet %.2f hero tile %d swimming %s air %d/%d hp %d down %d breath %d" % [name, _wet_share(),
			s.world.tile(s.hero_x >> 8, s.hero_y >> 8), s.hero_swimming(), s.hero_air, full, s.hero_hp, s.hero_down,
			Hud.breath_pct(s)])
	print("AVT SHOT %s %s zoom %.2f tick %d units player/bandit/beast/other %d/%d/%d/%d drawn %d walls %d turrets %d raids %d view %d us" % [
		p, img.get_size(), main.zoom, s.tick, fac[0], fac[1], fac[2], fac[3], av.units_drawn if av != null else -1,
		s.colony.walls.size(), _turrets(), s.raids.raid_count(), av.last_usec if av != null else -1])

# --- bench ---------------------------------------------------------------------------------------------------

func _bench_setup() -> void:
	if kase == "battle":
		var b := _find(30, 18, 10, 40, 90)
		_hold = Vector2i(b.x + 15, b.y + 13)
		_goto(_hold.x, _hold.y, 1.0)
		var y := b.y + 8
		_wall(b.x + 4, y, b.x + 4, y, "tower")
		_wall(b.x + 5, y, b.x + 9, y, "palisade")
		_wall(b.x + 10, y, b.x + 10, y, "gun_turret")
		_wall(b.x + 11, y, b.x + 14, y, "palisade")
		_wall(b.x + 15, y, b.x + 15, y, "gate")
		_wall(b.x + 16, y, b.x + 19, y, "palisade")
		_wall(b.x + 20, y, b.x + 20, y, "gun_turret")
		_wall(b.x + 21, y, b.x + 25, y, "palisade")
		_hurt(b.x + 15, y, 40)
		var p1 := _squad(AD.Faction.PLAYER, "militia", 12, b.x + 10, b.y + 10, 6)
		var p2 := _squad(AD.Faction.PLAYER, "archer", 12, b.x + 20, b.y + 10, 6)
		var p3 := _squad(AD.Faction.PLAYER, "swordsman", 12, b.x + 15, b.y + 13, 6)
		var e1 := _squad(AD.Faction.BANDIT, "bandit_thug", 12, b.x + 9, b.y + 1, 6)
		var e2 := _squad(AD.Faction.BANDIT, "bandit_archer", 12, b.x + 21, b.y + 1, 6)
		var e3 := _squad(AD.Faction.BANDIT, "bandit_thug", 11, b.x + 15, b.y + 3, 6)
		_squad(AD.Faction.BANDIT, "bandit_boss", 1, b.x + 15, b.y + 5, 1, e3)
		_order(p1, AD.Op.HOLD, b.x + 10, b.y + 10, AD.Stance.AGGRESSIVE)
		_order(p2, AD.Op.HOLD, b.x + 20, b.y + 10, AD.Stance.AGGRESSIVE)
		_order(p3, AD.Op.HOLD, b.x + 15, b.y + 12, AD.Stance.AGGRESSIVE)
		_order(e1, AD.Op.ENGAGE, b.x + 15, y + 1, AD.Stance.AGGRESSIVE)
		_order(e2, AD.Op.ENGAGE, b.x + 21, y - 4, AD.Stance.AGGRESSIVE)
		_order(e3, AD.Op.ENGAGE, b.x + 15, y + 1, AD.Stance.AGGRESSIVE)
	elif kase == "big":
		var b := _find(70, 22, 12, 60, 75)
		_hold = Vector2i(b.x + 35, b.y + 20)
		_goto(_hold.x, _hold.y, 0.5)
		var left := []
		var right := []
		for side in 2:
			var x0 := b.x + (0 if side == 0 else 40)
			var placed := 0
			var sq := -1
			var i := 0
			while placed < 600 and i < 30 * 24:
				var tx := x0 + i % 30
				var ty := b.y + i / 30
				i += 1
				if not _pass(tx, ty):
					continue
				if placed % 12 == 0:
					sq = s.army.squads.create(AD.Faction.PLAYER if side == 0 else AD.Faction.BANDIT)
					(left if side == 0 else right).append(sq)
				s.army.spawn("militia" if side == 0 else "bandit_thug", AD.Faction.PLAYER if side == 0 else AD.Faction.BANDIT,
					posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
				placed += 1
		for sq in left:
			_order(int(sq), AD.Op.ENGAGE, b.x + 50, b.y + 10, AD.Stance.AGGRESSIVE)
		for sq in right:
			_order(int(sq), AD.Op.ENGAGE, b.x + 20, b.y + 10, AD.Stance.AGGRESSIVE)
	else:
		var h: Vector2i = s.colony.home
		_goto(h.x, h.y + 2, 2.0)
	_x0 = s.hero_x
	_y0 = s.hero_y
	print("AVT bench %s: units %d walls %d turrets %d" % [kase, _live(), s.colony.walls.size(), _turrets()])

func _turrets() -> int:
	return s.defences.t_key.size() if s.defences != null else 0

func _live() -> int:
	var n := 0
	var a = s.army
	for u in int(a.n):
		if int(a.state[u]) != AD.St.FREE:
			n += 1
	return n

func _bench_step(d: float) -> bool:
	_pin_light()
	var av = _av()
	if _phase > 0 and av != null and not off:
		_vus += int(av.last_usec)
		_vn += 1
		_vworst = maxi(_vworst, int(av.last_usec))
	var now := Time.get_ticks_usec()
	if _phase > 0 and _last > 0:
		_frames.append((now - _last) / 1000.0)
	_last = now
	if _phase == 0:
		if _t > 2.0:
			_phase = 1
			_t = 0.0
		return false
	if kase != "empty":
		s.hero_x = posmod(_hold.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2   # the camera stays on the battle
		s.hero_y = _hold.y * Defs.SUB + Defs.SUB / 2
		if _t >= secs:
			_report()
			return true
		return false
	var half := secs * 0.5
	if _phase == 1:
		s.hero_x = int(_x0 + _t * PAN_TPS * Defs.SUB)
		s.prev_x = s.hero_x
		if _t >= half:
			_phase = 2
			_t = 0.0
			main.command.enter()
		return false
	main.command._cx -= PAN_TPS * 4.0 * Defs.TILE_PX * d
	if _t >= half:
		_report()
		return true
	return false

func _report() -> void:
	var f := _frames.duplicate()
	f.sort()
	var sum := 0.0
	for v in f:
		sum += v
	var n := f.size()
	var avg := sum / maxf(1.0, n)
	var p99: float = f[mini(n - 1, int(n * 0.99))] if n > 0 else 0.0
	var av = _av()
	print("AVT RESULT tag=%s case=%s off=%d frames=%d avg_ms=%.2f p99_ms=%.2f view_us=%.1f worst_us=%d units=%d drawn=%d errors=%d" % [
		tag, kase, 1 if off else 0, n, avg, p99, float(_vus) / maxf(1.0, _vn) if _vn > 0 else -1.0, _vworst if _vn > 0 else -1,
		_live(), av.units_drawn if av != null and not off else -1, _errs.count])

# --- main loop -----------------------------------------------------------------------------------------------

func _process(d: float) -> bool:
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		_t = 0.0
		if mode == "bench":
			_bench_setup()
			_phase = 0
			return false
		if mode == "walkin":
			_walkin_setup()
			return false
		_plan()
		_next()
		return false
	if mode == "bench":
		return _bench_step(d)
	if mode == "walkin":
		return _walkin_step(d)
	return _shots_step(d)

# --- swim lane: a painted river and lake (shot-only edits to the tool's own sim) ------------------------------

const RIVER_W := 34          # river box; the river runs north-south through it
const RIVER_H := 44
const RIVER_X := 15          # the river's first column in the box
const RIVER_WIDE := 5        # under SWIM_RUN_MAX: a squad may cross it
const LAKE := 32             # lake box side; the water fills it bar a 2-tile shore
var _river := Vector2i(-1, -1)
var _lake := Vector2i(-1, -1)

func _swim_paint() -> void:
	_river = _find(RIVER_W, RIVER_H, 14, 70, 60)
	if _river.x >= 0 or _river.y >= 0:
		for yy in RIVER_H:
			for xx in RIVER_W:
				var w := xx >= RIVER_X and xx < RIVER_X + RIVER_WIDE
				s.world.set_tile(posmod(_river.x + xx, Defs.WORLD_W), _river.y + yy,
					Defs.Terrain.WATER if w else Defs.Terrain.GRASS)
	_lake = _find(LAKE, LAKE, 14, 90, 40)
	if _lake.x >= 0 or _lake.y >= 0:
		for yy in LAKE:
			for xx in LAKE:
				var w := xx >= 2 and xx < LAKE - 2 and yy >= 2 and yy < LAKE - 2
				s.world.set_tile(posmod(_lake.x + xx, Defs.WORLD_W), _lake.y + yy,
					Defs.Terrain.WATER if w else Defs.Terrain.GRASS)
	print("AVT swim river box %s lake box %s home %s" % [_river, _lake, _home])

## Share (0..1) of the scene's live units in water.
func _wet_share() -> float:
	var a = s.army
	var n := 0
	var w := 0
	for u in int(a.n):
		var st := int(a.state[u])
		if st == AD.St.FREE or st == AD.St.DOWNED or not _sqs.has(int(a.squad[u])):
			continue
		n += 1
		if int(a.wet[u]) != 0:
			w += 1
	return float(w) / float(n) if n > 0 else 0.0

## A mixed foot + rider squad crossing the river (the shutter waits for it to be in the water).
func _sc_swim_squad() -> void:
	if _river.x < 0 and _river.y < 0:
		return
	var rx := _river.x + RIVER_X
	var y := _river.y + 6
	_frame(rx + 2, y + 1, 1.0)
	_sight(rx + 2, y + 1)
	var m := _squad(AD.Faction.PLAYER, "militia", 6, rx - 3, y, 2)
	_squad(AD.Faction.PLAYER, "rider", 4, rx - 6, y, 2, m)
	_order(m, AD.Op.MOVE, rx + RIVER_WIDE + 6, y + 1, AD.Stance.DEFENSIVE)

## A non-swimmer squad (brutes stand in for the cannon: the sim has no wheeled kind yet) ordered across: it stops at
## the bank.
func _sc_swim_bank() -> void:
	if _river.x < 0 and _river.y < 0:
		return
	var rx := _river.x + RIVER_X
	var y := _river.y + 30
	_frame(rx + 2, y + 1, 1.0)
	_sight(rx + 2, y + 1)
	var b := _squad(AD.Faction.PLAYER, "brute", 4, rx - 4, y, 2)
	_order(b, AD.Op.MOVE, rx + RIVER_WIDE + 5, y + 1, AD.Stance.DEFENSIVE)

## The hero mid-river (the camera follows him; the Breath bar shows beside Health).
func _sc_swim_hero() -> void:
	if _river.x < 0 and _river.y < 0:
		return
	main.command.leave(true)
	_focus = Vector2i(-1, -1)
	_sqs = PackedInt32Array()
	s.hero_guard = 30 * 600
	s.hero_air = 0
	_goto(_river.x + RIVER_X + RIVER_WIDE / 2, _river.y + 19, 1.0)

## The hero far from shore with no breath left: the Breath bar empty and flashing red ("Drowning!"). The guard keeps
## him up for the shot (hurt_hero skips while it runs).
func _sc_swim_drown() -> void:
	if _lake.x < 0 and _lake.y < 0:
		return
	main.command.leave(true)
	_focus = Vector2i(-1, -1)
	_sqs = PackedInt32Array()
	s.hero_guard = 30 * 600
	_goto(_lake.x + LAKE / 2, _lake.y + LAKE / 2, 1.0)
	s.hero_air = Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS

# --- walk-in frames (lane v021-armyview) -----------------------------------------------------------------------
## --walkin [--out=shots/wf] [--tag=after]: run with --fixed-fps 60 (2 frames a sim tick on any machine). Two lines of
## 96 (militia vs bandit thugs) meet 62+ tiles from home, so every row is WARM (no hero or home within HOT_RADIUS)
## and the front rows close in on army.gd's 3-tick cadence (CLOSE_K); the free camera holds still at 1x on the
## meeting point. Once WF_MIN rows are closing in, it records WF_FRAMES frames: each frame's PNG, and per live row the
## view's own drawn position (army_view.unit_world) and the sim's (the tool runs before the nodes, so both are the
## frame just drawn). Per class of walking rows (close = WARM and closing, warm, hot) it prints the per-frame screen
## displacement (mean / p99 / max px, frames over WF_JUMP px, frames standing still while walking) and how far the
## drawn row is behind the sim (px, and ticks of its walk):
## "AVT WALKIN tag=.. class=.. samples=N disp_mean=.. p99=.. max=.. jumps=N holds=N lag_mean=.. lag_max=.. lag_ticks=.."
## plus raw per-frame lines "AVT WF .." for the 4 rows closing in the longest.
## Lane v021-armyview2: --hot forces every squad HOT (rows step every tick, as near a hero or home); --stand=N leaves
## the squads standing N ticks, starts recording 2 ticks before their order and records WF_FRAMES_STAND frames. Two
## more classes then: hstart (a HOT row in the first WF_HSTART ticks after the order) and wstart (a WARM row in the
## first WF_WSTART ticks); the raw lines follow the 3 rows walking longest in that start class.
const WF_MIN := 12
const WF_FRAMES := 60
const WF_JUMP := 6.0
const WF_WAIT_S := 45.0
const WF_FRAMES_STAND := 90
const WF_HSTART := 6
const WF_WSTART := 16
const WF_WPX := float(Defs.WORLD_W * Defs.TILE_PX)   # world width px (army_view WPX): lag is taken on the nearest copy
var _word: Array = []             # --stand: [sq, tx, ty] orders held back
var _word_tick := -1              # --stand: tick the orders go in
const WF_WALK := 6                # frames either side: a row counts as walking if the sim moved it in that span
var _wf := -1                     # -1 waiting for the closing rows, else frames recorded
var _wtick := PackedInt32Array()
var _walpha := PackedFloat32Array()
var _wvx: Array = []              # per frame: PackedFloat32Array per row (view, world px; NAN = not drawn)
var _wvy: Array = []
var _wsx: Array = []              # per frame: sim position per row (world px)
var _wsy: Array = []
var _wcls: Array = []             # per frame: PackedInt32Array per row: -1 none, 0 close, 1 warm, 2 hot, 3 hstart, 4 wstart, 5 hfight

func _walkin_setup() -> void:
	var b := _find(40, 16, 62, 110, 90)
	if b.x < 0 and b.y < 0:
		print("AVT WALKIN setup failed: no box")
		_ok = false
		return
	_frame(b.x + 20, b.y + 8, 1.0)
	if whot:
		s.army.lod_force = AD.Lod.HOT   # before the spawns: every row HOT from its first tick
	for side in 2:
		var fac: int = AD.Faction.PLAYER if side == 0 else AD.Faction.BANDIT
		for k in 8:
			var x0 := (b.x + 3 + (k / 4) * 5) if side == 0 else (b.x + 32 + (k / 4) * 5)
			var sq := _squad(fac, "militia" if side == 0 else "bandit_thug", 12, x0, b.y + 1 + (k % 4) * 4, 4)
			if wstand > 0:
				_word.append([sq, b.x + (34 if side == 0 else 6), b.y + 8])
			else:
				_order(sq, AD.Op.ENGAGE, b.x + (34 if side == 0 else 6), b.y + 8, AD.Stance.AGGRESSIVE)
	if wstand > 0:
		_word_tick = int(s.tick) + wstand
	print("AVT WALKIN box %s units %d home %s zoom %.2f hot %d stand %d" % [b, _live(), _home, main.zoom, 1 if whot else 0, wstand])

func _walkin_closing() -> int:
	var a = s.army
	var n := 0
	for u in int(a.n):
		if int(a.state[u]) != AD.St.FIGHT or int(a.stand[u]) != 0:
			continue
		# --hot: every row is HOT and none is "closing" (a WARM-row flag): count the hot rows walking in on ladder3's
		# 3-tick cadence (FIGHT with a foe picked, army.gd: target >= -1 and no wall break)
		if (int(a.target[u]) >= 0 and int(a.brk[u]) < 0) if whot else int(a.closing[u]) == 1:
			n += 1
	return n

func _walkin_step(_d: float) -> bool:
	_pin_light()
	var av = _av()
	if av == null or not _ok:
		print("AVT WALKIN errors: %d (no view or setup failed)" % (_errs.count + 1))
		return true
	if _wf < 0 and wstand > 0:
		if int(s.tick) >= _word_tick - 2:
			print("AVT WALKIN start t %.2f tick %d (orders at tick %d)" % [_t, s.tick, _word_tick])
			_wf = 0
		return false
	if wstand > 0 and _word.size() > 0 and int(s.tick) >= _word_tick:
		for o in _word:
			_order(int(o[0]), AD.Op.ENGAGE, int(o[1]), int(o[2]), AD.Stance.AGGRESSIVE)
		_word = []
		print("AVT WALKIN orders in at tick %d (frame %d)" % [s.tick, _wf])
	if _wf < 0:
		var nc := _walkin_closing()
		if nc >= WF_MIN or _t > WF_WAIT_S:
			print("AVT WALKIN start t %.2f tick %d closing %d" % [_t, s.tick, nc])
			_wf = 0
		return false
	var a = s.army
	var n: int = int(a.n)
	var vx := PackedFloat32Array(); vx.resize(n)
	var vy := PackedFloat32Array(); vy.resize(n)
	var sx := PackedFloat32Array(); sx.resize(n)
	var sy := PackedFloat32Array(); sy.resize(n)
	var cl := PackedInt32Array(); cl.resize(n)
	for u in n:
		var st := int(a.state[u])
		var w: Vector2 = av.unit_world(u)
		vx[u] = w.x; vy[u] = w.y
		sx[u] = float(a.x[u]) * float(Defs.TILE_PX) / float(Defs.SUB)
		sy[u] = float(a.y[u]) * float(Defs.TILE_PX) / float(Defs.SUB)
		if st == AD.St.FREE or st == AD.St.DOWNED or int(a.stand[u]) == 1 or not is_finite(w.x):
			cl[u] = -1
		elif int(a.lod[u]) == AD.Lod.HOT:
			if wstand > 0 and int(s.tick) < _word_tick + WF_HSTART:
				cl[u] = 3
			elif st == AD.St.FIGHT and int(a.target[u]) >= -1 and int(a.brk[u]) < 0:
				cl[u] = 5   # hfight: a HOT row walking in (ladder3: every 3rd tick, a 3-tick step)
			else:
				cl[u] = 2
		elif int(a.closing[u]) == 1 and st == AD.St.FIGHT:
			cl[u] = 0
		else:
			cl[u] = 4 if wstand > 0 and int(s.tick) < _word_tick + WF_WSTART else 1
	_wvx.append(vx); _wvy.append(vy); _wsx.append(sx); _wsy.append(sy); _wcls.append(cl)
	_wtick.append(s.tick)
	_walpha.append(float(av.get("_alpha")))
	var img: Image = root.get_texture().get_image()
	img.save_png(out.path_join("wf_%s_%02d.png" % [tag, _wf]))
	_wf += 1
	if _wf >= (WF_FRAMES_STAND if wstand > 0 else WF_FRAMES):
		_walkin_report()
		return true
	return false

func _walkin_report() -> void:
	var z: float = main.zoom
	var nf := _wvx.size()
	var names := ["close", "warm", "hot", "hstart", "wstart", "hfight"]
	var disp: Array = [[], [], [], [], [], []]   # plain Arrays (by reference): appended in place
	var lag: Array = [[], [], [], [], [], []]
	var lagt: Array = [[], [], [], [], [], []]
	var jumps := PackedInt32Array([0, 0, 0, 0, 0, 0])
	var holds := PackedInt32Array([0, 0, 0, 0, 0, 0])
	var hmax := PackedInt32Array([0, 0, 0, 0, 0, 0])   # longest run of standing frames by one walking row
	var hrun := {}
	var tcls := (3 if whot else 4) if wstand > 0 else (5 if whot else 0)   # the class the raw lines follow
	var closeness := {}
	for f in range(1, nf):
		var cl: PackedInt32Array = _wcls[f]
		var cp: PackedInt32Array = _wcls[f - 1]
		var f0 := maxi(0, f - WF_WALK)
		var f1 := mini(nf - 1, f + WF_WALK)
		for u in mini(cl.size(), cp.size()):
			var c := cl[u]
			if c < 0 or c != cp[u] or u >= (_wsx[f0] as PackedFloat32Array).size() or u >= (_wsx[f1] as PackedFloat32Array).size():
				continue
			var walked := Vector2(_wsx[f1][u] - _wsx[f0][u], _wsy[f1][u] - _wsy[f0][u]).length()
			if walked < 0.01:
				hrun[u] = 0
				continue   # not walking around this frame
			if c == tcls:
				closeness[u] = int(closeness.get(u, 0)) + 1
			var d := Vector2(_wvx[f][u] - _wvx[f - 1][u], _wvy[f][u] - _wvy[f - 1][u]).length() * z
			disp[c].append(d)
			if d > WF_JUMP:
				jumps[c] += 1
			if d < 0.05:
				holds[c] += 1
				hrun[u] = int(hrun.get(u, 0)) + 1
				hmax[c] = maxi(hmax[c], int(hrun[u]))
			else:
				hrun[u] = 0
			# the view draws a row on the east-west copy nearest the camera (army_view WPX wrap): the sim x is
			# compared on the same copy, else the lag reads one world width (655360 px)
			var lxd: float = _wsx[f][u] - _wvx[f][u]
			lxd -= WF_WPX * roundf(lxd / WF_WPX)
			var l := Vector2(lxd, _wsy[f][u] - _wvy[f][u]).length() * z
			lag[c].append(l)
			var per_tick := walked * z / (float(f1 - f0) * 0.5)   # 2 frames a tick at --fixed-fps 60
			if per_tick > 0.01:
				lagt[c].append(l / per_tick)
	for c in 6:
		var dv := PackedFloat32Array(disp[c])
		if dv.size() == 0:
			print("AVT WALKIN tag=%s class=%s samples=0" % [tag, names[c]])
			continue
		var ls := PackedFloat32Array(lag[c])
		var lt := PackedFloat32Array(lagt[c])
		var ds := dv.duplicate(); ds.sort()
		var lss := ls.duplicate(); lss.sort()
		print("AVT WALKIN tag=%s class=%s samples=%d disp_mean=%.2f p99=%.2f max=%.2f jumps=%d holds=%d hold_run_max=%d lag_mean=%.2f lag_p99=%.2f lag_max=%.2f lag_ticks=%.2f" % [
			tag, names[c], dv.size(), _mean(dv), ds[mini(ds.size() - 1, int(ds.size() * 0.99))], ds[ds.size() - 1],
			jumps[c], holds[c], hmax[c], _mean(ls), lss[mini(lss.size() - 1, int(lss.size() * 0.99))], lss[lss.size() - 1],
			_mean(lt) if lt.size() > 0 else -1.0])
	if wstand > 0 and nf > 1:
		# start wait: frames from a standing row's first sim move to its first drawn move (2 frames a tick)
		var sw: Array = [[], [], [], [], [], []]
		var v0x: PackedFloat32Array = _wvx[0]
		var v0y: PackedFloat32Array = _wvy[0]
		var s0x: PackedFloat32Array = _wsx[0]
		var s0y: PackedFloat32Array = _wsy[0]
		for u in v0x.size():
			if not is_finite(v0x[u]):
				continue
			var fs := -1
			var fv := -1
			for f in range(1, nf):
				if u >= (_wsx[f] as PackedFloat32Array).size():
					break
				if fs < 0 and Vector2(_wsx[f][u] - s0x[u], _wsy[f][u] - s0y[u]).length() > 0.01:
					fs = f
				if fv < 0 and is_finite(_wvx[f][u]) and Vector2(_wvx[f][u] - v0x[u], _wvy[f][u] - v0y[u]).length() > 0.05:
					fv = f
			if fs < 0 or fv < 0:
				continue
			var c: int = (_wcls[fs] as PackedInt32Array)[u] if u < (_wcls[fs] as PackedInt32Array).size() else -1
			if c >= 0:
				sw[c].append(float(fv - fs))
		for c in 6:
			var w := PackedFloat32Array(sw[c])
			if w.size() > 0:
				var wsrt := w.duplicate(); wsrt.sort()
				print("AVT WALKIN tag=%s class=%s start_rows=%d start_wait_mean=%.2f start_wait_max=%d (frames)" % [
					tag, names[c], w.size(), _mean(w), int(wsrt[wsrt.size() - 1])])
	var top: Array = closeness.keys()
	top.sort_custom(func(p, q): return int(closeness[p]) > int(closeness[q]) or (int(closeness[p]) == int(closeness[q]) and int(p) < int(q)))
	for i in mini(3 if wstand > 0 else 4, top.size()):
		var u := int(top[i])
		for f in nf:
			if u >= (_wvx[f] as PackedFloat32Array).size():
				continue
			var d := 0.0
			if f > 0 and u < (_wvx[f - 1] as PackedFloat32Array).size():
				d = Vector2(_wvx[f][u] - _wvx[f - 1][u], _wvy[f][u] - _wvy[f - 1][u]).length() * z
			print("AVT WF tag=%s u=%d f=%d tick=%d alpha=%.2f cls=%d view=%.2f,%.2f sim=%.2f,%.2f disp=%.2f" % [tag, u, f,
				_wtick[f], _walpha[f], _wcls[f][u], _wvx[f][u], _wvy[f][u], _wsx[f][u], _wsy[f][u], d])
	print("AVT WALKIN errors: %d frames %d zoom %.2f" % [_errs.count, nf, z])

static func _mean(v: PackedFloat32Array) -> float:
	var t := 0.0
	for x in v:
		t += x
	return t / maxf(1.0, float(v.size()))
