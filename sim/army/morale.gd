extends "res://sim/army/combat.gd"
## Morale, fatigue, suppression decay and routing (model 4.5, 5.5), every AD.MORALE_K (2) seconds per unit, hot
## or warm, with the rates of MORALE_K seconds (v021-ladder4; was once a second). Exact integer rules; every break
## records its cause for Army.why().
##   target = 3000 + loyalty/4 + rank*800 + cohesion + leader/hero aura + formation + high ground or cover
##            - squad casualties - squad shock - flanked - outnumbered - suppression - no ammo - hungry
##            - fatigue/5 - wounds
##   morale moves toward target by at most 150/s up and 1000/s down; < 4000 wavers, < 2000 routs (contagion
##   -500 to friends within 5 tiles); a router rallies above 4500 once no enemy is within 8 tiles.

var _mbuf := PackedInt32Array()
var _mg := PackedInt32Array()     # morale_tick: the disc rows (hash bits, ox run) shared by its chain walks

func morale_tick(u: int, secs: int) -> void:
	var st := state[u]
	if st == AD.St.FREE:
		return
	if st == AD.St.DOWNED:
		_downed_tick(u)
		return
	# suppression decays (x2 when concealed / in cover), fatigue rises with running and fighting
	var sd := AD.SUPP_DECAY * secs * (2 if conc[u] != 0 else 1)
	supp[u] = maxi(0, supp[u] - sd)
	var fighting := now - fired[u] <= 2 * AD.TPS
	var f := fat[u]
	if mvt[u] > 0:
		f += AD.FATIGUE_MOVE * mvt[u] / AD.TPS
	if fighting:
		f += AD.FATIGUE_FIGHT * secs
		xp[u] += secs
	if mvt[u] == 0 and not fighting:
		f -= AD.FATIGUE_REST * secs
		run[u] = 0
	fat[u] = clampi(f, 0, AD.FATIGUE_MAX)
	mvt[u] = 0
	var r := 0 if xp[u] < 60 else (1 if xp[u] < 200 else (2 if xp[u] < 500 else 3))
	if r > rank[u]:
		rank[u] = r
	var w := wound(u)
	spe[u] = spd[u] * int(AD.WOUND_SPEED_PCT[w]) / 100 * (20000 - fat[u]) / 20000
	var sq := squad[u]
	var frm := 0     # squads.form[sq], read once (each read is a dynamic property lookup on the untyped squads)
	if sq >= 0:
		frm = squads.form[sq]
		spe[u] = spe[u] * FORM_T[frm * FT_N + FT_SPEED] / 100
	if (flags[u] & AD.F_NO_ROUT) != 0:
		if mover[u] == AD.Mover.FLY:
			_air_morale(u, sq, secs)     # navy-n10 h: an aircrew's nerve (planes carry F_NO_ROUT: they never rout)
		else:
			morale[u] = AD.MORALE_MAX
		return
	# local picture: friends near (cohesion), enemy vs own strength (outnumbered), nearest enemy. One walk over the
	# fine hash cells that reach the LOCAL_R disc, the hostile factions' chains first: it sums the enemy strength and
	# finds the nearest enemy, then (u's own faction's chains) counts the friends within COHESION_R and sums the own
	# strength, which needs the nearest enemy's class (every sum is of per-row terms, so the walk order never matters).
	var fu := faction[u]
	var xu := x[u]
	var yu := y[u]
	var coh2 := AD.COHESION_R * AD.COHESION_R
	var loc2 := AD.LOCAL_R * AD.LOCAL_R
	var head: PackedInt32Array = spatial.fhead
	var nxt: PackedInt32Array = spatial.fnxt
	var sh: int = SP_FSHIFT
	var msk: int = SP_FMASK
	var bt: int = SP_BITS
	var fbt: int = SP_FBITS
	var cx := xu >> sh
	var cy := yu >> sh
	var fx := xu - (cx << sh)
	var fy := yu - (cy << sh)
	var rr := (AD.LOCAL_R + (1 << sh) - 1) >> sh
	# the fine chains of the hostile factions with rows (bases in _hb), then u's own faction's, each over the disc rows
	# (two loops, v021-ladder: the hostile walk carries no own-faction or early-stop test per row)
	var hm: int = spatial.fpres & HOSM[fu]
	var nf := 0
	var g := 0
	while hm != 0:
		if (hm & 1) != 0:
			_hb[nf] = g << fbt
			nf += 1
		hm >>= 1
		g += 1
	var nr := rr * 2 + 1
	# the disc rows nearest first (oy = 0, -1, 1, -2, 2, ...), worked out once for every chain walked below: per row
	# k, _mg[3k] = the row's hash bits ((cy + oy) & msk) << bt, _mg[3k + 1..2] = its run of ox, lo..hi (lo > hi: the
	# row misses the disc). The cells of a row that reach the disc form one run of ox: |near edge| <= s =
	# isqrt(loc2 - ey) (see _pick)
	if _mg.size() < nr * 3:
		_mg.resize(nr * 3)
	for k in nr:
		var oy := (k + 1) >> 1
		if (k & 1) != 0:
			oy = -oy
		var ey := 0
		if oy > 0:
			ey = (oy << sh) - fy
		elif oy < 0:
			ey = fy - ((oy + 1) << sh) + 1
		ey *= ey
		_mg[k * 3] = ((cy + oy) & msk) << bt
		if ey > loc2:
			_mg[k * 3 + 1] = 1
			_mg[k * 3 + 2] = 0
			continue
		var s := int(sqrt(float(loc2 - ey)))
		var hi := (s + fx) >> sh
		if hi > rr:
			hi = rr
		var lo := ((s - fx - 1) >> sh) + 1
		lo = -rr if lo > rr else -lo
		_mg[k * 3 + 1] = lo
		_mg[k * 3 + 2] = hi
	# away from the east-west seam a row within LOCAL_R has x[o] - xu as its wrapped delta, and a row beyond it has
	# |x[o] - xu| >= its wrapped |delta| (so it fails the disc test either way): no wrap check needed per row
	var seam := xu < AD.LOCAL_R or xu >= Defs.WORLD_W_SUB - AD.LOCAL_R
	var friends := 0
	var foe := 0
	var cu := cls[u]
	# the nearest enemy's class: own strength counts with the counter against it (spears near riders feel strong)
	var cf := -1
	var cbest := loc2 + 1
	# the hostile factions' chains: the exact enemy sum and the nearest enemy (ties to the lower id)
	for hk in nf:
		var fb := _hb[hk]
		for k in nr:
			var lo := _mg[k * 3 + 1]
			var hi := _mg[k * 3 + 2]
			if lo > hi:
				continue
			var row := fb | _mg[k * 3]
			for ox in range(lo, hi + 1):
				var o := head[row | ((cx + ox) & msk)]
				while o >= 0:
					if state[o] != AD.St.DOWNED:     # rows in the hash are never FREE (_die unlinks before free_row)
						var dx := x[o] - xu
						if seam and (dx > HALF_W or dx <= -HALF_W):
							dx = Defs.wrap_delta_sub(x[o], xu)
						var dy := y[o] - yu
						var d2 := dx * dx + dy * dy
						if d2 <= loc2:
							var hv := hp[o]
							if strh[o] != hv:     # (hp >> 10) x dmg x TPS / max(cd, 1), cached per hp (units.gd)
								var cd := cdmax[o]
								strv[o] = (hv >> 10) * dmg[o] * AD.TPS / (cd if cd > 1 else 1)
								strh[o] = hv
							foe += strv[o] * CTR[cls[o] * AD.CLS_COUNT + cu] / 100
							if d2 < cbest or (d2 == cbest and o < cf):
								cbest = d2
								cf = o
					o = nxt[o]
	var foe_near := cf >= 0     # (every standing hostile row in the disc is a nearest-enemy candidate)
	var own := 0
	var fcl := cls[cf] if cf >= 0 else cu
	# then u's own faction's chains: the friends within COHESION_R and the own strength. Cohesion stops growing at
	# fcap friends: once there are that many and own has reached foe, the rest of the chains can change nothing
	# below, and the walk stops (rows nearest first: it stops sooner; no result depends on the order)
	var fcap := (AD.COHESION_MAX + AD.COHESION_PER - 1) / AD.COHESION_PER
	var stop := false
	var fown := fu << fbt
	for k in nr:
		var lo := _mg[k * 3 + 1]
		var hi := _mg[k * 3 + 2]
		if lo > hi:
			continue
		var row := fown | _mg[k * 3]
		for ox in range(lo, hi + 1):
			var o := head[row | ((cx + ox) & msk)]
			while o >= 0:
				if state[o] != AD.St.DOWNED:
					var dx := x[o] - xu
					if seam and (dx > HALF_W or dx <= -HALF_W):
						dx = Defs.wrap_delta_sub(x[o], xu)
					var dy := y[o] - yu
					var d2 := dx * dx + dy * dy
					if d2 <= loc2:
						# every term is >= 0 (a standing row has hp > 0): once own reaches foe, `foe > own` below
						# is false whatever the rest adds, so the rest is not summed
						if own < foe:
							var hv := hp[o]
							if strh[o] != hv:
								var cd := cdmax[o]
								strv[o] = (hv >> 10) * dmg[o] * AD.TPS / (cd if cd > 1 else 1)
								strh[o] = hv
							own += strv[o] * CTR[cls[o] * AD.CLS_COUNT + fcl] / 100
							if own >= foe and friends >= fcap:
								stop = true
								break
						if d2 <= coh2 and o != u:
							friends += 1
							if friends >= fcap and own >= foe:
								stop = true
								break
				o = nxt[o]
			if stop:
				break
		if stop:
			break
	var t := AD.MORALE_BASE + loyalty[u] / 4 + rank[u] * AD.RANK_MORALE
	t += mini(AD.COHESION_MAX, friends * AD.COHESION_PER)
	if sq >= 0:
		t += FORM_T[frm * FT_N + FT_COH]
		var ld: int = squads.leader[sq]
		if ld >= 0 and ld != u and state[ld] != AD.St.DOWNED and state[ld] != AD.St.FREE:
			var lx := Defs.wrap_delta_sub(x[ld], x[u])
			var ly := y[ld] - y[u]
			if lx * lx + ly * ly <= AD.AURA_R * AD.AURA_R:
				t += AD.LEADER_AURA
		t -= squads.cas[sq] + squads.shock[sq]
		if squads.hungry[sq] != 0:
			t -= AD.HUNGRY_MORALE
	if sim != null:
		# a unit near its OWN player's hero (pid 0: the compat sim.hero_*, which is player 0 in this shared phase)
		if fu == AD.Faction.PLAYER:
			if sim.hero_down == 0 and sim.players[0].present:
				var hx := Defs.wrap_delta_sub(sim.hero_x, x[u])
				var hy: int = sim.hero_y - y[u]
				if hx * hx + hy * hy <= AD.AURA_R * AD.AURA_R:
					t += AD.HERO_AURA
		elif fu >= AD.PLAYER_FAC_BASE:
			var hp_ := AD.faction_pid(fu)
			if hp_ > 0 and hp_ < sim.players.size():
				var pl = sim.players[hp_]
				var h = pl.hero
				if h.down == 0 and pl.present:
					var hx := Defs.wrap_delta_sub(h.x, x[u])
					var hy: int = h.y - y[u]
					if hx * hx + hy * hy <= AD.AURA_R * AD.AURA_R:
						t += AD.HERO_AURA
	if elev[u] > 0 or conc[u] != 0:
		t += 500
	# flanked: a blow from behind in the last 2 s. The struck man feels all of it; his squad-mates feel a share that
	# grows with how many of them were struck (a hammer on the squad's back, not one man caught in a brawl)
	var fl_pen := AD.FLANKED_MORALE if now - flank_t[u] <= AD.FLANK_MEMORY else 0
	if sq >= 0 and squads.flank[sq] != 0:
		fl_pen = AD.TWO_FIRES_MORALE    # the whole squad: pinned in front, foes on its back
	# (_sqft, combat.gd: no member of sq struck from behind lately -> no share, without walking the members; a share
	# of 0 struck is 0, which leaves fl_pen >= 0 as it is)
	if sq >= 0 and fl_pen < AD.FLANKED_MORALE and sq < _sqft.size() and now - _sqft[sq] <= AD.FLANK_MEMORY:
		var fln := _flanked_n(sq)
		if fln > 0:
			fl_pen = maxi(fl_pen, mini(AD.FLANKED_MORALE, AD.FLANKED_MORALE * AD.FLANK_SHARE * fln / maxi(1, squads.size(sq))))
	t -= fl_pen
	if own > 0 and foe > own:
		var pen := mini(AD.OUTNUMBER_MAX, (foe * 10000 / own - 10000) / AD.OUTNUMBER_DIV)
		if elev[u] > 0 or (los.walls != null and _by_wall(u)) or (sq >= 0 and FORM_T[frm * FT_N + FT_ALLR] != 0):
			pen = pen * AD.FORTIFIED_OUTNUMBER_PCT / 100    # on high ground, at a wall or in closed ranks: numbers frighten less
		t -= pen
	t -= supp[u] * AD.SUPP_MORALE
	if ammomax[u] > 0 and ammo[u] == 0:
		t -= AD.NO_AMMO_MORALE
	t -= fat[u] / AD.FATIGUE_MORALE_DIV
	t -= int(AD.WOUND_MORALE[w])
	t = clampi(t, 0, AD.MORALE_MAX)
	var m := morale[u]
	if t > m:
		m = mini(t, m + AD.MORALE_UP * secs)
	else:
		m = maxi(t, m - AD.MORALE_DOWN * secs)
	if supp[u] >= AD.SUPP_PINNED:
		m -= AD.PINNED_MORALE * secs
	morale[u] = clampi(m, 0, AD.MORALE_MAX)
	if st != AD.St.ROUT and morale[u] < AD.ROUT:
		rout(u)
	elif st == AD.St.ROUT and morale[u] > AD.RALLY and not foe_near:
		state[u] = AD.St.IDLE
		gx[u] = x[u]
		gy[u] = y[u]

