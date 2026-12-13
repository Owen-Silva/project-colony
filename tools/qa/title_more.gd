extends RefCounted
## v021-fixup: the Create New World page (ui/title_menu.gd _page_create) folds World type, Start, sandbox rows,
## Citizens, Jobs, Seed, Difficulty and Planet name behind the "More options" toggle (node MoreOptions; the list
## is the ScrollContainer MoreOptionsBox, folded on every open). QA drivers press the toggle first, then wheel a
## row into the box's view before clicking it: real input only (a click on a row the box clips never lands).
## Use: const TitleMore := preload("res://tools/qa/title_more.gd") ... await TitleMore.open(qa)

const QaLib = preload("res://tools/qa/qa_lib.gd")

## Press "More options" (a real click) when the list is folded. True when the list shows afterwards.
static func open(qa, from: Node = null) -> bool:
	if qa.node("MoreOptionsBox", from) != null:
		return true
	var more := qa.node("MoreOptions", from) as Button
	if more == null:
		return false
	await qa.click(more)
	await qa.frames(3)
	return qa.node("MoreOptionsBox", from) != null

## True when c sits inside the folded-out list (so it needs open + reveal before a click).
static func inside(qa, c: Node, from: Node = null) -> bool:
	var box := qa.node("MoreOptionsBox", from, false) as Control
	return box != null and c != null and box.is_ancestor_of(c)

## Wheel over MoreOptionsBox until c's centre is inside the box's on-screen rect (or the viewport for a row outside
## the box). True when it is.
static func reveal(qa, c: Control, from: Node = null) -> bool:
	if c == null:
		return false
	var box := qa.node("MoreOptionsBox", from) as Control
	if box == null or not box.is_ancestor_of(c):
		return await qa.scroll_into_view(c)
	var vp: Rect2 = qa.tree.root.get_visible_rect().grow(-4.0)
	for i in 40:
		var r: Rect2 = QaLib.rect_of(box).grow(-2.0).intersection(vp)
		var p: Vector2 = QaLib.center_of(c)
		if r.has_point(p):
			return true
		await qa.wheel(r.get_center(), p.y < r.position.y, 1)
		await qa.frames(2)
	return false

## Open the list, find the visible node `nm` and wheel it into view. The node, or null when it is not there.
static func find(qa, nm: String, from: Node = null) -> Control:
	await open(qa, from)
	var c := qa.node(nm, from) as Control
	if c != null:
		await reveal(qa, c, from)
	return c
