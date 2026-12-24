extends RefCounted
## Lane gov-phone: what a player would call broken on a built screen, measured on its real controls: past the sides of
## the window, a button too small for a thumb, words cut short, a word broken in two, two things drawn over each other,
## the same sentence told twice. Used by tests/test_gov_phone.gd and tools/qa/gov_phone_qa.gd.

const GameTheme = preload("res://ui/game_theme.gd")
const WholeRows = preload("res://ui/whole_rows.gd")

## What the frames after a change do, now: a headless test has none. Smallest sizes from the leaves up, then places from
## the top down, a few times (a wrapped text is as tall as its width makes it), then the whole-rows look at every list.
static func lay(root: Node) -> void:
	for i in 6:
		_measure(root)
		_place(root)
	WholeRows.flush()

static func _measure(n: Node) -> void:
	if n is CanvasItem and not (n as CanvasItem).visible:
		return
	for ch in n.get_children():
		_measure(ch)
	if n is Control:
		(n as Control).update_minimum_size()
		(n as Control).minimum_size_changed.emit()

static func _place(n: Node) -> void:
	if n is CanvasItem and not (n as CanvasItem).visible:
		return
	if n is Control and not (n.get_parent() is Container):
		var c := n as Control
		var b := c.offset_bottom
		c.offset_bottom = b + 1.0
		c.offset_bottom = b
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for ch in n.get_children():
		_place(ch)

## Every shown label with words and every shown button under `n`.
static func leaves(n: Node, out: Array = []) -> Array:
	for ch in n.get_children():
		if ch is CanvasItem and not (ch as CanvasItem).visible:
			continue
		if (ch is Label and (ch as Label).text.strip_edges() != "") or ch is BaseButton:
			out.append(ch)
		leaves(ch, out)
	return out

static func say(c: Control) -> String:
	var tx: String = String(c.get("text")) if "text" in c else ""
	return "%s '%s' %s" % [c.name, tx.replace("\n", " / ").left(46), c.get_global_rect()]

## `c`'s box, or what of it its strip shows: a free-placed strip that cuts its own edges (the Exchange ticker) moves its
## words along by itself, so the words past its edge are not lost. The strip's own edges still count.
static func in_strip(c: Control) -> Rect2:
	var p := c.get_parent()
	while p is Control:
		if (p as Control).clip_contents and not p is Container:
			return c.get_global_rect().intersection((p as Control).get_global_rect())
		p = p.get_parent()
	return c.get_global_rect()

static func past(root: Node, w: float) -> Array:
	return leaves(root).filter(func(c: Control):
		var r := in_strip(c)
		return r.size.x > 0.0 and (r.position.x < -0.5 or r.end.x > w + 0.5)).map(say)

static func small(root: Node, art: float) -> Array:
	var lim := art * GameTheme.ui_scale - 0.5
	return leaves(root).filter(func(c: Control): return c is BaseButton and (c.size.x < lim or c.size.y < lim)).map(say)

static func text_w(l: Control, words: String) -> float:
	return l.get_theme_font(&"font").get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x

static func is_cut(l: Label) -> bool:
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return l.max_lines_visible >= 0 and l.get_line_count() > l.max_lines_visible
	if not l.clip_text and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING:
		return false
	for line in l.text.split("\n"):
		if text_w(l, line) > l.size.x + 1.0:
			return true
	return false

static func cut(root: Node) -> Array:
	return leaves(root).filter(func(c: Control): return c is Label and is_cut(c)).map(say)

## A wrapped label or button narrower than one of its words (a line may end after the hyphen of "anti-corruption").
static func broken(root: Node) -> Array:
	return leaves(root).filter(func(c: Control):
		if c.get("autowrap_mode") == null or int(c.get("autowrap_mode")) == TextServer.AUTOWRAP_OFF:
			return false
		var room := c.size.x
		if c is Button:
			room -= c.get_theme_stylebox(&"normal").get_minimum_size().x
		for word in String(c.get("text")).replace("-", "- ").replace("\n", " ").split(" ", false):
			if text_w(c, word) > room + 1.0:
				return true
		return false).map(say)

## The part of `c` its scroll lists show. Of a label only the lines it draws, not the empty rest of a taller box.
static func seen(c: Control) -> Rect2:
	var r := c.get_global_rect()
	if c is Label and (c as Label).vertical_alignment == VERTICAL_ALIGNMENT_TOP:
		var l := c as Label
		r.size.y = minf(r.size.y, float(l.get_line_count() * (l.get_line_height() + l.get_theme_constant(&"line_spacing"))))
	var p := c.get_parent()
	while p is Control:
		if p is ScrollContainer or (p as Control).clip_contents:
			r = r.intersection((p as Control).get_global_rect())
		p = p.get_parent()
	return r

static func over(root: Node) -> Array:
	var all := leaves(root)
	var out: Array = []
	for i in all.size():
		var a: Rect2 = seen(all[i])
		if not a.has_area():
			continue
		for j in range(i + 1, all.size()):
			if (all[i] as Node).is_ancestor_of(all[j]):
				continue
			var x := a.intersection(seen(all[j]))
			if x.size.x > 2.0 and x.size.y > 2.0:
				out.append("%s over %s" % [say(all[i]), say(all[j])])
	return out

## Sentences of four words or more that two shown labels both say.
static func twice(root: Node) -> Array:
	var had := {}
	var out: Array = []
	for c: Control in leaves(root):
		if not c is Label:
			continue
		for part in String((c as Label).text).replace("\n", ". ").split(". ", false):
			var k := part.strip_edges().trim_suffix(".").to_lower()
			if k.split(" ", false).size() < 4:
				continue
			if had.has(k) and not out.has(k):
				out.append(k)
			had[k] = true
	return out
