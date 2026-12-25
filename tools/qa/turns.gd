extends RefCounted
## Lane way-words: how often one hand goes from an outpost's digger to its porter and back, and what comes home meanwhile
## (tools only, reads the town and changes nothing). look() after every step; a look counts every 150 ticks (the staff
## step's beat). A line a day with a turn in it, and one at the end:
##   "TURNS day=D turns=N to_porter=A to_digger=B taken=G both=H dig=I port=J": N = A + B hands that changed over, G = goods
##       that left the outposts' stores, H/I/J = looks (120 a day) with both at work, only the digger, only the porter
const BEAT := 150
const DAY := 18000
var hands := {}
var lay := {}
var day := {}
var sum := {}
var worst := 0

func look(c, tick: int) -> void:
	if tick % BEAT != 0 or c == null:
		return
	if tick % DAY == 0:
		if int(day.get("turns", 0)) > 0:
			print("TURNS day=%d %s" % [tick / DAY, _words(day)])
		worst = maxi(worst, int(day.get("turns", 0)))
		day = {}
	if c.op_count() == 0:
		return
	var now := {}
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) == 0:
			now[int(b.id)] = int(b.workers)
	for b in c.buildings:
		var id := int(b.id)
		if String(b.kind) == "outpost":
			var n := {}
			var st: Dictionary = b.get("ostore", {})
			for r in st:
				n[r] = int(st[r])
			for r in lay.get(id, {}):
				_add("taken", maxi(0, int(lay[id][r]) - int(n.get(r, 0))))
			lay[id] = n
			continue
		var op := int(c.claim_op(b))
		if op <= 0 or not now.has(id) or not now.has(op):
			continue
		var d := Vector2i(now[id], now[op])
		_add("both", int(d.x > 0 and d.y > 0))
		_add("dig", int(d.x > 0 and d.y == 0))
		_add("port", int(d.x == 0 and d.y > 0))
		if hands.has(id) and hands.has(op):
			var was := Vector2i(hands[id], hands[op])
			if was.x == 1 and d.x == 0 and was.y == 0 and d.y == 1:
				_add("to_porter", 1)
				_add("turns", 1)
			elif was.x == 0 and d.x == 1 and was.y == 1 and d.y == 0:
				_add("to_digger", 1)
				_add("turns", 1)
	hands = now

func _add(k: String, n: int) -> void:
	day[k] = int(day.get(k, 0)) + n
	sum[k] = int(sum.get(k, 0)) + n

func _words(d: Dictionary) -> String:
	return " ".join(["turns", "to_porter", "to_digger", "taken", "both", "dig", "port"].map(func(k): return "%s=%d" % [k, int(d.get(k, 0))]))

func end(tick: int) -> void:
	worst = maxi(worst, int(day.get("turns", 0)))
	print("TURNSUM days=%.1f most_in_a_day=%d %s" % [float(tick) / DAY, worst, _words(sum)])
