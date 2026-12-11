extends RefCounted
## v0.2.1 lane L17: determinism and save checks on the bench scenes (tools/l17_scenes.gd). Two runs of the modern
## scene (200 infantry + 40 tanks + 20 artillery next to a 60-person colony) and of the arms market scene (citizens,
## 12 family shops, 32 deals, 8 open requests) over 2000 ticks give the same state hash; the market scene survives a
## save round trip through JSON (same canonical rows, same hash, same future). Timing lives in tools/l17_bench.gd.

const Scenes = preload("res://tools/l17_scenes.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")

const TICKS := 2000

func _modern_run() -> Array:
	var m := Scenes.modern_sim()
	var s = m.sim
	var spawned: int = m.spawned
	var fired := 0
	for i in TICKS:
		s.step()
		fired = maxi(fired, int(s.army.shells_n))
	return [s.state_hash(), hash(s.army.canonical()), spawned, int(s.army.live), fired, int(m.units)]

func test_l17_modern_two_run_hash(t) -> void:
	var a := _modern_run()
	var b := _modern_run()
	t.check(a[2] == a[5], "modern scene spawned %d of %d units" % [a[2], a[5]])
	t.check(a[3] < a[2], "nobody fell in %d ticks of the modern scene (live %d of %d)" % [TICKS, a[3], a[2]])
	t.check(a[0] == b[0] and a[1] == b[1], "two runs of the modern scene differ: sim %d/%d army %d/%d" % [a[0], b[0], a[1], b[1]])

func _market_run() -> Array:
	var m := Scenes.market_sim(1)
	var s = m.sim
	var mk = m.market
	var why: String = m.why
	var setup := [mk.deals_n() if mk != null else -1, mk.requests_n() if mk != null else -1]
	for i in TICKS:
		s.step()
	return [s.state_hash(), hash(mk.canonical()) if mk != null else 0, why, setup]

func test_l17_market_two_run_hash(t) -> void:
	var a := _market_run()
	t.check(String(a[2]) == "", "market scene setup: %s" % a[2])
	t.check(int(a[3][0]) == Scenes.DEALS and int(a[3][1]) == Scenes.REQUESTS,
		"market scene starts at %d deals / %d requests, want %d / %d" % [a[3][0], a[3][1], Scenes.DEALS, Scenes.REQUESTS])
	var b := _market_run()
	t.check(a[0] == b[0] and a[1] == b[1], "two runs of the market scene differ: sim %d/%d market %d/%d" % [a[0], b[0], a[1], b[1]])

func test_l17_market_save_roundtrip(t) -> void:
	var m := Scenes.market_sim(1)
	var s = m.sim
	t.check(String(m.why) == "", "market scene setup: %s" % m.why)
	for i in 600:
		s.step()
	var text: String = SaveSystem.to_json(s, 1)
	var b = Sim.new()
	var err: String = SaveSystem.from_json(text, b)
	t.check(err == "", "load: %s" % err)
	if err != "":
		return
	var ma = s.colony.arms_market
	var mb = b.colony.arms_market
	t.check(mb != null and mb.deals_n() == ma.deals_n() and mb.requests_n() == ma.requests_n() and mb.makers_n() == ma.makers_n(),
		"market rows after load: deals %d/%d requests %d/%d makers %d/%d" % [ma.deals_n(), mb.deals_n() if mb else -1,
		ma.requests_n(), mb.requests_n() if mb else -1, ma.makers_n(), mb.makers_n() if mb else -1])
	t.check(mb != null and ma.canonical() == mb.canonical(), "market canonical differs after load")
	t.check(s.state_hash() == b.state_hash(), "state hash differs after load")
	# the bench's staffing override is a harness knob, not saved: put it back on the loaded colony too
	var host := Scenes.BenchHost.new(b.colony)
	b.colony.arms_host = host
	mb.attach(host)
	for i in 600:
		s.step()
		b.step()
	t.check(s.state_hash() == b.state_hash() and ma.canonical() == mb.canonical(), "loaded game drifts in 600 ticks")
