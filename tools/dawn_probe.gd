extends SceneTree
## Lane dawn (QA run 2 S2-1): time one dawn by hand on a pre-dawn save (tools/qa/soak.gd --snap=P writes them).
## Loads the save REPS times (fresh each time) and steps the dawn tick (the shelter call drops, every sheltering
## colonist is released and thinks) plus the next 60 ticks, printing per rep the dawn tick's usec, Colony.prof, the
## worst tick of the 60 after it and how many colonists thought per tick. Then, on one more fresh load, the parts of
## Colony._think_idle are timed one by one for every jobless adult (each part ITER times, usec per call).
## Also: each released colonist's _think timed once, by kind (DPROBE bykind). CAUTION: a loaded save starts with cold
## derived caches (chunks, gather reach, Pathfind labels), so the first ticks and some workers (foragers, farms) read
## far higher than in a running game; judge the dawn by tools/qa/soak.gd --dwin (tools/cloud_dawn.sh).
## godot --headless --path . -s tools/dawn_probe.gd -- --snap=C:/path/snap_s11_d42.json [--reps=3] [--iter=20]

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Automation = preload("res://sim/automation.gd")
const Hazards = preload("res://sim/hazards.gd")

func _load(path: String):
	var s = Sim.new()
	var err: String = SaveSystem.from_json(FileAccess.get_file_as_string(path), s)
	if err != "":
		push_error("load failed: " + err)
		return null
	return s

func _initialize() -> void:
	var snap := ""
	var reps := 3
	var iter := 20
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--snap="):
			snap = a.substr(7)
		elif a.begins_with("--reps="):
			reps = int(a.substr(7))
		elif a.begins_with("--iter="):
			iter = int(a.substr(7))
	Colony.prof_on = true
	for r in reps:
		var s = _load(snap)
		if s == null:
			quit(1)
			return
		var c = s.colony
		var sheltered := 0
		for a in c.agents:
			if String(a.task.get("k", "")) == "shelter":
				sheltered += 1
		var u := Time.get_ticks_usec()
		s.step()
		var d := Time.get_ticks_usec() - u
		var col := Array(Colony.prof)
		var worst := 0
		var worst_i := -1
		var tot := 0
		for i in 60:
			u = Time.get_ticks_usec()
			s.step()
			var dd := Time.get_ticks_usec() - u
			tot += dd
			if dd > worst:
				worst = dd
				worst_i = i + 1
		var held := 0
		for a in c.agents:
			if String(a.task.get("k", "")) == "shelter" and not a.down:
				held += 1
		print("DPROBE rep=%d pop=%d buildings=%d sheltered=%d dawn_us=%d col=%s next60_worst_us=%d at=+%d next60_mean_us=%d still_held=%d hash=%d" % [
			r, c.population(), c.buildings.size(), sheltered, d, col, worst, worst_i, tot / 60, held, s.state_hash()])
	_bykind(snap)
	_split(snap, iter, false)
	if "_cap_hold" in Colony.new(null, RandomNumberGenerator.new()):
		_split(snap, iter, true)
	quit(0)

## Every sheltering colonist released by hand, then each one's _think timed once (no budget outside step()), summed
## by kind: worker (by building kind), idle, child, carrying.
func _bykind(snap: String) -> void:
	var s = _load(snap)
	var c = s.colony
	c.night_call = false
	c.tick = s.tick
	for a in c.agents:
		if String(a.task.get("k", "")) == "shelter":
			c._release(a)
			a.wait = 0
	var by := {}
	var tot := 0
	for a in c.agents:
		var k := "idle"
		if int(a.carry) >= 0:
			k = "carry"
		elif int(a.get("ls", 0)) == 1:
			k = "child"
		elif int(a.b) != 0 and c.building(int(a.b)) != null:
			k = "w:" + String(c.building(int(a.b)).kind)
		var u := Time.get_ticks_usec()
		c._think(a)
		var d := Time.get_ticks_usec() - u
		tot += d
		if not by.has(k):
			by[k] = [0, 0]
		by[k][0] += 1
		by[k][1] += d
	print("DPROBE bykind total_us=%d %s" % [tot, JSON.stringify(by)])

