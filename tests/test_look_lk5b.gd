extends RefCounted
## Lane look-lk5b (LK5 follow-up: six UI problems in files LK5 did not own). "Clean and bright": nothing covers an
## open panel, nothing overlaps, readable text, tooltips that say what the button does.
##  1. The "Board at Dock 1" box stands beside the open Dock panel, never on it, at every window size.

const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const BoardPanel = preload("res://ui/transport/board_panel.gd")

## The open Dock panel's screen rect at each window size (measured on the BASE transport QA shots; 1366 and 2560 are
## the 1280 panel right-anchored at scale 2 / doubled at scale 4).
const DOCK_RECTS := {
	Vector2(1280, 720): Rect2(650, 98, 620, 277),
	Vector2(1366, 768): Rect2(736, 98, 620, 277),
	Vector2(1920, 1080): Rect2(975, 148, 930, 414),
	Vector2(2560, 1440): Rect2(1300, 196, 1240, 553),
	Vector2(393, 852): Rect2(78, 95, 307, 137),
	Vector2(320, 568): Rect2(5, 95, 303, 137),
}

# --- 1. Board box beside the Dock panel -------------------------------------------------------------------------

## A real Board window at window size vp's UI scale, filled the way the QA's "waiting at dock" step shows it.
func _board_box(t, vp: Vector2) -> Array:
	var k: int = GameTheme.scale_for(vp)
	GameTheme.ui_scale = k
	var bp = BoardPanel.new()
	t.root.add_child(bp)
	GameTheme.ui_scale = k
	bp.root.theme = GameTheme.get_theme(k)
	GameTheme.rescale_tree(bp.root)
	bp._w = clampi(int(vp.x / k) - 2 * BoardPanel.MARGIN - 8, 120, BoardPanel.WIDE)
	GameTheme.set_min(bp.status, Vector2(bp._w, 0))
	GameTheme.set_min(bp.note, Vector2(bp._w, 0))
	bp.title.text = "Board at Dock 1"
	bp.status.text = "Waiting at dock (River barge)"
	bp.note.text = "Already aboard."
	var b := Button.new()
	b.theme_type_variation = &"GameButton"
	b.text = "Board for Dock 2"
	GameTheme.set_font(b, 1)
	GameTheme.set_min(b, Vector2(bp._w, 0))
	bp.list_box.add_child(b)
	return [bp, bp.panel.get_combined_minimum_size()]

func scene_test_lk5b_board_box_never_covers_the_dock_panel(t) -> void:
	var keep := GameTheme.ui_scale
	for vp: Vector2 in DOCK_RECTS:
		var r: Array = _board_box(t, vp)
		var bp = r[0]
		var box: Vector2 = r[1]
		var dock: Rect2 = DOCK_RECTS[vp]
		var scr := Rect2(Vector2.ZERO, vp)
		var gap := BoardPanel.AVOID_GAP * GameTheme.ui_scale
		var free: Rect2 = BoardPanel.free_rect(scr, dock, box, gap)
		var at := Rect2(free.position + (free.size - box) * 0.5, box)    # the CenterContainer centres the box
		t.check(free != scr, "%s: a free side beside the Dock panel was found (box %s)" % [vp, box])
		t.check(not at.intersects(dock), "%s: box %s does not touch the Dock panel %s" % [vp, at, dock])
		t.check(scr.encloses(at), "%s: box %s is on screen" % [vp, at])
		bp.free()
	# Nothing to avoid: centred on the whole window, as before.
	var scr2 := Rect2(0, 0, 1280, 720)
	t.check(BoardPanel.free_rect(scr2, Rect2(), Vector2(400, 160), 12) == scr2, "no panel: the whole window")
	# A window too small for both: the whole window (the old centred box), never an off-screen spot.
	t.check(BoardPanel.free_rect(scr2, Rect2(0, 0, 1280, 700), Vector2(400, 160), 12) == scr2, "no free side: whole window")
	GameTheme.ui_scale = keep

## In the scene: avoid(panel) moves the box's CenterContainer to the free side; the box laid out there is off the panel.
func scene_test_lk5b_board_box_avoid_moves_the_center(t) -> void:
	var keep := GameTheme.ui_scale
	var r: Array = _board_box(t, Vector2(1280, 720))
	var bp = r[0]
	var host := Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	t.root.add_child(host)
	var dock := PanelContainer.new()
	host.add_child(dock)
	var vs: Vector2 = bp.root.size
	dock.position = Vector2(vs.x * 0.5, vs.y * 0.12)
	dock.size = Vector2(vs.x * 0.48, vs.y * 0.4)
	bp.visible = true
	bp.avoid(dock)
	var c: CenterContainer = bp.center
	var cr := Rect2(Vector2(c.offset_left, c.offset_top), vs + Vector2(c.offset_right - c.offset_left, c.offset_bottom - c.offset_top))
	var box: Vector2 = bp.panel.get_combined_minimum_size()
	var at := Rect2(cr.position + (cr.size - box) * 0.5, box)
	t.check(not at.intersects(dock.get_global_rect()), "box %s clear of the panel %s (window %s)" % [at, dock.get_global_rect(), vs])
	t.check(c.offset_left != 0.0 or c.offset_right != 0.0 or c.offset_top != 0.0 or c.offset_bottom != 0.0,
		"the centre moved off the whole window")
	dock.visible = false
	bp._place()
	t.check(c.offset_left == 0.0 and c.offset_right == 0.0 and c.offset_top == 0.0 and c.offset_bottom == 0.0,
		"panel closed: centred on the whole window again")
	bp.free()
	host.free()
	GameTheme.ui_scale = keep
