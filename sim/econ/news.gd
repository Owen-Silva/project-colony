extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. STUB from L1: the cause log ring is real (so every lane records causes from day one);
## headline templates, the hourly scan (I8 cause coverage) and why() text are L4's.
## Record = [seq, h, kind, subject, cause, mag_bp, a, b] (ECON_CONTRACT 8.1), ring of DE.NEWS_RING, saved.

var ring := PackedInt64Array()
var head := 0
var count := 0
var next_seq := 0

func reset() -> void:
	ring = F.zeros(DE.NEWS_RING * DE.NEWS_FIELDS)
	head = 0
	count = 0
	next_seq = 0

## Record a thing that just happened and why (DE.NewsKind, subject id, DE.Cause, signed size in bp, extras).
func log(kind: int, subject: int, cause: int, mag_bp: int, a: int = 0, b: int = 0) -> void:
	var e = econ()
	var j := head * DE.NEWS_FIELDS
	ring[j] = next_seq
	ring[j + 1] = e.h if e != null else 0
	ring[j + 2] = kind
	ring[j + 3] = subject
	ring[j + 4] = cause
	ring[j + 5] = mag_bp
	ring[j + 6] = a
	ring[j + 7] = b
	head = (head + 1) % DE.NEWS_RING
	count = mini(count + 1, DE.NEWS_RING)
	next_seq += 1

## Sequence number the next record will get.
func seq() -> int:
	return next_seq

func _entry(slot: int) -> Dictionary:
	var j := slot * DE.NEWS_FIELDS
	return {"seq": ring[j], "h": ring[j + 1], "kind": ring[j + 2], "subject": ring[j + 3], "cause": ring[j + 4],
		"mag_bp": ring[j + 5], "a": ring[j + 6], "b": ring[j + 7], "text": ""}

## Records with seq >= s still in the ring, oldest first.
func since(s: int) -> Array:
	var out: Array = []
	for i in count:
		var slot := (head - count + i + DE.NEWS_RING) % DE.NEWS_RING
		if ring[slot * DE.NEWS_FIELDS] >= s:
			out.append(_entry(slot))
	return out

## Last n records, newest first (L4 adds headline text).
func headlines(n: int) -> Array:
	var out: Array = []
	for i in mini(n, count):
		out.append(_entry((head - 1 - i + DE.NEWS_RING) % DE.NEWS_RING))
	return out

## Slot 7 every hour: scan indicators for headline-worthy moves. STUB: nothing.
func scan_hour(_h: int) -> void:
	pass

func to_dict() -> Dictionary:
	return {"ring": F.unpack(ring.slice(0, maxi(count, 0) * DE.NEWS_FIELDS if count < DE.NEWS_RING else ring.size())),
		"head": head, "count": count, "seq": next_seq}

func from_dict(d: Dictionary) -> void:
	reset()
	var src: Array = d.get("ring", [])
	for i in mini(src.size(), ring.size()):
		ring[i] = int(src[i])
	head = int(d.get("head", 0))
	count = int(d.get("count", 0))
	next_seq = int(d.get("seq", 0))

func snapshot_part() -> Dictionary:
	return {"items": headlines(20)}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). STUB bodies; L4b fills them.
## POLICY_CHANGE subjects (news.log(POLICY_CHANGE, POL_*, cause, mag_bp, a = new value, b = detail)).
const POL_BENEFIT := 0       # a = mills/day
const POL_MIN_WAGE := 1      # a = mills/day
const POL_PUB_WAGE := 2      # a = mills/day, b = class
const POL_JOBS := 3          # a = jobs, b = bldg id
const POL_RESERVE := 4       # a = units, b = Defs res index
const POL_SUBSIDY := 5       # a = bp, b = good index
const POL_ZONE := 6          # a = tiles painted, b = zone
const POL_AUTO_AWARD := 7    # a = 1 on / 0 off, b = 0 cheapest / 1 best value
const POL_RATE_AUTO := 8     # a = 1 on / 0 off
const POL_PROJECT := 9       # a = pid, b = 1 approved / 0 refused
const POL_DIRECTIVE := 10    # a = fid, b = firms.DIR_*
const POL_ARREARS := 11      # a = mills unpaid, b = DE.Tag of the bill (the state could not pay)
const POL_BORROW := 12       # a = mills borrowed, b = debt after
const POL_IDS := ["benefit", "min_wage", "pub_wage", "jobs", "reserve", "subsidy", "zone", "auto_award", "rate_auto",
	"project", "directive", "arrears", "borrow"]

## Text of one record dict (8.1) from the kind's template, with names (firms.name_of, currency.format...).
func text_of(_rec: Dictionary) -> String:
	return ""
