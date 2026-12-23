extends SceneTree
## Where the time of an awake planet goes (lane space-wire): the parts of Universe.step, and the parts of each planet's own
## step, for one game loaded three times: home alone, home with the other planet awake and SP_AWAY people on it, home with
## the other planet awake and only the two who landed. For the price of a person: a home world of one player with as many.
##   godot --headless --path . -s tools/space_parts.gd     env: SP_HOME (200) SP_AWAY (60) SP_WARM (300) SP_TICKS (900 of each)
## Lines (us a step):  SPB parts case= whole= afar= home= settle= body= back= rest= fly= share=
##         SPB sim case= who=home|body people= whole= cmds= creatures= hero= clock= army= colony= rest=
##         SPB town case= second= tick_s3= agents= whole= cit= think= (the body's town, or the control's)
##         SPB unprofiled case= whole= (the same steps without any clock inside)

const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Host = preload("res://sim/citizens/host_colony.gd")
const Universe = preload("res://sim/space/universe.gd")
const Rest = preload("res://sim/space/rest.gd")
const Flights = preload("res://sim/space/flights.gd")
const Town = preload("res://tools/bigtown_bench.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const RestTest = preload("res://tests/test_space_rest.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const BLOCK := 100

func _init() -> void:
	var ok = _main()
	quit(0 if ok is bool and ok else 1)

func _main() -> bool:
	var people := _env("SP_HOME", 200)
	var away := _env("SP_AWAY", 60)
	var g: Array = RestTest._away()
	var u = g[0]
	var to: int = g[1]
	for pid in 2:
		Town._build_town(u.home.player(pid).colony, people / 2)
	var few := SaveSystem.to_json(u, 1)
	Town._build_town(u.bodies[to].player(0).colony, away)
	var many := SaveSystem.to_json(u, 1)
	var cases := {}
	for c in [["alone", many], ["town", many], ["landers", few]]:
		cases[c[0]] = _load(c[1])
		if cases[c[0]] == null:
			return false
	cases.alone = Universe.around(cases.alone.home)
	for c in ["town", "landers"]:
		Rest._row(cases[c], to).stay = 1 << 40
	for n in [away, 0]:                          # the control: a home world of one player, as many people, no space
		var h = Universe.around(PadTest._town(0))
		if n > 0:
			Town._build_town(h.home.player(0).colony, n)
		cases["home%d" % n] = _load(SaveSystem.to_json(h, 1))
		if cases["home%d" % n] == null:
			return false
	for c in cases:
		_plain(cases[c], _env("SP_WARM", 300))
	var ticks := _env("SP_TICKS", 900)
	var bare := {}
	var sums := {}
	for c in cases:
		bare[c] = 0
		sums[c] = {"u": _zero(9), "home": _zero(8), "body": _zero(8), "town": _zero(6)}
	Host.prof_clock = Time.get_ticks_usec
	for n in ticks / BLOCK:
		for c in cases:
			bare[c] += _plain(cases[c], BLOCK)
		Sim.prof_on = true
		Colony.prof_on = true
		Host.prof_on = true
		for c in cases:
			for i in BLOCK:
				_step(cases[c], to, sums[c])
		Sim.prof_on = false
		Colony.prof_on = false
		Host.prof_on = false
	for c in cases:
		_show(c, cases[c], to, sums[c], float(ticks), bare[c])
	return true

func _load(text: String):
	var w = Universe.new()
	var err: String = SaveSystem.from_json(text, w)
	if err != "":
		print("SPB BAD load: ", err)
		return null
	return w

func _plain(u, n: int) -> int:
	var t := Time.get_ticks_usec()
	for i in n:
		u.step()
	return Time.get_ticks_usec() - t

## Universe.step(), with a clock between its parts.
func _step(u, to: int, sum: Dictionary) -> void:
	var a: Array = [Time.get_ticks_usec()]
	if not u._orders.is_empty():
		u.apply_due()
	var space: bool = u.has_space()
	if space:
		u._sync_afar()
	Host.prof.fill(0)
	a.append(Time.get_ticks_usec())
	u.home.step()
	a.append(Time.get_ticks_usec())
	_add(sum.home, a[2] - a[1])
	if not space:
		_town(sum.town)
		_put(sum.u, [a[2] - a[0], a[1] - a[0], a[2] - a[1]])
		return
	a[2] = Time.get_ticks_usec()                 # (the adding up is not part of it)
	var home: int = sum.home[7]
	u._settle()
	Host.prof.fill(0)
	a.append(Time.get_ticks_usec())
	u.bodies[to].step()
	a.append(Time.get_ticks_usec())
	_add(sum.body, a[4] - a[3])
	_town(sum.town)
	a[4] = Time.get_ticks_usec()
	var body: int = sum.body[7]
	u._bring_back()
	a.append(Time.get_ticks_usec())
	Rest.tick(u)
	a.append(Time.get_ticks_usec())
	Flights.fly(u)
	a.append(Time.get_ticks_usec())
	u._share_research()
	a.append(Time.get_ticks_usec())
	var d: Array = [0, a[1] - a[0], home, a[3] - a[2], body, a[5] - a[4], a[6] - a[5], a[7] - a[6], a[8] - a[7]]
	d[0] = d.slice(1).reduce(func(x, y): return x + y, 0)
	_put(sum.u, d)

## The seven slots of the step that just ended; slot 7 = that step alone, the total stays in slot 8.
func _add(to: Array, us: int) -> void:
	if to.size() == 8:
		to.append(0)
	for i in 7:
		to[i] += Sim.prof[i]
	to[7] = us
	to[8] += us

func _town(to: Array) -> void:
	for i in 4:
		to[i] += Colony.prof[i]
	to[4] += Host.prof[0]
	to[5] += Host.prof[1]

func _put(to: Array, d: Array) -> void:
	for i in d.size():
		to[i] += d[i]

func _show(c: String, u, to: int, s: Dictionary, n: float, bare: int) -> void:
	var f := func(x) -> String: return "%.1f" % (x / n)
	print("SPB unprofiled case=%s whole=%s" % [c, f.call(bare)])
	print("SPB parts case=%s whole=%s afar=%s home=%s settle=%s body=%s back=%s rest=%s fly=%s share=%s" % ([c] + s.u.map(f)))
	for who in ["home", "body"]:
		if s[who].size() < 9:
			continue
		var w = u.home if who == "home" else u.bodies[to]
		var people := 0
		for p in w.players:
			people += p.colony.population() if p.colony != null else 0
		print("SPB sim case=%s who=%s people=%d whole=%s cmds=%s creatures=%s hero=%s clock=%s army=%s colony=%s rest=%s" % (
			[c, who, people, f.call(s[who][8])] + s[who].slice(0, 7).map(f)))
		var t := Time.get_ticks_usec()
		for i in 300:
			w.creatures.step(w)
		print("SPB creatures case=%s who=%s animals=%d step=%.1f" % [c, who, w.creatures.list.size(), (Time.get_ticks_usec() - t) / 300.0])
	print("SPB town case=%s second=%s tick_s3=%s agents=%s whole=%s cit=%s think=%s" % ([c] + s.town.map(f)))

func _zero(n: int) -> Array:
	var out: Array = []
	out.resize(n)
	out.fill(0)
	return out

func _env(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
