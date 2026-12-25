extends RefCounted
## Lane v023-econphone: the economy window at phone widths (393x852, 320x568: ui_scale 1, so 393 / 320 art px across).
## The pages are laid out for the 608 art px desktop page box; on a narrow window econ_screen.gd calls fit(page, w)
## after every page rewrite, which reflows that page's tree in place to w art px (x ui_scale) without touching the
## page scripts: an over-wide row (HBox) wraps its parts onto more lines (they move into an HFlowContainer "PhoneWrap",
## its only child: Godot cannot turn an HBoxContainer vertical; rows of a table wrap at the same cells, so the columns
## still line up), an over-wide grid drops columns, an over-wide
## label wraps, an over-wide fixed minimum shrinks to the width, inner scroll lists grow to their content (the window's
## one page scroll moves them instead: no scroll inside a scroll on a touch screen), and every button is at least
## TAP_ART art px tall and wide. Every change keeps the node's original value in a meta, so restore(node) puts the
## desktop layout back exactly (a phone turned to landscape, a window resized wide). Desktop never calls fit().

const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")

## Smallest button on a phone, art px (the desktop pages use 11..16 art px buttons; 20 is the phone tap floor).
const TAP_ART := 20
const META := &"econ_phone"
## Lane gov-phone: in a window narrower than NARROW_ART art px (a phone held upright; 1024x768 is 512) a button is at
## least THUMB_ART each way.
const THUMB_ART := 24
const NARROW_ART := 480.0

## Lane phone-tables: what cards() does with a table row's part. Any other text is the name shown before the part's
## figure; "=" and "=Name" give it a line of its own (gone while the part is empty).
const HIDE := ""       # not shown (a spacer of the desktop row)
const LEAD := "*"      # on the first line, as wide as it is
const MAIN := "**"     # on the first line, takes the room that is left
const CARD_INK := Color("#6e5a4a")   # econ_ui.gd MUTED

static func upright(c: Control) -> bool:
	if c == null or not c.is_inside_tree():
		return false
	var w := c.get_viewport().get_visible_rect().size.x
	return w >= 320.0 and w / float(maxi(GameTheme.ui_scale, 1)) < NARROW_ART      # under 320: a test window

## Every button under `c` at least THUMB_ART each way, and in a row as tall as itself, not as the tallest text beside it.
static func thumbs(c: Control) -> void:
	if c is BaseButton:
		var t := float(GameTheme.px(THUMB_ART))
		var m := c.custom_minimum_size
		if m.x < t or m.y < t:
			_keep(c, "min", m)
			c.custom_minimum_size = Vector2(maxf(m.x, t), maxf(m.y, t))
		var p := c.get_parent()
		if (p is HBoxContainer or p is HFlowContainer) and c.size_flags_vertical == Control.SIZE_FILL \
				and not c.get_children().any(func(x): return x is Container):
			_keep(c, "sfv", c.size_flags_vertical)
			c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for ch in c.get_children():
		if ch is Control:
			thumbs(ch)

## Every button right in `row` a finger wide. fit() gives a part of a row that fits the width it had when the row was
## measured, so it alone never widens a small one ("<" stayed 12 art px).
static func fingers(row: Control) -> void:
	var tap := float(GameTheme.px(TAP_ART))
	for b in row.get_children():
		if b is BaseButton and b.custom_minimum_size.x < tap:
			_keep(b, "min", b.custom_minimum_size)
			b.custom_minimum_size.x = tap

## `l` as `art` art px wide, not wider: what stands after it keeps its place on the first line of a flowed row.
static func slim(l: Control, art: float) -> void:
	if l.custom_minimum_size.x > GameTheme.px(int(art)):
		_keep(l, "min", l.custom_minimum_size)
		l.custom_minimum_size.x = GameTheme.px(int(art))

## Give a cut note beside buttons the whole width: fit() then flows its row, and the note stands under the buttons.
static func own_line(l: Label, w: float) -> void:
	_keep(l, "aw", l.autowrap_mode)
	_keep(l, "clip", l.clip_text)
	_keep(l, "ovr", l.text_overrun_behavior)
	_keep(l, "sfh", l.size_flags_horizontal)
	_keep(l, "min", l.custom_minimum_size)
	l.clip_text = false
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = w

