extends "res://tools/trailer/shot_base.gd"
## Shot 3: one place, a locked camera, three days in ten seconds: camp, village, town. A sandbox world (Create New World)
## with instant build off: every site goes through the place command and is built by the colonists; the sim runs
## --tpf ticks per film frame.

const Town = preload("res://tools/trailer/town.gd")
const CAMP := [["campfire", 2, -1], ["shelter", -5, -4], ["storage", 3, -5], ["shelter", 5, 4], ["campfire", -4, 5]]
var town
var tpf := 180
var last := 0
var slow := 0                    # the last frames run slower: the town goes into the dusk with its windows lit
var _street := 0
var _site := 0
var _at: Vector2

func setup() -> void:
	frames = int(arg("frames", 300))
	tpf = int(arg("tpf", 252))
	main.prefs.citizens = false
	land(int(arg("seed", 4242)), {"world_type": "sandbox", "sandbox_start": "empty", "instant_build": false})
	slow = int(arg("slow", 60))
	last = frames - slow - int(arg("tail", 6))     # the town is up a little before the end
	town = Town.new(sim, col.home, int(arg("plan", 7)))
	town.plan(int(arg("streets", 99)))
	_words_first()
	field(Rect2i(col.home - Vector2i(30, 18), Vector2i(60, 36)), float(arg("thin", 0.5)))
	town.clear_streets()
	set_era(0)
	col.add_colonists(int(arg("people", 12)))
	note("town sites=%d streets=%d" % [town.sites.size(), town.runs.size()])
	reveal(col.home, 60)
	hero_to(Vector2(col.home) + Vector2(1.5, 2.5))
	for e in CAMP:                                 # the camp is being built when the camera rolls
		main._enq(Commands.place(sim.tick, e[0], posmod(col.home.x + e[1], Defs.WORLD_W), col.home.y + e[2]))
	for q in [[-29, -16, -11, 16], [12, -16, 26, 16]]:      # idle hands go to the woods
		work_area("chop", col.home + Vector2i(q[0], q[1]), col.home + Vector2i(q[2], q[3]))
	run(int(arg("pre", 260)))
	sim.day_time = int(Defs.DAY_TICKS * float(arg("day", 0.03)))
	_at = Vector2(col.home) + Vector2(float(arg("dx", 0)), float(arg("dy", 0)))
	look(_at, float(arg("zoom", 1)))

## The houses that would grow up behind the words are built after the words are gone (cut.txt: the first 3.6 s).
func _words_first() -> void:
	var words := Rect2(Vector2(col.home) + Vector2(-7.5, 6.5), Vector2(15, 3.3))
	var behind: Array = town.sites.filter(func(e): return words.intersects(Rect2(Vector2(e.at) - Vector2(0, 1), Vector2(col.def(e.kind).size) + Vector2(0, 1))))
	var rest: Array = town.sites.filter(func(e): return not e in behind)
	var k := mini(int(town.sites.size() * float(arg("after", 0.33))), rest.size())
	town.sites = rest.slice(0, k) + behind + rest.slice(k)
	note("sites behind the words %d, built from site %d on" % [behind.size(), k])

func frame(i: int) -> void:
	var t := clampf(float(i - 4) / float(last - 4), 0.0, 1.0)
	var w := t * t * 0.55 + t * 0.45                 # the town grows faster and faster
	while _street < int(ceilf(w * town.runs.size())):
		town.lay_street(_street)
		_street += 1
	while _site < int(ceilf(w * town.sites.size())):
		var q: Dictionary = town.sites[_site]
		main._enq(Commands.place(sim.tick, q.kind, posmod(q.at.x, Defs.WORLD_W), q.at.y))
		_site += 1
	for e in [[0.4, "firearms"], [0.8, "motor_vehicles"]]:       # new ages: the roofs change
		if t >= e[0] and not col.tech.has(e[1]) and int(arg("era", 1)) >= (1 if e[0] < 0.5 else 2):
			cheat("unlock_tech", [e[1]])
	if i % 10 == 0 and col.agents.size() < mini(int(arg("most", 60)), 10 + col.buildings.size() / 2):
		col.add_colonists(6)          # as many as the town has work for
	if i % 20 == 0 and t > 0.6:            # hands build first, the workshops fill up later
		town.staff()
	calm_sky()
	var left := float(frames - i) / float(slow + 1)
	for k in (tpf if left >= 1.0 else maxi(int(tpf * left * left), int(arg("crawl", 12)))) - 1:
		sim.step()
	sim.events.clear()
	if i % 50 == 0 or i == frames - 1:
		note("frame %d day %.3f tick %d people %d buildings %d (unfinished %d)" % [i, float(sim.day_time) / Defs.DAY_TICKS, sim.tick, col.agents.size(),
			col.buildings.size(), col.buildings.filter(func(b): return not b.done).size()])
	look(_at, main.zoom)
