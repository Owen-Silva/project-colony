extends RefCounted
## Landing Day timeline. Everything that moves in the landing is a pure function of the cycle time
## `t` (seconds, 0..LOOP), so the scene can be drawn at any moment, twice at once (the crossfade) and
## tested without running frames. All positions are art px relative to the landing point G (the
## craft's foot point on the ground; +y = down the screen = towards the viewer in 3/4 view).
##
## One cycle:  approach glide (t < T_ARRIVE) -> hover + slow descent -> touchdown (T_TOUCH) ->
## engines spool down, steam -> ramp lowers -> supply crates drop out -> colonists step out, walk,
## stop and stretch -> idle -> crossfade (last FADE s): this landed state fades out while the
## approach state at (t - LOOP) fades in. At t = LOOP the drawn picture is exactly state(0): no seam.

const LOOP := 19.0
const FADE := 2.5
const START_H := 260.0                 # altitude (art px) at t = -FADE, the start of the fade-in
const START_OFF := Vector2(300, 30)    # ground offset from G at t = -FADE (comes in from the right)
const LIFT := 0.55                     # 3/4 view: the craft is drawn h * LIFT above its ground point...
const ZOOM := 0.55                     # ...and 1 + ZOOM * h / START_H times bigger (closer to the camera)
const T_ARRIVE := 4.6                  # glide ends over the pad at HOVER_H
const HOVER_H := 36.0
const T_TOUCH := 7.0
const T_SPOOL := 8.7                   # engines fully off
const RAMP := [8.0, 8.8]               # ramp lowers between these times
const SHADOW_SLANT := 0.2              # sun from the top left: the shadow slides right by h * this

# Supply crates: [kind, launch time, target offset from G]. They drop out of the hatch and hop.
const CRATES := [
	["crate", 8.75, Vector2(46, 20)],
	["barrel", 9.2, Vector2(64, 31)],
	["crate", 9.65, Vector2(38, 38)],
	["sack", 10.1, Vector2(60, 46)],
]
const CRATE_FLIGHT := 0.6

# Colonists: [who, exit time, target offset from G, final facing (+1 right / -1 left)].
const PEOPLE := [
	["hero", 10.3, Vector2(-30, 36), 1],
	["colonist", 10.85, Vector2(-62, 20), -1],
	["colonist", 11.4, Vector2(-4, 58), -1],
	["colonist", 11.95, Vector2(20, 50), 1],
]
const DOOR := Vector2(0, -3)           # where people appear (the hatch, on the craft's front face)
const RAMP_FOOT := Vector2(0, 17)      # where the ramp meets the grass
const WALK_SPEED := 26.0               # art px per second
const EMERGE := 0.25                   # fade-in time in the doorway
const STRETCH_DELAY := 0.25
const STRETCH_LEN := 1.6

static func smooth(a: float, b: float, x: float) -> float:
	return smoothstep(a, b, x)

## Crossfade weight of the incoming approach state at cycle time t (0 except in the last FADE s).
static func fade_w(t: float) -> float:
	return smoothstep(LOOP - FADE, LOOP, t)

## Craft ground offset from G (where its shadow sits when it lands).
static func craft_ground(t: float) -> Vector2:
	if t >= T_ARRIVE:
		return Vector2.ZERO
	var u := clampf((t + FADE) / (T_ARRIVE + FADE), 0.0, 1.0)
	var e := 1.0 - pow(1.0 - u, 3.0)
	return START_OFF * (1.0 - e)

## Craft altitude above the ground (art px). Negative for a moment = legs compressing at touchdown.
static func craft_alt(t: float) -> float:
	if t < T_ARRIVE:
		var u := clampf((t + FADE) / (T_ARRIVE + FADE), 0.0, 1.0)
		var e := 1.0 - pow(1.0 - u, 3.0)
		return lerpf(START_H, HOVER_H, e)
	if t < T_TOUCH:
		var v := (t - T_ARRIVE) / (T_TOUCH - T_ARRIVE)
		var bob := sin(v * TAU * 1.5) * 1.5 * (1.0 - v) * v * 4.0
		return HOVER_H * (1.0 - smoothstep(0.0, 1.0, v)) + bob
	var k := clampf((t - T_TOUCH) / 0.4, 0.0, 1.0)
	return -2.0 * sin(PI * k)

## Where the craft is drawn (offset from G) and how big, at t.
static func craft_draw(t: float) -> Array:
	var h := craft_alt(t)
	return [craft_ground(t) + Vector2(0, -h * (LIFT if h > 0.0 else 1.0)), 1.0 + ZOOM * maxf(h, 0.0) / START_H]

