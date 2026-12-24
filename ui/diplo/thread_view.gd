extends RefCounted
## civs-b2: one thread of the Diplomacy desk: everything between me and one other player, newest at the bottom.
## Letters both ways, gifts, offers, counter-offers (under the offer they answer, the changed amounts struck through),
## the answers, and the pact changes the desk saw. `build` makes the cards (only when the records moved, the desk
## compares the versions); `live` brings the time left and the greyed buttons up to date twice a second.

const Commands = preload("res://sim/commands.gd")
const Deals = preload("res://sim/deals.gd")
const Rel = preload("res://sim/army/relations.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Words = preload("res://ui/diplo/deal_words.gd")
const WayFinder = preload("res://ui/diplo/way_finder.gd")

const MAX_SHOWN := 60         # newest entries drawn (the sim keeps far fewer deals; letters can be many)
const TEXT_ART := 312.0
const UNDER_ART := 12.0       # a counter-offer is set in this far

signal counter(id: int)       # "Counter-offer" pressed

var list: VBoxContainer       # the desk's scroll box
var finder                    # the desk's WayFinder
var send: Callable            # (cmd) -> void
var sim = null
var me := -1
var pid := -1
var roster := {}
var stop := ""                # the desk's reason why nothing can be agreed at all ("" = none): a banned player
var mode_of := {}             # deal id -> the way my goods go when I accept
var pending := {}             # deal id -> msec: an answer was sent, its buttons rest until the record moves
var builds := 0               # tests
var shown: Array = []         # tests: the entries drawn, top to bottom
var _live: Array = []         # open cards: {id, left, accept, counter, decline, back, why, note, trip}

# --- What the thread holds (pure) ------------------------------------------------------------------------------------

## [{kind "letter" | "deal" | "pact", tick, under, l | d | text}], oldest first. A counter-offer stands right under the
## offer it answers, and that whole talk stands where its last offer was made.
static func entries(s, me_: int, other: int, pacts: Array = []) -> Array:
	var groups: Array = []
	var dl = s.get("deals") if s != null else null
	var by_id := {}
	if dl != null:
		for d in dl.list_for(me_):
			if int(dl.theirs(d, me_).get("pid", -1)) == other:
				by_id[int(d.id)] = d
	var chains := {}
	var ids: Array = by_id.keys()
	ids.sort()
	for id in ids:
		var d: Dictionary = by_id[id]
		var root := int(id)
		while by_id.has(int(by_id[root].prev)) and int(by_id[root].prev) < root:
			root = int(by_id[root].prev)
		var g: Dictionary = chains.get(root, {"tick": 0, "ord": 0, "items": []})
		g.items.append({"kind": "deal", "tick": seen_tick(d, me_), "under": root != int(id), "d": d})
		g.tick = maxi(int(g.tick), seen_tick(d, me_))
		g.ord = int(d.letter)
		chains[root] = g
	groups.append_array(chains.values())
	var lt = LettersView.letters_of(s)
	if lt != null:
		for l in lt.inbox(me_):
			if int(l.from) == other and not by_id.has(int(l.get("deal", 0))):
				var t := int(l.get("at", l.sent))
				groups.append({"tick": t, "ord": int(l.id), "items": [{"kind": "letter", "tick": t, "under": false, "l": l}]})
		for l in lt.sent(me_):
			if int(l.to) == other and not by_id.has(int(l.get("deal", 0))):
				groups.append({"tick": int(l.sent), "ord": int(l.id), "items": [{"kind": "letter", "tick": int(l.sent), "under": false, "l": l}]})
	var rl = s.get("relations") if s != null and not pacts.is_empty() else null
	var off: int = int(s.tick) - int(rl.lead.tick) if rl != null and rl.lead != null else 0   # (pacts run on home's clock, letters on this planet's)
	for i in pacts.size():
		var p: Dictionary = pacts[i]
		if int(p.pid) == other:
			groups.append({"tick": int(p.tick) + off, "ord": (1 << 30) + i, "items": [{"kind": "pact", "tick": int(p.tick) + off, "under": false, "text": String(p.text)}]})
	groups.sort_custom(func(a, b): return int(a.tick) < int(b.tick) if int(a.tick) != int(b.tick) else int(a.ord) < int(b.ord))
	var out: Array = []
	for g in groups:
		out.append_array(g.items)
	return out

## When I saw the offer: made (mine), or brought to me (theirs).
static func seen_tick(d: Dictionary, me_: int) -> int:
	return int(d.made) if int(d.parties[0].pid) == me_ or int(d.at) < 0 else int(d.at)

## Letters from `other` I have not read (the desk marks them read when it shows the thread).
static func unread_from(s, me_: int, other: int) -> Array:
	var out: Array = []
	var lt = LettersView.letters_of(s)
	if lt != null:
		for l in lt.inbox(me_):
			if bool(l.read):
				break                 # inbox(): unread first
			if int(l.from) == other:
				out.append(int(l.id))
	return out

# --- Drawing ---------------------------------------------------------------------------------------------------------

## Is a button of the list held down right now (pressed, not let go yet)?
func held() -> bool:
	return EUI.held(list)

func build(p_sim, p_me: int, p_pid: int, p_roster: Dictionary, pacts: Array, p_stop: String) -> void:
	sim = p_sim
	me = p_me
	pid = p_pid
	roster = p_roster
	stop = p_stop
	builds += 1
	pending = {}
	_live = []
	EUI.clear(list)
	shown = entries(sim, me, pid, pacts)
	if shown.size() > MAX_SHOWN:
		var cut := shown.size() - MAX_SHOWN
		shown = shown.slice(cut)
		EUI.note(list, "%d older ones are not shown." % cut).name = "Older"
	for e in shown:
		match String(e.kind):
			"letter":
				_letter(e.l)
			"deal":
				_deal(e.d, bool(e.under))
			"pact":
				var h := EUI.hbox(list, 3)
				h.name = "Pact"
				Words.wrap(h, String(e.text), TEXT_ART - 60).add_theme_color_override(&"font_color", EUI.MUTED)
				EUI.spacer(h)
				EUI.note(h, LettersView.ago_text(int(sim.tick), int(e.tick)))
				GameTheme.set_min(EUI.hbox(h), Vector2(4, 0))      # clear of the scroll bar
	if shown.is_empty():
		var can := LettersView.has_colony(sim, me) and LettersView.has_colony(sim, pid)
		Words.wrap(list, "Nothing between you and %s yet.%s" % [_name(), " Write a letter or offer a deal." if can else ""], TEXT_ART).name = "Empty"
	live()

## What letter `id` is drawn as: its own card, or the card of the offer it brought (one that answers another stands in a
## box of its own, further in). null = it is not shown.
func card_of(id: int) -> Control:
	var card := list.get_node_or_null("Letter_%d" % id) as Control
	if card == null:
		var deal := int(LettersView.letters_of(sim).letter(id).get("deal", 0))
		if deal != 0:
			card = list.find_child("Deal_%d" % deal, true, false) as Control
	return card

func _name() -> String:
	return LettersView.name_of(sim, pid, roster)

func _letter(l: Dictionary) -> void:
	var mine := int(l.from) == me
	var card := EUI.card(list)
	card.get_parent().name = "Letter_%d" % int(l.id)
	var h := EUI.hbox(card, 3)
	h.add_child(PlayersPanel.swatch(LettersView.color_of(sim, int(l.from), roster)))
	EUI.label(h, "You wrote" if mine else _name() + " wrote").name = "Who"
	EUI.spacer(h)
	if mine:
		EUI.note(h, LettersView.state_text(l)).name = "State"
	EUI.note(h, LettersView.ago_text(int(sim.tick), int(l.sent) if mine else int(l.get("at", l.sent))))
	Words.wrap(card, LettersView.card_text(l, mine, _name()), TEXT_ART).name = "Text"
	var g := LettersView.gift_text(l, mine, _name())
	if g != "":
		var row := EUI.hbox(card, 3)
		Words.icon(row, int(l.res))
		var gl := EUI.label(row, g)
		gl.name = "Gift"
		gl.add_theme_color_override(&"font_color", EUI.MUTED if mine else EUI.GOOD)

func _deal(d: Dictionary, under: bool) -> void:
	var own := int(d.parties[0].pid) == me
	var id := int(d.id)
	var holder: Control = list
	if under:
		holder = MarginContainer.new()           # not a row: a phone's page would put the gap on a line of its own
		holder.mouse_filter = Control.MOUSE_FILTER_PASS
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GameTheme.set_indent(holder, int(UNDER_ART))
		list.add_child(holder)
	var card := EUI.card(holder)
	var pc := card.get_parent() as Control
	pc.name = "Deal_%d" % id
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var w := TEXT_ART - (UNDER_ART if under else 0.0)
	var h := EUI.hbox(card, 3)
	h.add_child(PlayersPanel.swatch(LettersView.color_of(sim, int(d.parties[0].pid), roster)))
	var made := "You made another offer" if own else _name() + " made another offer"
	if not under:
		made = "You offered a deal" if own else _name() + " offers you a deal"
	EUI.label(h, made).name = "Who"
	EUI.spacer(h)
	EUI.note(h, LettersView.ago_text(int(sim.tick), seen_tick(d, me)))
	var before := {}
	if int(d.prev) > 0 and sim.get("deals") != null:
		before = sim.deals.deal(int(d.prev))
	_side(card, "You give", Deals.mine(d, me), Deals.mine(before, me), "a copy of your map", "Give")
	_side(card, "You get", Deals.theirs(d, me), Deals.theirs(before, me), "a copy of their map", "Get")
	var st := Words.wrap(card, Deals.state_text(sim, d, me), w)
	st.name = "State"
	st.add_theme_color_override(&"font_color", _tone(d))
	for q in [Deals.mine(d, me), Deals.theirs(d, me)]:
		var t := road_text(q, int(q.pid) == me, _name())
		if t != "":
			EUI.note(card, t).name = "MyGoods" if int(q.pid) == me else "TheirGoods"
	if not Deals.is_open(d):
		return
	var c := {"id": id, "own": own}
	if String(d.state) == "waiting":
		c["left"] = EUI.note(card, "")
		c.left.name = "Left"
	if not own:
		c["note"] = Words.wrap(card, "", w)
		c.note.name = "AcceptNote"
		if int(Deals.mine(d, me).res) >= 0:
			var mh := EUI.hbox(card, 3)
			EUI.label(mh, "Send by")
			var mp := OptionButton.new()
			mp.name = "SendBy"
			mp.focus_mode = Control.FOCUS_NONE
			mp.clip_text = true
			mp.fit_to_longest_item = false
			GameTheme.set_font(mp, 1)
			GameTheme.set_min(mp, Vector2(70, 15))
			mh.add_child(mp)
			WayFinder.fill_modes(mp, sim, me, int(mode_of.get(id, 0)))
			mp.item_selected.connect(func(i): mode_of[id] = int(WayFinder.MODES[i]); finder.drop(); live())
			c["mode"] = mp
			c["trip"] = EUI.note(mh, "")
			c.trip.name = "Trip"
			c.trip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART      # as in the deal form: on one line it made the desk wider
			c.trip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b := EUI.hbox(card, 3)
	if own:
		c["back"] = _btn(b, "Take it back", "TakeBack", func(): _answer(id, Commands.deal_withdraw(int(sim.tick), id)))
	else:
		c["accept"] = _btn(b, "Accept", "Accept", func(): _accept(id))
		c["counter"] = _btn(b, "Counter-offer", "Counter", func(): counter.emit(id))
		c["decline"] = _btn(b, "Decline", "Decline", func(): _answer(id, Commands.deal_decline(int(sim.tick), id)))
	c["why"] = Words.wrap(card, "", w)
	c.why.name = "Why"
	c.why.visible = false
	_live.append(c)

func _btn(parent: Control, text: String, nm: String, f: Callable) -> Button:
	var b := EUI.button(parent, text)
	b.name = nm
	b.pressed.connect(f)
	return b

func _tone(d: Dictionary) -> Color:
	match String(d.state):
		"agreed", "done":
			return EUI.BAD if String(d.parties[0].goods) == "lost" or String(d.parties[1].goods) == "lost" else EUI.GOOD
		"declined", "lost", "void":
			return EUI.BAD
	return EUI.MUTED

## One line of an offer: "You give  (icon) 10 stone and a copy of your map". With the same side of the offer it answers
## (`old`), what changed is marked: the old words struck through, the new ones beside them in green.
func _side(card: Control, head: String, q: Dictionary, old: Dictionary, map_words: String, nm: String) -> void:
	var h := EUI.hbox(card, 3)
	h.name = nm
	EUI.cell(h, head, 46).add_theme_color_override(&"font_color", EUI.MUTED)
	var has := int(q.res) >= 0
	var had := not old.is_empty() and int(old.res) >= 0
	var changed: bool = not old.is_empty() and (int(old.res) != int(q.res) or int(old.n) != int(q.n))
	if changed:
		if had:
			if not has or int(old.res) != int(q.res):
				Words.icon(h, int(old.res))
			else:
				Words.icon(h, int(q.res))
			Words.struck(h, Words.goods(int(old.res), int(old.n)) if not has or int(old.res) != int(q.res) else str(int(old.n))).name = "Old"
		elif not bool(old.map):
			Words.struck(h, "nothing").name = "Old"
	if has:
		if not changed or not had or int(old.res) != int(q.res):
			Words.icon(h, int(q.res))
		var gl := EUI.label(h, Words.goods(int(q.res), int(q.n)))
		gl.name = "Goods"
		if changed:
			gl.add_theme_color_override(&"font_color", EUI.GOOD)
	var map_new: bool = not old.is_empty() and bool(q.map) and not bool(old.map)
	if bool(q.map):
		var ml := EUI.label(h, ("and " if has else "") + map_words)
		ml.name = "Map"
		if map_new:
			ml.add_theme_color_override(&"font_color", EUI.GOOD)
	elif not old.is_empty() and bool(old.map):
		Words.struck(h, map_words).name = "OldMap"
	if not has and not bool(q.map):
		var n := EUI.label(h, "nothing")
		n.name = "Goods"
		if changed or (not old.is_empty() and bool(old.map)):
			n.add_theme_color_override(&"font_color", EUI.GOOD)

## Where one side's goods are after a yes ("" = no goods, or not agreed).
static func road_text(q: Dictionary, own: bool, who: String) -> String:
	if int(q.res) < 0:
		return ""
	var what := ("Your " if own else "The ") + Words.goods(int(q.res), int(q.n)) + ("" if own else " from " + who)
	match String(q.goods):
		"road":
			return what + ": on the road."
		"lost":
			return what + ": lost on the road."
		"here":
			var got := int(q.got)
			if got >= 0 and got < int(q.n):
				var whose := "their" if own else "your"
				if got == 0:
					return what + ": arrived, but %s store was full." % whose
				return what + ": arrived, but only %d fitted in %s store." % [got, whose]
			return what + ": arrived."
	return ""

## What leaves my store the moment I accept.
static func accept_text(s, me_: int, d: Dictionary, who: String) -> String:
	var q := Deals.mine(d, me_)
	var out: Array = []
	if int(q.res) >= 0:
		out.append("If you accept, %s leave your store right now (you have %d)." % [Words.goods(int(q.res), int(q.n)), Words.have(s, me_, int(q.res))])
	if bool(q.map):
		out.append(("%s gets a copy of your map right now." if not out.is_empty() else "If you accept, %s gets a copy of your map right now.") % who)
	return " ".join(out) if not out.is_empty() else "If you accept, nothing leaves your store."

# --- Kept up to date ---------------------------------------------------------------------------------------------------

## The accept command for deal `d` with the way found so far, and that way ({} = nothing of mine travels).
func accept_cmd(d: Dictionary) -> Array:
	var id := int(d.id)
	if int(Deals.mine(d, me).res) < 0:
		return [Commands.deal_accept(int(sim.tick), id), {}]
	var mode := int(mode_of.get(id, 0))
	var way: Dictionary = finder.ask(sim, me, pid, mode)
	return [Commands.deal_accept(int(sim.tick), id, String(way.route), mode, way.pts), way]

func live() -> void:
	if sim == null or _live.is_empty():
		return
	var dl = Words.engine(sim)
	for c in _live:
		var id := int(c.id)
		var d: Dictionary = dl.deal(id)
		if d.is_empty():
			continue
		var rest: bool = pending.has(id) and Time.get_ticks_msec() - int(pending[id]) < 2000
		if c.has("left"):
			c.left.text = "The offer waits until %s is back." % _name() if bool(c.own) and Deals.rests(d) \
				else "The offer ends in %s." % Contract.game_span(dl.left(d, int(sim.tick)))
		if bool(c.own):
			var no: String = dl.answer_refusal(sim, me, Commands.deal_withdraw(int(sim.tick), id))
			c.back.disabled = rest or no != ""
			_why(c, no, false)
			continue
		c.note.text = accept_text(sim, me, d, _name())
		var ac := accept_cmd(d)
		var why: Array = [stop, false]
		if stop == "":
			why = [dl.answer_refusal(sim, me, ac[0]), false]
			if not (ac[1] as Dictionary).is_empty():
				if finder.stale(ac[1], why[0], Words.sim_name(sim, pid)):
					ac = accept_cmd(d)
				why = WayFinder.words(ac[1], why[0], Words.sim_name(sim, pid))
				var t := WayFinder.trip_text(ac[1])
				if String(ac[1].no_port) != "":
					t = String(ac[1].no_port) + " " + t
				c.trip.text = t
		c.accept.disabled = rest or why[0] != ""
		var cno := counter_stop(id)
		c.counter.disabled = rest or cno != ""
		c.decline.disabled = rest or dl.answer_refusal(sim, me, Commands.deal_decline(int(sim.tick), id)) != ""
		if cno != "" and cno != why[0]:
			why = [(String(why[0]) + " " if why[0] != "" else "") + "No counter-offer now: " + cno, false]
		_why(c, String(why[0]), bool(why[1]))

## Why a counter-offer to deal `id` can't be started now ("" = the form opens). Asked with a map and no road, like
## the desk's offer_stop: what the sim says about the road is left to the form.
func counter_stop(id: int) -> String:
	if stop != "":
		return stop
	var no: String = Words.engine(sim).answer_refusal(sim, me, Commands.deal_counter(int(sim.tick), id, "", 0, "", 0, 1, 0, "", 0, []))
	return "" if WayFinder.is_foot_road(no, Words.sim_name(sim, pid)) else no

func _why(c: Dictionary, text: String, waiting: bool) -> void:
	c.why.text = text
	c.why.visible = text != ""
	c.why.add_theme_color_override(&"font_color", EUI.MUTED if waiting else EUI.BAD)

## Accept: asked once more at the press, then sent.
func _accept(id: int) -> void:
	var dl = Words.engine(sim)
	var d: Dictionary = dl.deal(id)
	if d.is_empty() or stop != "":
		return
	var cmd: Dictionary = accept_cmd(d)[0]
	if dl.answer_refusal(sim, me, cmd) != "":      # the store or the road changed since the last look
		live()
		return
	_answer(id, cmd)

func _answer(id: int, cmd: Dictionary) -> void:
	pending[id] = Time.get_ticks_msec()
	send.call(cmd)
	live()
