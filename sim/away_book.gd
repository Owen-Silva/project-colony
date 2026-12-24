extends RefCounted
## "While you were away" (v0.3.1 away 5): what happened in a player's town between his leaving and his return, counted as
## it happens (never read back from the event list). The book is a small Dictionary on the player (Player.away):
##   t0 = the tick he left, t1 = the tick he came back (absent: still away, and counting), died = {cause: people},
##   born, came (moved in), built, tech (research done when he left; from t1 on: finished meanwhile),
##   lost (buildings burned, destroyed or pulled down), walls (pieces broken), posts (outposts taken), goods (robbed or burned),
##   rest = ticks in which nobody grew older (families.gd; only in the book once there are some),
##   prev = the last report, while it is still fresh: a short drop does not cost him that card.
## {} = he never left, or was gone half a game day at most. Integers only. Written the same way on every machine (commands and the
## sim), saved with the player; nothing in the sim reads it to decide anything, so it is not in the state hash.

const Defs = preload("res://sim/defs.gd")

const SHORT := Defs.DAY_TICKS / 2      # gone this long at most: no report
const FRESH := Defs.DAY_TICKS          # a report is shown for this long after his return
const COUNTS := ["born", "came", "built"]
const LOSSES := ["lost", "walls", "posts", "goods"]     # only in the book once there is one

static func counting(b: Dictionary) -> bool:
	return not b.is_empty() and not b.has("t1")

## The report to show at `tick`: he is back, and not long ago.
static func fresh(b: Dictionary, tick: int) -> bool:
	return b.has("t1") and tick - int(b.t1) < FRESH

## He leaves. A second "offline" changes nothing.
static func start(p, tick: int) -> void:
	if counting(p.away):
		return
	var b := {"t0": tick, "born": 0, "came": 0, "built": 0, "died": {}, "tech": _done(p)}
	if fresh(p.away, tick):
		b["prev"] = p.away
	p.away = b

## He is back.
static func finish(p, tick: int) -> void:
	if not counting(p.away):
		return
	var b: Dictionary = p.away
	if tick - int(b.t0) <= SHORT:
		p.away = b.get("prev", {})
		return
	b.erase("prev")
	b["t1"] = tick
	b["tech"] = maxi(0, _done(p) - int(b.tech))

static func _done(p) -> int:
	return p.colony.tech.done.size() if p.colony != null else 0

## n of `kind` ("died" with its cause, or one of COUNTS) in his town, while he is away.
static func add(p, kind: String, n: int, cause: String) -> void:
	var b: Dictionary = p.away
	if n <= 0 or not counting(b):
		return
	if kind == "died":
		b.died[cause] = int(b.died.get(cause, 0)) + n
	else:
		b[kind] = int(b.get(kind, 0)) + n

## A saved book (JSON numbers are floats) as ints; {} for anything else.
static func from_save(v) -> Dictionary:
	if not (v is Dictionary) or not v.has("t0"):
		return {}
	var b := {"t0": int(v.t0), "tech": int(v.get("tech", 0)), "died": {}}
	for k in COUNTS:
		b[k] = int(v.get(k, 0))
	for k in LOSSES + ["rest"]:
		if int(v.get(k, 0)) > 0:
			b[k] = int(v[k])
	var died = v.get("died", {})
	if died is Dictionary:
		for cause in died:
			b.died[String(cause)] = int(died[cause])
	if v.has("t1"):
		b["t1"] = int(v.t1)
	elif v.has("prev"):
		b["prev"] = from_save(v.prev)
	return b
