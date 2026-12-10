extends SceneTree
## Lane army-xplat (f): replays a 6-player PvP war fixture (tools/army_xplat_fixture.gd --scenario=pvp) on a fresh Sim,
## exactly like tools/lockstep_replay.gd (every tick: the recorded commands for that tick, JSON round-tripped, through
## enqueue_net, then step()), and watches the war with Probe (below; the generator runs the same Probe while recording):
##   * the recorder's own hashes (fixture "hashes") must match: same state on this OS as on the recording machine;
##   * Probe facts must equal the fixture's "probe" (shield / protection flip ticks, player-vs-player hit counts);
##   * the protected colony (fixture "protected", default pid 5 = E, the late joiner) takes zero PvP damage: no hit
##     on its units by a player's unit, no wall hp lost, no building lost, nothing stolen (relations pairs P_AS_TAKEN);
##   * the offline player C (fixture "offline": [pid, off tick, on tick]) walks shield_state 1 -> 2 -> 3 -> 0 with
##     gaps OFFLINE_GRACE_TICKS and RETURN_WINDOW_TICKS (only once relations H8 presence is wired, else "stub");
##   * A and B exchange hits (only once H3 hostility / H4 damage gate are wired, else "stub");
##   * role=off (the same stream + a host "pvp off" at tick 0): no player-vs-player hit at all.
## Output (grep "^PVP"):
##   PVP start role=on|off ...       PVP tick=T hash=H       PVP rec tick=T same|DIFF
##   PVP flip pid=P tick=T shield=S  PVP prot pid=P tick=T on=0|1
##   PVP hooks h2=.. h3h4=.. h6=.. h7=.. h8=.. recruit=.. gate_lock=..   (wired = yes; stubbed = no)
##   PVP end ...                     PVP recorder_match checked=N diff=D first_diff=T
##   PVP RESULT role=R ok [notes] | FAIL <reasons>
## godot --headless --path . -s tools/army_pvp_replay.gd -- --fixture=res://tools/fixtures/lockstep_xplat_army_pvp.json
## Cloud: tools/cloud_army_pvp_xplat.sh (prints the one verdict line "PVP XPLAT ok ..." / "PVP XPLAT FAIL ...").

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const R = preload("res://tools/lockstep_replay.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Rel = preload("res://sim/army/relations.gd")

const PLAYERS := 6

## Feature detection on the tree being run: commands by their constructor + handler, hooks by their call sites.
## Static text scan of res:// sources (no sim state touched). h2 / h8 are confirmed at run time by Probe as well.
static func hooks() -> Dictionary:
	var sim_src := _code("res://sim/sim.gd")
	var cmd_src := _code("res://sim/commands.gd")
	var army_src := ""
	for f in ["army.gd", "combat.gd", "barracks.gd", "walls.gd", "defences.gd", "raids.gd", "supply.gd"]:
		army_src += _code("res://sim/army/" + f)
	var all := sim_src + army_src + _code("res://sim/colony.gd")
	return {
		"h2": all.contains("colony_founded("),
		"h3h4": all.contains("relations.pvp_hit") or all.contains("relations.can_damage(") \
			or all.contains("relations.may_target(") or all.contains("relations.hostile("),
		"h6": all.contains(".shield_mask ="),
		"h7": all.contains("relations.rob("),
		"h8": all.contains("relations.set_presence("),
		"recruit": cmd_src.contains("static func recruit(") and sim_src.contains("\"recruit\""),
		"discharge": cmd_src.contains("static func discharge(") and sim_src.contains("\"discharge\""),
		"gate_lock": cmd_src.contains("static func gate_lock(") and sim_src.contains("\"gate_lock\""),
	}

## Source text without comments (everything from a "#" on), so documented-but-unwired hooks do not count.
static func _code(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var out: PackedStringArray = []
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var k := line.find("#")
		out.append(line if k < 0 else line.substr(0, k))
	return "\n".join(out)

static func hooks_line(h: Dictionary) -> String:
	var bits: PackedStringArray = []
	for k in ["h2", "h3h4", "h6", "h7", "h8", "recruit", "discharge", "gate_lock"]:
		bits.append("%s=%s" % [k, "yes" if h.get(k, false) else "no"])
	return " ".join(bits)

## Watches a running Sim every tick (O(new fx + PLAYERS); the wall / building / theft sums every 30 ticks).
class Probe:
	const N := 6                       # relations.gd N
	const RING := 256                  # sim/army/combat.gd FX_RING
	const ADP = preload("res://sim/army/army_defs.gd")
	const RelP = preload("res://sim/army/relations.gd")
	var prot_pid := 5
	var ss := PackedInt32Array()       # last shield_state per pid
	var pr := PackedInt32Array()       # last protected() per pid
	var flips: Array = []              # [pid, tick, shield_state]
	var prot_flips: Array = []         # [pid, tick, 0|1]
	var hits := PackedInt32Array()     # [att_pid * 6 + vic_pid] player-vs-player hits seen in the combat fx ring
	var fx_last := 0
	var fx_over := 0                   # fx entries lost to ring overflow (more than 256 hits in one tick)
	var e_hits := 0                    # hits on prot_pid's units by a player's unit
	var e_milli := 0
	var walls_last := -1
	var walls_loss := 0
	var bld_last := -1
	var bld_lost := 0
	var stolen := 0
	var h2_seen := false               # prot_pid ever protected() (relations H2 founding wired)
	var h8_seen := false               # anyone ever left shield_state 0 (relations H8 presence wired)

	func _init(p: int = 5) -> void:
		prot_pid = p
		ss.resize(N)
		pr.resize(N)
		hits.resize(N * N)

	func step(s) -> void:
		var t: int = s.tick
		var rel = s.relations
		if rel != null and rel.cols.size() >= N * RelP.K_N:
			for p in N:
				var st: int = rel.shield_state(p, t)
				if st != ss[p]:
					ss[p] = st
					flips.append([p, t, st])
					h8_seen = true
				var pv := 1 if rel.protected(p, t) else 0
				if pv != pr[p]:
					pr[p] = pv
					prot_flips.append([p, t, pv])
					if p == prot_pid and pv == 1:
						h2_seen = true
		var a = s.army
		if a != null and a.fx_head != fx_last:
			var newn: int = a.fx_head - fx_last
			if newn > RING:
				fx_over += newn - RING
				fx_last = a.fx_head - RING
			while fx_last < a.fx_head:
				var i: int = (fx_last % RING) * 4
				var u: int = a.fx[i + 1]
				var v: int = a.fx[i + 2]
				fx_last += 1
				if u < 0 or v < 0 or u >= a.faction.size() or v >= a.faction.size():
					continue
				var pa: int = ADP.faction_pid(a.faction[u])
				var pb: int = ADP.faction_pid(a.faction[v])
				if pa < 0 or pb < 0 or pa >= N or pb >= N or pa == pb:
					continue
				hits[pa * N + pb] += 1
				if pb == prot_pid:
					e_hits += 1
					e_milli += a.fx[i + 3]
		if t % 30 == 0 and prot_pid >= 0 and s.players.size() > prot_pid:
			var c = s.players[prot_pid].colony
			if c != null:
				var w = c.walls
				var sum := 0
				for k in w.n:
					sum += w.hp[k]
				if walls_last >= 0 and sum < walls_last:
					walls_loss += walls_last - sum
				walls_last = sum
				var nb: int = c.buildings.size()
				if bld_last >= 0 and nb < bld_last:
					bld_lost += bld_last - nb
				bld_last = nb
			if rel != null and rel.pairs.size() >= N * N * RelP.P_N:
				var got := 0
				for att in N:
					got += int(rel.pairs[(att * N + prot_pid) * RelP.P_N + RelP.P_AS_TAKEN])
				stolen = maxi(stolen, got)

	func pvp_total() -> int:
		var n := 0
		for x in hits:
			n += x
		return n

	func pair(a: int, b: int) -> int:
		return hits[a * N + b]

	## The comparable facts (fixture "probe"): identical on every OS for the same stream.
	func facts() -> Dictionary:
		var hl: Array = []
		for k in hits.size():
			if hits[k] > 0:
				hl.append([k / N, k % N, hits[k]])
		return {"flips": flips, "prot_flips": prot_flips, "hits": hl, "fx_over": fx_over, "e_hits": e_hits,
			"e_milli": e_milli, "walls_loss": walls_loss, "bld_lost": bld_lost, "stolen": stolen}

## Verdict for one role. fx = the fixture, p = the Probe after the run, h = hooks() of this tree. Returns
## [ok: bool, reasons: PackedStringArray, notes: PackedStringArray].
static func judge(fx: Dictionary, p, h: Dictionary, role: String) -> Array:
	var bad: PackedStringArray = []
	var notes: PackedStringArray = []
	if role == "off":
		if p.pvp_total() != 0:
			bad.append("pvp_off_hits=%d" % p.pvp_total())
		return [bad.is_empty(), bad, notes]
	var e := int(fx.get("protected", 5))
	if p.e_hits != 0:
		bad.append("protected_hits=%d milli=%d" % [p.e_hits, p.e_milli])
	if p.walls_loss != 0:
		bad.append("protected_walls_loss=%d" % p.walls_loss)
	if p.bld_lost != 0:
		bad.append("protected_buildings_lost=%d" % p.bld_lost)
	if p.stolen != 0:
		bad.append("protected_stolen=%d" % p.stolen)
	if h.get("h2", false) or p.h2_seen:
		var on_flips: Array = []
		for f in p.prot_flips:
			if int(f[0]) == e:
				on_flips.append(f)
		if on_flips.size() != 1 or int(on_flips[0][2]) != 1:
			bad.append("protected_pid%d_flips=%s (want one 0->1 at join, still protected at end)" % [e, str(on_flips)])
	else:
		notes.append("protection=stub(h2)")
	var off: Array = fx.get("offline", [3, 0, 0])
	var c := int(off[0])
	if h.get("h8", false) or p.h8_seen:
		var seq: Array = []
		for f in p.flips:
			if int(f[0]) == c:
				seq.append(f)
		var states: Array = seq.map(func(f): return int(f[2]))
		if states != [1, 2, 3, 0]:
			bad.append("shield_pid%d_states=%s (want [1,2,3,0])" % [c, str(seq)])
		else:
			var g1 := int(seq[1][1]) - int(seq[0][1])
			var g2 := int(seq[3][1]) - int(seq[2][1])
			if absi(g1 - Rel.OFFLINE_GRACE_TICKS) > 1 or absi(g2 - Rel.RETURN_WINDOW_TICKS) > 1:
				bad.append("shield_pid%d_gaps=%d,%d (want %d,%d)" % [c, g1, g2, Rel.OFFLINE_GRACE_TICKS,
					Rel.RETURN_WINDOW_TICKS])
			if absi(int(seq[0][1]) - int(off[1])) > 1 or absi(int(seq[2][1]) - int(off[2])) > 1:
				bad.append("shield_pid%d_ticks=%s (off %d on %d)" % [c, str(seq), int(off[1]), int(off[2])])
		for f in p.flips:
			if int(f[0]) != c:
				bad.append("unexpected_shield_flip=%s" % str(f))
				break
	else:
		notes.append("shield=stub(h8)")
	var ab: Array = fx.get("war_pair", [1, 2])
	var hab: int = p.pair(int(ab[0]), int(ab[1])) + p.pair(int(ab[1]), int(ab[0]))
	if h.get("h3h4", false):
		if p.pair(int(ab[0]), int(ab[1])) == 0 or p.pair(int(ab[1]), int(ab[0])) == 0:
			bad.append("war_pair_hits=%d>%d:%d %d>%d:%d (want both > 0)" % [int(ab[0]), int(ab[1]),
				p.pair(int(ab[0]), int(ab[1])), int(ab[1]), int(ab[0]), p.pair(int(ab[1]), int(ab[0]))])
	else:
		notes.append("war=stub(h3h4) ab_hits=%d" % hab)
		if p.pvp_total() != 0:
			bad.append("pvp_hits_without_h3h4=%d" % p.pvp_total())
	if not h.get("h7", false):
		notes.append("theft=stub(h7)")
	if p.fx_over > 0:
		notes.append("fx_overflow=%d" % p.fx_over)
	return [bad.is_empty(), bad, notes]

func _initialize() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var path: String = args.get("fixture", "res://tools/fixtures/lockstep_xplat_army_pvp.json")
	var fx = R.load_fixture(path)
	if fx == null:
		print("PVP error: cannot read fixture ", path)
		print("PVP RESULT role=? FAIL no_fixture")
		quit(2)
		return
	var role := String(fx.get("pvp", "on"))
	var every := int(args.get("every", str(int(fx.get("every", 900)))))
	var ticks := int(fx["ticks"])
	var cmds: Array = fx["cmds"]
	var rec := {}
	for hh in fx.get("hashes", []):
		rec[int(hh[0])] = int(hh[1])
	var rec_parts := {}
	for row in fx.get("parts", []):
		rec_parts[int(row[0])] = row[1]
	var h := hooks()
	print("PVP start role=%s seed=%d ticks=%d cmds=%d every=%d fixture=%s os=%s arch=%s" % [role, int(fx["seed"]),
		ticks, cmds.size(), every, path, OS.get_name(), Engine.get_architecture_name()])
	print("PVP hooks %s" % hooks_line(h))
	var fh: Dictionary = fx.get("hooks", {})
	if not fh.is_empty() and hooks_line(fh) != hooks_line(h):
		print("PVP note: fixture was recorded with hooks %s; this tree differs (regenerate: MODE=record)" % hooks_line(fh))
	var t0 := Time.get_ticks_msec()
	var s = Sim.new()
	s.new_game(int(fx["seed"]))
	if String(fx.get("start", "survival")) == "town":
		Sandbox.setup_new(s, "town", true)
	var p := Probe.new(int(fx.get("protected", 5)))
	var nf := 0
	var npf := 0
	var ci := 0
	var checked := 0
	var ndiff := 0
	var first_diff := -1
	for i in ticks:
		while ci < cmds.size() and int(cmds[ci][0]) == s.tick:
			s.enqueue_net(cmds[ci][1])
			ci += 1
		s.step()
		p.step(s)
		while nf < p.flips.size():
			print("PVP flip pid=%d tick=%d shield=%d" % p.flips[nf])
			nf += 1
		while npf < p.prot_flips.size():
			print("PVP prot pid=%d tick=%d on=%d" % p.prot_flips[npf])
			npf += 1
		if s.tick % 64 == 0:
			s.events.clear()
			s.event_to.clear()
			Pathfind.fail_log.clear()
		if s.tick % every == 0:
			var hv: int = s.state_hash()
			print("PVP tick=%d hash=%d pvp_hits=%d" % [s.tick, hv, p.pvp_total()])
			if rec.has(s.tick):
				checked += 1
				if rec[s.tick] == hv:
					print("PVP rec tick=%d same" % s.tick)
				else:
					ndiff += 1
					if first_diff < 0:
						first_diff = s.tick
					print("PVP rec tick=%d DIFF rec=%d replay=%d parts=%s" % [s.tick, rec[s.tick], hv,
						",".join(R._diff_names(R.parts(s), rec_parts.get(s.tick, {})))])
	var facts := p.facts()
	var hl: PackedStringArray = []
	for x in facts["hits"]:
		hl.append("%d>%d:%d" % x)
	print("PVP end ticks=%d hash=%d players=%d squads=%d pvp_hits=%d [%s] e_hits=%d walls_loss=%d bld_lost=%d stolen=%d fx_over=%d ms=%d" % [
		s.tick, s.state_hash(), s.players.size(), s.army.squads.n if s.army != null else 0, p.pvp_total(),
		" ".join(hl), p.e_hits, p.walls_loss, p.bld_lost, p.stolen, p.fx_over, Time.get_ticks_msec() - t0])
	print("PVP recorder_match checked=%d diff=%d first_diff=%d" % [checked, ndiff, first_diff])
	var j := judge(fx, p, h, role)
	var bad: PackedStringArray = j[1]
	if checked == 0 or ndiff != 0:
		bad.append("recorder_match checked=%d diff=%d first_diff=%d" % [checked, ndiff, first_diff])
	var want = fx.get("probe")
	if want != null and JSON.stringify(want, "", true) != JSON.stringify(JSON.parse_string(JSON.stringify(facts)), "", true):
		bad.append("probe_differs rec=%s replay=%s" % [JSON.stringify(want, "", true), JSON.stringify(facts, "", true)])
	var notes: PackedStringArray = j[2]
	if bad.is_empty():
		print("PVP RESULT role=%s ok checked=%d %s" % [role, checked, " ".join(notes)])
	else:
		print("PVP RESULT role=%s FAIL %s" % [role, "; ".join(bad)])
	quit(0)
