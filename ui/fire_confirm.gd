## simp-b item 8: the two-step confirm on the Fire buttons (Government > Works crew: Fire all, Fire all building
## staff, a building row's Fire staff; the building panel's Fire staff). The first press fires nothing: it swaps the
## button's words for the ask ("Fire all 12? Click again"). A second press within CONFIRM_S fires. Leaving the button
## or waiting CONFIRM_S puts the words back. Refreshes skip the text of an armed button (armed()) so the poll never
## wipes the ask. UI only: nothing is sent until the confirming press.
extends RefCounted

const CONFIRM_S := 3.0
const ASK_ALL := "Fire all %d? Click again"
const ASK_ONE := "Fire %d? Click again"

## The ask a Fire button shows after its first press; n = the people it would fire.
static func ask(n: int, all: bool) -> String:
	return (ASK_ALL if all else ASK_ONE) % n

## True when this press is the confirming one (do the action now). False = it armed b with the ask words.
static func press(b: Button, ask_text: String) -> bool:
	if armed(b):
		disarm(b)
		return true
	var seq: int = int(b.get_meta(&"confirm_seq", 0)) + 1
	b.set_meta(&"confirm_seq", seq)
	b.set_meta(&"confirm_text", b.text)
	b.set_meta(&"confirm_ms", Time.get_ticks_msec())
	b.text = ask_text
	# navy-n6: a WeakRef, not b itself: when the row / screen is freed before the timer ends, a lambda holding the freed
	# button logs "Lambda capture at index 0 was freed" as it runs; the weak ref just resolves to null.
	var wb: WeakRef = weakref(b)
	var off := func() -> void:
		var bb = wb.get_ref()
		if bb != null and is_instance_valid(bb) and int(bb.get_meta(&"confirm_seq", 0)) == seq:
			disarm(bb)
	b.mouse_exited.connect(off, CONNECT_ONE_SHOT)
	if b.is_inside_tree():
		b.get_tree().create_timer(CONFIRM_S).timeout.connect(off)
	return false

## True while b shows its ask (pressed once, not yet confirmed, left or timed out).
static func armed(b: Button) -> bool:
	if b == null or not b.has_meta(&"confirm_text"):
		return false
	if Time.get_ticks_msec() - int(b.get_meta(&"confirm_ms", 0)) > int(CONFIRM_S * 1000.0):
		disarm(b)                   # the timer could not run (b out of the tree): the ask has run out anyway
		return false
	return true

## Put b's own words back (no-op when it is not armed).
static func disarm(b: Button) -> void:
	if b == null or not b.has_meta(&"confirm_text"):
		return
	b.text = String(b.get_meta(&"confirm_text"))
	b.remove_meta(&"confirm_text")
	b.set_meta(&"confirm_seq", int(b.get_meta(&"confirm_seq", 0)) + 1)   # a pending timer or mouse-out does nothing now
