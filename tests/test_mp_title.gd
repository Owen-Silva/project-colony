extends RefCounted
## MP-UI title (lane mp-ui-s3): Home > Multiplayer (join, rejoin, host, PvP) and the names page, driven by a fake
## session. Auto-discovered by tests/run_tests.gd. Uses only user://test_tmp/<pid>/ (worlds_test_mp_title/,
## ui_prefs_test_mp_title.cfg, mp_title_recent/), removed afterwards. Never writes the player's saved name.

const Session = preload("res://net/session.gd")
const Contract = preload("res://ui/contract.gd")
const MpRecent = preload("res://ui/mp_recent.gd")
const Names = preload("res://sim/names.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const GameTheme = preload("res://ui/game_theme.gd")

var TMP := "user://test_tmp/%d/" % OS.get_process_id()   # same folder as the runner's t.tmp_dir
var ROOT := TMP + "worlds_test_mp_title/"
var PREFS := TMP + "ui_prefs_test_mp_title.cfg"
var RECENT := TMP + "mp_title_recent/recent.json"

# A stand-in for net/session.gd: the four signals the title binds, plus what it reads and calls.
const FAKE_NET_SRC := "extends Node\nsignal need_names\nsignal names_refused(field: String, why: String)\n" \
	+ "signal attached(sim, first: bool)\nsignal ended(why: String)\nvar role := \"client\"\nvar code := \"abcd2345\"\n" \
	+ "var my_pid := 3\nvar sent: Array = []\nvar closed := false\n" \
	+ "func send_names(n: String, c := \"\") -> void:\n\tsent.append([n, c])\n" \
	+ "func close() -> void:\n\tclosed = true\n\trole = \"\"\n"
const HOLDER_SRC := "extends Node\nvar net = null\n"      # main's part: the title's parent holds `net`
const SIM_SRC := "extends RefCounted\nvar seed := 42\nvar players: Array = []\n"
const PLAYER_SRC := "extends RefCounted\nvar name := \"Ann\"\n"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

static func _script(src: String) -> GDScript:
	var s := GDScript.new()
	s.source_code = src
	s.reload()
	return s

static func _rm(dir: String) -> void:
	if DirAccess.dir_exists_absolute(dir):
		WorldStore._remove_tree(dir)

# --- Pure tests -------------------------------------------------------------------------------

func test_mp_title_pages_and_parents(t) -> void:
	t.check(TitleMenu.PARENT.get("multiplayer", "") == "home", "Multiplayer's parent page is home")
	t.check(TitleMenu.PARENT.get("names", "") == "multiplayer", "the names page's parent is Multiplayer")
	var m = TitleMenu.new()
	t.check(m.host_pvp == true, "PvP is on by default (host_pvp)")
	t.check(m.host_civ == "" and m.recent_path == "", "host_civ and recent_path start empty")
	m.free()

func test_mp_recent_round_trip(t) -> void:
	var p: String = t.tmp_dir + "mp_recent_rt/recent.json"
	t.check(MpRecent.load_list(p).is_empty(), "no recent file = no Rejoin entries")
	for i in 7:
		MpRecent.add("ABCD%04d" % (2000 + i), "World %d" % i, "Host %d" % i, "ws://x", 100 + i, p)
	var l := MpRecent.load_list(p)
	t.check(l.size() == MpRecent.MAX and MpRecent.MAX == 5, "the list keeps at most 5 (got %d)" % l.size())
	t.check(l[0].code == "ABCD-2006" and l[0].world == "World 6" and l[0].host == "Host 6" and int(l[0].t) == 106,
		"newest first, display form (got %s)" % str(l[0]))
	t.check(l[4].code == "ABCD-2002", "the oldest two fell off (last %s)" % str(l[4].code))
	var l2 := MpRecent.add("abcd-2004", "World 4b", "Host 4", "ws://y", 200, p)   # same code, typed another way
	var n := 0
	for e in l2:
		if Session.normalize_code(String(e.code)) == "ABCD2004":
			n += 1
	t.check(n == 1 and l2[0].world == "World 4b" and l2[0].url == "ws://y" and l2.size() == 5,
		"a rejoined world moves to the top, once (dedup by code)")
	t.check(JSON.stringify(MpRecent.load_list(p)) == JSON.stringify(l2), "add returns what it saved")
	var l3 := MpRecent.add("WXYZ9999", " world 4B ", "HOST 4", "ws://z", 250, p)   # same world + host, a new invite code
	var nw := 0
	for e in l3:
		if MpRecent.key(e) == "w:world 4b|host 4":
			nw += 1
	t.check(nw == 1 and l3[0].code == "WXYZ-9999" and l3.size() == 5,
		"a host's new invite code replaces the old entry (one per world + host, newest code kept; got %s)" % str(l3))
	var mig := MpRecent.clean([{"code": "AAAA1111", "world": "Veyra", "host": "Ann", "t": 1},
		{"code": "BBBB2222", "world": "Veyra", "host": "Ann", "t": 9}, {"code": "CCCC3333", "t": 5}])
	t.check(mig.size() == 2 and mig[0].code == "BBBB-2222" and mig[1].code == "CCCC-3333",
		"an old code-keyed file migrates: one entry per world + host, newest code kept (got %s)" % str(mig))
	var fg := MpRecent.forget("", "WORLD 4B", "host 4", p)
	t.check(fg.size() == 4 and MpRecent.load_list(p).size() == 4 and fg[0].code == "ABCD-2006",
		"forget drops a world by world + host (got %s)" % str(fg))
	t.check(MpRecent.forget("abcd-2006", "", "", p).size() == 3, "forget drops a world by its code")
	t.check(MpRecent.forget("", "", "", p).size() == 3, "forget with nothing to match drops nothing")
	l2 = MpRecent.add("WXYZ9999", "World 4b", "Host 4", "ws://z", 250, p)
	l2 = MpRecent.add("ABCD2006", "World 6", "Host 6", "ws://x", 106, p)
	t.check(JSON.stringify(MpRecent.add("--", "X", "Y", "", 300, p)) == JSON.stringify(l2), "an entry with no code is ignored")
	var c := MpRecent.clean([{"code": "AAAA2222", "t": 1}, {"code": "BBBB3333", "t": 5}, "junk", {"world": "no code"}])
	t.check(c.size() == 2 and c[0].code == "BBBB-3333", "clean sorts newest first and drops bad entries")
	t.check(MpRecent.display_code("abcd2345") == "ABCD-2345", "display_code adds the dash")
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string("{not json")
	f = null
	t.check(MpRecent.load_list(p).is_empty(), "a broken file = an empty list")
	t.check(TitleMenu.rejoin_text({"code": "ABCD-2345", "world": "Veyra", "host": "Ann"}) == "Rejoin Veyra  |  Ann",
		"Rejoin button text: world | host")
	t.check(TitleMenu.rejoin_text({"code": "abcd2345", "world": "", "host": ""}) == "Rejoin ABCD-2345",
		"Rejoin button text without a world name shows the code")

func test_mp_title_name_rules(t) -> void:
	t.check(Session.name_error("ab") == "A name has 3 to 16 characters.", "too short")
	t.check(Session.name_error("a".repeat(17)) == "A name has 3 to 16 characters.", "too long")
	t.check(Session.name_error("Sam!") == "A name uses only letters, numbers and spaces.", "bad characters")
	t.check(Session.name_error("Sam 2") == "", "a good name")
	t.check(Session.default_civ("Sam") == "House Sam", "the default civilization")

# --- Scene tests --------------------------------------------------------------------------------

## A title under a holder node (main's stand-in: it has `net`); join/host emits make a fake session there.
func _menu(t, mp: int) -> Dictionary:
	_rm(ROOT)
	_rm(RECENT.get_base_dir())
	DirAccess.remove_absolute(PREFS)
	var was: int = Session.mp_ui
	Session.mp_ui = mp
	Contract.unbind_net()
	var holder := Node.new()
	holder.set_script(_script(HOLDER_SRC))
	t.root.add_child(holder)
	var m = TitleMenu.new()
	m.store = WorldStore.new(ROOT)
	var p = UiPrefs.new()
	p.path = PREFS
	m.prefs = p
	m.version_text = "test build"
	m.recent_path = RECENT
	m.remember_name = false
	holder.add_child(m)
	m.open()
	var fake := _script(FAKE_NET_SRC)
	var rec := {"joins": [], "hosts": [], "created": []}
	m.join_world.connect(func(code: String, nm: String):
		rec.joins.append([code, nm])
		var f = fake.new()
		holder.add_child(f)
		holder.set("net", f))
	m.host_world.connect(func(id: String):
		rec.hosts.append(id)
		var f = fake.new()
		f.role = "host"
		f.my_pid = 0
		holder.add_child(f)
		holder.set("net", f))
	m.new_world.connect(func(id: String): rec["created"].append(id))
	return {"m": m, "holder": holder, "rec": rec, "was": was}

func _done(c: Dictionary) -> void:
	Contract.unbind_net()
	Session.mp_ui = int(c.was)
	var holder: Node = c.holder
	holder.get_parent().remove_child(holder)
	holder.free()
	_rm(ROOT)
	_rm(RECENT.get_base_dir())
	DirAccess.remove_absolute(PREFS)

static func _button_texts(n: Node) -> Array:
	var out: Array = []
	for b in n.find_children("*", "Button", true, false):
		out.append(String(b.text))
	return out

static func _find_button(n: Node, text: String) -> Button:
	for b in n.find_children("*", "Button", true, false):
		if String(b.text) == text:
			return b
	return null

func scene_test_mp_title_button_only_when_mp_on(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	var mb := _find_button(m.design, "Multiplayer")
	t.check(mb != null, "home shows a Multiplayer button when multiplayer is on (design %s)" % m.design_id())
	t.check(m._pages.has("multiplayer") and m._pages.has("names") and m._pages.has("join"), "both MP pages exist")
	if mb != null:
		mb.pressed.emit()
		t.check(m.current_page() == "multiplayer", "Multiplayer opens the multiplayer page (on %s)" % m.current_page())
	m.back()
	t.check(m.current_page() == "home", "Back from Multiplayer = home")
	_done(c)
	var c0 := _menu(t, 0)
	var m0 = c0.m
	var texts := _button_texts(m0.design)
	t.check(not texts.has("Multiplayer") and texts.has("Singleplayer") and texts.has("Options") and texts.has("Quit"),
		"--no-mp: home keeps Singleplayer / Options / Quit only (%s)" % str(texts))
	t.check(not m0._pages.has("multiplayer") and not m0._pages.has("names"), "--no-mp: no MP pages")
	m0.show_page("multiplayer")
	m0.show_page("names")
	t.check(m0.current_page() == "home", "--no-mp: the MP pages can't open")
	_done(c0)

func scene_test_mp_title_pages_render_without_session(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	m.show_page("multiplayer")
	var page: Control = m._pages["multiplayer"]
	t.check(m.current_page() == "multiplayer" and page.visible, "the multiplayer page shows with no session")
	t.check(m._join_label.text == TitleMenu.JOIN_HINT, "the join line starts on the hint")
	var texts := _button_texts(page)
	for want in ["Join", "Host", "+ New world", "Back"]:
		t.check(texts.has(want), "the multiplayer page has '%s'" % want)
	t.check(not _button_texts(m._pages["worlds"]).has("Host"), "Host / Join left the worlds page")
	t.check(m.banner_text() == "" and not m._banner.visible, "v021: no reason banner on a fresh page")
	# PvP (v0.2.0, the army update; v021-mp-menu: ONE toggle on the Host column, the 2-day note is its tooltip).
	var row: Control = page.find_child("PvpRow", true, false)
	t.check(TitleMenu.SHOW_PVP, "v0.2.0: SHOW_PVP is on")
	t.check(row != null and m._pvp_toggle != null and m._pvp_toggle.tooltip_text == "New colonies are protected for their first 2 days.",
		"the PvP toggle is built with the 2-day note as its tooltip")
	t.check(row != null and row.is_visible_in_tree() and m._pvp_toggle.is_visible_in_tree(), "v0.2.0: the PvP toggle shows on the page")
	t.check(page.find_child("PvpNote", true, false) == null, "v021: no separate PvP note line")
	t.check(row != null and row.get_parent() == m._host_btn.get_parent().get_parent(), "the PvP row is on the Host column")   # Host sits in a row with Stop server
	t.check(texts.has("PvP: On"), "PvP toggle reads 'PvP: On'")
	t.check(m.host_pvp and m._pvp_toggle.button_pressed, "no world selected: PvP On")
	t.check(m._recent_empty.visible and m._host_empty.visible and m._host_btn.disabled,
		"no recent worlds / no worlds: empty lines, Host disabled")
	m.preview_recent([{"code": "abcd2345", "world": "Veyra", "host": "Ann", "t": 5},
		{"code": "WXYZ6789", "world": "Orra", "host": "Bo", "t": 9}])
	var rj: Array = m._recent_box.find_children("Rejoin_*", "Button", false, false)
	t.check(rj.size() == 2 and rj[0].text == "Rejoin Orra  |  Bo" and not m._recent_empty.visible,
		"preview_recent shows Rejoin buttons, newest first")
	m.show_page("home")
	m.show_page("join")                              # the old page name (main's _net_ended) = the same page
	t.check(m.current_page() == "multiplayer" and m._recent_box.find_children("Rejoin_*", "Button", false, false).size() == 2,
		"show_page('join') opens Multiplayer; the preview stays on reopen")
	m.show_page("names")
	var np: Control = m._pages["names"]
	t.check(m.current_page() == "names" and np.visible and not page.visible, "the names page shows with no session")
	var lock: Label = np.find_child("LockNote", true, false)
	t.check(lock != null and lock.text == "These can't be changed in this world.", "the names lock line")
	m._join_name.text = ""                          # (a saved name may prefill it)
	m.names_check()
	t.check(m._continue_btn.disabled, "Continue waits for a username")
	m.back()
	t.check(m.current_page() == "multiplayer", "Back from names = Multiplayer")
	_done(c)

## The Rejoin text cut to a width: the world name gets "...", the host's name always shows whole (lane mp-ui-7).
func test_mp_title_rejoin_text_fits(t) -> void:
	var th: Theme = GameTheme.get_theme(3)
	var font: Font = th.get_font("font", "GameButton")
	var fs: int = th.get_font_size("font_size", "GameButton")
	var e := {"code": "QRST7KPM", "world": "Northwatch Frontier", "host": "Alexandrina"}
	var full := TitleMenu.rejoin_text(e)
	t.check(full == "Rejoin Northwatch Frontier  |  Alexandrina", "the full line (got '%s')" % full)
	var w := font.get_string_size(full, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	t.check(TitleMenu.rejoin_text(e, w + 1.0, font, fs) == full, "room for the whole line = the whole line")
	var cut := TitleMenu.rejoin_text(e, w * 0.75, font, fs)
	t.check(cut.begins_with("Rejoin No") and cut.ends_with("...  |  Alexandrina")
		and font.get_string_size(cut, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= w * 0.75,
		"too narrow: the world name is cut, the host stays whole (got '%s')" % cut)
	var code_only := TitleMenu.rejoin_text({"code": "qrst7kpm", "world": "", "host": "Mia"}, w, font, fs)
	t.check(code_only == "Rejoin QRST-7KPM  |  Mia", "no world name: the dashed code (got '%s')" % code_only)

## The Rejoin / Host lists: exactly MP_ROWS whole rows tall, the scroll bar its full art width with a gap before the
## rows, the panel as wide as the ui scale asks (lane mp-ui-7).
func scene_test_mp_title_lists_whole_rows(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	m.show_page("multiplayer")
	var list := []
	for i in 5:
		list.append({"code": "ABCD%04d" % (2345 + i), "world": "World %d" % i, "host": "Host %d" % i, "t": 10 + i})
	m.preview_recent(list)
	m._fit_multiplayer()
	var rj: Array = m._recent_box.find_children("Rejoin_*", "Button", false, false)
	t.check(rj.size() == 5, "5 Rejoin rows (got %d)" % rj.size())
	var sc: ScrollContainer = m._recent_box.get_parent()
	var sep: int = m._recent_box.get_theme_constant("separation")
	var row_h: float = rj[0].get_combined_minimum_size().y
	var want := TitleMenu.MP_ROWS * row_h + (TitleMenu.MP_ROWS - 1) * sep
	t.check(is_equal_approx(sc.custom_minimum_size.y, want),
		"the Rejoin list is %d whole rows tall (%.1f, want %.1f)" % [TitleMenu.MP_ROWS, sc.custom_minimum_size.y, want])
	t.check(is_equal_approx(float(sc.get_meta(&"pitch")), row_h + sep), "one scroll step = one row")
	var vp: Vector2 = m._mp_panel.get_viewport_rect().size
	var k := GameTheme.scale_for(vp)
	t.check(sc.get_v_scroll_bar().custom_minimum_size.x == 8 * k and sc.get_theme_constant("scrollbar_h_separation") == 3 * k,
		"the scroll bar: 8 art px wide, 3 art px from the rows")
	t.check(is_equal_approx(m._mp_panel.custom_minimum_size.x, minf(TitleMenu.MP_W_PER_SCALE * k, vp.x - 16.0 * k)),
		"the panel width follows the ui scale")
	var hs: ScrollContainer = m._host_list.get_parent()
	t.check(hs.custom_minimum_size.y >= TitleMenu.MP_ROWS * 58.0, "the Host list fits %d whole rows" % TitleMenu.MP_ROWS)
	_done(c)

func scene_test_mp_title_names_live_errors(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	m.show_page("names")
	m._join_name.text = "ab"
	m._name_changed("ab")
	t.check(m._name_err.text == "A name has 3 to 16 characters." and m._continue_btn.disabled, "short username: error")
	m._join_name.text = "Sam!"
	m._name_changed("Sam!")
	t.check(m._name_err.text == "A name uses only letters, numbers and spaces.", "bad username: error")
	m._join_name.text = "Sam"
	m._name_changed("Sam")
	t.check(m._name_err.text == "" and not m._continue_btn.disabled, "good username: no error, Continue on")
	t.check(m._civ_edit.placeholder_text == "House Sam", "the civilization hint is the default civ")
	m._civ_edit.text = "x!"
	m._civ_changed("x!")
	t.check(m._civ_err.text == "A name has 3 to 16 characters." and m._continue_btn.disabled, "bad civilization: error")
	m._civ_edit.text = ""
	m._civ_changed("")
	t.check(m._civ_err.text == "" and not m._continue_btn.disabled, "an empty civilization is fine (the default)")
	t.check(m.names_continue() == false and m._names_note.text.contains("Not connected"),
		"Continue with no session says so")
	_done(c)

func scene_test_mp_title_fake_net_drives_pages(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	var holder: Node = c.holder
	m.show_page("multiplayer")
	m._join_code.text = "abcd2345"
	m._join_pressed()
	t.check(c.rec.joins.size() == 1 and c.rec.joins[0][0] == "abcd2345" and String(c.rec.joins[0][1]) != "",
		"Join emits join_world(code, a name) (%s)" % str(c.rec.joins))
	var f = holder.get("net")
	t.check(f != null and m._live_net() == f, "the title bound main's new session")
	m.bind_net(f)
	m.bind_net(f)
	t.check(f.need_names.get_connections().size() == 1 and f.names_refused.get_connections().size() == 1
		and f.attached.get_connections().size() == 1 and f.ended.get_connections().size() == 1, "bind_net is idempotent")
	m._join_pressed()
	t.check(c.rec.joins.size() == 1, "Join again while joining does nothing")
	f.need_names.emit()
	t.check(m.current_page() == "names" and m._names_note.text == TitleMenu.JOIN_NAMES_NOTE, "need_names opens the names page")
	m._join_name.text = "Sam"
	m._name_changed("Sam")
	t.check(m.names_continue() and f.sent == [["Sam", ""]] and m._continue_btn.disabled,
		"Continue sends the names and waits (%s)" % str(f.sent))
	f.names_refused.emit("civ", "That colony name is taken.")
	t.check(m.current_page() == "names" and m._civ_err.text == "That colony name is taken." and m._continue_btn.disabled,
		"names_refused(civ) shows under Civilization")
	m._civ_edit.text = "Sam Folk"
	m._civ_changed("Sam Folk")
	t.check(m._civ_err.text == "" and not m._continue_btn.disabled, "editing the civilization clears the refusal")
	f.names_refused.emit("name", "That name is taken.")
	t.check(m._name_err.text == "That name is taken.", "names_refused(name) shows under Username")
	m._join_name.text = "Sammy"
	m._name_changed("Sammy")
	t.check(m.names_continue() and f.sent.size() == 2 and f.sent[1] == ["Sammy", "Sam Folk"], "Continue again")
	t.check(Contract.me_pid() == 0, "MY pid stays 0 until attached")
	var sim = _script(SIM_SRC).new()
	sim.players.append(_script(PLAYER_SRC).new())
	f.attached.emit(sim, true)
	t.check(Contract.me_pid() == 3 and Contract.session() == f, "attached binds MY pid (Contract)")
	var rl := MpRecent.load_list(m.recent_path)
	t.check(rl.size() == 1 and rl[0].code == "ABCD-2345" and rl[0].host == "Ann" and rl[0].world == Names.planet_name(42),
		"attached adds the world to recent.json (%s)" % str(rl))
	m.show_page("names")
	f.ended.emit("The host closed the world.")
	t.check(Contract.me_pid() == 0 and Contract.session() == null, "ended resets MY pid to 0")
	t.check(m.current_page() == "multiplayer" and m.banner_text() == "The host closed the world.",
		"ended goes back to Multiplayer with the reason (%s)" % m.banner_text())
	m.show_page("multiplayer")
	t.check(m._recent_box.find_children("Rejoin_*", "Button", false, false).size() == 1, "the Rejoin button is there")
	var rb: Button = m._recent_box.find_children("Rejoin_*", "Button", false, false)[0]
	rb.pressed.emit()
	t.check(c.rec.joins.size() == 2 and c.rec.joins[1][0] == "ABCD-2345", "Rejoin joins with its code")
	var f2 = holder.get("net")
	f2.need_names.emit()
	m.back()                                         # names Back: give up this join
	t.check(f2.closed and m.current_page() == "multiplayer" and m._live_net() == null, "names Back closes the join")
	m.join_status("Removed by the host")
	t.check(m.banner_text() == TitleMenu.KICKED_LINE and TitleMenu.KICKED_LINE == "You were kicked.",
		"a kick reads plainly in the banner (%s)" % m.banner_text())
	t.check(m._join_label.text == TitleMenu.JOIN_HINT, "v021: the hint line stays the hint after a failure")
	t.check(m._banner.get_theme_color("font_color") == TitleMenu.ERR_INK, "a kick is in the error ink")
	t.check(m._recent_box.find_children("Rejoin_*", "Button", false, false).size() == 1, "a kicked player keeps Rejoin")
	m.join_status("You can't join this world")
	t.check(m.banner_text() == "You were banned from this world.", "a ban reads plainly (%s)" % m.banner_text())
	t.check(m._recent_box.find_children("Rejoin_*", "Button", false, false).is_empty() and MpRecent.load_list(m.recent_path).is_empty(),
		"no Rejoin after a ban (that world leaves the recent list)")
	t.check(TitleMenu.plain_why("Wrong invite code.") == "Wrong invite code.", "other refusals are shown as they came")
	m.join_status("Connecting...")
	t.check(m._join_label.get_theme_color("font_color") != TitleMenu.ERR_INK, "progress keeps the page's ink")
	m.join_status("Wrong invite code.")
	t.check(m.banner_text() == "Wrong invite code." and m._banner.get_theme_color("font_color") == TitleMenu.ERR_INK,
		"a wrong code is in the error banner")
	m.show_page("names")
	m.show_page("multiplayer")
	t.check(m.banner_text() == "", "v021: leaving the page clears the banner")
	_done(c)

func scene_test_mp_title_host_flow(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	var meta: Dictionary = m.store.create_world("Alpha", 7, 1, "Veyra")
	var id := String(meta.id)
	m.show_page("multiplayer")
	t.check(m._host_rows.has(id) and m._host_sel == id and not m._host_btn.disabled, "my world is in the Host list")
	t.check(m.host_pvp and m._pvp_toggle.button_pressed, "PvP On by default")
	_pvp_click(m, false)         # the row drives host_pvp (main reads it when it hosts)
	t.check(not m.host_pvp and not m._pvp_toggle.button_pressed,
		"PvP Off from the button")
	_pvp_click(m, true)
	t.check(m.host_pvp and m._pvp_toggle.button_pressed,
		"PvP On from the button")
	t.check(m.host_selected() and m.current_page() == "names" and c.rec.hosts.is_empty(),
		"a world never hosted asks for names first")
	t.check(m._names_note.text == TitleMenu.HOST_NAMES_NOTE, "the host's names note")
	m._join_name.text = "Sam"
	m._name_changed("Sam")
	t.check(m.names_continue() and c.rec.hosts == [id] and m.host_civ == "House Sam",
		"Continue hosts the world with the names (%s / %s)" % [str(c.rec.hosts), m.host_civ])
	var f = c.holder.get("net")
	t.check(Contract.session() == f, "the host's session is bound at once")
	m.show_page("multiplayer")
	var mpf := FileAccess.open(m.store.world_dir(id) + "mp.json", FileAccess.WRITE)
	mpf.store_string("{}")
	mpf = null
	t.check(m.host_selected() and c.rec.hosts.size() == 2 and m.current_page() == "multiplayer",
		"a world hosted before hosts at once")
	m.new_world_to_host()
	t.check(m.current_page() == "create" and m._host_new, "New World to Host opens Create")
	m.back()
	t.check(m.current_page() == "multiplayer" and not m._host_new, "Cancel goes back to Multiplayer")
	m.new_world_to_host()
	var nid: String = m.create_from_form("Beta", "12", 1)
	t.check(nid != "" and c.rec["created"].is_empty() and m.current_page() == "names" and m._host_id == nid,
		"a new world to host goes to the names page, not into single player")
	m.back()
	t.check(m.current_page() == "multiplayer" and m._host_rows.has(nid), "names Back (host) = Multiplayer, new world listed")
	_done(c)

static func _write_mp(m, id: String, d: Dictionary) -> void:
	var f := FileAccess.open(m.store.world_dir(id) + "mp.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(d))

## The world's saved "settings.pvp" straight from its mp.json: "on" / "off", or "default" (no file, or no setting:
## net/world_mp.gd saves "settings" only once a setting left its default, so a world back at On drops the key).
static func _file_pvp(m, id: String) -> String:
	var p: String = m.store.world_dir(id) + "mp.json"
	if not FileAccess.file_exists(p):
		return "default"
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	if typeof(d) != TYPE_DICTIONARY or typeof(d.get("settings")) != TYPE_DICTIONARY or not d.settings.has("pvp"):
		return "default"
	return "on" if bool(d.settings.pvp) else "off"

## v0.2.0: the PvP row starts at the selected world's saved setting (never hosted = On) and the choice is saved with
## the world: Run as server writes it into mp.json before the server starts (the server's session reads it);
## Host Selected World hands host_pvp to main, which saves it (net.set_pvp after start_host; not driven here).
func scene_test_mp_title_pvp_saved_with_world(t) -> void:
	var c := _menu(t, 1)
	var m = c.m
	var a := String(m.store.create_world("Alpha", 7, 1, "Veyra").id)
	var b := String(m.store.create_world("Beta", 8, 1, "Veyra").id)
	var n := String(m.store.create_world("Gamma", 9, 1, "Veyra").id)
	_write_mp(m, a, {"code": "", "players": {}})
	_write_mp(m, b, {"code": "", "players": {}, "settings": {"pvp": false}})
	m.show_page("multiplayer")
	m.select_host(n)
	t.check(m.host_pvp and m._pvp_toggle.button_pressed and m.saved_pvp(n), "a world never hosted: PvP On")
	m.select_host(a)
	t.check(m.host_pvp and m._pvp_toggle.button_pressed and m.saved_pvp(a), "hosted, no saved setting: PvP On")
	m.select_host(b)
	t.check(not m.host_pvp and not m._pvp_toggle.button_pressed,
		"the selected world's saved Off seeds the row")
	_pvp_click(m, true)
	m.show_page("multiplayer")               # a refresh of the page keeps a pick on the same world
	t.check(m._host_sel == b and m.host_pvp, "a pick on the row survives a page refresh")
	m.select_host(a)
	m.select_host(b)
	t.check(not m.host_pvp and _file_pvp(m, b) == "off", "picking without hosting saves nothing (row back to Off)")
	# Run as server: the row's choice is in the world's mp.json before main starts the server process
	var servers: Array = []
	m.server_world.connect(func(id: String): servers.append(id))
	m.select_host(a)
	_pvp_click(m, false)
	t.check(m.server_selected() and servers == [a] and c.rec.hosts.is_empty(), "Run as server (hosted before)")
	t.check(_file_pvp(m, a) == "off" and not m.saved_pvp(a), "Run as server saves PvP Off with the world")
	m.select_host(b)
	m.select_host(a)
	t.check(not m.host_pvp and not m._pvp_toggle.button_pressed, "next time the row starts at the saved Off")
	_pvp_click(m, true)
	t.check(m.server_selected() and servers == [a, a] and _file_pvp(m, a) == "default" and m.saved_pvp(a),
		"Run as server saves PvP On again")
	t.check(m.server_selected() and _file_pvp(m, a) == "default", "the same choice writes nothing new")
	m.select_host(b)
	t.check(m.server_selected() and servers.size() == 4 and _file_pvp(m, b) == "off",
		"Run as server with the saved Off keeps it")
	# Host Selected World: main saves it (net.set_pvp after net.start_host); the title hands host_pvp over unchanged
	m.select_host(a)
	_pvp_click(m, false)
	t.check(m.host_selected() and c.rec.hosts == [a] and not m.host_pvp and _file_pvp(m, a) == "default",
		"Host Selected World hands PvP Off to main (main writes mp.json, not the title)")
	# New World to Host: a new world is On unless the player picked Off
	m.show_page("multiplayer")
	m.select_host(b)
	m.select_host(b)
	t.check(not m.host_pvp, "back on the world saved Off")
	m.new_world_to_host()
	t.check(m.host_pvp and m.current_page() == "create", "New World to Host starts with PvP On")
	m.back()
	_pvp_click(m, false)
	m.new_world_to_host()
	t.check(not m.host_pvp, "New World to Host keeps a picked Off")
	m.back()
	_done(c)

## v021-mp-menu: one PvP toggle; a click flips its state, then fires pressed (as a real click does).
func _pvp_click(m, on: bool) -> void:
	m._pvp_toggle.set_pressed_no_signal(on)
	m._pvp_toggle.pressed.emit()
