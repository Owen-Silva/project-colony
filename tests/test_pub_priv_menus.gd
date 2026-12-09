extends RefCounted
## Lane pub-priv-menus: the storage screen under citizens. The depot holds public goods and families' goods and Take
## only gets the public share, so with citizens on the Storage count is the public share, a crest Family cell beside it
## shows the families' share (blank at 0), Take is off when nothing public is left and clamps to the public share, and
## a Public / Family key sits under the Storage head. Off: no key, no family cells, five columns, counts = the stock.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const SEED := 4242

static func _sim(on: bool):
	Sim.citizens_new_worlds = on
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	return s

static func _store_id(colony) -> int:
	for b in colony.buildings:
		if String(b.kind) in ["crate", "storage", "warehouse"]:
			return int(b.id)
	return 0

func test_pub_priv_storage_glyphs(t) -> void:
	for s: String in [StorageScreen.KEY_PUBLIC, StorageScreen.KEY_FAMILY, StorageScreen.FAMILY_TIP]:
		for ch in s:
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, s])

func test_pub_priv_storage_off_unchanged(t) -> void:
	var s = _sim(false)
	var id := _store_id(s.colony)
	t.check(id > 0, "off: the colony has a store")
	s.colony.stock[Defs.Res.LOGS] = 12
	var scr = StorageScreen.new()
	scr.open(s, id)
	t.check(scr.cit_key == null and scr.fam_cells.is_empty(), "off: no key or family cells made")
	t.check(scr.find_child("CitKey", true, false) == null, "off: no CitKey node")
	t.check((scr._grids[1] as GridContainer).columns == 5, "off: the store grid keeps 5 columns")
	t.check((scr.store_count[Defs.Res.LOGS] as Label).text == "12", "off: the count is the stock: %s"
		% (scr.store_count[Defs.Res.LOGS] as Label).text)
	t.check(not (scr.take1[Defs.Res.LOGS] as Button).disabled, "off: Take on with stock")
	scr.free()

func test_pub_priv_storage_on_split(t) -> void:
	var s = _sim(true)
	t.check(s.colony.cit != null, "on: citizens in the new world")
	var id := _store_id(s.colony)
	t.check(id > 0, "on: the colony has a store")
	var cit = s.colony.cit
	s.colony.stock[Defs.Res.LOGS] = 12
	cit.pub[Defs.Res.LOGS] = 2                 # 10 logs are families' goods
	s.colony.stock[Defs.Res.STONE] = 5
	cit.pub[Defs.Res.STONE] = 0                # all stone is families'
	s.colony.stock[Defs.Res.FOOD] = 7
	cit.pub[Defs.Res.FOOD] = 7                 # all food is public
	s.pack = {}
	var scr = StorageScreen.new()
	var got: Array = []
	scr.command.connect(func(cmd: Dictionary): got.append(cmd))
	scr.open(s, id)
	var grid := scr._grids[1] as GridContainer
	t.check(scr.cit_key != null and scr.cit_key.visible, "on: the Public / Family key shows")
	t.check(scr.cit_key.get_index() == scr.store_head.get_index() + 1, "on: the key sits under the Storage head")
	t.check(grid.columns == 6 and scr.fam_cells.size() == Defs.RES_COUNT, "on: 6 columns, a family cell per good")
	for r in Defs.RES_COUNT:
		t.check((scr.fam_cells[r] as Control).get_index() == (scr.store_count[r] as Control).get_index() + 1,
			"on: %s's family cell follows its count" % Defs.RES_IDS[r])
	var cnt := func(r: int) -> String: return (scr.store_count[r] as Label).text
	var fam := func(r: int) -> Control: return scr.fam_cells[r]
	t.check(cnt.call(Defs.Res.LOGS) == "2", "on: logs count = public 2: %s" % cnt.call(Defs.Res.LOGS))
	t.check((fam.call(Defs.Res.LOGS).get_node("Word") as Label).text == "10" and fam.call(Defs.Res.LOGS).modulate.a == 1.0,
		"on: logs family cell shows 10")
	t.check(cnt.call(Defs.Res.STONE) == "0" and (scr.take1[Defs.Res.STONE] as Button).disabled
		and (scr.take10[Defs.Res.STONE] as Button).disabled, "on: no public stone -> Take off")
	t.check(fam.call(Defs.Res.STONE).visible and fam.call(Defs.Res.STONE).modulate.a == 1.0, "on: stone row shows its family 5")
	t.check(cnt.call(Defs.Res.FOOD) == "7" and fam.call(Defs.Res.FOOD).modulate.a == 0.0, "on: food all public, family blank")
	t.check(String(fam.call(Defs.Res.LOGS).tooltip_text) == StorageScreen.FAMILY_TIP, "on: family cell tooltip")
	scr.take("logs", 10)
	t.check(got.size() == 1 and int(got[0].n) == 2, "on: Take 10 logs clamps to the public 2: %s" % [got])
	# another world without citizens: back to the plain screen
	var off = _sim(false)
	off.colony.stock[Defs.Res.LOGS] = 12
	scr.refresh(off)
	t.check(not scr.cit_key.visible and grid.columns == 5, "off again: key hidden, 5 columns")
	var shown := 0
	for c in scr.fam_cells:
		shown += 1 if (c as Control).visible else 0
	t.check(shown == 0, "off again: %d family cells shown" % shown)
	t.check(cnt.call(Defs.Res.LOGS) == "12", "off again: the count is the stock")
	scr.free()
