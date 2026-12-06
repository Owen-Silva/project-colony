extends SceneTree
## _pick variant bench (measurement only, never part of the game): builds the perf layout, ticks it, and on every
## _pick call in the bench window times the real _pick and the variants below on the SAME state (aware[] restored
## between runs), round-robin, several reps; full variants must return the real result ("bad" counts mismatches).
##   godot --headless --path . -s tools/army_pickbench.gd -- [--perf=400] [--from=60] [--to=160] [--reps=3]

const AD = preload("res://sim/army/army_defs.gd")
const VN := ["real", "ref"]
const FULL := [true, true]

class P extends "res://sim/army/army.gd":
	var on := false
	var reps := 3
	var tus := PackedInt64Array()
	var bad := PackedInt64Array()
	var calls := 0
	var bfh := PackedInt32Array()    # the old combined fine level for _p_ref, rebuilt untimed per call
	var bfn := PackedInt32Array()

	func _pick(u: int, acq: int, det: int) -> int:
		if not on:
			return super._pick(u, acq, det)
		var a0 := aware[u]
		var r := super._pick(u, acq, det)
		var a1 := aware[u]
		_build_fac()
		calls += 1
		var nv := tus.size()
		for rep in reps:
			for k in nv:
				aware[u] = a0
				var t0 := Time.get_ticks_usec()
				var q := _var(k, u, acq, det)
				tus[k] += Time.get_ticks_usec() - t0
				if FULL[k] and q != r:
					bad[k] += 1
		aware[u] = a1
		return r

	func _var(k: int, u: int, acq: int, det: int) -> int:
		match k:
			0: return super._pick(u, acq, det)
			1: return _p_ref(u, acq, det)
		return -1

	# the old fine level (one chain per cell, every faction), rebuilt untimed per call for _p_ref
	func _build_fac() -> void:
		if bfh.size() != 1 << 16:
			bfh.resize(1 << 16)
		bfh.fill(-1)
		if bfn.size() < n:
			bfn.resize(n)
		var fc: PackedInt32Array = spatial.fcel
		for i in n:
			if i < fc.size() and fc[i] >= 0:
				var k := fc[i] & 0xffff
				bfn[i] = bfh[k]
				bfh[k] = i

	# exact copy of _pick at 1d7523d (walks the old combined fine level)
	func _p_ref(u: int, acq: int, det: int) -> int:
		if det < acq:
			det = acq
		var head := bfh
		var nxt := bfn
		var sh: int = spatial.fshift
		var msk: int = spatial.fmask
		var bt: int = spatial.bits
		var rc := (det + (1 << sh) - 1) >> sh
		var xu := x[u]
		var yu := y[u]
		var cx := xu >> sh
		var cy := yu >> sh
		var fx := xu - (cx << sh)
		var fy := yu - (cy << sh)
		var fu := faction[u]
		var hrow := fu * AD.FACTION_MAX
		var cu := cls[u]
		var crow := cu * AD.CLS_COUNT
		var tu := target[u]
		var ranged := (flags[u] & AD.F_RANGED) != 0
		var fin := _can_finish(u)
		var acq2 := acq * acq
		var see2 := det * det
		var det2 := AD.CONCEAL_DETECT * AD.CONCEAL_DETECT
		var mr4 := MELEE_REACH * MELEE_REACH * 4
		var best := -1
		var best_s := -1
		var seen := false
		var walled: bool = los.walls != null and not ranged
		var nc := 0
		var mshift := 2 if ranged else 1
		var seam := xu < det or xu >= Defs.WORLD_W_SUB - det
		for oy in range(-rc, rc + 1):
			var ey := 0
			if oy > 0:
				ey = (oy << sh) - fy
			elif oy < 0:
				ey = fy - ((oy + 1) << sh) + 1
			ey *= ey
			if ey > see2:
				continue
			var row := ((cy + oy) & msk) << bt
			var hi := rc
			while hi > 0 and ((hi << sh) - fx) * ((hi << sh) - fx) + ey > see2:
				hi -= 1
			var lo := -rc
			while lo < 0 and (fx - ((lo + 1) << sh) + 1) * (fx - ((lo + 1) << sh) + 1) + ey > see2:
				lo += 1
			for ox in range(lo, hi + 1):
				var w := head[row | ((cx + ox) & msk)]
				while w >= 0:
					var fw := faction[w]
					if fw != fu and HOS[hrow + fw] != 0:
						var sw := state[w]
						if sw != AD.St.FREE and (sw != AD.St.DOWNED or fin):
							var dx := x[w] - xu
							if seam and (dx > HALF_W or dx <= -HALF_W):
								dx = Defs.wrap_delta_sub(x[w], xu)
							var dy := y[w] - yu
							var d2 := dx * dx + dy * dy
							if d2 <= see2 and (conc[w] == 0 or now - fired[w] <= AD.REVEAL_TICKS or d2 <= det2):
								seen = true
								if d2 <= acq2:
									var adx := dx if dx >= 0 else -dx
									var ady := dy if dy >= 0 else -dy
									var sc := CTR[crow + cls[w]] * threat[w] * 1024 / (8 + ((adx if adx > ady else ady) >> 8))
									if walled or (sc << mshift) > best_s or ((sc << mshift) == best_s and w < best):
										if sw == AD.St.DOWNED:
											sc /= 8
										elif stand[w] == 1 and target[w] != u:
											var d8 := 0
											if adx * 5 > ady * 12:
												d8 = 0 if dx <= 0 else 4
											elif ady * 5 > adx * 12:
												d8 = 2 if dy <= 0 else 6
											elif dx <= 0:
												d8 = 1 if dy <= 0 else 7
											else:
												d8 = 3 if dy <= 0 else 5
											var rel := (d8 - face[w]) & 7
											if rel >= 3 and rel <= 5:
												sc *= 2
										if ranged:
											if d2 <= mr4:
												sc *= 2
										elif w != tu:
											var mm := mmask[w]
											if (POP8[mm] if mm < 256 else _popcount(mm)) >= slots[w]:
												sc /= 4
										if walled:
											if _cw.size() <= nc:
												_cw.resize(nc + 32)
												_cs.resize(nc + 32)
											_cw[nc] = w
											_cs[nc] = sc
											nc += 1
										elif sc > best_s or (sc == best_s and w < best):
											best_s = sc
											best = w
					w = nxt[w]
		if walled and nc > 0:
			best = _pick_walled(u, nc)
		if seen and aware[u] < now + AD.AWARE_TICKS:
			aware[u] = now + AD.AWARE_TICKS
		if acq > 0 and _hero_ok(u, acq):
			var dx := Defs.wrap_delta_sub(sim.hero_x, x[u])
			var dy: int = sim.hero_y - y[u]
			var sc := AD.counter(cu, AD.Cls.BLADE) * 3 * 1024 / (8 + (maxi(absi(dx), absi(dy)) >> 8))
			if sc > best_s:
				best = -2
		return best

func _init() -> void:
	var AS = load("res://tools/army_scenarios.gd")
	var opts := {}
	for s in OS.get_cmdline_user_args():
		if s.begins_with("--"):
			var kv := s.substr(2).split("=", true, 1)
			opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var units := int(opts.get("perf", "400"))
	var t_from := int(opts.get("from", "60"))
	var t_to := int(opts.get("to", "160"))
	var c: Dictionary = AS.build_perf(units, false)
	var p := P.new()
	p.attach_world(c.world)
	p.from_dict(c.army.to_dict())
	p.reps = int(opts.get("reps", "3"))
	p.tus.resize(VN.size())
	p.bad.resize(VN.size())
	for t in t_to:
		p.on = t >= t_from
		p.tick(null)
	var s := "PB units=%d ticks=%d..%d calls=%d reps=%d |" % [units, t_from, t_to, p.calls, p.reps]
	for k in VN.size():
		s += " %s=%.2fus(bad %d)" % [VN[k], float(p.tus[k]) / maxi(1, p.calls * p.reps), p.bad[k]]
	print(s)
	quit(0)
