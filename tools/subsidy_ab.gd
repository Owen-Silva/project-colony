extends SceneTree
## Lane join-5: what a subsidy does to growth in a real town (sim/dev_city.gd: homes, land values, a charter), where
## tools/econ_sim.gd cannot show it (its stub colony gives every lot one fixed score). Every level research is open.
## The state pays `bp` on every good from the first day. One "SUB" line per econ year (12 days), then "SUB END".
##   godot --headless --path . -s tools/subsidy_ab.gd -- --seed=7 --bp=5000 --days=36 [--families=60]
## Compare two trees with tools/cloud_subsidy_ab.sh.
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")

var cfg := {"seed": 7, "bp": 5000, "days": 36, "families": 60}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=")
		if kv.size() == 2 and cfg.has(kv[0]):
			cfg[kv[0]] = int(kv[1])
	var s = Sim.new()
	Sim.citizens_new_worlds = true
	s.new_game(int(cfg.seed))
	Sim.citizens_new_worlds = false
	var made: Dictionary = DevCity.setup_new(s, int(cfg.families), false)
	var c = s.colony
	var e = c.econ
	if e == null or not e.chartered():
		print("SUB END seed=%d fail=no_charter %s" % [cfg.seed, made.get("charter", "")])
		quit(1)
		return
	for n in Tech.LEVELS_NODES:
		if int(n.stage) <= Tech.STAGE_OPEN_MAX:
			c.tech.done[n.id] = true
	c.tech.done["power"] = true
	var refused := 0
	if int(cfg.bp) > 0:
		for g in DE.G:
			if e.apply_command(CE.set_subsidy(s.tick, DE.GOOD_IDS[g], int(cfg.bp)), c) != "":
				refused += 1
	print("SUB start seed=%d bp=%d refused=%d people=%d buildings=%d hash=%d" % [cfg.seed, cfg.bp, refused, c.agents.size(), c.buildings.size(), s.state_hash()])
	var broke := 0
	for d in range(1, int(cfg.days) + 1):
		for i in Defs.DAY_TICKS:
			s.step()
		if d % DE.YEAR_DAYS == 0 or d == int(cfg.days):
			broke += int(e.indicator(DE.Ind.BANKRUPT_Y))
			_line(s, d, broke)
	print("SUB END seed=%d bp=%d days=%d bankrupt=%d inv_fail=%d hash=%d" % [cfg.seed, cfg.bp, cfg.days, broke, int(e.inv_fail), s.state_hash()])
	quit(0)

func _line(s, d: int, broke: int) -> void:
	var c = s.colony
	var e = c.econ
	var makers := PackedInt64Array()    # active firms that are not homes, by level
	var homes := PackedInt64Array()
	makers.resize(DE.LEVEL_TOP + 1)
	homes.resize(DE.LEVEL_TOP + 1)
	makers.fill(0)
	homes.fill(0)
	for f in int(e.firms.n):
		if int(e.firms.status[f]) != DE.FS_ACTIVE:
			continue
		var lv := clampi(int(e.firms.level[f]), 0, DE.LEVEL_TOP)
		if DE.level_kind(int(e.firms.kind[f])) == "house":
			homes[lv] += 1
		else:
			makers[lv] += 1
	var map := PackedInt64Array()       # finished buildings on the map that have levels, by level
	map.resize(DE.LEVEL_TOP + 1)
	map.fill(0)
	for b in c.buildings:
		if b.done and b.has("lv"):
			map[clampi(int(b.lv), 0, DE.LEVEL_TOP)] += 1
	print("SUB seed=%d bp=%d day=%d makers=%s homes=%s map=%s bankrupt=%d u_bp=%d gdp_y=%d treasury=%d debt_bp=%d cpi=%d pop=%d missed=%d" % [
		cfg.seed, cfg.bp, d, str(Array(makers).slice(1)), str(Array(homes).slice(1)), str(Array(map).slice(1)), broke,
		e.indicator(DE.Ind.U_BP), e.indicator(DE.Ind.GDP_Y), e.indicator(DE.Ind.TREASURY), e.indicator(DE.Ind.DEBT_GDP_BP),
		e.indicator(DE.Ind.CPI), e.indicator(DE.Ind.POP), int(c.hunger)])