## nits-3: how wide (art px) a page made for `page` art px across may be in window `vp` with `margin` art px left clear
## on each side, or 0 where the page fits as it is (the desktop layout). A stub window (tests) counts as wide.
static func narrow(vp: Vector2, page: float, margin: float = 4.0) -> float:
	var art := vp.x / float(GameTheme.scale_for(vp))
	return floorf(art - 2.0 * margin) if vp.x >= 320.0 and art < page + 2.0 * margin else 0.0

## Lane phone-tables: a table in a window held upright. Its column header goes away and every row becomes a small card:
## what the row is about on the first line, then each figure behind its column's name, in columns that stand the same in
## every row. `table`: "rows" (the HBox of each row), "caps" (one text per part, above), "head" (the header row, or
## null), "line" (true: a thin line under each card, for rows without a frame), "inset" (screen px a frame round the rows
## takes of `w`). Run again after every rewrite.
static func cards(table: Dictionary, w: float) -> void:
	var head: Control = table.get("head")
	if head != null:
		_keep(head, "vis", head.visible)
		head.visible = false
	var avail := w - 2.0 * GameTheme.px(6) - float(table.get("inset", 0.0))
	var made: Array = []
	var widest := 1.0
	for row: HBoxContainer in table.rows:
		var card := _card(row, table.caps, bool(table.get("line", false)))
		made.append(card)
		var used := 0.0
		for i in card.kids.size():
			var k: Control = card.kids[i]
			var cap := String(table.caps[i])
			_loose(k)
			if cap == LEAD:
				used += k.get_combined_minimum_size().x + GameTheme.px(5)
			elif cap == MAIN or cap.begins_with("="):
				if k is Label:
					(k as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for i in card.kids.size():
			if String(table.caps[i]) == MAIN:      # never squeezed to a sliver: with too little room the line flows
				(card.kids[i] as Control).custom_minimum_size.x = minf(_text_w(card.kids[i]), maxf(avail - used, avail * 0.4))
		for part: Array in card.said:
			var cap := String(table.caps[part[0]])
			var own := cap.begins_with("=")
			var k: Control = card.kids[part[0]]
			var tx := _said(k)
			var name_l: Label = part[1]
			name_l.text = cap.trim_prefix("=")
			name_l.tooltip_text = _explained(head, name_l.text)     # phone-hud: what the column's head explains
			name_l.mouse_filter = Control.MOUSE_FILTER_PASS if name_l.tooltip_text != "" else Control.MOUSE_FILTER_IGNORE
			name_l.visible = name_l.text != ""
			(part[2] as Control).visible = tx != "" and not (own and tx == "-")
			if not own:
				k.size_flags_horizontal = Control.SIZE_EXPAND | (Control.SIZE_SHRINK_END if k is Range else Control.SIZE_FILL)
				if k is Label:
					(k as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
				if (part[2] as Control).visible:
					widest = maxf(widest, (part[2] as Control).get_combined_minimum_size().x)
	var sep := float(GameTheme.px(12))
	var cols := clampi(floori((avail + sep) / (widest + sep)), 1, 4)
	for card: Dictionary in made:
		(card.facts as GridContainer).columns = cols
		(card.facts as GridContainer).add_theme_constant_override(&"h_separation", int(sep))
		for side in ["left", "right", "top", "bottom"]:
			(card.box as MarginContainer).add_theme_constant_override("margin_" + side, GameTheme.px(6 if side in ["left", "right"] else 3))
		if card.line != null:
			(card.line as Control).custom_minimum_size.y = GameTheme.px(1)

static func _explained(head: Control, column: String) -> String:
	if head != null and column != "":
		for c in parts(head).get_children():      # fit() wraps the hidden head too
			if c is Label and (c as Label).text == column:
				return (c as Label).tooltip_text
	return ""

## Lane small-screens: how many rows were left unfolded because a button in them was held down: a row's parts move when it
## folds, and a button that moves loses its click. Whoever fits only on a change looks at it, and fits again.
static var put_off := 0

## The card of one row, built on its first time: the row's parts move into it, restore() moves them back.
static func _card(row: HBoxContainer, caps: Array, line: bool) -> Dictionary:
	var d: Dictionary = row.get_meta(META, {})
	if d.has("card") and is_instance_valid(d.card.box) and (d.card.box as Node).get_parent() == row:
		return d.card
	d.erase("card")
	if d.has("wrap"):
		_unwrap(row, d.wrap)
		d.erase("wrap")
	var kids := row.get_children()
	var box := MarginContainer.new()
	box.name = &"PhoneCard"
	var col := VBoxContainer.new()
	var lead := HBoxContainer.new()
	var facts := GridContainer.new()
	GameTheme.set_sep(col, 2)
	GameTheme.set_sep(lead, 5)
	GameTheme.set_sep(facts, 1)
	col.add_child(lead)
	col.add_child(facts)
	var said: Array = []
	for i in kids.size():
		var k: Control = kids[i]
		var cap := String(caps[i])
		row.remove_child(k)
		if cap in [HIDE, LEAD, MAIN]:
			lead.add_child(k)
			if cap == HIDE:
				_keep(k, "vis", k.visible)
				k.visible = false
			continue
		var pair := HBoxContainer.new()
		GameTheme.set_sep(pair, 5)
		pair.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pair.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var name_l := Label.new()
		GameTheme.set_font(name_l, 1)
		name_l.add_theme_color_override(&"font_color", CARD_INK)
		name_l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		pair.add_child(name_l)
		pair.add_child(k)
		(col if cap.begins_with("=") else facts).add_child(pair)
		said.append([i, name_l, pair])
	facts.visible = facts.get_child_count() > 0
	var rule: ColorRect = null
	if line:
		rule = ColorRect.new()
		rule.color = Color(CARD_INK, 0.35)
		col.add_child(rule)
	for c: Control in [box, col, lead, facts, rule]:
		if c != null:
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(col)
	row.add_child(box)
	var card := {"box": box, "facts": facts, "line": rule, "kids": kids, "said": said}
	_keep(row, "card", card)
	return card

## A part without its desktop column's width, on one line, whole.
static func _loose(k: Control) -> void:
	_keep(k, "sfh", k.size_flags_horizontal)      # a bar too: cards() sets it for every part
	if not (k is Label or k is BoxContainer):
		return
	_keep(k, "min", k.custom_minimum_size)
	k.custom_minimum_size.x = 0.0
	if k is Label:
		var l := k as Label
		_keep(l, "aw", l.autowrap_mode)
		_keep(l, "clip", l.clip_text)
		_keep(l, "ovr", l.text_overrun_behavior)
		_keep(l, "ha", l.horizontal_alignment)
		l.clip_text = false
		l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		l.autowrap_mode = TextServer.AUTOWRAP_OFF

static func _text_w(k: Control) -> float:
	if not k is Label:
		return k.get_combined_minimum_size().x
	var l := k as Label
	return ceilf(l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x) + 1.0

## The words a part shows ("" = nothing to show). A bar counts as shown unless the page made it clear.
static func _said(k: Control) -> String:
	if k is Label:
		return (k as Label).text.strip_edges()
	if k is Range:
		return "bar" if k.self_modulate.a > 0.0 else ""
	for ch in k.get_children():
		if ch is Label and (ch as Label).text != "":
			return (ch as Label).text
	return ""

## The row's parts back in it, in their order.
static func _uncard(row: Control, card: Dictionary) -> void:
	for k in card.kids:
		if is_instance_valid(k):
			if k.get_parent() != null:
				k.get_parent().remove_child(k)
			row.add_child(k)
	if is_instance_valid(card.box):
		if card.box.get_parent() == row:
			row.remove_child(card.box)
		card.box.queue_free()

## fit() again until nothing changes: a part that wrapped can let its row fit, or make a neighbour need it.
static func settle(c: Control, w: float) -> void:
	for _pass in 4:
		if fit(c, w) == 0:
			return

## Reflow `c` to fit `w` screen px across. Returns how many nodes it changed this call.
static func fit(c: Control, w: float) -> int:
	if c == null:
		return 0                         # hidden parts too: a detail box the page shows later must already fit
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
			# Claim the whole width: a wrapped label has almost no minimum, so in a flowed row a neighbour would squeeze
			# it into a sliver that breaks words ("professiona / l"). Full width puts it on a line of its own.
			_keep(l, "min", l.custom_minimum_size)
			l.custom_minimum_size.x = w
			n += 1
		elif l.autowrap_mode == TextServer.AUTOWRAP_OFF and (l.clip_text or l.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
			# A clipped or "..."-trimmed cell (table cells, news lines, the status line): wrap it in its own width
			# instead, so no text is cut short on a phone (the row grows a line).
			_keep(l, "aw", l.autowrap_mode)
			_keep(l, "clip", l.clip_text)
			_keep(l, "ovr", l.text_overrun_behavior)
			l.clip_text = false
			l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			n += 1
		return n
	if not (c is Container) and c.clip_contents:
		return n                         # a free-placed clipped strip (the Exchange ticker): it scrolls itself
	var wrapped := false
	if c is HBoxContainer:
		var d: Dictionary = c.get_meta(META, {})
		if d.has("wrap") and not (is_instance_valid(d.wrap) and (d.wrap as Node).get_parent() == c):
			d.erase("wrap")              # the page cleared the row (EconUI.clear): the wrapper went with its parts
			if d.is_empty():
				c.remove_meta(META)
		wrapped = d.has("wrap")
		if not wrapped and c.get_combined_minimum_size().x > w + 0.5:
			if EUI.held(c):
				put_off += 1
			else:
				_wrap(c as HBoxContainer)
				wrapped = true
				n += 1
	if not (c.get_meta(META, {}) as Dictionary).has("grow") and ((c is Container and c.get_parent() is BaseButton) \
			or (c is ScrollContainer and c.get_parent() is Control and not (c.get_parent() is Container))):
		_hold_parent(c as Container)    # a row anchored inside a list button / an inner list in a plain slot: the parent grows with it
	var inner := w
	if c is PanelContainer:
		var sb := c.get_theme_stylebox(&"panel")
		if sb != null:
			inner -= sb.get_minimum_size().x  # what PanelContainer itself adds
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
		# A grid that fits keeps its uneven columns: a cell wider than the even share already fits its own column, and
		# squeezing it to the share would wrap a one-word button mid-word ("Househo / ld"). Only a grid still too
		# wide at one column fits its cells to the share.
		var fits := g.get_combined_minimum_size().x <= w + 0.5
		for ch in g.get_children():
			if ch is Control:
				n += fit(ch, maxf(share, (ch as Control).get_combined_minimum_size().x if fits else 1.0))
		return n
	var horiz: bool = c is BoxContainer and not (c as BoxContainer).vertical and not wrapped
	for ch in c.get_children():
		if ch is Control and not (ch as Control).top_level:
			# In a row that fits, every part already fits its share; buttons and scrolls inside still need the phone floor.
			n += fit(ch, inner if not horiz else maxf((ch as Control).get_combined_minimum_size().x, 1.0))
	# A frame still a little too wide (its margins came out bigger than counted): fit the inside again, narrower by the excess.
	if (c is PanelContainer or c is MarginContainer) and inner < w:
		var extra := c.get_combined_minimum_size().x - w
		if extra > 0.5:
			for ch in c.get_children():
				if ch is Control and not (ch as Control).top_level:
					n += fit(ch, maxf(inner - extra, 1.0))
	return n

## Put back every value fit() changed under `c` (desktop layout again).
static func restore(c: Node) -> void:
	if c is Control and c.has_meta(META):
		var d: Dictionary = c.get_meta(META)
		if d.has("grow") and (c as Control).minimum_size_changed.is_connected(d.grow):
			(c as Control).minimum_size_changed.disconnect(d.grow)
		if d.has("wrap"):
			_unwrap(c as Control, d.wrap)
		if d.has("card"):
			_uncard(c as Control, d.card)
		if d.has("vis"):
			(c as Control).visible = bool(d.vis)
		if d.has("ha"):
			(c as Label).horizontal_alignment = int(d.ha)
		if d.has("cols"):
			(c as GridContainer).columns = int(d.cols)
		if d.has("vs"):
			(c as ScrollContainer).vertical_scroll_mode = int(d.vs)
		if d.has("aw"):
			(c as Label).autowrap_mode = int(d.aw)
		if d.has("clip"):
			(c as Label).clip_text = bool(d.clip)
		if d.has("ovr"):
			(c as Label).text_overrun_behavior = int(d.ovr)
		if d.has("baw"):
			(c as Button).autowrap_mode = int(d.baw)
		if d.has("sfh"):
			(c as Control).size_flags_horizontal = int(d.sfh)
		if d.has("sfv"):
			(c as Control).size_flags_vertical = int(d.sfv)
		if d.has("min"):
			# A scale-tagged minimum (GameTheme.set_min) is re-derived at today's scale; else the kept value.
			var cc := c as Control
			cc.custom_minimum_size = Vector2(cc.get_meta(&"gt_min")) * GameTheme.ui_scale if cc.has_meta(&"gt_min") \
				else Vector2(d["min"])
		c.remove_meta(META)
	for ch in c.get_children():
		restore(ch)

## The node that holds a row's parts: the row itself, or its PhoneWrap while wrapped (page code that walks a row's
## children by index goes through this).
static func parts(row: Node) -> Node:
	if row.get_child_count() == 1 and row.get_child(0) is HFlowContainer and row.has_meta(META) \
			and (row.get_meta(META) as Dictionary).get("wrap") == row.get_child(0):
		return row.get_child(0)
	return row

## A container placed by anchors inside a Button (a table row inside its list Button) does not size that
## button: once fit() can make the row taller (it wraps, a cell wraps), the parent's minimum height follows the row's.
static func _hold_parent(c: Container) -> void:
	var p := c.get_parent() as Control
	_keep(p, "min", p.custom_minimum_size)
	var base := p.custom_minimum_size.y
	var grow := func() -> void:
		if is_instance_valid(p) and is_instance_valid(c):
			# Stretched top to bottom: the parent must hold min + both offsets; anchored to the top: offset_top + min.
			var y := c.get_combined_minimum_size().y + c.offset_top \
				- (c.offset_bottom if c.anchor_bottom - c.anchor_top > 0.5 else 0.0)
			if absf(p.custom_minimum_size.y - maxf(base, y)) > 0.5:
				p.custom_minimum_size = Vector2(p.custom_minimum_size.x, maxf(base, y))
	c.minimum_size_changed.connect(grow)
	_keep(c, "grow", grow)
	grow.call()

## Move an over-wide row's parts, in order, into an HFlowContainer that is its only child (same gaps).
static func _wrap(h: HBoxContainer) -> void:
	var f := HFlowContainer.new()
	f.name = &"PhoneWrap"
	f.mouse_filter = Control.MOUSE_FILTER_IGNORE
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sep := h.get_theme_constant(&"separation")
	f.add_theme_constant_override(&"h_separation", sep)
	f.add_theme_constant_override(&"v_separation", maxi(sep, GameTheme.px(1)))
	var kids := h.get_children()
	for ch in kids:
		h.remove_child(ch)
		f.add_child(ch)
	h.add_child(f)
	_keep(h, "wrap", f)

## Put a wrapped row's parts back where the wrapper sits, in order (parts the page added meanwhile stay after them).
static func _unwrap(h: Control, f) -> void:
	if not (is_instance_valid(f) and (f as Node).get_parent() == h):
		return
	var at := (f as Node).get_index()
	for ch in (f as Node).get_children():
		(f as Node).remove_child(ch)
		h.add_child(ch)
		h.move_child(ch, at)
		at += 1
	h.remove_child(f)
	(f as Node).queue_free()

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
