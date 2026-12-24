extends SceneTree
## Lane first-hour: does keeping the first woodcutter's logs out of the shelter grants cost lives? One citizens world,
## one difficulty, --days days, with a player who places one woodcutter 60 s in (--place=1) or never (--place=0) and
## does nothing else. READ-ONLY (runs on a base tree too). CPU-heavy: cloud only (tools/qa/cloud_first_wood.sh).
##   godot --headless --path . -s tools/qa/first_wood_probe.gd -- --seed=1 --diff=1 --place=1 --side=lane [--days=3] [--charter=10]
## Prints one FIRSTWOOD line: homes / families at each nightfall, downs and deaths by cause, the woodcutter's ticks,
## the shared logs 1 / 5 / 10 minutes in, homes / families / people at the end of days 5, 10 and 20, companies opened and
## bankrupt (companies exist only after a charter: --charter=N signs one at the end of day N).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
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
	var logs5 := -1
	var logs10 := -1
	var sign_at: int = _arg("charter", "0").to_int() * Defs.DAY_TICKS
	var signed := "never"
	var seq := 0
	var firms := [0, 0]
	var marks := PackedStringArray()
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
		if s.tick == 300 * Defs.TICK_RATE:
			logs5 = int(c.cit.pub[LOGS])
		if s.tick == 600 * Defs.TICK_RATE:
			logs10 = int(c.cit.pub[LOGS])
		if sign_at > 0 and s.tick >= sign_at:
			sign_at = 0
			var why := Sandbox.charter(s)
			signed = "day%d" % (s.tick / Defs.DAY_TICKS) if why == "" else why.replace(" ", "_")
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
		if c.econ != null and c.econ.chartered() and s.tick % 600 == 0:
			for it in c.econ.news.since(seq):
				firms[0] += int(int(it.kind) == DE.NewsKind.FIRM_OPEN)
				firms[1] += int(int(it.kind) == DE.NewsKind.FIRM_BANKRUPT)
			seq = c.econ.news.seq()
		if s.tick % Defs.DAY_TICKS == 0 and s.tick / Defs.DAY_TICKS in [5, 10, 20]:
			marks.append("%d:%s:%d" % [s.tick / Defs.DAY_TICKS, _homes(c), c.agents.size()])
		if s.tick % 30 == 0:
			for a in c.agents:
				minhp = mini(minhp, int(a.hp))
		var n: bool = s.is_night()
		if n and not night:
			falls.append("%s@%d" % [_homes(c), s.tick])
		night = n
	print("FIRSTWOOD side=%s diff=%d place=%d seed=%d people=%d fams=%d logs0=%d logs60=%d homes=%s placed=%d paid=%d stands=%d minhp=%d downs=%s deaths=%s left=%d logs=%d logs5=%d logs10=%d days=%s charter=%s firms=%d bankrupt=%d" % [
		_arg("side", "?"), diff, int(place), sd, people, fams, logs0, logs60, ",".join(falls), placed, paid, stands, minhp,
		JSON.stringify(downs).replace(" ", "_"), JSON.stringify(deaths).replace(" ", "_"), c.agents.size(), int(c.cit.pub[LOGS]),
		logs5, logs10, ",".join(marks), signed, firms[0], firms[1]])
	quit(0)

## "with a home/families"
func _homes(c) -> String:
	var home := 0
	for h in c.cit.household_ids():
		home += int(int(c.cit.hh.home[h]) != 0)
	return "%d/%d" % [home, c.cit.household_ids().size()]

func _events(s, downs: Dictionary, deaths: Dictionary) -> void:
	for e in s.events:
		var x := String(e)
		var into = downs if x.begins_with("A colonist is down (") else (deaths if x.begins_with("A colonist died (") else null)
		if into != null:
			var k := x.get_slice("(", 1).get_slice(")", 0)
			into[k] = int(into.get(k, 0)) + 1
