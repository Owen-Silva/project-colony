extends SceneTree
## Lane cit-herd measure (2026-12-10): do families herd into the same business? One citizens-ON world played by the
## same headless stage 3 brain cit-progress uses (tests/test_stage3_pacing.gd S3Player, citizens new worlds on, like
## tests/test_cit_progress.gd _player) for --min game minutes, printing CITHERD lines. READ-ONLY on citizens state
## (hh.plan_kind, buildings, agents, cit.shortage(), cit.short_days, cit.stats()), so the same file runs unchanged on
## a base tree and a lane tree (tools/qa/cloud_cit_herd.sh copies it into the base checkout). CPU-heavy: cloud only.
##   godot --headless --path . -s tools/cit_herd_measure.gd -- --seed=7 [--diff=1] [--min=360]
## Seeds 1/7/11 default to Peaceful/Chill/Hard (as cit-progress); any other seed defaults to Chill.
##
## Sampling:
##   plans    EVERY TICK (the player's per-tick _note hook): a start = a household's plan_kind going from "" to a kind,
##            or from one kind straight to another. maxconc = the most households holding a plan of that kind at the
##            same tick (any plan state: siting, supplying, building). Home kinds (shelter/house/stone_house) listed
##            apart as "home" lines; "any" = all non-home kinds together.
##   people   every game minute: hungry = agents with hun > 0 (missed meals net of meals eaten, capped at 10);
##            starving = hun >= STARVE_HUN (5: half the cap, a person missing meals for a while); colony missed meals
##            (Colony.hunger, the one that cuts productivity) and productivity %; idle = adults (ls ADULT) in a household
##            with job DC.Job.NONE. Means are over the per-minute samples.
##   market   a market day = cit.stats().market_days going up between minute samples; each good with short_days > 0
##            then counts one shortage day; streak = the max short_days seen per good.
##   built    at the end: finished buildings, own > 0 private (per kind), own == 0 public (per kind, crates included).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const S3 = preload("res://tests/test_stage3_pacing.gd")
const TPM := 1800
const STARVE_HUN := 5
const ADULT := 0

## The stage 3 brain with a read-only per-tick hook after its own bookkeeping.
class HerdPlayer extends S3.S3Player:
	var on_tick: Callable

	func _init(sd: int, diff: int) -> void:
		super(sd, diff)

	func _note() -> void:
		super._note()
		if on_tick.is_valid():
			on_tick.call()