## True when a wall piece stands on one of the 8 tiles around u (a defended position).
func _by_wall(u: int) -> bool:
	var w = los.walls
	var tx := x[u] >> 8
	var ty := y[u] >> 8
	for d in 8:
		if w.piece_at(tx + Los.DX8[d], ty + Los.DY8[d]) >= 0:
			return true
	return false

## u breaks: drops its target and runs away from the nearest enemies (or to its squad's rally point).
## One walk over the 3 x 3 hash cells sums the enemy offsets and applies the contagion to friends.
func rout(u: int) -> void:
	release_target(u)
	state[u] = AD.St.ROUT
	var sq := squad[u]
	var ax := 0
	var ay := 0
	var fu := faction[u]
	var hrow := fu * AD.FACTION_MAX
	var xu := x[u]
	var yu := y[u]
	# contagion: friends within 5 tiles lose 500 (once per break)
	var c2 := AD.CONTAGION_R * AD.CONTAGION_R
	var head: PackedInt32Array = spatial.head
	var nxt: PackedInt32Array = spatial.nxt
	var sh: int = SP_SHIFT
	var msk: int = SP_MASK
	var bt: int = SP_BITS
	var cx := xu >> sh
	var cy := yu >> sh
	for oy in 3:
		var row := ((cy + oy - 1) & msk) << bt
		for ox in 3:
			var o := head[row | ((cx + ox - 1) & msk)]
			while o >= 0:
				var so := state[o]
				if so != AD.St.FREE and so != AD.St.DOWNED:
					var fo := faction[o]
					var dx := x[o] - xu
					if dx > HALF_W or dx <= -HALF_W:
						dx = Defs.wrap_delta_sub(x[o], xu)
					var dy := y[o] - yu
					if fo == fu:
						if o != u and dx * dx + dy * dy <= c2 and (flags[o] & AD.F_NO_ROUT) == 0:
							morale[o] = maxi(0, morale[o] - AD.CONTAGION)
					elif HOS[hrow + fo] != 0:
						ax += dx >> 4
						ay += dy >> 4
				o = nxt[o]
	var d := maxi(absi(ax), absi(ay)) + (mini(absi(ax), absi(ay)) * 106 >> 8)
	if sq >= 0 and squads.rally_x[sq] >= 0:
		gx[u] = squads.rally_x[sq]
		gy[u] = squads.rally_y[sq]
	elif d > 0:
		gx[u] = posmod(x[u] - ax * 16 * AD.SUB / d, Defs.WORLD_W_SUB)
		gy[u] = clampi(y[u] - ay * 16 * AD.SUB / d, 0, Defs.WORLD_H_SUB - 1)
	else:
		gx[u] = x[u]
		gy[u] = y[u]
	if sq >= 0:
		_why("rout", sq, morale[u], "a %s broke at morale %d" % [AD.UNITS[kind[u]].id, morale[u]])

