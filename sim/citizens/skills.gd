extends RefCounted
## Skills (v0.2.1 jobs, lane v021-J1; research/jobs-plan.md section 3). Exists only while citizens.jobs_on.
##
## Per agent, per skill family (DC.SK_*): xp 0..XP_MAX (level = xp / 100), the game day it was last used, the day
## decay was applied up to, whether it ever reached SKILL_FLOOR_AT, the worked ticks in it (days-at-kind for the hire
## score) and a gain carry; per agent the credential bits and the output pct last sent to the host. Packed arrays
## indexed aid * SK_COUNT + s, grown on demand (the _hh_of pattern); nothing allocated per tick. Integer only.
const DC = preload("res://sim/citizens/defs_cit.gd")
const SK := DC.SK_COUNT

var xp := PackedInt32Array()       # aid * SK + s
var last := PackedInt32Array()     # aid * SK + s: game day last used (-1 = never)
var dday := PackedInt32Array()     # aid * SK + s: decay applied through this day (0 = none since last use)
var peak := PackedByteArray()      # aid * SK + s: 1 once the level reached SKILL_FLOOR_AT
var wt := PackedInt64Array()       # aid * SK + s: worked ticks in this skill (days at kind = wt / DAY_WORK_TICKS)
var carry := PackedInt64Array()    # aid * SK + s: gain remainder (numerator)
var cred := PackedInt32Array()     # aid: DC.CRED_* bits
var pct := PackedInt32Array()      # aid: output pct last sent to the host (0 = never sent)
var n := 0                         # agent slots allocated (aid < n)

func _grow(aid: int) -> void:
	if aid < n:
		return
	var m: int = maxi(aid + 1, n * 2 if n > 0 else 64)
	xp.resize(m * SK)
	last.resize(m * SK)
	dday.resize(m * SK)
	peak.resize(m * SK)
	wt.resize(m * SK)
	carry.resize(m * SK)
	cred.resize(m)
	pct.resize(m)
	for k in range(n * SK, m * SK):
		xp[k] = 0
		last[k] = -1
		dday[k] = 0
		peak[k] = 0
		wt[k] = 0
		carry[k] = 0
	for a in range(n, m):
		cred[a] = 0
		pct[a] = 0
	n = m

func level(aid: int, s: int) -> int:
	if aid <= 0 or aid >= n or s < 0 or s >= SK:
		return 0
	return xp[aid * SK + s] / 100

func label(aid: int, s: int) -> String:
	return DC.skill_label(level(aid, s))

func cred_of(aid: int) -> int:
	return cred[aid] if aid > 0 and aid < n else 0

func has_cred(aid: int, bits: int) -> bool:
	return (cred_of(aid) & bits) != 0

func give_cred(aid: int, bits: int) -> void:
	if aid <= 0:
		return
	_grow(aid)
	cred[aid] |= bits

## Days worked in skill s (the hire score's days-at-kind).
func days(aid: int, s: int) -> int:
	if aid <= 0 or aid >= n:
		return 0
	return int(wt[aid * SK + s] / DC.DAY_WORK_TICKS)

## The family's best skill (ties -> the lower index).
func top_skill(aid: int) -> int:
	var best := 0
	var bl := -1
	for s in SK:
		var l := level(aid, s)
		if l > bl:
			bl = l
			best = s
	return best

## Set a level outright (seeding, tests). Counts as used today.
func set_level(aid: int, s: int, lv: int, day: int) -> void:
	if aid <= 0:
		return
	_grow(aid)
	var k := aid * SK + s
	xp[k] = clampi(lv, 0, 100) * 100
	last[k] = day
	dday[k] = 0
	if xp[k] >= DC.SKILL_FLOOR_AT * 100:
		peak[k] = 1

## Output pct for work in skill s (3.5): 80 + level / 2.
func out_pct(aid: int, s: int) -> int:
	return DC.SKILL_PCT_BASE + level(aid, s) / 2

## Lazy decay of every skill of aid up to `day` (3.4). Cheap: SK compares when nothing is due.
func decay(aid: int, day: int) -> void:
	if aid <= 0 or aid >= n:
		return
	var b := aid * SK
	for s in SK:
		var k := b + s
		if last[k] < 0 or xp[k] == 0:
			continue
		var start: int = maxi(last[k] + DC.SKILL_RUST_DAYS, dday[k])
		if day <= start:
			continue
		var drops: int = (day - start) / DC.SKILL_DECAY_EVERY
		if drops <= 0:
			continue
		dday[k] = start + drops * DC.SKILL_DECAY_EVERY
		var floor_xp: int = mini(xp[k], DC.SKILL_FLOOR * 100) if peak[k] == 1 else 0
		xp[k] = maxi(xp[k] - drops * 100, floor_xp)

