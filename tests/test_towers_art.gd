extends RefCounted
## towers-t2: the hand-drawn top levels (game/art/towers_art.gd). Every family's L5 < L6 < L7 is a clear step up, each
## stays inside its 3x3 lot, glows in windows and not in slabs, the thirteen works kinds differ
## at both levels, no two families share a top, and what is drawn here is what the ladder hands out.

const LL = preload("res://game/art/levels_ladder.gd")
const TA = preload("res://game/art/towers_art.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const Levels = preload("res://sim/levels.gd")
const Works = preload("res://tests/test_works_art.gd")
const LevelArt = preload("res://tests/test_levels_art.gd")
const IndustryView = preload("res://game/industry_view.gd")

const FAMS := {"homes": "house", "works": "smelter", "farm": "farm", "storage": "storage", "ranch": "ranch",
	"mine": "mine", "research": "research_hut", "power": "coal_generator"}
const LOT_W := 104              # 96 px of lot and a 4 px overhang on both sides
## Tallest canvas per family at [L6, L7]: the skyline the plan drew; a taller sprite hides more of the street behind it.
const TALLEST := {"homes": [388, 450], "works": [182, 218], "farm": [205, 390], "storage": [167, 278],
	"ranch": [145, 228], "mine": [144, 158], "research": [182, 301], "power": [180, 200]}
const LIT_MAX := 0.15           # keyed (glowing) px of all drawn px: above this a tower reads as one bright slab
const LIT_MIN := 40
const TOP := 48                 # rows of the crown compared between families
const TOP_DIFF := 0.20          # share of the crown's box where two families must differ in outline

static func pic(fam: String, l: int, kind: String = "") -> Image:
	return LL.image_for(LevelsAtlas.wanted(fam, l, kind if kind != "" else String(FAMS[fam])))

func test_towers_climb_inside_their_lot(t) -> void:
	var bad: Array = []
	for fam: String in FAMS:
		var was := 0
		for l in [5, 6, 7]:
			var im := pic(fam, l)
			var h := im.get_height()
			if im.get_width() > LOT_W:
				bad.append("%s L%d is %d px wide (the lot has %d)" % [fam, l, im.get_width(), LOT_W])
			if h <= was + 5:
				bad.append("%s L%d is %d px tall, the level below %d" % [fam, l, h, was])
			if l > 5 and h > int(TALLEST[fam][l - 6]):
				bad.append("%s L%d is %d px tall (at most %d)" % [fam, l, h, TALLEST[fam][l - 6]])
			was = h
	t.check(bad.is_empty(), "towers off their size: %s" % "; ".join(bad))

func test_towers_glow_in_windows_not_slabs(t) -> void:
	var lut := LevelArt.key_lut()
	var bad: Array = []
	for fam: String in FAMS:
		for l in [6, 7]:
			var im := pic(fam, l)
			var lit := LevelArt.keyed_px(im, lut)
			var share := float(lit) / float(maxi(1, Works.opaque_px(im)))
			print("TOWERLIT %s L%d lit=%d share=%.3f" % [fam, l, lit, share])
			if lit < LIT_MIN or share > LIT_MAX:
				bad.append("%s L%d: %d lit px, %.0f%% of the building" % [fam, l, lit, share * 100.0])
	t.check(bad.is_empty(), "towers too dark or one bright slab: %s" % "; ".join(bad))

func test_tower_works_kinds_all_differ(t) -> void:
	var bad: Array = []
	for l in [6, 7]:
		var seen := {}
		for kind: String in Works.kinds():
			var d := hash(pic("works", l, kind).get_data())
			if seen.has(d):
				bad.append("L%d %s = %s" % [l, kind, seen[d]])
			seen[d] = kind
	t.check(bad.is_empty(), "works kinds that look the same: %s" % "; ".join(bad))

## The outline of the top TOP rows, as one byte per px of a LOT_W x TOP box.
static func crown(im: Image) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(LOT_W * TOP)
	for y in mini(TOP, im.get_height()):
		for x in mini(LOT_W, im.get_width()):
			if im.get_pixel(x, y).a > 0.5:
				out[y * LOT_W + x] = 1
	return out

func test_tower_tops_tell_the_families_apart(t) -> void:
	var bad: Array = []
	for l in [6, 7]:
		var tops := {}
		for fam: String in FAMS:
			tops[fam] = crown(pic(fam, l))
		var names: Array = tops.keys()
		for i in names.size():
			for j in range(i + 1, names.size()):
				var a: PackedByteArray = tops[names[i]]
				var b: PackedByteArray = tops[names[j]]
				var both := 0
				var any := 0
				for k in a.size():
					both += a[k] & b[k]
					any += a[k] | b[k]
				var diff := 1.0 - float(both) / float(maxi(1, any))
				if diff < TOP_DIFF:
					bad.append("L%d %s and %s (%.2f)" % [l, names[i], names[j], diff])
	t.check(bad.is_empty(), "tops that look alike: %s" % "; ".join(bad))

func test_drawn_towers_reach_the_ladder(t) -> void:
	for fam: String in TA.DRAWN:
		for l: int in TA.DRAWN[fam]:
			t.check(FAMS.has(fam) and l <= Levels.max_level(String(FAMS[fam])), "%s L%d is a level the game has" % [fam, l])
			var a := pic(fam, l)
			t.check(hash(a.get_data()) == hash(pic(fam, l).get_data()), "%s L%d draws the same twice" % [fam, l])

## A running generator: the L1 plant alone wears the L1 glow (its own lit px, laid over the art), every higher level
## has lit windows in its own art instead, and the L7 fusion ring gives off no smoke.
func test_generator_smoke_and_glow_fit_its_level(t) -> void:
	var iv = IndustryView.new()
	iv.art = load("res://game/art/art.gd").get_set()
	t.check(iv.art.has("building/coal_generator.glow") and iv.art.has("fx/gen_smoke"), "the glow and the smoke exist")
	var lut := LevelArt.key_lut()
	var host := Sprite2D.new()
	var b := {"id": 1, "kind": "coal_generator", "x": 0, "y": 0, "w": 3, "h": 3, "fuel": 120, "pw": 50, "lv": 1}
	var e: Dictionary = iv._entry(b, host)
	for l in range(1, 8):
		b.lv = l
		iv.glow_n = 0
		iv._apply(e, b, 0, 0, 0)
		t.check(e.lit, "L%d: a fuelled generator is lit" % l)
		t.check(iv.glow_n == (1 if l == 1 else 0), "L%d: %d glow overlays" % [l, iv.glow_n])
		var smoke: bool = e.stack != null and e.stack.visible
		t.check(smoke == (l < 7), "L%d: smoke is %s" % [l, "on" if smoke else "off"])
		if l == 1:
			continue
		var im := pic("power", l)
		var lit := LevelArt.keyed_px(im, lut)
		var o := LL.origin(im)
		var gap := 99                                       # px from the smoke's start down to the drawn plant
		for d in range(-3, 60):
			var y := o.y + int(IndustryView.GEN_STACK.y) + d
			if y >= 0 and y < im.get_height() and im.get_pixel(o.x + int(IndustryView.GEN_STACK.x), y).a > 0.5:
				gap = d
				break
		print("TOWERGEN L%d lit=%d share=%.3f smoke starts %d px above the art" % [l, lit, float(lit) / float(maxi(1, Works.opaque_px(im))), gap])
		t.check(lit >= LIT_MIN, "L%d: %d lit px of its own at night" % [l, lit])
	host.free()
	iv.free()
