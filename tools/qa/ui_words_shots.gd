extends SceneTree
## Lane ui-words: the screens that said the wrong thing, in the real game (main.tscn) with real clicks, at one window
## size (--size=WxH) and one world (--part=camp: charter, army, trade, ban note; --part=town: the economy pages).
## Uses no name that is new in the lane, so the same file also runs on the base commit: those are the "before" pictures.
## Prints "UW TEXT <shot> | <words>" for each; ends with "UW DONE <part> <size> shots=N". Run: cloud_ui_words_shots.sh

const Defs = preload("res://sim/defs.gd")
const Charter = preload("res://sim/charter.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Prewarm = preload("res://game/prewarm.gd")
const B = preload("res://sim/army/barracks.gd")
const Host = preload("res://tests/test_server_panel.gd")
const SEED := 4343

class BanHost extends "res://tests/test_server_panel.gd".PlainHost:
	func ban(pid: int) -> String:
		super.ban(pid)
		code = "NEWC-5678"
		return ""

var main
var qa
var out := "shots"
var part := "camp"
var size := Vector2i(1280, 720)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--part="):
			part = a.substr(7)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	_run.call_deferred()

func _covered() -> bool:
	for n in main.get_children():
		if n.get_script() == Prewarm and n.cover != null and is_instance_valid(n.cover):
			return true
	return false

func _shot(name: String) -> void:
	await qa.wait(0.4)
	await qa.shot("%s_%d" % [name, size.y])

## Every visible label under n that holds one of `keys`.
func _say(shot: String, n: Node, keys: Array) -> void:
	for l in n.find_children("*", "", true, false):
		if (l is Label or l is Button or l is RichTextLabel) and l.is_visible_in_tree():
			for k in keys:
				if String(l.text).contains(k):
					print("UW TEXT %s | %s" % [shot, String(l.text).replace("\n", " / ")])
					break

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	if part == "town":
		main.prefs.citizens = false        # this town lands with its charter signed and its economy running
	var meta: Dictionary = main.world_store.create_world("Words", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town" if part == "town" else "empty"
	meta["instant_build"] = true
	main.world_store.save_meta(meta)
	print("UW landed '%s'" % main._land_new_world(String(meta.id)))
	if main.title != null:
		main.title.visible = false
	await qa.wait(4.0)
	for i in 120:                      # the "Loading world..." cover: wait until it is gone
		if not _covered():
			break
		await qa.wait(0.5)
	await qa.wait(1.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.sim.paused = true
	await qa.wait(1.0)
	if main.hud_survival.help.visible:
		await qa.click(main.hud_survival.help_close)
	if part == "town":
		await _econ()
	else:
		await _charter()
		await _army()
		await _trade()
		await _ban()
	print("UW DONE %s %d shots=%d" % [part, size.y, qa.shots.size()])
	quit()

# --- camp ---

func _charter() -> void:
	var s = main.sim
	var c = s.colony
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
	var id: int = c.place_checked(Charter.KIND, p.x, p.y)
	c.debug_complete(id)
	var h = main.hud_colony
	main.select_building(id)
	await qa.wait(0.5)
	await qa.click(h.charter.sign_btn)
	await _shot("2_charter")
	_say("2_charter", h.root, ["Sign the town charter", "remove"])
	await qa.click(h.charter.no_btn)
	await qa.esc_clear()

func _army() -> void:
	var c = main.sim.colony
	var bp: Vector2i = Sandbox._spot(main.sim, B.KIND, c.home)
	c.debug_complete(c.place_checked(B.KIND, bp.x, bp.y))      # Recruit lists the units once a Barracks stands
	var scr = main.army_screen
	scr.open(main.sim)
	scr.show_tab(ArmyScreen.T_RECRUIT)
	await qa.wait(0.5)
	await _shot("5_army_recruit")
	_say("5_army_recruit", scr.root, ["Research"])
	scr.scroll.scroll_vertical = 100000
	await _shot("5_army_recruit_end")
	scr.show_tab(ArmyScreen.T_DEFENCES)
	scr.scroll.scroll_vertical = 0
	await _shot("6_army_defences")
	_say("6_army_defences", scr.root, ["gun", "Gun", "Radar", "Research"])
	scr.scroll.scroll_vertical = 100000
	await _shot("6_army_defences_end")
	scr.close()

func _trade() -> void:
	var s = main.sim
	var ids: Array = s.civs.civ_ids()
	var bn: String = s.civs.civ_name(ids[1])
	s.trade.meet(s, ids[0], "explored")
	s.civs.life.civ[ids[0]].cause = "Thriving: full granaries, buying Grain from %s" % bn     # civ_life._mood's own words
	main.trade_screen.open(s)
	await _shot("7_trade")
	_say("7_trade", main.trade_screen, ["buying", "nation"])
	print("UW TEXT 7_trade | the stranger is %s, met: %s" % [bn, s.trade.is_met(ids[1])])
	main.trade_screen.close()

func _ban() -> void:
	var s := BanHost.new()
	s.list = [Host._p(0, "Owen", true, true, true), Host._p(1, "Mia", true), Host._p(2, "Leo", true)]
	var p = PlayersPanel.new()
	root.add_child(p)
	p.open(s)
	await qa.wait(0.5)
	await qa.click(p.buttons["ban_1"])
	await qa.wait(0.3)
	await qa.click(p.buttons["ban_1"])
	await _shot("8_ban")
	_say("8_ban", p, ["banned", "NEWC"])
	p.queue_free()

# --- town ---

func _econ() -> void:
	var s = main.sim
	var e = s.colony.econ
	if e == null:
		print("UW FAIL no economy in the town")
		return
	main.open_econ()
	var scr = main.econ_screen
	scr.use_fake(Fake.make("recession"))
	scr.show_page("business")
	scr.refresh_current()
	await _shot("1_companies")
	_say("1_companies", scr.pages.business, ["Companies"])
	print("UW TEXT 1_companies | rows in the list: %d" % scr.pages.business.rows_box.find_children("Firm_*", "", true, false).size())
	# 3: tax at 60%, in the red
	for i in e.gov.tax_cls.size():
		e.gov.tax_cls[i] = 6000
	e.gov.tax[0] = 6000
	e._snap_dirty = true
	var sn: Dictionary = e.snapshot().duplicate(true)
	sn.gov.budget["bal_rate"] = -400000000
	sn.gov.budget["rate_days"] = 5
	sn.gov.payroll_day = 1000000
	sn.ind.treasury = 5000000
	scr.use_fake(sn)
	scr.show_page("overview")
	scr.refresh_current()
	await _shot("3_advisor_tax")
	_say("3_advisor_tax", scr.pages.overview, ["Budget", "tax"])
	sn = sn.duplicate(true)
	sn.gov.budget["in_arrears"] = true
	scr.use_fake(sn)
	scr.refresh_current()
	await _shot("3_advisor_arrears")
	_say("3_advisor_arrears", scr.pages.overview, ["Behind", "tax"])
	# 4: bread short, wheat unsold, nobody in the mill
	scr.use_fake({})
	for b in s.colony.buildings:
		if String(b.kind) == "mill":
			b.workers = 0
			b.inp[Defs.RES_IDS.find("wheat")] = 0
	s.colony.stock[Defs.RES_IDS.find("flour")] = 0
	e.market.sup_tot[DE.GOOD_IDS.find("wheat")] = 2505
	e.market.sup_tot[DE.GOOD_IDS.find("flour")] = 0
	e.market.short_bp[DE.GOOD_IDS.find("bread")] = 4000
	e._snap_dirty = true
	scr._poll()
	scr.show_page("overview")
	sn = e.snapshot().duplicate(true)
	for i in sn.firms.kind.size():      # a private mill sent its workers home
		if int(sn.firms.kind[i]) >= 0 and String(DE.SECTORS[int(sn.firms.kind[i])].kind) == "mill":
			sn.firms.workers[i] = 0
	scr.pages.overview.refresh(sn)
	await _shot("4_advisor_bread")
	for l in scr.pages.overview.advice:
		if l.visible:
			print("UW TEXT 4_advisor_bread | %s" % l.text)
