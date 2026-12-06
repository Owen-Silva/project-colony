extends SceneTree
## Trade screenshots (lane trade): runs the real game (--no-title) at the default 2x zoom in daylight and saves
##   caravan_1080.png         the nearest civ's caravan walking up its path to your storage
##   caravan_parked_1080.png  the same caravan parked at the door after the swap
##   trade_1080.png / trade_720.png   the Trade screen with two met civs and their deals
## Caravans are sent and hurried by setting their leg ends to now (trade.step does the legs, swaps and deals
## for real); the long road is shortened (trade.far_ticks = 1, as the tests do). Civs are primed like
## tests/test_trade.gd _prime so each has something to sell you. Toasts (met / deal) are cleared so they do not
## cover the column; the hero is put between your storage and the caravan so both are in frame.
## Usage: <godot> --path . --resolution 1920x1080 -s tools/trade_shots.gd -- --no-title --seed=11 --out=DIR
## Cloud: tools/cloud_trade_shots.sh.

const Defs = preload("res://sim/defs.gd")
const Trade = preload("res://sim/trade.gd")
const R = Defs.Res

var main
var out := "shots"
var _t := 0.0
var _step := 0
var _a: Dictionary = {}              # the caravan in the first shots

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	var s = main.sim if main != null else null
	match _step:
		0:
			if _t > 3.0:
				var civs := _civs_by_distance(s)
				print("TRADE SHOT civs in reach: %d, colony home %s, day_time %d" % [civs.size(), s.colony.home, s.day_time])
				if civs.size() < 2:
					print("TRADE SHOT FAIL fewer than 2 civs in reach")
					return true
				s.trade.far_ticks = 1
				_a = _send(s, civs[0])
				if _a.is_empty():
					return true
				_hurry(s, _a)                       # out -> in: on the real path to your storage
				main.set_hand("")                   # empty hand: no build ghost in the shots (Q)
				var dur := int(_a.t1) - int(_a.t0)
				var back := int(dur * 0.93)         # the head a few tiles from the door, the column behind it
				_a.t0 = int(_a.t0) - back
				_a.t1 = int(_a.t1) - back
				s.trade._update_due()
				# the camera (hero) between your storage door and where the head will be at the shot
				var door := Vector2(float(_a.door[0]) + 0.5, float(_a.door[1]) + 0.5)
				var head: Vector2 = s.trade.pos_of(_a, float(s.tick + 60))[0]
				_hero_to(s, _passable_near(s, Vector2i(((door + head) * 0.5).floor()) + Vector2i(-2, 0)))
				s.events.clear()                    # the "You met" toast would cover part of the column
				print("TRADE SHOT caravan %d of civ %d leg %s, crew %s, path %d steps, door %s" % [_a.id, _a.civ, _a.leg, _a.crew, (_a.path as Array).size(), _a.door])
				_next()
		1:
			if _t > 2.0:
				_shot("caravan_1080")
				_hurry(s, _a)                       # in -> trade: the swap (a real deal)
				var civs := _civs_by_distance(s)
				s.colony.stock[R.FOOD] = 20         # eaten since: the second civ has something to sell too
				var b := _send(s, civs[1])
				if not b.is_empty():
					for i in 4:                     # out -> in -> trade (deal) -> back -> home: on its way back
						_hurry(s, b)
				s.events.clear()                    # deal toasts likewise (the Trade screen lists the deals)
				print("TRADE SHOT deals: %d" % s.trade.deals.size())
				for dl in s.trade.deals:
					print("TRADE SHOT deal: civ %d %s" % [int(dl.civ), Trade.deal_text(dl)])
				_next()
		2:
			if _t > 2.0:
				_shot("caravan_parked_1080")
				main.trade_screen.open(s)
				_next()
		3:
			if _t > 1.0:
				_shot("trade_1080")
				root.get_window().size = Vector2i(1280, 720)
				_next()
		4:
			if _t > 1.5:
				_shot("trade_720")
				return true
	return false

func _next() -> void:
	_step += 1
	_t = 0.0

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(name + ".png")
	img.save_png(p)
	print("TRADE SHOT %s %s" % [p, img.get_size()])

## Living civs in caravan reach, nearest first.
func _civs_by_distance(s) -> Array:
	var ids: Array = []
	for cid in s.civs.civ_ids():
		var dd: int = s.trade.dist_of(cid)
		if dd >= 0 and s.trade.in_reach(cid) and s.civs.life.civ[cid].alive:
			ids.append(cid)
	ids.sort_custom(func(a, b): return s.trade.dist_of(a) < s.trade.dist_of(b))
	return ids

## Meet the civ, prime it (food to sell, wants goods), you hold spare logs and little food; send its caravan.
func _send(s, cid: int) -> Dictionary:
	var c = s.civs.life.civ[cid]
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = maxi(int(s.colony.stock[R.LOGS]), 150)
	s.trade.meet(s, cid, "explored")
	var p: Dictionary = s.trade.plan(s, cid, s.tick)
	if (p.get("load", {}) as Dictionary).is_empty():
		print("TRADE SHOT FAIL civ %d: nothing to trade (plan %s)" % [cid, p])
		return {}
	s.trade._dispatch(s, cid, p, s.tick)
	return s.trade.caravans[s.trade.caravans.size() - 1]

## The nearest passable tile (spiral) to t.
func _passable_near(s, t: Vector2i) -> Vector2i:
	for r in 8:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and s.world.passable(t.x + ox, t.y + oy):
					return t + Vector2i(ox, oy)
	return t

## Put the hero (and so the camera) on a tile.
func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

## End the caravan's current leg now (trade.step runs the next leg for real).
func _hurry(s, cv: Dictionary) -> void:
	cv.t1 = s.tick
	s.trade.step(s)
