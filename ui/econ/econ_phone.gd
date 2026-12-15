extends RefCounted
## Lane v023-econphone: the economy window at phone widths (393x852, 320x568: ui_scale 1, so 393 / 320 art px across).
## The pages are laid out for the 608 art px desktop page box; on a narrow window econ_screen.gd calls fit(page, w)
## after every page rewrite, which reflows that page's tree in place to w art px (x ui_scale) without touching the
## page scripts: an over-wide row (HBox) stacks its parts (vertical), an over-wide grid drops columns, an over-wide
## label wraps, an over-wide fixed minimum shrinks to the width, inner scroll lists grow to their content (the window's
## one page scroll moves them instead: no scroll inside a scroll on a touch screen), and every button is at least
## TAP_ART art px tall and wide. Every change keeps the node's original value in a meta, so restore(node) puts the
## desktop layout back exactly (a phone turned to landscape, a window resized wide). Desktop never calls fit().

const GameTheme = preload("res://ui/game_theme.gd")

## Smallest button on a phone, art px (the desktop pages use 11..16 art px buttons; 20 is the phone tap floor).
const TAP_ART := 20
const META := &"econ_phone"

## Reflow `c` (and its subtree) to fit `w` screen px across. Returns how many nodes it changed this call.
static func fit(c: Control, w: float) -> int:
	if c == null or not c.visible:
		return 0
	var n := 0
	if c is ScrollContainer:
		var sc := c as ScrollContainer
		if sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			_keep(sc, "vs", sc.vertical_scroll_mode)
			sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			n += 1
	if c is BaseButton:
		var tap := float(GameTheme.px(TAP_ART))
		var m := c.custom_minimum_size
		if m.y < tap or m.x < tap:
			_keep(c, "min", m)
			c.custom_minimum_size = Vector2(maxf(m.x, tap), maxf(m.y, tap))
			n += 1
		if c is Button and (c as Button).autowrap_mode == TextServer.AUTOWRAP_OFF \
				and c.get_combined_minimum_size().x > w + 0.5:
			_keep(c, "baw", (c as Button).autowrap_mode)
			(c as Button).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			n += 1
	if c.custom_minimum_size.x > w + 0.5:
		_keep(c, "min", c.custom_minimum_size)
		c.custom_minimum_size.x = w
		n += 1
	if c is Label:
		var l := c as Label
		if l.autowrap_mode == TextServer.AUTOWRAP_OFF and not l.clip_text \
				and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and l.get_combined_minimum_size().x > w + 0.5:
			_keep(l, "aw", l.autowrap_mode)
			_keep(l, "sfh", l.size_flags_horizontal)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			n += 1
		return n
	if c is BoxContainer and not (c as BoxContainer).vertical and c.get_combined_minimum_size().x > w + 0.5:
		_keep(c, "vert", false)
		(c as BoxContainer).vertical = true
		n += 1
	var inner := w
	if c is PanelContainer:
		var sb := c.get_theme_stylebox(&"panel")
		if sb != null:
			inner -= sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	elif c is MarginContainer:
		inner -= float(c.get_theme_constant(&"margin_left") + c.get_theme_constant(&"margin_right"))
	elif c is ScrollContainer:
		var vb := (c as ScrollContainer).get_v_scroll_bar()
		if vb != null and (c as ScrollContainer).vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			inner -= vb.get_combined_minimum_size().x
	if c is GridContainer:
		# Drop columns until the grid fits, then fit each cell to its column's share.
		var g := c as GridContainer
		while g.columns > 1 and g.get_combined_minimum_size().x > w + 0.5:
			_keep(g, "cols", g.columns)
			g.columns -= 1
			n += 1
		var sep := float(g.get_theme_constant(&"h_separation"))
		var share := (inner - sep * float(g.columns - 1)) / float(maxi(g.columns, 1))
		for ch in g.get_children():
			if ch is Control:
				n += fit(ch, maxf(share, 1.0))
		return n
	var horiz: bool = c is BoxContainer and not (c as BoxContainer).vertical
	for ch in c.get_children():
		if ch is Control and not (ch as Control).top_level:
			# In a row that fits, every part already fits its share; buttons and scrolls inside still need the phone floor.
			n += fit(ch, w if not horiz else maxf((ch as Control).get_combined_minimum_size().x, 1.0))
	return n

## Put back every value fit() changed under `c` (desktop layout again).
static func restore(c: Node) -> void:
	if c is Control and c.has_meta(META):
		var d: Dictionary = c.get_meta(META)
		if d.has("vert"):
			(c as BoxContainer).vertical = bool(d.vert)
		if d.has("cols"):
			(c as GridContainer).columns = int(d.cols)
		if d.has("vs"):
			(c as ScrollContainer).vertical_scroll_mode = int(d.vs)
		if d.has("aw"):
			(c as Label).autowrap_mode = int(d.aw)
		if d.has("baw"):
			(c as Button).autowrap_mode = int(d.baw)
		if d.has("sfh"):
			(c as Control).size_flags_horizontal = int(d.sfh)
		if d.has("min"):
			# A scale-tagged minimum (GameTheme.set_min) is re-derived at today's scale; else the kept value.
			var cc := c as Control
			cc.custom_minimum_size = Vector2(cc.get_meta(&"gt_min")) * GameTheme.ui_scale if cc.has_meta(&"gt_min") \
				else Vector2(d["min"])
		c.remove_meta(META)
	for ch in c.get_children():
		restore(ch)

## True when fit() changed `c` or anything under it (tests).
static func touched(c: Node) -> bool:
	if c.has_meta(META):
		return true
	for ch in c.get_children():
		if touched(ch):
			return true
	return false

## The first value wins: a second fit() never overwrites the desktop original with a phone one.
static func _keep(c: Control, key: String, v) -> void:
	var d: Dictionary = c.get_meta(META) if c.has_meta(META) else {}
	if not d.has(key):
		d[key] = v
		c.set_meta(META, d)
