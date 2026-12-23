extends RefCounted
## rel-fix-net 9: an economy saved with 22 goods loads with every price on its own day and its own good.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Stats = preload("res://sim/econ/stats.gd")
const Econ = preload("res://sim/econ/econ.gd")
const TEL = preload("res://tests/test_econ_levels.gd")

## The rows of `a` cut to the first `ow` of their `w` cells.
static func _narrow(a: Array, w: int, ow: int) -> Array:
	var out: Array = []
	for i in a.size():
		if i % w < ow:
			out.append(a[i])
	return out

func test_net_width_daily_prices(t) -> void:
	var e = TEL.new()._new_econ()[0]
	var st = e.stats
	var ow: int = DE.G_V2
	st.dn = 60
	for g in DE.G:
		st.basket[g] = 10 + g if g < ow else 0
		st.cpx[g] = 1000 + g
		for day in Stats.R:
			st.cpx_r[day * DE.G + g] = 100 * (day + 1) + g if g < ow else 0
	var want: Array = st._why_prices(e, 7)
	t.check(want.size() == ow + 1, "%d goods and the tax line in the answer" % want.size())
	var d: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	t.check(d.stats.cpx_r.size() == Stats.R * DE.G, "saved %d wide" % DE.G)
	d.stats.cpx_r = _narrow(d.stats.cpx_r, DE.G, ow)
	for k in ["basket", "bp0", "cpx", "basket_acc"]:
		d.stats[k] = d.stats[k].slice(0, ow)
	var e2 = Econ.new()
	e2.from_dict(d)
	var wrong := 0
	for i in Stats.R * DE.G:
		wrong += 1 if e2.stats.cpx_r[i] != st.cpx_r[i] else 0
	t.check(e2.stats.cpx_r.size() == Stats.R * DE.G and wrong == 0, "%d prices on the wrong day or good" % wrong)
	t.check(e2.stats._why_prices(e2, 7) == want, "and the reasons for the price index are the same")
	# today's width, an empty one and an odd length
	var full: PackedInt64Array = st.cpx_r
	t.check(Stats._days_rewidth(F.unpack(full)) == full, "a save of today is untouched")
	t.check(Stats._days_rewidth([]) == F.zeros(Stats.R * DE.G), "none saved: all 0")
	t.check(Stats._days_rewidth([1, 2, 3]).size() == Stats.R * DE.G, "odd length: still the right size")
