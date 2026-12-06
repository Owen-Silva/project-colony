extends SceneTree
## Lane econland: the sandbox Developed town's chartered economy over game days (QA S-1/S-2/S-3). Headless, quits on
## its own. One "ESB day" line per game day, then the Economy window's four layer tabs built from the live facade and
## one "ESB END" line.
##   <godot> --headless --path . -s tools/econ_sandbox_run.gd -- --seed=7 --days=10

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")

var cfg := {"seed": 7, "days": 10}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=")
		if kv.size() == 2 and cfg.has(kv[0]):
			cfg[kv[0]] = int(kv[1])
	var s = Sim.new()
	s.new_game(int(cfg.seed) & 0x7fffffff)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered():
		print("ESB END fail=no_charter")
		quit(1)
		return
	e.debug_checks = true
	print("ESB start seed=%d colonists=%d buildings=%d econ_h=%d" % [int(cfg.seed), c.agents.size(), c.buildings.size(), int(e.h)])
	var gdp_max := 0
	var firms_max := 0
	var posted := 0
	var t0 := Time.get_ticks_msec()
	for d in int(cfg.days):
		for i in Defs.DAY_TICKS:
			s.step()
		var I := func(k: int) -> int: return e.indicator(k)
		var st := {}
		for fid in e.firms.n:
			var k: String = DE.FS_IDS[int(e.firms.status[fid])]
			st[k] = int(st.get(k, 0)) + 1
		var cst := {}
		for it in e.contracts.items:
			var k := str(it.get("state", "?"))
			cst[k] = int(cst.get(k, 0)) + 1
		posted = e.contracts.items.size()
		gdp_max = maxi(gdp_max, I.call(DE.Ind.GDP_Y))
		firms_max = maxi(firms_max, int(st.get("active", 0)))
		var w := []
		for cl in DE.WORK_CLS:
			w.append(int(e.labor.wage(cl)))
		print("ESB day=%d h=%d colonists=%d pop=%d beds=%d gdp_y=%d money=%d treasury=%d cpi=%d infl_bp=%d u_bp=%d wage_idx=%d wages=%s rate_bp=%d firms=%s contracts=%s listed=%d officials=%d news=%d inv_fail=%d %s" % [
			d + 1, int(e.h), c.agents.size(), I.call(DE.Ind.POP), int(e.households.beds), I.call(DE.Ind.GDP_Y),
			I.call(DE.Ind.MONEY), I.call(DE.Ind.TREASURY), I.call(DE.Ind.CPI), I.call(DE.Ind.INFL_BP), I.call(DE.Ind.U_BP),
			I.call(DE.Ind.WAGE_INDEX), str(w), I.call(DE.Ind.RATE_BP), str(st), str(cst), e.exchange.listed_ids().size(),
			_hired(e), e.news.since(0).size() if e.news.has_method("since") else -1, int(e.inv_fail), e.inv_first])
	print("ESB run %d days in %.1f s" % [int(cfg.days), (Time.get_ticks_msec() - t0) / 1000.0])
	# The Economy window's layer tabs from the live facade (what Owen sees in menu slot 6).
	var scr = EconScreen.new()
	root.add_child(scr)
	scr.open(s)
	var tabs := []
	for id in ["business", "contracts", "exchange", "officials"]:
		scr.show_page(id)
		var run: bool = scr.source.layer_running(id)
		tabs.append("%s=%s" % [id, "data" if run and scr.pages[id].visible and not scr.idle_box.visible else "IDLE"])
	print("ESB tabs %s" % " ".join(tabs))
	scr.queue_free()
	print("ESB END gdp_max=%d firms_active_max=%d contracts=%d inv_fail=%d" % [gdp_max, firms_max, posted, int(e.inv_fail)])
	quit(0)

func _hired(e) -> int:
	var n := 0
	for r in DE.ROLE_IDS.size():
		if e.officials.official_name(r) != "":
			n += 1
	return n
