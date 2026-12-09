extends RefCounted
## Squads (model 4.1): up to 12 units with a leader, formation, stance, order and supply flags. Small
## structure of arrays indexed by squad id (ids reused lowest-first). Enemy raid parties and beast packs
## are squads too, so the LOD (hot / warm), morale shocks and casualties work the same for every side.
## A1 runs a minimal order set (idle, move, engage = attack-move, hold, attack, retreat); lane A2's
## orders_army.gd owns the full orders, formations' slot layout, patrols and auto-defend.

const AD = preload("res://sim/army/army_defs.gd")

const FIELDS := ["alive", "faction", "leader", "form", "stance", "op", "ox", "oy", "otarget", "lod", "cas", "shock",
	"hungry", "food", "rally_x", "rally_y", "post_x", "post_y", "post_r", "auto", "lead_t", "front", "front_x", "front_y", "flank", "mid_x", "mid_y", "span", "rear_t"]

var n := 0
var free_ids := PackedInt32Array()     # DESCENDING
var alive := PackedInt32Array()
var faction := PackedInt32Array()
var leader := PackedInt32Array()       # unit id, -1 none
var form := PackedInt32Array()         # ArmyDefs.Form
var stance := PackedInt32Array()       # ArmyDefs.Stance
var op := PackedInt32Array()           # ArmyDefs.Op
var ox := PackedInt32Array()           # order point (SUB)
var oy := PackedInt32Array()
var otarget := PackedInt32Array()      # ATTACK order target unit, -1
var lod := PackedInt32Array()          # ArmyDefs.Lod
var cas := PackedInt32Array()          # recent-casualty morale penalty (decays CASUALTY_DECAY/s)
var shock := PackedInt32Array()        # ambush / charge / leader-death shock (decays SHOCK_DECAY/s)
var hungry := PackedInt32Array()       # 1 = out of food (A4 supply sets it)
var food := PackedInt32Array()         # food days x 100 carried (A4)
var rally_x := PackedInt32Array()      # where routers run (SUB), -1 = away from the enemy
var rally_y := PackedInt32Array()
var post_x := PackedInt32Array()       # post (A2)
var post_y := PackedInt32Array()
var post_r := PackedInt32Array()
var auto := PackedInt32Array()         # auto-defend on (A2)
var lead_t := PackedInt32Array()       # tick an ACTING leader took over after the last one fell, -1 = established
var front := PackedInt32Array()        # Los.dir8 the squad faces: toward the foes its members fight; -1 not yet known
var front_x := PackedInt32Array()      # the front as a raw SUB vector (its direction is what counts)
var front_y := PackedInt32Array()
var flank := PackedInt32Array()        # 1 = caught between two fires: foes in melee with it in front AND behind its line
var mid_x := PackedInt32Array()        # middle of its fighting men (SUB) and the line's half-width across `front`
var mid_y := PackedInt32Array()        # (front-vector units), as of the last second it had men fighting
var span := PackedInt32Array()
var rear_t := PackedInt32Array()       # tick a foe squad on its back (middle behind its line) last closed on its men
var members: Array = []                # PackedInt32Array of unit ids per squad, ascending

func _grow(want: int) -> void:
	if alive.size() >= want:
		return
	var c := maxi(16, alive.size())
	while c < want:
		c *= 2
	for f in FIELDS:
		var a: PackedInt32Array = get(f)
		a.resize(c)
	members.resize(c)

func create(fac: int) -> int:
	var s: int
	if free_ids.size() > 0:
		s = free_ids[free_ids.size() - 1]
		free_ids.resize(free_ids.size() - 1)
	else:
		s = n
		n += 1
		_grow(n)
	alive[s] = 1; faction[s] = fac; leader[s] = -1; form[s] = AD.Form.LINE; stance[s] = AD.Stance.DEFENSIVE
	op[s] = AD.Op.IDLE; ox[s] = -1; oy[s] = -1; otarget[s] = -1; lod[s] = AD.Lod.HOT; cas[s] = 0; shock[s] = 0; lead_t[s] = -1; front[s] = -1; flank[s] = 0
	mid_x[s] = -1; mid_y[s] = -1; span[s] = -1; rear_t[s] = -AD.FLANK_MEMORY - 1
	hungry[s] = 0; food[s] = 300; rally_x[s] = -1; rally_y[s] = -1; post_x[s] = -1; post_y[s] = -1; post_r[s] = 0
	auto[s] = 1
	members[s] = PackedInt32Array()
	return s

func destroy(s: int) -> void:
	if s < 0 or s >= n or alive[s] == 0:
		return
	alive[s] = 0
	members[s] = PackedInt32Array()
	var i := free_ids.size()
	free_ids.resize(i + 1)
	while i > 0 and free_ids[i - 1] < s:
		free_ids[i] = free_ids[i - 1]
		i -= 1
	free_ids[i] = s

func is_live(s: int) -> bool:
	return s >= 0 and s < n and alive[s] != 0

## Members kept ascending by id.
func add(s: int, u: int) -> void:
	var m: PackedInt32Array = members[s]
	var i := m.size()
	m.resize(i + 1)
	while i > 0 and m[i - 1] > u:
		m[i] = m[i - 1]
		i -= 1
	m[i] = u
	members[s] = m

func remove(s: int, u: int) -> void:
	var m: PackedInt32Array = members[s]
	var i := m.find(u)
	if i >= 0:
		m.remove_at(i)
		members[s] = m
	if leader[s] == u:
		leader[s] = -1

func size(s: int) -> int:
	return (members[s] as PackedInt32Array).size()

func add_shock(s: int, amount: int) -> void:
	shock[s] = mini(5000, shock[s] + amount)

## Once a second: casualty and shock penalties fade.
func second(s: int, secs: int) -> void:
	cas[s] = maxi(0, cas[s] - AD.CASUALTY_DECAY * secs)
	shock[s] = maxi(0, shock[s] - AD.SHOCK_DECAY * secs)

func to_dict() -> Dictionary:
	var rows: Array = []
	for s in n:
		if alive[s] == 0:
			continue
		var r := [s]
		for f in FIELDS:
			r.append(int(get(f)[s]))
		r.append(Array(members[s]))
		rows.append(r)
	return {"n": n, "f": FIELDS.duplicate(), "rows": rows}

func from_dict(d: Dictionary) -> void:
	n = 0
	free_ids = PackedInt32Array()
	for f in FIELDS:
		set(f, PackedInt32Array())
	members = []
	var hn := int(d.get("n", 0))
	_grow(maxi(hn, 1))
	n = hn
	for s in n:
		alive[s] = 0
		members[s] = PackedInt32Array()
	var names: Array = d.get("f", FIELDS)
	var col := {}
	for i in names.size():
		col[String(names[i])] = i + 1
	for r in d.get("rows", []):
		var s := int(r[0])
		for f in FIELDS:
			var a: PackedInt32Array = get(f)
			a[s] = int(r[int(col[f])]) if col.has(f) else 0
		var m := PackedInt32Array()
		for u in r[r.size() - 1]:
			m.append(int(u))
		members[s] = m
	for s in range(n - 1, -1, -1):
		if alive[s] == 0:
			free_ids.append(s)

func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.append(n)
	for s in n:
		if alive[s] == 0:
			continue
		out.append(s)
		for f in FIELDS:
			out.append(get(f)[s])
		out.append_array(members[s])
		out.append(-7)
	return out
