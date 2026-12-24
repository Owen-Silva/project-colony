extends SceneTree
## Lane first-hour: does keeping the first woodcutter's logs out of the shelter grants cost lives? One citizens world,
## one difficulty, days 1 to 3, with a player who places one woodcutter 60 s in (--place=1) or never (--place=0) and
## does nothing else. READ-ONLY (runs on a base tree too). CPU-heavy: cloud only (tools/qa/cloud_first_wood.sh).
##   godot --headless --path . -s tools/qa/first_wood_probe.gd -- --seed=1 --diff=1 --place=1 --side=lane [--days=3]
## Prints one FIRSTWOOD line: homes / families at each nightfall, downs and deaths by cause, the woodcutter's ticks.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const LOGS := Defs.Res.LOGS

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := _arg("seed", "1").to_int()
	var diff := _arg("diff", "1").to_int()
	var place := _arg("place", "1").to_int() == 1
	var days := _arg("days", "3").to_int()
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, diff))
	var c = s.colony
	while c.cit.household_ids().size() == 0 and s.tick < 1800:
		s.step()
	var people: int = c.agents.size()
	var fams: int = c.cit.household_ids().size()
	var logs0: int = int(c.cit.pub[LOGS])
	var logs60 := -1
	var wid := -1
	var placed := -1
	var paid := -1
	var stands := -1
	var minhp := 100
	var night: bool = s.is_night()
	var falls := PackedStringArray()
	var downs := {}
	var deaths := {}
	var end: int = days * Defs.DAY_TICKS
	while s.tick < end:
		if s.tick == 60 * Defs.TICK_RATE:
			logs60 = int(c.cit.pub[LOGS])
		if place and wid < 0 and s.tick >= 60 * Defs.TICK_RATE and s.tick % 30 == 0:
			var p := Sandbox._spot(s, "woodcutter", c.home)
			if p.x >= 0:
				var id: int = c.next_id
				s.enqueue(Commands.place(s.tick, "woodcutter", p.x, p.y))
				s.events.clear()
				s.event_to.clear()
				s.step()
				var nb = c.building(id)
				if nb != null and String(nb.kind) == "woodcutter":
					wid = id
					placed = s.tick
				_events(s, downs, deaths)
				continue
		s.events.clear()
		s.event_to.clear()
		s.step()
		_events(s, downs, deaths)
		if wid >= 0 and stands < 0:
			var b = c.building(wid)
			if b != null:
				if paid < 0 and (b.done or int(b.delivered[LOGS]) >= int(Defs.bdef("woodcutter").cost[LOGS])):
					paid = s.tick
				if b.done:
					stands = s.tick
		if s.tick % 30 == 0:
			for a in c.agents:
				minhp = mini(minhp, int(a.hp))
		var n: bool = s.is_night()
		if n and not night:
			var home := 0
			for h in c.cit.household_ids():
				home += int(int(c.cit.hh.home[h]) != 0)
			falls.append("%d/%d@%d" % [home, c.cit.household_ids().size(), s.tick])
		night = n
	print("FIRSTWOOD side=%s diff=%d place=%d seed=%d people=%d fams=%d logs0=%d logs60=%d homes=%s placed=%d paid=%d stands=%d minhp=%d downs=%s deaths=%s left=%d logs=%d" % [
		_arg("side", "?"), diff, int(place), sd, people, fams, logs0, logs60, ",".join(falls), placed, paid, stands, minhp,
		JSON.stringify(downs).replace(" ", "_"), JSON.stringify(deaths).replace(" ", "_"), c.agents.size(), int(c.cit.pub[LOGS])])
	quit(0)

func _events(s, downs: Dictionary, deaths: Dictionary) -> void:
	for e in s.events:
		var x := String(e)
		var into = downs if x.begins_with("A colonist is down (") else (deaths if x.begins_with("A colonist died (") else null)
		if into != null:
			var k := x.get_slice("(", 1).get_slice(")", 0)
			into[k] = int(into.get(k, 0)) + 1
