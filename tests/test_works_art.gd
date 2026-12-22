extends RefCounted
## works-art: the works family climbs. Every works kind has its own picture at every level, each stands taller and
## covers more of its lot than the one below (up to the L4 factory; L5+ are towers and may be slimmer), stays inside
## its lot, and shows lit glass at night from L1 on (palette.KEYED pixels, the light path of all level art).

const LL = preload("res://game/art/levels_ladder.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const Levels = preload("res://sim/levels.gd")
const Defs = preload("res://sim/defs.gd")
const LevelArt = preload("res://tests/test_levels_art.gd")
const IndustryView = preload("res://game/industry_view.gd")
const TPX := 32
const LIT_MIN := 12             # px of lit glass that still read at 1x

static func kinds() -> Array:
	var out: Array = []
	for k: String in Levels.FAMILY:
		if Levels.family(k) == "works":
			out.append(k)
	out.sort()
	return out

static func opaque_px(im: Image) -> int:
	var n := 0
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).a > 0.5:
				n += 1
	return n

func test_works_every_level_climbs_and_is_lit(t) -> void:
	var lut := LevelArt.key_lut()
	var bad: Array = []
	for kind: String in kinds():
		var rows: Array = []
		for l in range(Levels.min_level(kind), Levels.max_level(kind) + 1):
			var n := LevelsAtlas.wanted("works", l, kind)
			if not n.begins_with("lv/works_"):
				bad.append("%s L%d draws %s (not level art: dark at night)" % [kind, l, n])
				continue
			var im: Image = LL.image_for(n)
			rows.append([l, LL.origin(im).y, opaque_px(im), LevelArt.keyed_px(im, lut), im.get_width()])
		print("WORKS %s %s" % [kind, " ".join(rows.map(func(r): return "L%d h=%d px=%d lit=%d w=%d" % r))])
		for i in rows.size():
			var r: Array = rows[i]
			if int(r[3]) < LIT_MIN:
				bad.append("%s L%d has %d lit px (needs %d)" % [kind, r[0], r[3], LIT_MIN])
			if int(r[4]) > 3 * TPX + 8:
				bad.append("%s L%d is %d px wide (its lot is %d)" % [kind, r[0], r[4], 3 * TPX])
			if i > 0 and int(r[1]) <= int(rows[i - 1][1]):
				bad.append("%s L%d is %d px tall, L%d is %d" % [kind, r[0], r[1], rows[i - 1][0], rows[i - 1][1]])
			if i > 0 and int(r[0]) <= 4 and int(r[2]) <= int(rows[i - 1][2]):
				bad.append("%s L%d covers %d px, L%d covers %d" % [kind, r[0], r[2], rows[i - 1][0], rows[i - 1][2]])
	t.check(bad.is_empty(), "works levels that do not climb: %s" % "; ".join(bad))

## The sparks and smoke of a working smelter start at the top of the furnace drawn at that level (within 3 px).
func test_works_smelter_smoke_starts_at_the_furnace(t) -> void:
	var bad: Array = []
	for l: int in IndustryView.SMELTER_STACKS:
		var im: Image = LL.image_for(LevelsAtlas.wanted("works", l, "smelter"))
		var o := LL.origin(im)
		var at: Vector2 = IndustryView.SMELTER_STACKS[l]
		var x := o.x + int(at.x)
		var y := o.y + int(at.y)
		var hit := false
		for yy in range(maxi(0, y - 3), mini(im.get_height(), y + 4)):
			if x >= 0 and x < im.get_width() and im.get_pixel(x, yy).a > 0.5:
				hit = true
		if not hit:
			bad.append("L%d: nothing drawn near (%d, %d)" % [l, x, y])
	t.check(bad.is_empty(), "smelter smoke off its stack: %s" % "; ".join(bad))

## The dock shows the shop that gets built: a kind with no 16 px icon of its own shows its L1 art once it is drawn.
func test_works_dock_icon_is_the_shop_that_gets_built(t) -> void:
	var Inv = load("res://ui/inventory.gd")
	var s = load("res://game/art/art.gd").get_set()
	if s.levels == null:
		s.levels = load("res://game/art/levels_atlas.gd").new(s)
	t.check(not s.has("icon/steel_mill"), "steel_mill has no icon of its own (else this test needs another kind)")
	if not s.has("lv/works_1:steel_mill"):                 # asked before the level art exists: the old picture must not stick
		var levels = s.levels
		s.levels = null
		Inv.icon("steel_mill")
		s.levels = levels
		t.check(not Inv._icons.has("steel_mill"), "the old picture is kept when the level art is not there yet")
	Inv.icon("steel_mill")                                 # asks for the L1 sprite, shows the old picture meanwhile
	s.levels.flush()
	t.check(s.has("lv/works_1:steel_mill"), "asking for the icon draws the L1 shop")
	t.check(Inv.icon("steel_mill") == s.tex("lv/works_1:steel_mill"), "the steel mill's icon is its L1 shop")
	t.check(Inv.icon("bakery") == s.tex("icon/bakery"), "a kind with its own icon keeps it")