## Every jobless adult released by hand (as Colony._tick_agent does at dawn), then each _think_idle part timed.
func _split(snap: String, iter: int, hold: bool) -> void:
	var s = _load(snap)
	var c = s.colony
	c.night_call = false
	c.tick = s.tick
	var n := 0
	var parts := {}
	var keys := ["douse", "sites_supply", "sites_build", "idle_first", "if_parts", "if_serve2", "orders_hi", "room_food",
		"room_other", "capacity", "food_room", "outputs_scan", "orders_vs_haul", "find_haul", "feed_scan", "idle_last",
		"serve1", "serve0", "orders_any", "whole"]
	for k in keys:
		parts[k] = 0
	for a in c.agents:
		if String(a.task.get("k", "")) == "shelter":
			c._release(a)
	for a in c.agents:
		if int(a.b) != 0 or int(a.get("ls", 0)) == 1 or int(a.carry) >= 0:
			continue
		n += 1
		var snapshot := [c.stock_reserved.duplicate(), c.storage_incoming]
		if hold:
			c._cap_hold = -1
			c._cap_hold = c.capacity()   # lane dawn: as inside _think (the parts below see the held capacity)
		parts.douse += _t(iter, func(): Hazards.think_douse(c, a); a.task = {})
		parts.sites_supply += _t(iter, func():
			for b in c.buildings:
				if b.done or c._skip_unreachable(b):
					continue
				var cost: Array = Defs.bdef(b.kind).cost
				for rr in Defs.RES_COUNT:
					var rem: int = cost[rr] - b.delivered[rr] - b.incoming[rr]
					var _av: int = c.stock[rr] - c.stock_reserved[rr]
					if rem < -1000:
						pass)
		parts.sites_build += _t(iter, func():
			for b in c.buildings:
				if b.done or not c._supplied(b) or c._skip_unreachable(b):
					continue
				c._count_tasks("build", b.id))
		parts.if_parts += _t(iter, func():
			if c.stock[Defs.Res.PARTS] - c.stock_reserved[Defs.Res.PARTS] > 0:
				for b in c.buildings:
					if b.done and int(b.get("wear", 0)) >= Defs.WEAR_REPAIR_AT:
						pass)
		parts.if_serve2 += _t(iter, func(): Automation._serve(c, a, 2, c.idle_blds()[c.IB_HIGH]); _undo(c, a, snapshot))
		parts.idle_first += _t(iter, func(): Automation.idle_first(c, a); _undo(c, a, snapshot))
		parts.orders_hi += _t(iter, func():
			if c.orders != null:
				c.orders.free_pick(c, a, 2)
			_undo(c, a, snapshot))
		parts.room_food += _t(iter, func(): c.room_for(Defs.Res.FOOD))
		parts.room_other += _t(iter, func(): c.room_for(Defs.Res.LOGS))
		parts.capacity += _t(iter, func(): c.capacity())
		parts.food_room += _t(iter, func(): c.food_room())
		parts.outputs_scan += _t(iter, func():
			for b in c.buildings:
				if not b.done or int(Defs.bdef(b.kind).cap) == 0 or c._skip_unreachable(b):
					continue
				if Automation.prio(b) != 1:
					continue
				for rr in Defs.RES_COUNT:
					var _x: int = b.out[rr] - b.out_res[rr])
		parts.orders_vs_haul += _t(iter, func():
			if c.orders != null:
				c.orders.free_pick_vs_haul(c, a, null)
			_undo(c, a, snapshot))
		parts.find_haul += _t(iter, func(): c.ground.find_haul(c, a))
		parts.feed_scan += _t(iter, func():
			for b in c.buildings:
				if b.done and b.workers > 0 and Defs.bdef(b.kind).has("recipe") and Automation.prio(b) == 1:
					c._skip_unreachable(b))
		parts.idle_last += _t(iter, func(): Automation.idle_last(c, a); _undo(c, a, snapshot))
		parts.serve1 += _t(iter, func(): Automation._serve(c, a, 1, c.idle_blds()[c.IB_NORMAL]); _undo(c, a, snapshot))
		parts.serve0 += _t(iter, func(): Automation._serve(c, a, 0, c.idle_blds()[c.IB_LOW]); _undo(c, a, snapshot))
		parts.orders_any += _t(iter, func():
			if c.orders != null:
				c.orders.free_pick(c, a)
			_undo(c, a, snapshot))
		if hold:
			c._cap_hold = -1
		parts.whole += _t(1, func(): c._think(a))   # through _think: the lane's capacity hold applies
		a.task = {}
		a.path = []
		a.wait = 0
		c.stock_reserved = snapshot[0].duplicate()
		c.storage_incoming = snapshot[1]
	var line := "DPROBE split%s jobless=%d (usec per call, mean over them):" % [" hold" if hold else "", n]
	for k in keys:
		line += " %s=%.1f" % [k, float(parts[k]) / maxi(1, n)]
	print(line)

## A part that may have handed out a task: drop it again (reservations made on buildings are not undone; the
## numbers are for timing only).
func _undo(c, a: Dictionary, snapshot: Array) -> void:
	a.task = {}
	c.stock_reserved = snapshot[0].duplicate()
	c.storage_incoming = snapshot[1]

func _t(iter: int, f: Callable) -> float:
	var u := Time.get_ticks_usec()
	for i in iter:
		f.call()
	return float(Time.get_ticks_usec() - u) / iter
