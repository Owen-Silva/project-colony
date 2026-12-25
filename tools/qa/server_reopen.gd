extends "res://tools/qa/server_soak.gd"
## Lane v033-join: the scripted friend of tools/qa/cloud_server_reopen.sh, "Server world opened again". It plays as
## tools/qa/server_soak.gd does (same options) and adds:
##   --ban_at=<s>     (p0) bans the colony of the player called --ban=<name> once, <s> seconds after --t0
##   REOPEN at=attach|ended role= pid= tick= day= players= bld=<n> list=<pid:id:kind:x:y,...>
##                    the world as this friend got it when he came in, and as he last had it when the server went away
## With --check=<folder of worlds>/ --world=<id> it plays nothing: it loads that world the way the server does and
## prints the same line with at=disk (or "REOPEN BAD <why>"). Give it a COPY: loading a world can move files in it.
## No invite code, key or name is printed.

const WorldStore = preload("res://game/world_store.gd")
const Sim = preload("res://sim/sim.gd")

var ban_at := -1.0
var ban_name := ""
var ban_sent := false

func _initialize() -> void:
	var check := ""
	var world := ""
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"check": check = kv[1]
			"world": world = kv[1]
			"ban_at": ban_at = kv[1].to_float()
			"ban": ban_name = kv[1]
	if check == "":
		super()
		return
	done = true
	var s = Sim.new()
	var store = WorldStore.new(check)
	var err: String = store.load_sim(world, s)
	if err != "":
		print("REOPEN BAD the world does not load: %s" % err)
		quit(1)
		return
	print("REOPEN note %s" % (store.load_note if store.load_note != "" else "-"))
	_state("disk", s)
	quit(0)

func _state(at: String, s) -> void:
	var l: Array = []
	for pid in s.players.size():
		for b in s.players[pid].colony.buildings:
			l.append("%d:%d:%s:%d:%d" % [pid, int(b.id), String(b.kind), int(b.x), int(b.y)])
	l.sort()
	print("REOPEN at=%s role=%s pid=%d tick=%d day=%d players=%d bld=%d list=%s" % [at, role, my_pid, int(s.tick),
		int(s.tick) / Defs.DAY_TICKS, s.players.size(), l.size(), ",".join(l)])

func _join() -> void:
	super()
	var mine = ses
	ses.ended.connect(func(_why):
		if mine == ses and attached and ses.ls.sim != null:
			_state("ended", ses.ls.sim))

func _on_attached(sim, first: bool) -> void:
	super(sim, first)
	_state("attach", sim)

func _admin(s, now: float) -> void:
	super(s, now)
	if ban_at <= 0.0 or now < ban_at or ban_sent:
		return
	for pid in range(1, s.players.size()):
		if String(s.players[pid].name) == ban_name:
			ban_sent = true
			var why: String = ses.ban(pid)
			_ev("ban pid=%d %s" % [pid, why if why != "" else "sent"])
			return
