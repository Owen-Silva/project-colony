extends SceneTree
## Lane gov-laws: cross-platform check of the Government laws that act. A Hard citizens world (no campfire at the
## landing, so families petition for one); two families' petitions opened; then, as commands: work day long, night
## work fires, a bounty on logs (and one on stone cancelled later), one petition granted (its campfire site finished at
## once on every copy, so it is lit by the first dusk) and one declined. Runs the game and a twin fed JSON copies of
## the commands (numbers as floats, as off the wire), prints the state hash every --every ticks, then loads a save
## taken half way and plays it to the end. Compare the "CITLAWS h" / "CITLAWS end" lines across OSes.
##   godot --headless --path . -s tools/cit_laws_xplat.gd -- [--seed=11] [--ticks=21600] [--every=1800]
## Prints: CITLAWS effects ..., CITLAWS h <tick> <hash>, CITLAWS night ..., CITLAWS end <tick> <hash>,
## CITLAWS pair equal yes|NO, CITLAWS reload equal yes|NO, then CITLAWS OK / CITLAWS BAD.
const Defs = preload("res://sim/defs.gd")
const SimScript = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Gov = preload("res://sim/citizens/gov.gd")

var opt := {"seed": 11, "ticks": 21600, "every": 1800}

func _world(sd: int):
	SimScript.citizens_new_worlds = true
	var s = SimScript.new()
	s.new_game(sd)
	SimScript.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.HARD})
	for i in 3:
		s.step()
	return s

## The first household (not in skip) that petitions for a campfire after update_petition, in id order; 0 = none.
func _open_petition(s, skip: Array) -> int:
	var cit = s.colony.cit
	for h in cit.hh.ids():
		if skip.has(int(h)):
			continue
		cit.gov.update_petition(cit, int(h))
		if String(cit.hh.petition[h]) == Gov.PET_CAMPFIRE:
			return int(h)
	return 0

## Kinds tried, in order, for the public workplace in the campfire's light (a farm needs soil nearby).
const LIT_KINDS := ["farm", "woodcutter", "forager", "quarry"]

## A finished public `kind` placed on the first free tile in Chebyshev rings rmin..rmax around `at` (0 = none).
func _place_done(s, kind: String, at: Vector2i, rmin: int, rmax: int) -> int:
	var c = s.colony
	for r in range(rmin, rmax + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(at.x + dx, Defs.WORLD_W), at.y + dy)
				if c.placement_error(kind, p.x, p.y) != "":
					continue
				var id: int = c.place(kind, p.x, p.y)
				if id > 0:
					c.debug_complete(id)
					return id
	return 0

## Unfinished public campfires, ascending id.
func _fire_sites(s) -> Array:
	var out: Array = []
	for b in s.colony.buildings:
		if b.kind == "campfire" and not b.done and int(b.get("own", 0)) == 0:
			out.append(int(b.id))
	out.sort()
	return out

