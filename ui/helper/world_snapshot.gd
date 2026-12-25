extends RefCounted
## Lane helper-world: the "world" text the "?" helper sends with each question (server/helper/API.md: optional,
## at most HelperClient.WORLD_MAX = 6000 characters), so the helper can see what really happened in the player's game.
##
## Built ONLY when the player presses Ask (helper_panel.ask): no per-frame or per-tick work. Strictly READ-ONLY on sim
## state: it calls only readers (colony getters, UiApi, ColonyHud's static text helpers) and never writes, so the
## state hash and saves are untouched (tests/test_world_snapshot.gd checks the hash before and after).
##
## MP privacy (PvP is on for the friends server): it covers MY colony only (main.me / main.my_colony()). Another
## player's stock, buildings, army counts, research, laws, taxes and trade deals are never read; letters only through
## Letters.visible_to(me) (to or from me; never what they say: mail()); their
## buildings / fires appear only where my explored map shows them (MeView.sees_built) and their walking things only
## inside my live vision (MeView.sees_live), as the renderer's fog draws them. Typed names are cut to NAME_MAX.
##
## Sections (highest priority first): header, my colony, my letters, recent events, right now on screen. Each section is one
## function in sections() that returns a block {"lines", "prio", "front"}: over the cap, blocks with the highest
## prio lose lines first (from the front = oldest events first, else from the end). prio 0 is never cut (header).
## A later section (army) is one more function in sections().
##
## Use: WorldSnapshot.new().build(main) -> String ("" when it can't be built). Tests call build_ctx(ctx) with a
## hand-made context (see context()).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # lane panel-1222: crew_max, a building's places at its level
const ShutIn = preload("res://sim/shut_in.gd")   # lane closed-off: the same answer as the building's card
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const CitHost = preload("res://sim/citizens/host_colony.gd")
const CitWhy = preload("res://ui/cit_why.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const Sun = preload("res://sim/sun.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const WeatherChip = preload("res://ui/weather_chip.gd")
const Charter = preload("res://sim/charter.gd")
const ArmyDefs = preload("res://sim/army/army_defs.gd")
const Letters = preload("res://sim/letters.gd")

const MAX := 6000            # == HelperClient.WORLD_MAX (API.md)
const EVENT_CHARS := 200     # one stored message, at most
const NAME_MAX := 40         # player-typed strings (colony / player / unit names)
const LINE_MAX := 220        # any one line (a long building_lines row, a toast)
const EVENTS_MAX := 40       # the ring buffer's size
const PROBLEMS_MAX := 30     # building problem rows
const SCAN_MAX := 600        # buildings checked with building_status (gatherers cost ~0.5 ms each)
const FAMILIES_MAX := 6      # families with their latest "why"
const COLONISTS_MAX := 8     # selected colonists listed
const LETTERS_MAX := 5       # my latest letters listed (lane letters-net)
const OPENINGS_MAX := 6       # open posts listed (lane v021-J5)
const NOTABLE_MAX := 20      # rows per notable kind on screen

## The client-side history of MY messages (the game keeps none: main._update_hud toasts the newest and clears
## sim.events every frame). Fed from that same spot, only when there are events. Fixed-size ring: O(1) append.
## Never in sim state (not saved, not hashed). A different sim (new game / load) starts it over.
class Events:
	extends RefCounted
	var buf: Array = []      # [day, day_time, msg] per slot
	var head := 0            # next slot to write
	var n := 0
	var sim_id := 0

	func _init() -> void:
		buf.resize(EVENTS_MAX)

	func clear() -> void:
		buf.fill(null)
		head = 0
		n = 0

	func push(day: int, t: int, msg: String) -> void:
		buf[head] = [day, t, msg]
		head = (head + 1) % EVENTS_MAX
		n = mini(n + 1, EVENTS_MAX)

	## Takes MY entries of sim.events (oldest first; MeView.event_is_mine) with the current day and time. Read-only.
	## `far` = another planet's Sim: its entries then, with `from` (its name) in front, at the clock of the one on screen.
	func feed(sim, me: int, far = null, from := "") -> void:
		if sim == null:
			return
		var sid: int = sim.get_instance_id()
		if sid != sim_id:
			clear()
			sim_id = sid
		var day := int(sim.day)
		var lt := int(sim.day_time)
		if sim.sun_on:                     # the clock my HUD shows now: local time where my hero stands
			var hx: int = (sim.hero_tile() if me == 0 else sim.hero_tile_for(me)).x
			day = Sun.local_day(day, lt, hx)
			lt = sim.local_time_at(hx)
		var src = far if far != null else sim
		for i in src.events.size():
			if MeView.event_is_mine(src, i, me):
				# One line each, capped: messages can carry player-typed names. A civ I have not met keeps no name.
				push(day, lt,
						(from + Contract.hide_unmet(src, String(src.events[i]))).replace("\n", " ").replace("\r", " ").replace("\t", " ").substr(0, EVENT_CHARS))

	## Oldest first.
	func items() -> Array:
		var out: Array = []
		for k in n:
			out.append(buf[(head - n + k + EVENTS_MAX) % EVENTS_MAX])
		return out

# --- Entry points ----------------------------------------------------------------------------------------------------

## The snapshot for `main` (game/main.gd), or "" when there's no world (title screen, tests without main).
func build(main, events = null) -> String:
	var ctx := context(main, events)
	if ctx.is_empty():
		return ""
	return build_ctx(ctx)

## Everything the sections read, pulled off main once. Tests make this by hand; every key but sim is optional.
## {sim, me, mode, version, events (Events), cam (Vector2i), half (Vector2i, tiles), zoom,
##  selected_id, selected (Array of agent ids), hover (Vector2i or null), toast, toast_on}
static func context(main, events = null) -> Dictionary:
	if main == null or not is_instance_valid(main):
		return {}
	var sim = main.get("sim")
	if sim == null:
		return {}
	var me := int(main.get("me")) if main.get("me") != null else 0
	var net = main.get("net")
	var mode := "solo"
	if net != null:
		mode = net_mode(net)
		if net is Object and Contract.session() == net:
			me = Contract.me_pid()     # MY pid from the bound session (a server's admin client plays colony 0)
	var ctx := {"sim": sim, "me": me, "mode": mode, "events": events}
	var vp = main.get_viewport() if main.has_method("get_viewport") else null
	var cam = main.get("camera")
	if vp != null and cam != null and main.has_method("screen_to_tile"):
		var size: Vector2 = vp.get_visible_rect().size
		var z := float(main.get("zoom"))
		ctx["zoom"] = z
		ctx["cam"] = main.screen_to_tile(size * 0.5)
		var tiles := size / maxf(0.01, z) / float(Defs.TILE_PX)
		ctx["half"] = Vector2i(ceili(tiles.x * 0.5), ceili(tiles.y * 0.5))
		if main.has_method("_mouse_pos"):
			ctx["hover"] = main.screen_to_tile(main._mouse_pos())
	ctx["selected_id"] = int(main.get("selected_id")) if main.get("selected_id") != null else 0
	var sel = main.get("selection")
	if sel != null and sel.get("selected") is Dictionary:
		ctx["selected"] = (sel.selected as Dictionary).keys()
	var hud = main.get("hud")
	if hud != null and hud.get("_toast") != null:
		ctx["toast"] = String(hud.get("_toast"))
		var tb = hud.get("toast_box")
		ctx["toast_on"] = tb != null and bool(tb.visible)
	return ctx

## The "Mode:" words for main's net (a session node, or a Dictionary in tests): host / client, and when the world
## runs as a server (session.server_mode()) say so, plus admin (session.is_admin()) for the client that runs it.
static func net_mode(net) -> String:
	var client := String(net.get("role")) == "client"
	var server: bool = net is Object and net.has_method("server_mode") and bool(net.server_mode())
	if not server:
		return "multiplayer client" if client else "multiplayer host"
	if not client:
		return "multiplayer server (plays no colony)"
	var admin: bool = net.has_method("is_admin") and bool(net.is_admin())
	return "multiplayer client of a server, admin (may kick, ban, move and link PCs)" if admin \
		else "multiplayer client of a server"

## The text for a context: every section, then the cap (MAX), then ASCII. Never longer than MAX; the header stays.
func build_ctx(ctx: Dictionary) -> String:
	if ctx.get("sim") == null:
		return ""
	var blocks: Array = []
	for f: Callable in sections():
		var b = f.call(ctx)
		if b is Dictionary and not (b.get("lines", []) as Array).is_empty():
			blocks.append(b)
	return fit(blocks)

## The sections, highest priority first (stage 5's army section goes here when it comes).
func sections() -> Array:
	return [header, colony, mail, recent_events, on_screen]

# --- Sections ----------------------------------------------------------------------------------------------------------

func header(ctx: Dictionary) -> Dictionary:
	var sim = ctx.sim
	var me := int(ctx.get("me", 0))
	var c = _my_colony(sim, me)
	var lines: Array = ["== Game (read-only facts from the player's game) =="]
	lines.append("Version %s. Mode: %s%s." % [String(ProjectSettings.get_setting("application/config/version", "?")),
		String(ctx.get("mode", "solo")), (", %d players" % sim.players.size()) if MeView.is_mp(sim) else ""])
	var at: Vector2i = sim.hero_tile() if me == 0 else sim.hero_tile_for(me)   # lane sun-l6: the clock, night and weather where the player stands
	var night: bool = sim.is_night_at(at.x) if sim.sun_on else sim.is_night()
	var sky := ", storm" if int(sim.get("storm_t")) > 0 else ""
	if sim.weather_on:
		sky = _sky(sim, at)
	lines.append("%s (%s)%s. %s. Difficulty %s." % [SurvivalHud.clock_at(sim, at.x) + (" local time" if sim.sun_on else ""),
		"night" if night else "day", sky,
		"PAUSED" if sim.paused else "Speed %dx" % int(sim.speed),
		_pick(Defs.DIFFICULTY_NAMES, int(sim.difficulty))])
	lines.append("Stage %d (inferred)%s." % [_stage(c), ", citizens (self-running families) on" if UiApi.on(sim) and Contract.me(sim) == me else ""])
	if MeView.is_mp(sim):
		lines.append("I am %s." % _q(MeView.label(sim, me)))
	return {"lines": lines, "prio": 0}

## ", light rain here" / ", clear, Storm in 40 s, from the west" where the player stands (weather_on worlds): the chip's words.
static func _sky(sim, at: Vector2i) -> String:
	var b := Weather.cell_at(sim, at.x, at.y)
	var out := ", clear"
	if (b & 7) != Weather.CLEAR:
		out = ", %s %s here" % [WeatherChip.LEVEL_NAMES[(b >> 3) & 3], WD.KIND_NAMES[b & 7]]
	var st := WeatherChip.look(sim, at.x, at.y)
	if int(st.mode) == WeatherChip.COMING:
		out += ", " + WeatherChip.line(st, int(sim.speed))
	return out

func colony(ctx: Dictionary) -> Dictionary:
	var sim = ctx.sim
	var me := int(ctx.get("me", 0))
	var c = _my_colony(sim, me)
	var lines: Array = ["== My colony =="]
	if c == null:
		lines.append(Contract.NO_COLONY + ".")
		return {"lines": lines, "prio": 1}
	var cit_mine: bool = UiApi.on(sim) and Contract.me(sim) == me   # UiApi reads Contract's pid: only when it's mine
	# Hero
	var hp := MeView.hero_hp(sim, me)
	var ht := MeView.hero_tile(sim, me)
	var hline := "My hero at tile %d,%d, hp %d/%d" % [ht.x, ht.y, hp, Defs.HERO_HP]
	if MeView.hero_down(sim, me) > 0:
		hline += ", KNOCKED OUT (back in %d s)" % ceili(float(MeView.hero_down(sim, me)) / Defs.TICK_RATE)
	if MeView.hero_cold(sim, me) > 0:
		hline += ", cold %d s" % MeView.hero_cold(sim, me)
	lines.append(hline + ".")
	# Population
	var down := 0
	var cold := 0
	var hurt := 0
	var working := 0
	for a in c.agents:
		if bool(a.get("down", false)):
			down += 1
		if int(a.get("cold", 0)) > 0:
			cold += 1
		if int(a.get("hp", Defs.COLONIST_HP)) < Defs.COLONIST_HP:
			hurt += 1
		if int(a.get("b", 0)) != 0:
			working += 1
	# simp-b 5a: "People N", the top bar's word and number (ui/econ/econ_ui.gd people_count: every citizen with jobs on)
	var people_n: int = UiApi.people_parts(sim)[0] if cit_mine and UiApi.jobs_on(sim) else int(c.population())
	lines.append("People %d (working %d, idle %d, down %d, cold %d, hurt %d). Beds %d. Hunger %d missed meals, work speed %d%%." % [
		people_n, working, c.idle_count(), down, cold, hurt, c.housing_capacity(), int(c.hunger), c.productivity()])
	# Stock
	var st: Array = []
	for r in mini(Defs.RES_IDS.size(), c.stock.size()):
		if int(c.stock[r]) != 0:
			st.append("%s %d" % [Defs.RES_IDS[r], int(c.stock[r])])
	lines.append("Stock (%d/%d): %s." % [c.stock_total(), c.capacity(), ", ".join(st) if not st.is_empty() else "empty"])
	# Buildings by type
	var kinds := {}
	var sites := {}
	for b in c.buildings:
		var k := String(b.kind)
		if bool(b.done):
			kinds[k] = int(kinds.get(k, 0)) + 1
		else:
			sites[k] = int(sites.get(k, 0)) + 1
	var bl: Array = []
	for k in kinds:
		bl.append("%s x%d" % [_bname(k), int(kinds[k])])
	lines.append("Buildings: %s." % (", ".join(bl) if not bl.is_empty() else "none"))
	if not sites.is_empty():
		var sl: Array = []
		for k in sites:
			sl.append("%s x%d" % [_bname(k), int(sites[k])])
		lines.append("Unfinished sites: %s." % ", ".join(sl))
	# Buildings with a problem
	var probs: Array = []
	var scanned := 0
	for b in c.buildings:
		if probs.size() >= PROBLEMS_MAX:
			break
		var p := _problems(c, b, scanned < SCAN_MAX)
		scanned += 1
		if p != "":
			probs.append("- %s #%d at %d,%d: %s" % [Levels.name_of(b), int(b.id), int(b.x), int(b.y), p])
	if not probs.is_empty():
		lines.append("Buildings with a problem:")
		lines.append_array(probs)
	# Research
	var tech = c.get("tech")
	if tech != null:
		var cur := String(tech.current)
		var rl := "Research: %s" % ("none set" if cur == "" else "%s %d/%d" % [tech.name_of(cur), tech.progress(cur), tech.cost(cur)])
		lines.append(rl + ", queue %d, done %d." % [(tech.queue as Array).size(), (tech.done as Dictionary).size()])
	# Citizens: approval, families, laws
	if cit_mine:
		var ids: PackedInt32Array = UiApi.family_ids(sim)
		lines.append("Families %d, people %d, approval %d." % [ids.size(), UiApi.people(sim), UiApi.approval(sim)])
		var shown := 0
		for i in range(ids.size() - 1, -1, -1):
			if shown >= FAMILIES_MAX:
				break
			var card: Dictionary = UiApi.family(sim, ids[i])
			if card.is_empty():
				continue
			var why := CitWhy.latest(card.get("reasons", []), card)
			lines.append("- family #%d (%d people): approval %s%s%s" % [ids[i], int(card.get("size", 0)),
				str(card.get("approval", "?")),", home " + String(card.home_kind) if String(card.get("home_kind", "")) != "" else ", no home",
				(". Why: " + why) if why != "" else ""])
			shown += 1
		var laws: Dictionary = UiApi.laws(sim)
		if not laws.is_empty():
			var ll: Array = []
			for k in laws:
				ll.append("%s=%s" % [k, str(laws[k])])
			lines.append("Laws: %s." % ", ".join(ll))
		var sh: Array = UiApi.shortage(sim)
		if not sh.is_empty():
			var sl2: Array = []
			for row in sh:
				sl2.append("%s (wanted %d, offered %d)" % [_pick(Defs.RES_IDS, int(row[0])), int(row[1]), int(row[2])])
			lines.append("Market shortages: %s." % ", ".join(sl2))
		if UiApi.jobs_on(sim):   # v0.2.1 wage jobs: nothing here with the setting off (that snapshot stays as it was)
			lines.append_array(jobs_lines(sim))
	# Charter and taxes
	if Charter.chartered(c):
		var gov = c.econ.get("gov") if c.econ != null else null
		if gov != null and gov.tax.size() > 0:
			var tl: Array = []
			var names := ["income", "profit", "sales", "land"]
			for i in gov.tax.size():
				tl.append("%s %.1f%%" % [_pick(names, i), float(gov.tax[i]) / 100.0])
			lines.append("Town charter signed. Taxes: %s." % ", ".join(tl))
		else:
			lines.append("Town charter signed.")
	# Alerts the HUD shows
	lines.append("HUD: %s" % ColonyHud.status_text(c).strip_edges().replace(",\n", ", ").replace("\n", "   ").replace("   ", ", "))   # one line (the top bar's text has a newline)
	if String(ctx.get("toast", "")) != "":
		lines.append("Last message on screen%s: %s" % [" (showing now)" if bool(ctx.get("toast_on", false)) else "",
			String(ctx.toast)])
	if MeView.is_mp(sim) and bool(MeView.player(sim, me).get("defeated")):
		lines.append("My colony is DEFEATED.")
	elif not MeView.is_mp(sim) and bool(sim.game_over):
		lines.append("GAME OVER.")
	return {"lines": lines, "prio": 1}

## My letters (lane letters-net, net/MP_CONTRACT.md "Letters and couriers"). The ONLY read is
## sim.letters.visible_to(me) (letters to or from me) plus out_count(me) (my own couriers), so a letter between two
## other players never reaches the summary. Counts, then the latest LETTERS_MAX: who, which way, state, any gift;
## never the text (the privacy line in helper_panel.gd says so).
func mail(ctx: Dictionary) -> Dictionary:
	var sim = ctx.sim
	var lines: Array = []
	var lt = sim.get("letters")
	if lt == null:
		return {"lines": lines, "prio": 3}
	var me := int(ctx.get("me", 0))
	var mine: Array = lt.visible_to(me)
	if mine.is_empty() and int(lt.out_count(me)) == 0:
		return {"lines": lines, "prio": 3}
	var unread := 0
	for l in mine:
		if int(l.to) == me and String(l.state) == "delivered" and not bool(l.read):
			unread += 1
	lines.append("== My letters (sent by courier; the text is not included) ==")
	lines.append("%d letters, %d unread, %d of %d couriers out." % [mine.size(), unread, int(lt.out_count(me)),
		Letters.MAX_OUT])
	for i in range(mine.size() - 1, maxi(-1, mine.size() - 1 - LETTERS_MAX), -1):
		var l: Dictionary = mine[i]
		var to_me := int(l.to) == me
		var who := _q(MeView.label(sim, int(l.from) if to_me else int(l.to)))
		var st := String(l.state)
		var what := "on the road" if st == "road" else ("lost on the way" if st == "lost" else "delivered")
		if to_me and st == "delivered" and not bool(l.read):
			what += ", unread"
		var gift := ""
		if int(l.n) > 0 and int(l.res) >= 0:
			gift = ", gift %d %s" % [int(l.n), _pick(Defs.RES_NAMES, int(l.res))]
			if st == "delivered" and int(l.got) >= 0 and int(l.got) < int(l.n):
				gift += " (%d fit)" % int(l.got)
		lines.append(_line("%s %s: %s%s." % ["From" if to_me else "To", who, what, gift]))
	return {"lines": lines, "prio": 3}

func recent_events(ctx: Dictionary) -> Dictionary:
	var ev = ctx.get("events")
	var lines: Array = []
	if ev == null:
		return {"lines": lines, "prio": 4, "front": true}
	for e in ev.items():
		if e is Array and e.size() >= 3:
			lines.append("%s: %s" % [SurvivalHud.clock_text(int(e[0]), int(e[1])), String(e[2])])
	if not lines.is_empty():
		lines.push_front("== Recent messages (oldest first) ==")
	return {"lines": lines, "prio": 4, "front": true, "keep_first": true}

## Camera, selection and the hovered tile (prio 2), then the notable things in view (prio 3, cut before it).
func on_screen(ctx: Dictionary) -> Dictionary:
	var sim = ctx.sim
	var me := int(ctx.get("me", 0))
	var c = _my_colony(sim, me)
	var ex = MeView.explore(sim, me)
	var mp := MeView.is_mp(sim)
	var lines: Array = ["== Right now on screen =="]
	var cam = ctx.get("cam")
	var half: Vector2i = ctx.get("half", Vector2i(20, 12))
	if cam is Vector2i:
		lines.append("Camera centre tile %d,%d, zoom %.2fx, about %dx%d tiles in view." % [cam.x, cam.y,
			float(ctx.get("zoom", 1.0)), half.x * 2, half.y * 2])
	# Selected building (mine only: main.selected_id is one of my buildings)
	var sid := int(ctx.get("selected_id", 0))
	var sb = c.building(sid) if c != null and sid != 0 else null
	if sb != null:
		var d: Dictionary = Defs.bdef(String(sb.kind))
		var head := "Selected building: %s #%d at %d,%d" % [Levels.name_of(sb), int(sb.id), int(sb.x), int(sb.y)]
		if not bool(sb.done):
			head += ", under construction %d%%" % int(100.0 * int(sb.progress) / maxi(1, int(d.get("build", 0)) * 100))
		else:
			head += ", workers %d/%d" % [int(sb.workers), Levels.crew_max(sb)]
		var stx := _status(c, sb)
		if stx != "":
			head += ", status: " + stx
		lines.append(head + ".")
		var io := _goods(sb.get("inp"), "inputs") + _goods(sb.get("out"), "output")
		if io != "":
			lines.append(" " + io)
		if Contract.me(sim) == me:   # ColonyHud reads Contract's colony
			for l in ColonyHud.building_lines(sim, sb):
				if l != ColonyHud.ROCK_FAR or ShutIn.status(c, sb) != "shut in":   # (as on its card: ColonyHud.shut_why)
					lines.append(" " + String(l))
	# Selected colonists
	var sel: Array = ctx.get("selected", [])
	if c != null and not sel.is_empty():
		lines.append("Selected colonists: %d." % sel.size())
		var cit_mine: bool = UiApi.on(sim) and Contract.me(sim) == me
		var shown := 0
		for a in c.agents:
			if shown >= COLONISTS_MAX:
				break
			if not sel.has(int(a.id)):
				continue
			shown += 1
			var t: Dictionary = a.get("task", {})
			var wb = c.building(int(a.get("b", 0))) if int(a.get("b", 0)) != 0 else null
			var l := "- colonist #%d at %d,%d: task %s, job %s, hp %d" % [int(a.id), int(a.x) / Defs.SUB, int(a.y) / Defs.SUB,
				String(t.get("k", "none")), Levels.name_of(wb) if wb != null else "none", int(a.get("hp", 0))]
			if bool(a.get("down", false)):
				l += ", DOWN"
			if int(a.get("cold", 0)) > 0:
				l += ", cold"
			if cit_mine:
				var w := UiApi.where_text(UiApi.where(sim, a))
				if w != "":
					l += ". " + w
			lines.append(l + ".")
	# Hovered tile
	var hv = ctx.get("hover")
	if hv is Vector2i and hv.y >= 0 and hv.y < Defs.WORLD_H:
		if MeView.sees_built(ex, hv.x, hv.y):
			var on := _thing_at(sim, me, c, hv)
			lines.append("Mouse over tile %d,%d: %s%s." % [hv.x, hv.y, _pick(Defs.TERRAIN_NAMES, int(sim.world.tile(hv.x, hv.y))),
				(", " + on) if on != "" else ""])
		else:
			lines.append("Mouse over tile %d,%d: unexplored." % [hv.x, hv.y])
	# Notable things in view (prio 3: cut before the rest of this section)
	var notable: Array = []
	if cam is Vector2i:
		notable = _notable(sim, me, c, ex, mp, cam, half)
	return {"lines": lines, "prio": 2, "tail": notable, "tail_prio": 3}

# --- Notable things in view ------------------------------------------------------------------------------------------

func _notable(sim, me: int, c, ex, mp: bool, cam: Vector2i, half: Vector2i) -> Array:
	var out: Array = []
	# Creatures (world creatures: in MP only inside my live vision, as the fog draws them)
	var grazers := 0
	var st: Array = []
	if sim.get("creatures") != null:
		for cr in sim.creatures.list:
			var tx := int(cr.x) / Defs.SUB
			var ty := int(cr.y) / Defs.SUB
			if not _in_view(tx, ty, cam, half) or (mp and not MeView.sees_live(ex, tx, ty)):
				continue
			if int(cr.k) == Defs.Creature.STALKER:
				if st.size() < NOTABLE_MAX:
					st.append("%d,%d hp %d" % [tx, ty, int(cr.get("hp", 0))])
			else:
				grazers += 1
	if not st.is_empty():
		out.append("Night stalkers in view: %s." % "; ".join(st))
	if grazers > 0:
		out.append("Grazers in view: %d." % grazers)
	# Army rows: my units counted, hostile ones listed; another player's only inside my live vision
	var army = sim.get("army")
	if army != null and int(army.get("live")) > 0:
		var mine_f := ArmyDefs.player_faction(me)
		var my_n := 0
		var foes: Array = []
		for u in int(army.n):
			if not army.is_live(u):
				continue
			var tx := int(army.x[u]) / Defs.SUB
			var ty := int(army.y[u]) / Defs.SUB
			if not _in_view(tx, ty, cam, half):
				continue
			var f := int(army.faction[u])
			if f == mine_f:
				my_n += 1
				continue
			var owner := ArmyDefs.faction_pid(f)
			if mp and not MeView.sees_live(ex, tx, ty):
				continue   # in MP only what my live vision shows (rival players' units included)
			if foes.size() < NOTABLE_MAX:
				var who: String = "civ"
				if owner >= 0:
					who = "player " + _q(MeView.label(sim, owner))
				elif f < 3:
					who = _pick(["mine", "bandit", "beast"], f)
				foes.append("%s %s at %d,%d%s" % [who, _unit_name(int(army.kind[u])), tx, ty,
					" (hostile)" if ArmyDefs.hostile(mine_f, f) else ""])
		if my_n > 0:
			out.append("My army units in view: %d." % my_n)
		if not foes.is_empty():
			out.append("Other units in view: %s." % "; ".join(foes))
	# Burning buildings: mine, then rivals' where my map shows them
	var fires: Array = []
	if c != null:
		for b in c.buildings:
			if int(b.get("fire", 0)) > 0 and _in_view(int(b.x), int(b.y), cam, half) and fires.size() < NOTABLE_MAX:
				fires.append("my %s #%d at %d,%d" % [Levels.name_of(b), int(b.id), int(b.x), int(b.y)])
	if mp:
		var rivals := {}
		for pid in sim.players.size():
			if pid == me:
				continue
			var oc = MeView.colony(sim, pid)
			if oc == null:
				continue
			for b in oc.buildings:
				var bx := int(b.x)
				var by := int(b.y)
				if not _in_view(bx, by, cam, half) or not MeView.sees_built(ex, bx, by):
					continue
				var key := "%s's %s" % [_q(MeView.label(sim, pid)), Levels.name_of(b)]
				rivals[key] = int(rivals.get(key, 0)) + 1
				if int(b.get("fire", 0)) > 0 and fires.size() < NOTABLE_MAX:
					fires.append("%s at %d,%d" % [key, bx, by])
		if not rivals.is_empty():
			var rl: Array = []
			for k in rivals:
				if rl.size() < NOTABLE_MAX:
					rl.append("%s x%d" % [k, int(rivals[k])])
			out.append("Other players' buildings in view: %s." % ", ".join(rl))
	if not fires.is_empty():
		out.insert(0, "ON FIRE in view: %s." % "; ".join(fires))
	return out

# --- The cap ------------------------------------------------------------------------------------------------------------

## Joins the blocks under MAX: blocks with the higher prio lose lines first (events from the front = oldest first,
## the rest from the end); prio 0 is never cut. Then ASCII-folded, and a last hard cut that can only reach the end.
## Lane v021-J5: the wage-jobs lines of the colony block (empty with jobs off): who works / studies / looks for work,
## the job mix, going wages, credentials, houses on the market, open posts and the posts nobody in town can take.
## Read-only: UiApi's jobs reads plus the jobs / skills state's own read functions.
static func jobs_lines(sim) -> Array:
	var out: Array = []
	if not UiApi.jobs_on(sim):
		return out
	var col = UiApi.my_colony(sim)
	var cit = UiApi.cit(sim)
	var j = cit.jobs
	var pp: PackedInt32Array = UiApi.people_parts(sim)
	out.append("Jobs: people %d = working %d, at school %d, looking for work %d, home/kids/hurt %d." % [pp[0], pp[1],
		pp[2], pp[3], pp[4]])
	var mix := PackedInt32Array()
	mix.resize(DC.JOB_NAMES.size())
	var hired := 0
	var schooled := 0
	var degreed := 0
	var adults: Array = []   # agent ids of able adults (ls 0): who could take a post
	for a in col.agents:
		if a == null:
			continue
		var aid := int(a.id)
		var jb := int(a.get("job", 0))
		if jb >= 0 and jb < mix.size():
			mix[jb] += 1
		hired += int(j.employer(aid) > 0)
		var cr: int = cit.sk.cred_of(aid)
		schooled += int(cr & DC.CRED_SCHOOL != 0)
		degreed += int(cr & DC.CRED_DEGREE != 0)
		if int(a.get("ls", 0)) == 0:
			adults.append(aid)
	var ml: Array = []
	for i in mix.size():
		if mix[i] > 0:
			ml.append("%s %d" % [DC.JOB_NAMES[i], mix[i]])
	out.append("Job mix: %s; %d hired for a wage." % [", ".join(ml) if not ml.is_empty() else "none", hired])
	var wl: Array = []
	for s in mini(j.going.size(), DC.SKILL_NAMES.size()):
		if int(j.going[s]) > 0:
			wl.append("%s %d" % [DC.SKILL_NAMES[s], int(j.going[s])])
	out.append("Going wage (meals/day): %s." % (", ".join(wl) if not wl.is_empty() else "none set yet"))
	var hl: Vector2i = UiApi.houses_listed(sim)
	out.append("Schooled %d, degreed %d. Houses for sale %d, for rent %d." % [schooled, degreed, hl.x, hl.y])
	var stl: Vector3i = UiApi.stores_listed(sim)   # lane v022-storage
	out.append("Storage for rent %d, units rented %d, rent %d a day." % [stl.x, stl.y, stl.z])
	# Open posts (families' businesses), with who could take each
	var kinds := {}   # bid -> kind, done buildings only
	for b in col.buildings:
		if b != null and b.done:
			kinds[int(b.id)] = String(b.kind)
	var ol: Array = []
	for i in j.op_bid.size():
		if ol.size() >= OPENINGS_MAX:
			ol.append("%d more" % (j.op_bid.size() - i))
			break
		var bid := int(j.op_bid[i])
		var kind := String(kinds.get(bid, ""))
		var need := UiApi.needs_text(kind) if kind != "" else ""
		var row := "%s #%d %d meals/day since day %d" % [_bname(kind), bid, int(j.op_wage[i]), int(j.op_day[i])]
		if need != "":
			var n := _qualified(cit, adults, kind)
			row += ", needs %s (%s)" % [need, "nobody in town qualifies" if n == 0 else "%d adults qualify" % n]
		ol.append(row)
	out.append("Open posts %d%s" % [j.op_bid.size(), (": " + "; ".join(ol) + ".") if not ol.is_empty() else "."])
	# Buildings whose work asks for a qualification nobody in town holds: they stay unstaffed until someone does
	# (school, university and clinic posts are open to any crew member: CitHost.OPEN_POST_KINDS, never listed)
	var stuck := {}
	for bid in kinds:
		var kind: String = kinds[bid]
		if stuck.has(kind) or CitHost.OPEN_POST_KINDS.has(kind) or UiApi.needs_text(kind) == "":
			continue
		if _qualified(cit, adults, kind) == 0:
			stuck[kind] = UiApi.needs_text(kind)
	if not stuck.is_empty():
		var sl: Array = []
		for kind in stuck:
			sl.append("%s (needs %s)" % [_bname(kind), stuck[kind]])
		out.append("Can't be staffed, nobody in town qualifies: %s." % ", ".join(sl))
	return out

static func _qualified(cit, adults: Array, kind: String) -> int:
	var n := 0
	for aid in adults:
		n += int(cit.jobs_qualifies(int(aid), kind))
	return n

static func fit(blocks: Array) -> String:
	# Flatten: on_screen's "tail" (notable) becomes its own block with tail_prio.
	var bs: Array = []
	for b in blocks:
		var lines: Array = []
		for l in b.get("lines", []):
			lines.append(_line(String(l)))
		bs.append({"lines": lines, "prio": int(b.get("prio", 9)), "front": bool(b.get("front", false)),
			"keep_first": bool(b.get("keep_first", false))})
		var tail: Array = b.get("tail", [])
		if not tail.is_empty():
			var tl: Array = []
			for l in tail:
				tl.append(_line(String(l)))
			bs.append({"lines": tl, "prio": int(b.get("tail_prio", 9)), "front": false, "keep_first": false})
	var total := 0
	for b in bs:
		for l in b.lines:
			total += String(l).length() + 1
	var prios: Array = []
	for b in bs:
		if int(b.prio) > 0 and not prios.has(int(b.prio)):
			prios.append(int(b.prio))
	prios.sort()
	prios.reverse()
	for p in prios:
		for b in bs:
			if int(b.prio) != p:
				continue
			var ls: Array = b.lines
			var floor_n := 1 if bool(b.keep_first) else 0
			while total > MAX and ls.size() > floor_n:
				var gone: String = ls.pop_at(floor_n) if bool(b.front) else ls.pop_back()
				total -= gone.length() + 1
			if bool(b.keep_first) and ls.size() == 1 and total > MAX:
				total -= String(ls.pop_back()).length() + 1   # the title alone: drop it too
	var out: Array = []
	for b in bs:
		out.append_array(b.lines)
	var s := "\n".join(out)
	return s.substr(0, MAX) if s.length() > MAX else s

# --- Helpers -------------------------------------------------------------------------------------------------------------

## A player-typed string: control characters (newlines too) become spaces, runs collapse, at most NAME_MAX chars.
static func clean_name(s: String) -> String:
	var out := ""
	for ch in s:
		var code: int = ch.unicode_at(0)
		out += " " if code < 32 or code == 127 else ch
	while out.contains("  "):
		out = out.replace("  ", " ")
	return _ascii(out.strip_edges()).substr(0, NAME_MAX)

static func _q(s: String) -> String:
	return "\"%s\"" % clean_name(s).replace("\"", "'")

## One output line: ASCII only (the helper reads plain text), no control characters, at most LINE_MAX.
static func _line(s: String) -> String:
	var t := _ascii(s.replace("\n", " ").replace("\t", " "))
	return t.substr(0, LINE_MAX - 3) + "..." if t.length() > LINE_MAX else t

static func _ascii(s: String) -> String:
	var out := ""
	for ch in s:
		var code: int = ch.unicode_at(0)
		if code >= 32 and code < 127:
			out += ch
		elif code == 8212 or code == 8211 or code == 8722:
			out += "-"
		elif code == 8216 or code == 8217:
			out += "'"
		elif code == 8220 or code == 8221:
			out += "\""
		elif code == 8594:
			out += "->"
		elif code == 215:
			out += "x"
		elif code >= 32 and code != 127:
			out += "?"
	return out

static func _my_colony(sim, me: int):
	return sim.colony if me == 0 else MeView.colony(sim, me)

static func _pick(arr: Array, i: int) -> String:
	return String(arr[i]) if i >= 0 and i < arr.size() else str(i)

static func _bname(kind: String) -> String:
	return String(Defs.bdef(kind).get("name", kind)) if kind != "" else "none"

static func _unit_name(k: int) -> String:
	return String(ArmyDefs.UNITS[k].id) if k >= 0 and k < ArmyDefs.UNITS.size() else "unit"

static func _in_view(tx: int, ty: int, cam: Vector2i, half: Vector2i) -> bool:
	var dx := wrapi(tx - cam.x, -Defs.WORLD_W / 2, Defs.WORLD_W / 2)
	return absi(dx) <= half.x and absi(ty - cam.y) <= half.y

## "inputs logs 4, planks 2" from a per-resource array ("" when all zero).
static func _goods(arr, what: String) -> String:
	if arr == null:
		return ""
	var g: Array = []
	for r in mini(Defs.RES_IDS.size(), arr.size()):
		if int(arr[r]) > 0:
			g.append("%s %d" % [Defs.RES_IDS[r], int(arr[r])])
	return ("%s %s. " % [what, ", ".join(g)]) if not g.is_empty() else ""

## Stage, inferred (no field): 1 at start, 2 once the colony has more than its landing basics, 3 with any tech done,
## 4 once the town charter is signed, 5 once a chartered town has a finished barracks or soldiers. Read from the colony
## only (lane first-hour: it was "the Army menu is open", which is always so, and every world began at stage 5).
static func _stage(c) -> int:
	if Charter.chartered(c):
		if c.get("mil") != null:
			return 5
		for b in c.buildings:
			if b.kind == "barracks" and b.done:
				return 5
		return 4
	if c != null and c.get("tech") != null and not (c.tech.done as Dictionary).is_empty():
		return 3
	if c != null and c.housing_capacity() > 0:
		return 2
	return 1

## Lane closed-off: what the building's card says of the way in, in one line.
static func _status(c, b) -> String:
	var st := ShutIn.status(c, b)
	return ColonyHud.SHUT_LINE.replace(".\n", ". ").trim_suffix(".") if st == "shut in" else st

## A building's problems in words ("" = fine): colony.building_status (unreachable, storage full, on fire, no power,
## nothing in range, ...), plus unfinished / no workers / short of workers. `deep` false skips building_status for
## gatherers past SCAN_MAX (their range check is the costly part).
static func _problems(c, b, deep: bool) -> String:
	var p: Array = []
	var d: Dictionary = Defs.bdef(String(b.kind))
	if int(b.get("fire", 0)) > 0:
		p.append("ON FIRE")
	if not bool(b.done):
		p.append("unfinished (%d%% built)" % int(100.0 * int(b.progress) / maxi(1, int(d.get("build", 0)) * 100)))
	var cap := Levels.crew_max(b)
	if bool(b.done) and cap > 0:
		if int(b.workers) == 0:
			p.append("no workers (0/%d)" % cap)
		elif int(b.workers) < cap:
			p.append("workers %d/%d" % [int(b.workers), cap])
	if deep or not d.has("gather"):
		var s := _status(c, b)
		if s != "" and not (s == "on fire" and int(b.get("fire", 0)) > 0):
			p.append(s)
	elif int(b.get("unreach", 0)) != 0 and _status(c, b) != "":
		p.append(_status(c, b))
	return ", ".join(p)

## What stands on a tile I can see: my building, else a rival's (my explored map shows it).
static func _thing_at(sim, me: int, c, t: Vector2i) -> String:
	if c != null:
		for b in c.buildings:
			if _covers(b, t):
				return "my %s #%d%s" % [Levels.name_of(b), int(b.id), "" if bool(b.done) else " (site)"]
	if MeView.is_mp(sim):
		for pid in sim.players.size():
			if pid == me:
				continue
			var oc = MeView.colony(sim, pid)
			if oc == null:
				continue
			for b in oc.buildings:
				if _covers(b, t):
					return "%s's %s" % [_q(MeView.label(sim, pid)), Levels.name_of(b)]
	return ""

static func _covers(b, t: Vector2i) -> bool:
	var dx := posmod(t.x - int(b.x), Defs.WORLD_W)
	return dx < int(b.get("w", 1)) and t.y >= int(b.y) and t.y < int(b.y) + int(b.get("h", 1))