## `worked` ticks of work in skill s on `day` (3.3): gain = XP_DAY * (100 - level) / 100 * worked / DAY_WORK_TICKS,
## times bonus_pct / 100 (study 150, apprentice 125), remainder carried. Returns the new level.
func gain(aid: int, s: int, worked: int, day: int, bonus_pct: int) -> int:
	if aid <= 0 or s < 0 or s >= SK or worked <= 0:
		return level(aid, s)
	_grow(aid)
	decay(aid, day)
	var k := aid * SK + s
	var lv: int = xp[k] / 100
	wt[k] += worked
	last[k] = day
	dday[k] = 0
	var den: int = 100 * DC.DAY_WORK_TICKS * 100
	var num: int = DC.XP_DAY * (100 - lv) * worked * bonus_pct + carry[k]
	xp[k] = mini(DC.XP_MAX, xp[k] + num / den)
	carry[k] = num % den if xp[k] < DC.XP_MAX else 0
	if xp[k] >= DC.SKILL_FLOOR_AT * 100:
		peak[k] = 1
	return xp[k] / 100

## Landing / arrival seeding (3.6): 1-2 skills at 20-40, the rest 0-10, by hash3(seed ^ SALT_SKILL, aid, tick).
func seed_new(aid: int, seed: int, tick: int, day: int) -> void:
	if aid <= 0:
		return
	_grow(aid)
	var h0 := DC.hash3(seed ^ DC.SALT_SKILL, aid, tick)
	var main_s: int = h0 % SK
	var second: int = -1
	if (h0 >> 8) % 2 == 1:
		second = (main_s + 1 + (h0 >> 12) % (SK - 1)) % SK
	for s in SK:
		var h := DC.hash3(seed ^ DC.SALT_SKILL, aid, tick + 1 + s)
		var lv: int = h % 11
		if s == main_s or s == second:
			lv = 20 + h % 21
		if lv > 0:
			set_level(aid, s, lv, day)

## Forget an agent (death / leaving): its slots go back to zero so a reused index starts clean.
func clear(aid: int) -> void:
	if aid <= 0 or aid >= n:
		return
	var b := aid * SK
	for s in SK:
		xp[b + s] = 0
		last[b + s] = -1
		dday[b + s] = 0
		peak[b + s] = 0
		wt[b + s] = 0
		carry[b + s] = 0
	cred[aid] = 0
	pct[aid] = 0

# --- Save / hash (only while jobs are on) ------------------------------------------------------------------------

## Sparse rows, ascending aid: [aid, cred, pct, then per skill xp, last, dday, peak, wt, carry]. Agents with nothing
## recorded are left out.
func _rows() -> Array:
	var out: Array = []
	for a in range(1, n):
		var b := a * SK
		var any: bool = cred[a] != 0 or pct[a] != 0
		if not any:
			for s in SK:
				if last[b + s] >= 0 or xp[b + s] != 0:
					any = true
					break
		if not any:
			continue
		var row: Array = [a, cred[a], pct[a]]
		for s in SK:
			row.append_array([xp[b + s], last[b + s], dday[b + s], peak[b + s], wt[b + s], carry[b + s]])
		out.append(row)
	return out

func to_save() -> Dictionary:
	return {"rows": _rows()}

func from_save(d: Dictionary) -> void:
	n = 0
	xp = PackedInt32Array()
	last = PackedInt32Array()
	dday = PackedInt32Array()
	peak = PackedByteArray()
	wt = PackedInt64Array()
	carry = PackedInt64Array()
	cred = PackedInt32Array()
	pct = PackedInt32Array()
	for row in d.get("rows", []):
		if not (row is Array) or row.size() < 3 + SK * 6:
			continue
		var a: int = int(row[0])
		if a <= 0:
			continue
		_grow(a)
		cred[a] = int(row[1])
		pct[a] = int(row[2])
		for s in SK:
			var o: int = 3 + s * 6
			var k := a * SK + s
			xp[k] = int(row[o])
			last[k] = int(row[o + 1])
			dday[k] = int(row[o + 2])
			peak[k] = int(row[o + 3])
			wt[k] = int(row[o + 4])
			carry[k] = int(row[o + 5])

func canonical() -> Array:
	return _rows()
