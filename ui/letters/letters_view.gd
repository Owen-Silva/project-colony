extends RefCounted
## Letters UI (lane letters-ui): pure helpers shared by the write dialog, the mailbox, the HUD button and the system
## lines. Read-only on the sim: names, colours, free public stock, the send pre-check, travel and age texts.
## sim.letters (sim/letters.gd) is null until the first letter: every helper treats null as "no letters yet".
## Everything here is static and cheap; nothing runs per frame.

const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Player = preload("res://sim/player.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Contract = preload("res://ui/contract.gd")

const TPS := 30.0            # sim ticks per second
const HOUR_TICKS := Defs.DAY_TICKS / 24     # one hour of the game's clock
const WIND := 1.2            # a land route winds ~1.2x the straight (Chebyshev) distance

## Tests and shots only: a hand-filled sim/letters.gd to read instead of sim.letters (null = the sim's own).
static var stand_in = null

## sim.letters, or null (also null on a sim without the field: the UI never fails on an older sim).
static func letters_of(sim):
	if stand_in != null:
		return stand_in
	if sim == null:
		return null
	return sim.get("letters")

static func player_ok(sim, pid: int) -> bool:
	return sim != null and pid >= 0 and pid < sim.players.size() and sim.players[pid] != null

## The player's name: the session roster's (what the Players panel shows) when given, else the sim's, else "Player N".
static func name_of(sim, pid: int, roster: Dictionary = {}) -> String:
	if roster.has(pid):
		var r := String(roster[pid].get("name", "")).strip_edges()
		if r != "":
			return r
	if player_ok(sim, pid):
		var n := String(sim.players[pid].name).strip_edges()
		if n != "":
			return n
	return "Player %d" % (pid + 1)

static func color_of(sim, pid: int, roster: Dictionary = {}) -> Color:
	if roster.has(pid) and roster[pid].has("color"):
		return Player.COLORS[posmod(int(roster[pid].color), Player.COLORS.size())]
	if player_ok(sim, pid):
		return Player.COLORS[posmod(int(sim.players[pid].color), Player.COLORS.size())]
	return Color(0.8, 0.75, 0.65)

## A sys line's colour field: a Color, a Player.COLORS index, or a "#rrggbb" string; anything else = fallback.
static func line_color(v, fallback: Color) -> Color:
	if v is Color:
		return v
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return Player.COLORS[posmod(int(v), Player.COLORS.size())]
	if v is String and Color.html_is_valid(String(v)):
		return Color.html(String(v))
	return fallback

## roster rows (players_info()) by pid.
static func roster_map(list: Array) -> Dictionary:
	var out := {}
	for p in list:
		out[int(p.get("pid", -1))] = p
	return out

## Units of resource r the colony can give away now: unreserved stock, and with citizens on only the public share.
static func free_stock(colony, r: int) -> int:
	if colony == null or r < 0:
		return 0
	var f := int(colony.stock[r]) - int(colony.stock_reserved[r])
	if colony.cit != null:
		f = mini(f, int(colony.cit.public_stock(r)))
	return maxi(0, f)

## [[res id, display name, free]] for every GIFTABLE resource the colony has at least one free unit of.
static func gift_choices(colony) -> Array:
	var out: Array = []
	for id in Commands.GIFTABLE:
		var r := Defs.res_index(String(id))
		var f := free_stock(colony, r)
		if f > 0:
			out.append([String(id), String(Defs.RES_NAMES[r]), f])
	return out

static func res_name(r: int) -> String:
	return String(Defs.RES_NAMES[r]) if r >= 0 and r < Defs.RES_NAMES.size() else "goods"

## Max units the gift amount can go to: min(GIFT_CAP, free public stock).
static func gift_max(colony, res: String) -> int:
	return mini(Letters.GIFT_CAP, free_stock(colony, Defs.res_index(res))) if res != "" else 0

static func colonists(colony) -> int:
	return colony.agents.size() if colony != null else 0

## Player `pid` has a colony in this world (a stand-in sim without players counts as yes).
static func has_colony(sim, pid: int) -> bool:
	if sim == null or not "players" in sim or pid < 0 or pid >= sim.players.size() or sim.players[pid] == null:
		return true
	return sim.players[pid].colony != null

## Other players a letter can go to: every seat but mine, not defeated. [pid, ...] in pid order.
static func recipients(sim, me: int) -> Array:
	var out: Array = []
	if sim == null or not has_colony(sim, me):
		return out                       # a courier walks from my colony: without one nobody can be written to
	for pid in sim.players.size():
		var p = sim.players[pid]
		if pid == me or p == null or p.colony == null or bool(p.defeated):
			continue
		out.append(pid)
	return out

## Why the letter cannot go now ("" = it can). The sim checks again when it applies (and says why in an event).
static func check(sim, me: int, to: int, text: String, res: String, n: int) -> String:
	var b := _basic(sim, me, to)
	if b != "":
		return b
	if Letters.clean(text) == "" and not has_gift(res, n):
		return "Write something first."
	var col = sim.players[me].colony
	if colonists(col) <= 1:
		return "Your last colonist can't leave home to carry it."
	var lt = letters_of(sim)
	if lt != null and lt.out_count(me) >= Letters.MAX_OUT:
		return "All %d couriers are on the road. Wait for one to come home." % Letters.MAX_OUT
	if res != "":
		var r := Defs.res_index(res)
		if r < 0 or not (res in Commands.GIFTABLE):
			return "That can't be sent as a gift."
		if n < 1:
			return "Pick how much to send."
		if n > Letters.GIFT_CAP:
			return "A courier carries at most %d." % Letters.GIFT_CAP
		var f := free_stock(col, r)
		if n > f:
			return "Not enough %s: %d free in the public store." % [res_name(r), f]
	return ""

static func _basic(sim, me: int, to: int) -> String:
	if not player_ok(sim, me) or sim.players[me].colony == null:
		return Contract.NO_COLONY + "."
	if not player_ok(sim, to) or to == me:
		return "Pick who the letter is for."
	if bool(sim.players[to].defeated):
		return "That colony is gone."
	return ""

## v0.2.3 lane j2: why a letter by barge / ship / plane cannot go ("" = it can), in the sim's order and with the
## sim's own words (Letters.*_text, the helpers apply_letter posts). `rc` = Transport.ship_letter_ok for the same
## letter (R_THEIR_PORT: it goes on foot, and every foot refusal starts with Letters.their_port_text, as the sim's
## does); `pts` = the polyline the letter would take (plane: AirRoute.route berth to berth) for the fuel.
static func vessel_check(sim, me: int, to: int, mode: int, text: String, res: String, n: int, rc: int, pts: Array) -> String:
	var b := _basic(sim, me, to)
	if b != "":
		return b
	if rc == Lines.R_NO_PORT or rc == Lines.R_MODE:
		return Letters.no_port_text(mode)
	var m := mode
	var sp := ""
	if rc == Lines.R_THEIR_PORT:
		sp = Letters.their_port_text(Letters.who(sim.players[to]), mode) + " "
		m = DT.M_FOOT
	elif rc != Lines.R_OK and rc != Lines.R_GIFT:
		return Letters.route_text(rc, mode)
	var col = sim.players[me].colony
	var r := -1
	if res != "" or n != 0:
		if not Commands.GIFTABLE.has(res):
			return sp + Letters.not_gift_text()
		if n < 0 or n > Letters.gift_cap(m):
			return (sp if m == DT.M_FOOT else "") + Letters.cap_text(m)
		if n > 0:
			r = Defs.res_index(res)
	if Letters.clean(text) == "" and r < 0:
		return sp + Letters.empty_text()
	if m == DT.M_PLANE and r >= 0 and not DT.is_light(r):
		return Letters.light_text()
	if r >= 0:
		var free := Letters.gift_free(col, r)
		if free < n:
			return sp + Letters.stock_text(res, n, free)
	var lt = letters_of(sim)
	if lt != null and lt.out_count(me) >= Letters.MAX_OUT:
		return sp + Letters.couriers_text()
	if colonists(col) <= 1:
		return sp + Letters.colonists_text()
	if not Letters.can_pick(col):
		return sp + Letters.no_free_text()
	if m == DT.M_PLANE:
		var need := Letters.fuel_for(m, pts)
		var have := Letters.fuel_have(col)
		if have < need:
			return Letters.fuel_text(need, have)
	return ""

## "The barge reaches Sam in about 3 min." from Transport.letter_ticks (ticks at TPS).
static func vessel_travel_text(mode: int, who: String, ticks: int) -> String:
	return "The %s reaches %s in %s." % [Letters.mode_word(mode), who, travel_text(float(ticks) / TPS)]

## C3: a letter has a gift when it names a GIFTABLE resource and n > 0. With a gift the text may be empty.
static func has_gift(res: String, n: int) -> bool:
	return res != "" and (res in Commands.GIFTABLE) and n > 0

## A delivered / sent letter with no text (a gift on its own): the card and the toast say who it is from / for.
static func gift_only(l: Dictionary) -> bool:
	return String(l.get("text", "")).strip_edges() == ""

## What a letter card shows as its text: the letter, or "A gift from Mia" (inbox) / "A gift to Mia" (sent) for a
## gift on its own.
static func card_text(l: Dictionary, sent_view: bool, who: String) -> String:
	if not gift_only(l):
		# a deal's letter is written by the game: one of a good reads "1 log". A player's own words stay as typed.
		var text := String(l.get("text", ""))
		return Defs.one_words(text) if int(l.get("deal", 0)) != 0 else text
	return ("A gift to %s" if sent_view else "A gift from %s") % who

## The line shown while the write dialog's courier route Job runs (Send pressed), and its failure below. Lane simp-a
## (review item 7): "A colonist is walking your letter to Mia's colony: about 20 game hours." (`secs` < 0: no time).
static func finding_text(who: String, secs: float = -1.0) -> String:
	if secs < 0.0:
		return "A colonist is walking your letter to %s's colony." % who
	return "A colonist is walking your letter to %s's colony: %s." % [who, travel_text(secs)]

## The red why when the road search fails; `why` is the Job's CourierRoute.R_* reason (R_NONE = the old wording).
static func no_route_text(who: String, why: int = 3) -> String:
	match why:
		1:   # CourierRoute.R_FAR
			return "%s is too far for a courier." % who
		2:   # CourierRoute.R_WATER
			return "Too much open water between you and %s. It needs a bridge or a boat." % who
	return "No land route to %s's colony." % who

## Straight-line (Chebyshev, x wraps) tiles between two colonies' homes.
static func home_dist(sim, a: int, b: int) -> int:
	if not player_ok(sim, a) or not player_ok(sim, b) or sim.players[a].colony == null or sim.players[b].colony == null:
		return 0
	var ha: Vector2i = sim.players[a].colony.home
	var hb: Vector2i = sim.players[b].colony.home
	return maxi(absi(Defs.wrap_dx(hb.x, ha.x)), absi(hb.y - ha.y))

## Estimated one-way travel in seconds: Chebyshev home distance x 1.2 x STEP_T ticks / 30.
static func travel_secs(dist: int) -> float:
	return float(dist) * WIND * float(Letters.STEP_T) / TPS

## Lane fs-int (item i): the real walk time of a foot route, the sim's own step costs (Letters.cum_of: straight 16,
## diagonal 23, onto water 40/57 ticks) over the route keys, so the promise is the road, not the straight line.
static func path_secs(keys: PackedInt32Array, wet: PackedByteArray = PackedByteArray()) -> float:
	var t := 0
	for i in range(1, keys.size()):
		var a := Defs.key_tile(keys[i - 1])
		var b := Defs.key_tile(keys[i])
		var diag := Defs.wrap_dx(b.x, a.x) != 0 and b.y != a.y
		if wet.size() > i and wet[i] == 1:
			t += Letters.STEP_WD if diag else Letters.STEP_W
		else:
			t += Letters.STEP_TD if diag else Letters.STEP_T
	return float(t) / TPS

## path_secs with the swim flags the sim reads for this route (CourierRoute.wet_of, the same terrain peek).
static func route_secs(world, keys: PackedInt32Array) -> float:
	if keys.size() < 2:
		return 0.0
	return path_secs(keys, CourierRoute.wet_of(world, keys) if world != null else PackedByteArray())

## The dialog's line before Send: the straight-line guess, said as one (the road is only known once sent).
static func foot_eta_text(who: String, secs: float) -> String:
	return "A colonist carries it to %s: %s (estimate)." % [who, travel_text(secs)]

## The toast when the road is found and the letter leaves: the real route time.
static func set_off_text(who: String, secs: float) -> String:
	return "A colonist set off with your letter to %s's colony: %s on the road." % [who, travel_text(secs)]

## The Sent card's state while a foot courier walks it out: the real road time of its path.
static func road_state_text(secs: float) -> String:
	return "On the way on foot, %s" % travel_text(secs)

## How long a trip takes, in the game's own time like every other span on a letter or a deal (qa-1223 row 20).
static func travel_text(secs: float) -> String:
	var ticks := int(secs * TPS)
	return "under a game hour" if ticks < HOUR_TICKS else "about " + Contract.game_span(ticks)

## "just now" / "4 game hours ago" / "2 days ago" from a sim tick: the game's clock, never real minutes beside "ends in
## 13 game hours" on the same card.
static func ago_text(now_tick: int, tick: int) -> String:
	var h := maxi(0, now_tick - tick) / HOUR_TICKS
	if h < 1:
		return "just now"
	return Contract.game_span((h if h < 24 else h / 24 * 24) * HOUR_TICKS) + " ago"

## The gift line of a letter ("" without one): inbox "+ 20 logs", sent "20 logs, Jake kept 18".
static func gift_text(l: Dictionary, sent_view: bool, to_name: String = "") -> String:
	var r := int(l.get("res", -1))
	var n := int(l.get("n", 0))
	if r < 0 or n <= 0:
		return ""
	var what := Contract.amount(n, r)
	if not sent_view:
		var got := int(l.get("got", -1))
		return "+ " + Contract.amount(got if got >= 0 else n, r)
	var st := String(l.get("state", ""))
	if st == "delivered":
		var got := int(l.get("got", -1))
		if got >= 0 and got < n:
			return "%s, %s kept %d (no room for the rest)" % [what, to_name, got]
		return "%s, %s kept them" % [what, to_name] if got == n else what
	if st == "lost":
		return "%s, lost on the road" % what
	return what

static func state_text(l: Dictionary) -> String:
	match String(l.get("state", "")):
		"road":
			return "On the way"
		"delivered":
			return "Delivered"
		"lost":
			return "Lost"
	return ""

## True while a text box has the keyboard (the L key, and every other letters key, must never fire then).
static func typing(vp: Viewport) -> bool:
	if vp == null:
		return false
	var f := vp.gui_get_focus_owner()
	return f is LineEdit or f is TextEdit

## Letters are a multiplayer feature: on only with a live session and a seat of my own (a server process: no).
static func mp_on(net, me: int) -> bool:
	return net != null and is_instance_valid(net) and me >= 0
