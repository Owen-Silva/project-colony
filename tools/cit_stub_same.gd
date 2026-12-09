extends SceneTree
## Lane cit-perf: "same stub game" trail. Runs the phase 0 stub colony (HostStub + Citizens, as tools/citizens_sim.gd's
## normal fixture) and prints one digest per game second: the citizens canonical state (the planner's lane-only
## `_warm` scalar left out when the tree has it) plus the stub's agents, buildings and stock. Run the same file on two
## trees (tools/cloud_cit_stub_same.sh: main vs this lane) and compare the trails line by line: equal trails = the
## same game, tick for tick at one-second grain.
##   godot --headless --path . -s tools/cit_stub_same.gd -- [--seeds=1-3] [--minutes=60] [--difficulty=1]
const Defs = preload("res://sim/defs.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")

var opt := {"seeds": "1-3", "minutes": 60, "difficulty": 1}

func _init() -> void:
	for s in OS.get_cmdline_user_args():
		var kv := s.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = kv[1] if kv[0] == "seeds" else int(kv[1])
	var ab := String(opt.seeds).split("-")
	for sd in range(int(ab[0]), int(ab[ab.size() - 1]) + 1):
		_run(sd)
	quit(0)

func _run(sd: int) -> void:
	var host = HostStub.new(sd, int(opt.difficulty), {})
	var cit = Citizens.new()
	cit.setup(host, sd, int(opt.difficulty))
	host.attach(cit)
	cit.form_landing(host.landing_groups())
	var ticks: int = int(opt.minutes) * 60 * Defs.TICK_RATE
	var strip: bool = "_warm" in cit.planner
	var bad := 0
	for t in ticks:
		host.step(t)
		cit.step(t)
		if (t + 1) % Defs.TICK_RATE != 0:
			continue
		var cc: Array = cit.canonical()
		var pc: Array = cit.planner.canonical()
		if str(cc[9]) != str(pc):
			bad += 1
		if strip:
			pc.remove_at(1 + 5 * int(pc[0]) + 33)     # planner._scalars()[33] = _warm (lane cit-perf only)
		cc[9] = pc
		var ag: Array = []
		for aid in host.cit_agent_ids():
			ag.append(host.cit_agent(aid))
		var bs: Array = []
		for bid in host.cit_building_ids():
			bs.append(host.cit_building(bid))
		print("STUBT %d %d %s" % [sd, (t + 1) / Defs.TICK_RATE, str([cc, ag, bs, host.stock]).sha256_text().substr(0, 16)])
	print("STUBSAME seed=%d strip=%s planner_index_bad=%d stats=%s" % [sd, str(strip), bad, str(cit.stats())])
	print("STUBSAME seed=%d report=%s" % [sd, str(host.report())])
	for line in cit.town_log(10):
		print("STUBSAME seed=%d log %s" % [sd, str(line)])