func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv: PackedStringArray = str(arg).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = int(kv[1])
	var sd: int = int(opt.seed)
	var end: int = int(opt.ticks)
	var every: int = maxi(1, int(opt.every))
	var ok := true
	var a = _world(sd)
	var b = _world(sd)
	var ha := _open_petition(a, [])
	var hb := _open_petition(b, [])
	var ha2 := _open_petition(a, [ha])
	var hb2 := _open_petition(b, [hb])
	print("CITLAWS seed=%d ticks=%d petitions %d %d (twin %d %d)" % [sd, end, ha, ha2, hb, hb2])
	if ha == 0 or ha2 == 0 or ha != hb or ha2 != hb2:
		print("CITLAWS setup failed: two campfire petitions needed")
		print("CITLAWS BAD")
		quit(1)
		return
	var t0: int = a.tick
	var cmds: Array = [
		{"type": "cit_law", "tick": t0, "name": "work_day", "value": "long"},
		{"type": "cit_law", "tick": t0, "name": "night_work", "value": "fires"},
		{"type": "cit_bounty", "tick": t0, "op": "post", "res": Defs.Res.LOGS, "units": 100, "reward": 5},
		{"type": "cit_bounty", "tick": t0, "op": "post", "res": Defs.Res.STONE, "units": 50, "reward": 2},
		{"type": "cit_petition", "tick": t0, "hid": ha, "answer": "grant"},
		{"type": "cit_petition", "tick": t0, "hid": ha2, "answer": "decline"},
		{"type": "cit_bounty", "tick": t0 + 3000, "op": "cancel", "id": 2},
		{"type": "cit_crew", "tick": t0, "slots": 4, "pay": 2},     # a works crew, so a public post can be staffed
	]
	for cmd in cmds:
		a.enqueue(cmd.duplicate())
		b.enqueue(JSON.parse_string(JSON.stringify(cmd)))
	a.step()
	b.step()
	var fa: Array = _fire_sites(a)
	var fb: Array = _fire_sites(b)
	if fa.size() > 0 and fa == fb:
		a.colony.debug_complete(int(fa[-1]))      # the promise kept at once (same on both), so fires has a light
		b.colony.debug_complete(int(fb[-1]))
	# A public farm in that light, staffed by the crew (cit_staff, as Owen's + would send it), so fires has someone
	# to keep at work past the dusk call. Placed the same way on both copies; staffed again later as the crew fills.
	var farm_a := 0
	var farm_b := 0
	if fa.size() > 0 and fa == fb:
		var fat: Vector2i = Vector2i(int(a.colony.building(int(fa[-1])).x), int(a.colony.building(int(fa[-1])).y))
		for kind in LIT_KINDS:                    # a farm needs soil; else the first gathering kind that fits
			farm_a = _place_done(a, kind, fat, 2, Defs.WARM_RADIUS)
			farm_b = _place_done(b, kind, fat, 2, Defs.WARM_RADIUS)
			if farm_a > 0 or farm_b > 0:
				print("CITLAWS lit workplace %s" % kind)
				break
	print("CITLAWS lit farm %d (twin %d)" % [farm_a, farm_b])
	if farm_a > 0 and farm_a == farm_b:
		for dt in [1800, 4200, 7200]:
			var st := {"type": "cit_staff", "tick": a.tick + int(dt), "id": farm_a, "n": 2}
			a.enqueue(st.duplicate())
			b.enqueue(JSON.parse_string(JSON.stringify(st)))
	var ga = a.colony.cit.gov
	var hh = a.colony.cit.hh
	var eff: bool = int(ga.wpct) == 115 and bool(ga.fires) and int(hh.pet_granted[ha]) > 0 \
		and int(hh.pet_quiet[ha2]) > 0 and ga.bounties.size() == 2 and fa.size() > 0
	print("CITLAWS effects wpct=%d fires=%s granted=%d quiet=%d bounties=%d fire_site=%s -> %s" % [int(ga.wpct),
		str(ga.fires), int(hh.pet_granted[ha]), int(hh.pet_quiet[ha2]), ga.bounties.size(), str(fa), "ok" if eff else "BAD"])
	ok = ok and eff
	var mid: int = t0 + end / 2
	var save := ""
	var pair := true
	var night_first := -1
	var late_max := 0
	var late_ticks := 0
	var late_busy := 0
	while a.tick < t0 + end:
		a.step()
		b.step()
		if a.tick == mid:
			save = SaveSystem.to_json(a, 1)
		if a.colony.night_call:
			if night_first < 0:
				night_first = a.tick
				var crew := 0
				var at_wp: Array = []
				for ag in a.colony.agents:
					crew += 1 if int(ag.get("gov", 0)) == 1 else 0
					if farm_a > 0 and int(ag.b) == farm_a:
						at_wp.append("%d:%s/%s/hh%d" % [int(ag.id), String(ag.task.get("k", "")), str(ag.down),
							int(ag.get("hh", 0))])
				print("CITLAWS dusk crew %d slots %d at lit workplace %s" % [crew, int(a.colony.cit.gov.crew_slots), str(at_wp)])
			var late := 0
			for ag in a.colony.agents:
				# Kept out past the dusk call at the lit workplace: every tick of the call sends anyone works_late
				# does not keep to the shelter (colony._tick_agent), so a citizen there who is not sheltering was kept
				# by the fires law. Counted with or without a task: on seed 3 the only lit workplace that fits is a
				# woodcutter with no trees in reach, so its two crew stand kept in the light with nothing to cut.
				if int(ag.get("hh", 0)) != 0 and farm_a > 0 and int(ag.b) == farm_a and not ag.down \
						and String(ag.task.get("k", "")) != "shelter":
					late += 1
					if not ag.task.is_empty():
						late_busy += 1
			late_max = maxi(late_max, late)
			if late > 0:
				late_ticks += 1
		if a.tick % every == 0:
			var h1: int = a.state_hash()
			var h2: int = b.state_hash()
			print("CITLAWS h %d %d" % [a.tick, h1])
			if h1 != h2:
				pair = false
				print("CITLAWS pair differs at %d: %d vs %d" % [a.tick, h1, h2])
	var he: int = a.state_hash()
	print("CITLAWS night first=%d late_max=%d late_ticks=%d busy_ticks=%d" % [night_first, late_max, late_ticks, late_busy])
	print("CITLAWS bounties %s next=%d approval_granted=%d approval_declined=%d petition_granted='%s'" % [
		str(a.colony.cit.bounty_rows()), int(ga.bounty_next_id), int(hh.approval[ha]), int(hh.approval[ha2]),
		String(hh.petition[ha])])
	print("CITLAWS ledger '%s'" % a.colony.cit.check_ledger())
	print("CITLAWS end %d %d" % [a.tick, he])
	pair = pair and he == b.state_hash()
	print("CITLAWS pair equal %s" % ("yes" if pair else "NO"))
	var c = SimScript.new()
	var err := SaveSystem.from_json(save, c) if save != "" else "no save taken"
	var reload := err == ""
	if reload:
		while c.tick < a.tick:
			c.step()
		reload = c.state_hash() == he
	print("CITLAWS reload equal %s (from tick %d, err '%s')" % ["yes" if reload else "NO", mid, err])
	print("CITLAWS lit work seen %s" % ("yes" if late_max > 0 else "NO"))
	ok = ok and pair and reload and a.colony.cit.check_ledger() == "" and late_max > 0 and farm_a > 0
	print("CITLAWS OK" if ok else "CITLAWS BAD")
	quit(0)
