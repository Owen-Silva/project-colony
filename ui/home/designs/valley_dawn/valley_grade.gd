extends "res://game/art/grade.gd"
## The shared warm grade + campfire lights (game/art/grade.gd), driven by Valley Dawn's morning instead
## of the sim clock: `morning` 0 = blue hour (some dark, the fire's light cuts through it), 1 = golden
## light. The loop eases morning 0 -> 1 -> 0, so tint and darkness meet themselves at the loop point.

var morning := 0.0

static func tint_at(m: float) -> Color:
	var blue := P.TINT_NIGHT.lerp(P.TINT_DAWN, 0.5)
	var gold := P.TINT_DAY.lerp(P.BRASS[3], 0.35)
	if m < 0.5:
		return blue.lerp(P.TINT_DAWN, m * 2.0)
	return P.TINT_DAWN.lerp(gold, (m - 0.5) * 2.0)

static func dark_at(m: float) -> float:
	return 0.3 * pow(1.0 - clampf(m, 0.0, 1.0), 1.5)

func _process(delta: float) -> void:
	super(delta)
	mat.set_shader_parameter("tint", tint_at(morning))
	mat.set_shader_parameter("darkness", dark_at(morning))
	mat.set_shader_parameter("warmth", 1.0 + 0.6 * morning)