## Engine power 0..1 (flame length, nozzle heat drive).
static func power(t: float) -> float:
	if t < T_TOUCH:
		return 0.85 + 0.15 * smoothstep(T_ARRIVE - 1.0, T_ARRIVE + 0.5, t)
	return 1.0 - smoothstep(T_TOUCH, T_SPOOL, t)

## Nozzle heat 0..1: follows power down but cools slower (they glow red for a while).
static func heat(t: float) -> float:
	if t < T_TOUCH:
		return 1.0
	return 1.0 - smoothstep(T_TOUCH, T_SPOOL + 2.2, t)

## Thrust felt by the ground under the craft 0..1 (dust, grass bend, ground glow).
static func ground_thrust(t: float) -> float:
	return power(t) * clampf(1.0 - craft_alt(t) / 120.0, 0.0, 1.0)

## How flattened the grass ring stays after landing (0..1).
static func flattened(t: float) -> float:
	return smoothstep(5.2, 7.2, t) * 0.75

static func ramp(t: float) -> float:
	return smoothstep(RAMP[0], RAMP[1], t)

## Screen shake at touchdown (whole art px, tiny).
static func shake(t: float) -> Vector2:
	var k := (t - T_TOUCH) / 0.35
	if k < 0.0 or k > 1.0:
		return Vector2.ZERO
	var a := (1.0 - k) * 1.4
	return Vector2(roundf(sin(k * 47.0) * a), roundf(cos(k * 31.0) * a * 0.7))

## Crate i: {visible, pos (ground offset), lift (px above the ground), spin (rad), shadow 0..1}.
static func crate(i: int, t: float) -> Dictionary:
	var c: Array = CRATES[i]
	var t0: float = c[1]
	var target: Vector2 = c[2]
	if t < t0:
		return {"visible": false}
	var u := (t - t0) / CRATE_FLIGHT
	var from := DOOR + Vector2(0, 4)
	if u < 1.0:
		var p := from.lerp(target, u)
		var lift := 14.0 * sin(PI * u) + 6.0 * (1.0 - u)
		return {"visible": true, "pos": p, "lift": lift, "spin": (1.0 - u) * -1.2 * signf(target.x), "shadow": u}
	var b := (t - t0 - CRATE_FLIGHT) / 0.3          # one small bounce
	var lift2 := 3.0 * sin(PI * b) if b < 1.0 else 0.0
	return {"visible": true, "pos": target, "lift": lift2, "spin": 0.0, "shadow": 1.0,
		"landed": t - t0 - CRATE_FLIGHT}

## Walking path for person i: door -> ramp foot -> target.
static func _path(i: int) -> Array:
	return [DOOR, RAMP_FOOT, PEOPLE[i][2]]

static func _path_len(i: int) -> float:
	var p := _path(i)
	var a: Vector2 = p[0]
	var b: Vector2 = p[1]
	var c: Vector2 = p[2]
	return (b - a).length() + (c - b).length()

## Person i at t: {visible, pos, face (+1/-1), anim ("walk"|"stretch"|"idle"), frame time, alpha,
## on_ramp (drawn over the craft)}.
static func person(i: int, t: float) -> Dictionary:
	var spec: Array = PEOPLE[i]
	var t0: float = spec[1]
	if t < t0:
		return {"visible": false}
	var path := _path(i)
	var p0: Vector2 = path[0]
	var p1: Vector2 = path[1]
	var p2: Vector2 = path[2]
	var walk_t := _path_len(i) / WALK_SPEED
	var dt := t - t0
	var alpha := clampf(dt / EMERGE, 0.0, 1.0)
	if dt < walk_t:
		var d := dt * WALK_SPEED
		var seg0 := (p1 - p0).length()
		var pos: Vector2
		var dir: Vector2
		if d < seg0:
			pos = p0.lerp(p1, d / seg0)
			dir = p1 - p0
		else:
			var seg1 := (p2 - p1).length()
			pos = p1.lerp(p2, clampf((d - seg0) / seg1, 0.0, 1.0))
			dir = p2 - p1
		var face := 1 if dir.x > 0.5 else (-1 if dir.x < -0.5 else int(spec[3]))
		return {"visible": true, "pos": pos, "face": face, "anim": "walk", "ft": dt, "alpha": alpha,
			"on_ramp": d < seg0}
	var st := dt - walk_t - STRETCH_DELAY
	var anim := "idle"
	var ft := dt
	if st >= 0.0 and st < STRETCH_LEN:
		anim = "stretch"
		ft = st
	return {"visible": true, "pos": p2, "face": int(spec[3]), "anim": anim, "ft": ft, "alpha": alpha,
		"on_ramp": false}
