extends "res://film/shot_b.gd"
## Rough cut ("The Last Ship"): the wreck at night, back in the present. Shot B's world, props and two-shot, re-timed.
##   s4w: the quick cut back from the battle. CHILD: "What did they look like?" The old man doesn't answer.
##   s8:  the last scene. CHILD: "Will we ever go back up there?" A pause; his hand on the child's shoulder.
##        OLD MAN: "Not me." / "You will." The camera rises past them into the stars. Title: PROJECT COLONY.
## Segment id after "--" (seg=s4w | seg=s8); length from res://film/rough_cut.txt.
## Stand-ins (blocking): the hand on the shoulder is the old man's "mid" arm pose plus a 2 px lean; in s8 the child
## sits closer (x 164) and the lantern moves to his right so the hand can reach.

const RC = preload("res://film/rough_common.gd")

const S4W_CHILD := "What did they look like?"
const S8_CHILD := "Will we ever go back up there?"
const S8_OLD_A := "Not me."
const S8_OLD_B := "You will."
const S4W_T_CHILD := [0.5, 3.5]
const S8_T_CHILD := [1.2, 5.0]
const S8_T_HAND := 6.6           # the hand goes to the child's shoulder
const S8_T_OLD_A := [8.0, 10.2]
const S8_T_OLD_B := [11.0, 13.6]
const S8_RISE := [13.9, 17.8]    # Shot B's rise (T_UP), 0.8 s earlier
const S8_SKY_SHIFT := 0.8        # so the sky sweeps at 15.0 .. 16.8
const S8_TITLE := [16.6, 17.8]   # title fades in over the stars
const S8_OUT := [19.3, 20.0]     # everything to black
const S8_KID_X := 164.0
const S8_LANTERN_X := 198.0

var seg := "s8"
var nfr := 600
var end_layer: CanvasLayer
var end_black: ColorRect
var title_lbl: Label

func _ready() -> void:
	seg = RC.seg_id("s8")
	nfr = RC.frames(seg)
	print("ROUGH: seg=%s frames=%d" % [seg, nfr])
	super._ready()
	end_layer = CanvasLayer.new()
	end_layer.layer = 130
	add_child(end_layer)
	if seg == "s8":
		title_lbl = RC.title(end_layer)
	end_black = ColorRect.new()
	end_black.color = Color(0, 0, 0, 0)
	end_black.position = Vector2.ZERO
	end_black.size = Vector2(1920, 1080)
	end_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	end_layer.add_child(end_black)

func _process(d: float) -> void:
	if stage < 3:
		super._process(d)
		if stage == 3:
			_frame()          # the frame the clock starts on gets the close camera too
		return
	if stage > 3:
		return
	f += 1
	_frame()

func _frame() -> void:
	var t := (f - skip) / 30.0
	if not cut:
		cut = true
		m._set_zoom(ZOOM_CLOSE)
		if seg == "s8":
			_s8_layout()
	var rise := 0.0
	if seg == "s8":
		rise = smoothstep(S8_RISE[0], S8_RISE[1], t)
	cam = Vector2(wx, wy) + CAM_CLOSE + DRIFT * rise
	_pin()
	if f - skip >= nfr + 2:
		print("ROUGH: done seg=%s" % seg)
		get_tree().quit()
		stage = 4

## s8: the child sits closer and the lantern moves to his right, so the old man's hand can reach his shoulder.
func _s8_layout() -> void:
	var g := float(Props.GROUND)
	var lt: Texture2D = frames.get("lantern")
	for c in props.get_children():
		if c is Sprite2D and lt != null and (c as Sprite2D).texture == lt:
			var ly := Props.top_y(S8_LANTERN_X) + 1.0 - g
			(c as Sprite2D).position = Vector2(S8_LANTERN_X, ly)
			lantern_local = Vector2(S8_LANTERN_X, ly - 7.0)

func late() -> void:
	super.late()
	if m == null or stage < 3 or skip < 0:
		return
	var t := (f - skip) / 30.0
	if seg == "s4w":
		black.color.a = 1.0 if t < 0.04 else 0.0      # a hard cut in, no fade
	else:
		black.color.a = clampf(1.0 - (t - 0.05) / 0.45, 0.0, 1.0)
		if title_lbl != null:
			title_lbl.modulate.a = smoothstep(S8_TITLE[0], S8_TITLE[1], t)
		end_black.color.a = smoothstep(S8_OUT[0], S8_OUT[1], t)

func _animate(t: float) -> void:
	var br := int(fmod(t, 1.4) >= 0.7)
	var kb := int(fmod(t + 0.3, 1.0) >= 0.5)
	var blink_o := fmod(t + 0.4, 3.3) < 0.12
	var blink_k := fmod(t + 1.9, 2.7) < 0.12
	var g := float(Props.GROUND)
	var ox := Props.SEAT_OLD
	var pose := "idle"
	var look_o := false
	var kx := Props.SEAT_KID
	var look_k := false
	var sw := 0
	var ph := fmod(t, 1.0)
	var swing := 1 if ph < 0.25 else (0 if ph < 0.5 else (-1 if ph < 0.75 else 0))
	if seg == "s4w":
		# the child asks, legs swinging; the old man stays still, looking ahead (no answer)
		look_k = t >= S4W_T_CHILD[0]
		sw = swing if t < S4W_T_CHILD[1] else 0
	else:
		kx = S8_KID_X
		look_k = true                          # the child looks up
		sw = swing if t < S8_T_CHILD[0] else 0
		if t >= S8_T_HAND:
			pose = "mid"                       # STAND-IN: the hand on the shoulder
			ox += 2.0 * smoothstep(S8_T_HAND, S8_T_HAND + 0.4, t)
		look_o = t >= S8_RISE[0] - 0.4        # he looks up as the camera rises
	old_spr.texture = _old({"by": br, "blink": blink_o, "pose": pose, "look": look_o})
	old_spr.position = Vector2(ox, Props.top_y(Props.SEAT_OLD) + 1.5 - g).round()
	kid_spr.visible = true
	kid_spr.position = Vector2(kx, Props.top_y(kx) + 1.5 - g).round()
	kid_spr.texture = _kid({"by": kb, "blink": blink_k, "sw": sw, "look": look_k})
	kid_spr.offset = -Props.KID_SEAT
	villager.visible = false
	villager.position = props.position + VILLAGER[1]

## Shot B's late() calls this twice (child, then old man): swap in this segment's lines and times.
func _say(text: String, t: float, span: Array, anchor: Vector2, bias: float) -> void:
	if text == LINE_CHILD:
		if seg == "s4w":
			super._say(S4W_CHILD, t, S4W_T_CHILD, anchor, bias)
		else:
			super._say(S8_CHILD, t, S8_T_CHILD, anchor, bias)
	elif text == LINE_OLD and seg == "s8":
		super._say(S8_OLD_A, t, S8_T_OLD_A, anchor, bias)
		super._say(S8_OLD_B, t, S8_T_OLD_B, anchor, bias)

func _sky(t: float) -> void:
	if seg == "s4w":
		sky_layer.visible = false
		return
	super._sky(t + S8_SKY_SHIFT)
