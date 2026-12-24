## Family homes that grow after the charter (lane births, 12-24). Before the charter a household's review starts the
## step one level up (choices._upgrade_pass) and pays it from its claims; after it nobody reviews and nobody has claims,
## so every full home stayed full and its couple had no room for a child. This starts the SAME step (cit_upgrade:
## Levels.apply_upgrade with by = the family), once a day, right after the weddings. No second building system.
##
## Who: a couple (two grown-ups under 84) in a home of their own that is full, when the next kind is unlocked.
## Money: the family pays the town's store price of the step's goods into the treasury. The economy keeps household money by
## class, not by family, so a family's savings are its people's even share of what the working classes hold above the
## days of needs they keep back (the owners' money is left out). Nothing is made or lost: one transfer in the ledger.
## Goods: only what the store can spare (host.cit_growth_offer).
## At most one home growing at a time for every 40 people begun, and none while the town has as many people as it can.
##
## Integers only, no dice, no state of its own: the running steps are in the buildings already.
extends RefCounted

const PER := 40               # one home growing at a time for every PER people begun
const LEAST := 4              # the smallest home has 4 beds, so a smaller household is never in a full one
const LOOK := 60              # homes looked at in one day, from a place that moves on every day
const STRIDE := 53            # how far it moves (a prime: every home has its turn)
const TRIES := 8              # homes asked for their lot in one day (the costly question)

## fams = what Weddings.day returned this morning: [people, households of three or more with a home].
static func day(c, fams: Array) -> void:
	var people: int = fams[0]
	var big: PackedInt32Array = fams[1]
	if big.is_empty() or bool(c.host.cit_at_cap()):      # (a town that can't have another child needs no more beds)
		return
	var room: int = (people + PER - 1) / PER - int(c.host.cit_upgrades_running())
	if room <= 0:
		return
	var money: Array = c.host.cit_savings()          # [what may be spent, colonists it belongs to]
	if int(money[0]) <= 0 or int(money[1]) <= 0:
		return
	var offer: Array = c.host.cit_growth_offer()     # [{level now: [price, [[good, n] ...]]}, {good: n to spare}]
	var steps: Dictionary = offer[0]
	var spare: Dictionary = offer[1]
	if steps.is_empty():
		return
	c.host.cit_pass(true)
	_ask(c, big, money, steps, spare, room)
	c.host.cit_pass(false)

static func _ask(c, big: PackedInt32Array, money: Array, steps: Dictionary, spare: Dictionary, room: int) -> void:
	var mem: Array = c.hh.members
	var home: PackedInt32Array = c.hh.home
	var start: int = posmod(int(c.host.cit_day()) * STRIDE, big.size())
	var tries := 0
	for i in mini(LOOK, big.size()):
		var h: int = big[(start + i) % big.size()]
		var n: int = mem[h].size()
		if n < LEAST or home[h] <= 0:            # (somebody may have married out of it this morning)
			continue
		var at: int = c.host.cit_full_home(home[h], h, n)
		if not steps.has(at):
			continue
		var price: int = int(steps[at][0])
		if n * int(money[0]) / int(money[1]) < price or not _there(steps[at][1], spare) or not _couple(c, h):
			continue
		tries += 1
		if c.host.cit_grow_home(home[h], h, price, int(c._tick)) == "":
			money[0] = int(money[0]) - price
			for r in steps[at][1]:
				spare[int(r[0])] = int(spare[int(r[0])]) - int(r[1])
			c.note(h, "the home was full: we paid the town to make it bigger")
			c.count_stat("homes_grown")
			room -= 1
		if room <= 0 or tries >= TRIES:
			return

static func _there(goods: Array, spare: Dictionary) -> bool:
	for r in goods:
		if int(spare.get(int(r[0]), 0)) < int(r[1]):
			return false
	return true

static func _couple(c, h: int) -> bool:
	var able := 0
	for aid in c.hh.members[h]:
		if int(c.host.cit_ls(aid)) == 0:
			able += 1
			if able == 2:
				return true
	return false
