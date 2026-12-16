extends RefCounted
## Lane fs-final (simp-c findings), the words only (the on-screen proof is in tools/qa/fsint_ui_qa.gd "u" and
## tools/qa/transport_qa.gd boat_hover):
##   a  the home-side red line ends with a next step
##   b  the Multiplayer page's claim toggle says it is also where a link code (adding a PC) is typed
##   c  a boat's hover card says its time in game hours, the lines panel's words

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const VesselLayer = preload("res://game/vessel_layer.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")

const TOGGLE := "Moving to a new PC, or adding one?"

func test_fs_final_unreach_step_words(t) -> void:
	t.check(ColonyHud.UNREACH_STEP == "Clear a path or build a bridge to it.", "next step: '%s'" % ColonyHud.UNREACH_STEP)
	t.check(not ColonyHud.UNREACH_STEP.to_lower().contains("road"), "no road promise (roads only speed walking)")

func scene_test_fs_final_claim_toggle_words(t) -> void:
	var TitleMenu = load("res://ui/title_menu.gd")
	var WorldStore = load("res://game/world_store.gd")
	var UiPrefs = load("res://ui/ui_prefs.gd")
	var root: String = t.tmp_dir + "fs_final_worlds/"
	DirAccess.make_dir_recursive_absolute(root)
	var m = TitleMenu.new()
	m.store = WorldStore.new(root)
	var p = UiPrefs.new()
	p.path = t.tmp_dir + "fs_final_prefs.cfg"
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	m.show_page("multiplayer")
	var b: Button = m.find_child("ClaimToggle", true, false)
	t.check(b != null and b.text == TOGGLE, "toggle reads '%s' (got '%s')" % [TOGGLE, b.text if b != null else "(none)"])
	var box: Control = m.find_child("ClaimBox", true, false)
	if b != null and box != null:
		var was := box.visible
		b.pressed.emit()
		t.check(box.visible != was, "pressing it shows / hides the claim box")
	m.queue_free()

func test_fs_final_players_panel_quotes_toggle(t) -> void:
	var src := FileAccess.get_file_as_string("res://ui/players_panel.gd")
	t.check(src.contains("Join > \\\"%s\\\"" % TOGGLE) and not src.contains("new PC?\\\""),
		"the players panel's link / claim notes quote the toggle's words")

func test_fs_final_boat_hover_game_hours(t) -> void:
	var hr := float(Defs.DAY_TICKS) / 24.0
	for k in [0, 29, 2250, int(hr * 3), int(hr * 28), int(hr * 24 * 5)]:
		t.check(VesselLayer.eta_text(k) == LinesPanel.eta_text(k), "eta_text(%d) = the lines panel's '%s'" % [k, LinesPanel.eta_text(k)])
	var re := RegEx.create_from_string("[0-9]+m [0-9]{2}s|\\b[0-9]+s\\b")
	# crew boat (mine): "Lands in ..."
	var crew := {"kind": DT.V_SHIP, "pid": 0, "crew": 1, "t1": int(hr * 3)}
	var txt := "\n".join(VesselLayer.hover_lines(null, null, crew, 0, 0, false))
	t.check(txt.contains("Lands in about 3 hours") and re.search(txt) == null, "crew boat card: %s" % txt.replace("\n", " | "))
	# settlers' ship (mine): "Arrives in ..."
	var arr := {"kind": DT.V_SHIP, "pid": 0, "n": 4, "port": 0, "t1": int(hr * 28)}
	txt = "\n".join(VesselLayer.hover_lines(null, null, arr, 0, 0, true))
	t.check(txt.contains("Arrives in about 1 day 4 hours") and re.search(txt) == null, "arrival card: %s" % txt.replace("\n", " | "))
