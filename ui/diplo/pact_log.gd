extends RefCounted
## civs-b2: the peace and alliance changes shown in the Diplomacy desk's threads. The sim keeps no history of them, so
## this watches what stands between me and each player (sim/army/relations.gd, read only) and notes every change it
## sees. It starts empty with each world loaded. letters_ui calls `sample` about every two seconds.

const Rel = preload("res://sim/army/relations.gd")
const EVERY := 60             # ticks between two looks
const MAX := 60

var list: Array = []          # [{pid, tick, text}], oldest first
var count := 0                # goes up with every entry (the desk compares it)
var news: Array = []          # playfix-1222: what another player did (offers, says yes, breaks) since the last take_news()
var unseen := {}              # playfix-1222: pid -> how many of those I have not opened yet (the Letters badge)
var _was := {}                # pid -> [kind, ending, their offer, my offer]
var _sim_id := 0
var _me := -1

func sample(sim, me: int, name_fn: Callable) -> void:
	var r = sim.get("relations") if sim != null else null
	if r == null or me < 0:
		return
	if r.lead != null:                         # on another planet: home's pacts and clock, so a trip is no new world
		sim = r.lead
		r = sim.relations
	if sim.get_instance_id() != _sim_id or me != _me:
		_sim_id = sim.get_instance_id()
		_me = me
		_was = {}
		list = []
		news = []
		unseen = {}
		count += 1
	for pid in sim.players.size():
		if pid == me:
			continue
		var now := [int(r.pact_of(me, pid)), 1 if int(r.pact_left(me, pid, sim.tick)) > 0 else 0, int(r.offer_of(pid, me)), int(r.offer_of(me, pid))]
		if _was.has(pid) and _was[pid] != now:
			var t := words(_was[pid], now, String(name_fn.call(pid)))
			if t != "":
				list.append({"pid": pid, "tick": int(sim.tick), "text": t})
				if list.size() > MAX:
					list.pop_front()
				count += 1
			var n := news_of(_was[pid], now, int(r.pact_breaker(me, pid)) == pid)
			if n != "":
				news.append({"pid": pid, "text": n})
				unseen[pid] = int(unseen.get(pid, 0)) + 1
		elif int(now[2]) != Rel.PACT_NONE:
			unseen[pid] = 1                    # it was offered while I was away: the badge says so, no toast
		_was[pid] = now

func take_news() -> Array:
	var out := news
	news = []
	return out

func unseen_count() -> int:
	var n := 0
	for pid in unseen:
		n += int(unseen[pid])
	return n

## playfix-1222: what the OTHER player just did, to be said after their name ("" = nothing, or I did it myself).
static func news_of(a: Array, b: Array, they_broke: bool) -> String:
	if b[0] != a[0] and b[0] != Rel.PACT_NONE:
		if a[2] == b[0]:
			return ""                          # they had offered it: I said yes
		return "said yes. You are allies now" if b[0] == Rel.PACT_ALLY else "said yes. You are at peace now"
	if b[1] == 1 and a[1] == 0 and they_broke:
		return "broke the %s. It ends in 1 day" % ("alliance" if b[0] == Rel.PACT_ALLY else "peace")
	if b[2] != a[2] and b[2] != Rel.PACT_NONE:
		return "offers you " + kind_word(b[2])
	return ""

static func kind_word(k: int) -> String:
	return "an alliance" if k == Rel.PACT_ALLY else "peace"

## What changed, in one line ("" = nothing worth a line).
static func words(a: Array, b: Array, who: String) -> String:
	if a[0] != b[0]:
		if b[0] == Rel.PACT_NONE:
			return "The %s with %s is over." % ["alliance" if a[0] == Rel.PACT_ALLY else "peace", who]
		return "You and %s are now allies." % who if b[0] == Rel.PACT_ALLY else "You and %s made peace." % who
	if a[1] != b[1]:
		var p: String = "alliance" if b[0] == Rel.PACT_ALLY else "peace"
		return "The %s with %s is ending." % [p, who] if b[1] == 1 else "The %s with %s goes on." % [p, who]
	if a[2] != b[2]:
		return "%s offers you %s." % [who, kind_word(b[2])] if b[2] != Rel.PACT_NONE else "%s's offer of %s is closed." % [who, kind_word(a[2])]
	if a[3] != b[3]:
		return "You offered %s %s." % [who, kind_word(b[3])] if b[3] != Rel.PACT_NONE else "Your offer of %s to %s is closed." % [kind_word(a[3]), who]
	return ""