var p
var prev := PackedStringArray()
var starts := {}      # kind -> plans started
var conc_max := {}    # kind -> most households holding a plan of that kind at once
var conc_at := {}     # kind -> game minute of that peak
var any_max := 0      # most non-home plans held at once (all kinds)

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	var sd := _arg("seed", "7").to_int()
	var def_diff := {1: Defs.Difficulty.PEACEFUL, 7: Defs.Difficulty.CHILL, 11: Defs.Difficulty.HARD}
	var diff := _arg("diff", str(int(def_diff.get(sd, Defs.Difficulty.CHILL)))).to_int()
	var minutes := _arg("min", "360").to_int()
	var t0 := Time.get_ticks_msec()
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	p = HerdPlayer.new(sd, diff)
	Sim.citizens_new_worlds = was
	p.on_tick = _tick
	var c = p.s.colony
	var tag := "seed=%d diff=%d" % [sd, diff]
	if c.cit == null:
		print("CITHERD %s ERROR citizens are off in this world" % tag)
		quit(1)
		return
	var n := 0
	var hungry_sum := 0
	var hungry_max := 0
	var starve_sum := 0
	var starve_max := 0
	var hun_peak := 0
	var missed_sum := 0
	var missed_max := 0
	var prod_sum := 0
	var prod_min := 100
	var idle_sum := 0
	var idle_max := 0
	var adults_sum := 0
	var mk_last := 0
	var mk_days := 0
	var short_n := {}
	var short_streak := {}
	var first_tech := -1
	var first_tech_id := ""
	for m in minutes:
		p.run(TPM, "")
		var gm := m + 1
		n += 1
		var hu := 0
		var st := 0
		var idle := 0
		var adults := 0
		for a in c.agents:
			var h := int(a.get("hun", 0))
			hu += int(h > 0)
			st += int(h >= STARVE_HUN)
			hun_peak = maxi(hun_peak, h)
			if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == ADULT:
				adults += 1
				idle += int(int(a.get("job", 0)) == DC.Job.NONE)
		hungry_sum += hu
		hungry_max = maxi(hungry_max, hu)
		starve_sum += st
		starve_max = maxi(starve_max, st)
		missed_sum += int(c.hunger)
		missed_max = maxi(missed_max, int(c.hunger))
		var pr := int(c.productivity())
		prod_sum += pr
		prod_min = mini(prod_min, pr)
		idle_sum += idle
		idle_max = maxi(idle_max, idle)
		adults_sum += adults
		var ct = c.cit
		var md := int(ct.stats().get("market_days", 0))
		if md > mk_last:
			mk_days += md - mk_last
			mk_last = md
			for r in ct.short_days.size():
				if int(ct.short_days[r]) > 0:
					var nm := _res(r)
					short_n[nm] = int(short_n.get(nm, 0)) + 1
		for r in ct.short_days.size():
			var d := int(ct.short_days[r])
			if d > 0:
				var nm := _res(r)
				short_streak[nm] = maxi(int(short_streak.get(nm, 0)), d)
		if first_tech < 0 and not c.tech.done.is_empty():
			first_tech = gm
			first_tech_id = str(c.tech.done.keys()[0])
	var cit = c.cit
	var priv := {}
	var pub := {}
	for b in c.buildings:
		if not b.done:
			continue
		var into: Dictionary = priv if int(b.get("own", 0)) != 0 else pub
		into[b.kind] = int(into.get(b.kind, 0)) + 1
	var biz_starts := {}
	var home_starts := {}
	for k in starts:
		if DC.is_home(k):
			home_starts[k] = starts[k]
		else:
			biz_starts[k] = starts[k]
	var biz_conc := {}
	var home_conc := {}
	for k in conc_max:
		var v := "%d@%d" % [int(conc_max[k]), int(conc_at[k])]
		if DC.is_home(k):
			home_conc[k] = v
		else:
			biz_conc[k] = v
	var biz_built := {}
	var home_built := {}
	for k in priv:
		if DC.is_home(k):
			home_built[k] = priv[k]
		else:
			biz_built[k] = priv[k]
	var nb := float(maxi(1, n))
	var stt: Dictionary = cit.stats()
	print("CITHERD %s plans total=%d %s" % [tag, _sum(biz_starts), _kv(biz_starts)])
	print("CITHERD %s maxconc any=%d %s" % [tag, any_max, _kv(biz_conc)])
	print("CITHERD %s home_plans total=%d %s maxconc %s" % [tag, _sum(home_starts), _kv(home_starts), _kv(home_conc)])
	print("CITHERD %s built_private total=%d %s" % [tag, _sum(biz_built), _kv(biz_built)])
	print("CITHERD %s built_homes total=%d %s" % [tag, _sum(home_built), _kv(home_built)])
	print("CITHERD %s built_public total=%d %s" % [tag, _sum(pub), _kv(pub)])
	print("CITHERD %s hunger hungry_mean=%.2f hungry_max=%d starving_mean=%.2f starving_max=%d hun_peak=%d missed_mean=%.2f missed_max=%d prod_mean=%.1f prod_min=%d rations=%d" % [
		tag, hungry_sum / nb, hungry_max, starve_sum / nb, starve_max, hun_peak, missed_sum / nb, missed_max,
		prod_sum / nb, prod_min, int(stt.get("rations", 0))])
	print("CITHERD %s idle mean=%.2f max=%d adults_mean=%.2f" % [tag, idle_sum / nb, idle_max, adults_sum / nb])
	print("CITHERD %s short market_days=%d total=%d %s streak %s" % [tag, mk_days, _sum(short_n), _kv(short_n), _kv(short_streak)])
	print("CITHERD %s tech first=%s first_id=%s done=%d" % [tag, str(first_tech) if first_tech >= 0 else "never",
		first_tech_id if first_tech_id != "" else "-", c.tech.done.size()])
	print("CITHERD %s stats %s" % [tag, _kv(stt)])
	print("CITHERD END %s min=%d pop=%d hh=%d deaths=%d cpu=%ds hash=%d" % [tag, minutes, c.population(),
		cit.household_ids().size(), int(p.deaths), (Time.get_ticks_msec() - t0) / 1000, p.s.state_hash()])
	quit(0)

## Per tick: only when some household's plan_kind changed (one native array compare on the quiet ticks).
func _tick() -> void:
	var pk: PackedStringArray = p.s.colony.cit.hh.plan_kind
	if pk == prev:
		return
	var tick_counts := {}
	var any := 0
	for i in pk.size():
		var k: String = pk[i]
		var was: String = prev[i] if i < prev.size() else ""
		if k != "" and k != was:
			starts[k] = int(starts.get(k, 0)) + 1
		if k != "":
			tick_counts[k] = int(tick_counts.get(k, 0)) + 1
			any += int(not DC.is_home(k))
	for k in tick_counts:
		if int(tick_counts[k]) > int(conc_max.get(k, 0)):
			conc_max[k] = int(tick_counts[k])
			conc_at[k] = int(p.s.tick) / TPM
	any_max = maxi(any_max, any)
	prev = pk.duplicate()

static func _res(r: int) -> String:
	return String(Defs.RES_NAMES[r]).to_lower().replace(" ", "_") if r < Defs.RES_NAMES.size() else "r%d" % r

static func _kv(d: Dictionary) -> String:
	var ks := d.keys()
	ks.sort()
	var out := PackedStringArray()
	for k in ks:
		out.append("%s=%s" % [str(k).replace(" ", "_"), str(d[k])])
	return " ".join(out) if out.size() > 0 else "-"

static func _sum(d: Dictionary) -> int:
	var s := 0
	for k in d:
		s += int(d[k])
	return s
