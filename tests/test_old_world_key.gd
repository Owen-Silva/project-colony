extends RefCounted
## Lane old-world: a two-player world saved by v0.2.11 (tools/old_world.gd --mode=make --world=d) opened by a host of this
## version, with the player list v0.2.11 wrote (sha256 of each old key -> colony). OLD_WORLD_D = the save's path; without
## it there is nothing to test. The friend comes back with a new signed key plus the old one: same colony, once.

const Net = preload("res://tests/test_mp_net.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const OLD_SAM := "old-sam-key-0123456789abcdef0123456789"
const OLD_HOST := "old-host-key-0123456789abcdef012345678"

func scene_test_old_world_key_comes_back(t) -> void:
	var path := OS.get_environment("OLD_WORLD_D")
	if path == "":
		print("OW KEY skipped: OLD_WORLD_D is not set")
		return
	var s = Sim.new()
	var bad: String = SaveSystem.from_json(FileAccess.get_file_as_string(path), s)
	t.check(bad == "" and s.players.size() == 2, "the v0.2.11 two-player world opens: '%s'" % bad)
	if bad != "" or s.players.size() != 2:
		return
	var was: int = s.players[1].colony.population()
	var built: int = s.players[1].colony.buildings.size()
	s.set_present(1, false)
	var mp: String = t.tmp_dir + "old_world/mp.json"
	DirAccess.make_dir_recursive_absolute(t.tmp_dir + "old_world")
	var f := FileAccess.open(mp, FileAccess.WRITE)
	f.store_string(JSON.stringify({"code": "ABCD-EFGH", "players": {OLD_HOST.sha256_text(): 0, OLD_SAM.sha256_text(): 1},
		"banned": [], "created": 1760000000, "claims": {}, "moved": [], "settings": {"pvp": false}}))
	f.close()
	var nt = Net.new()
	var h = nt._host(t, mp, s)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % NetPorts.port_of(h)
	# Somebody else without the code or the old key is not let onto it.
	var x = nt._client(Net.BOB_KEY)
	var xr := Net.Probe.new(x)
	var why: String = nt._join([h], x, xr, url, "", "Sam")
	t.check(xr.sim == null, "a stranger called Sam is refused: '%s'" % why)
	nt._close([x])
	for go in 2:     # the first time with the old key; the second with the new key alone
		var c = nt._client(Net.SAM_KEY)
		if go == 0:
			c.old_key_override = OLD_SAM
		var pr := Net.Probe.new(c)
		why = nt._join([h], c, pr, url, "", "Sam")
		t.check(pr.sim != null and c.my_pid == 1, "Sam is back on colony 1 (visit %d): pid %d '%s'" % [go + 1, c.my_pid, why])
		if pr.sim != null:
			nt._play([h, c], 40)
			var col = c.ls.sim.players[1].colony
			t.check(c.ls.sim.players.size() == 2 and col.buildings.size() == built, "his town is whole: %d of %d buildings" % [col.buildings.size(), built])
			t.check(col.population() >= was - 1, "his people are there: %d, were %d" % [col.population(), was])
			t.check(bool(h.ls.sim.players[1].present), "the host counts him as here")
		nt._close([c])
		nt._pump([h], func(): return not bool(h.ls.sim.players[1].present), 3000)
	print("OW KEY done: colonies %d" % h.ls.sim.players.size())
	nt._close([h])