## Downed rows: the left-behind rule (DESIGN Army defaults 3): after 180 s down with no friend within
## 12 tiles, a downed soldier dies (never on Peaceful).
func _downed_tick(u: int) -> void:
	if difficulty == Defs.Difficulty.PEACEFUL or now - down_t[u] < AD.DOWNED_LIMIT_HARD:
		return
	var cnt: int = spatial.query(x[u], y[u], 2, _mbuf)
	var r2 := 12 * AD.SUB * 12 * AD.SUB
	for i in cnt:
		var o := _mbuf[i]
		if o == u or faction[o] != faction[u] or state[o] == AD.St.FREE or state[o] == AD.St.DOWNED:
			continue
		var dx := Defs.wrap_delta_sub(x[o], x[u])
		var dy := y[o] - y[u]
		if dx * dx + dy * dy <= r2:
			return
	_die(u, -1, "left behind")

## Clear u's target and give back its melee slot. Overridden-safe helper used by morale and army.
func release_target(u: int) -> void:
	var v := target[u]
	var s := slot[u]
	if v >= 0 and s >= 0 and v < n:
		mmask[v] &= ~(1 << s)
	slot[u] = -1
	target[u] = -1
	brk[u] = -1

func _die(_u: int, _by: int, _cause: String) -> void:
	pass

## navy-n10 h: an aircrew's nerve. A plane never routs or wavers on the ground model (it keeps F_NO_ROUT); its
## morale is the crew's will to press on:
##   target = MORALE_MAX x hp / hpmax - squad casualties - squad shock - NO_AMMO_MORALE (a gun plane flown dry)
## moved at the ground rates (MORALE_UP / MORALE_DOWN a second). Under WAVER in the air it breaks off and flies home
## (air.gd _check); under WAVER on the field it is refused a sortie until it mends (air.gd E_SHAKEN). So a plane
## shot to 40% hp turns for home, sooner if its wingmen are falling.
func _air_morale(u: int, sq: int, secs: int) -> void:
	var t := AD.MORALE_MAX * (hp[u] / 1000) / maxi(1, hpmax[u] / 1000)
	if sq >= 0:
		t -= squads.cas[sq] + squads.shock[sq]
	if ammomax[u] > 0 and ammo[u] == 0:
		t -= AD.NO_AMMO_MORALE
	t = clampi(t, 0, AD.MORALE_MAX)
	var m := morale[u]
	if t > m:
		m = mini(t, m + AD.MORALE_UP * secs)
	else:
		m = maxi(t, m - AD.MORALE_DOWN * secs)
	morale[u] = m
