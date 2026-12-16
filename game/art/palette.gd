extends RefCounted
## THE palette. Every colour in the game's art comes from here (recipes, shaders via uniforms, UI theme).
## Style rules (Project Colony art, phase 1):
## - Native tile = 32 px. Characters ~24-28 px tall, trees ~2-3 tiles tall, a 2x2 building ~64-80 px.
## - Silhouettes get a 1 px INK outline (2 screen px at the default 2x zoom = Tiny-Swords-weight lines).
## - Light comes from the top-left. Cel shading: 3-4 crisp tones per material, no soft gradients.
## - Ramps are hue-shifted: shadows lean cool (blue/purple), highlights lean warm (yellow). Never pure black/white.
## - Shadows on the ground are SHADOW (soft purple, translucent), never black.
## Ramps are dark -> light. Index 0 is the darkest tone that still reads as the material (INK is separate).

const INK := Color("#1d1728")          # outline ink (dark plum)
const INK_SOFT := Color("#3a2c44")     # inner lines, seams, small details inside a silhouette
const SHADOW := Color(0.16, 0.09, 0.24, 0.32)  # ground drop shadows
const WHITE := Color("#fff8ea")        # warm white (sparkles, eyes, foam cores)

# --- Ground ------------------------------------------------------------------------------
const GRASS := [Color("#2f5d43"), Color("#4a8a46"), Color("#6fae4c"), Color("#9ccc5a"), Color("#cfe07c")]
const FOREST_FLOOR := [Color("#22423a"), Color("#33603f"), Color("#4a7d44"), Color("#6c9a4c")]
const SAND := [Color("#9c6b4a"), Color("#c99a62"), Color("#e6c587"), Color("#f6e3ac")]
const DIRT := [Color("#4b2f33"), Color("#71483d"), Color("#966a4e"), Color("#b98c62")]
const FARMLAND := [Color("#3e2630"), Color("#5f3a35"), Color("#83553f"), Color("#a5744f")]
const GRAVEL := [Color("#4d4a5a"), Color("#6f6c78"), Color("#958f94"), Color("#bdb5ae")]
const STONE := [Color("#2c2f45"), Color("#474e69"), Color("#6b7690"), Color("#98a6b8"), Color("#cfd8de")]
const MOUNTAIN := [Color("#2a2638"), Color("#463e55"), Color("#675c72"), Color("#8e8191"), Color("#b9aaa8")]
const ICE := [Color("#5d7fb0"), Color("#8db4da"), Color("#bfe0f0"), Color("#eef9fb")]
const WATER := [Color("#1e3f6e"), Color("#24609a"), Color("#2f86b6"), Color("#56b3cf"), Color("#a8e6e4")]
const FOAM := Color("#eafbf4")

# --- Plants ------------------------------------------------------------------------------
const LEAF := [Color("#1c3b3f"), Color("#245a48"), Color("#33804f"), Color("#57a854"), Color("#9bd164")]
const LEAF_AUTUMN := [Color("#4a2534"), Color("#8a3a35"), Color("#c4643a"), Color("#e89a45"), Color("#f7cf6a")]
const PINE := [Color("#16303a"), Color("#1f4c47"), Color("#2b6b52"), Color("#46905a"), Color("#7cb862")]
const BARK := [Color("#2e1d2a"), Color("#4f3032"), Color("#77493b"), Color("#9e6b4b")]
const BERRY := [Color("#4e1236"), Color("#93204a"), Color("#d83c5a"), Color("#ff8a96")]
const FLOWER := [Color("#ffe066"), Color("#ff9ec4"), Color("#9fd8ff"), Color("#fff8ea")]
const WHEAT := [Color("#6e4a26"), Color("#b0802f"), Color("#e2b544"), Color("#f8e08a")]

# --- Built things --------------------------------------------------------------------------
const WOOD := [Color("#3f2330"), Color("#6b3d36"), Color("#9a6242"), Color("#c98d55"), Color("#ecbd78")]
const PLANK := [Color("#5a3530"), Color("#8f5b3c"), Color("#c18950"), Color("#e7b673")]
const THATCH := [Color("#5c3f2a"), Color("#93692f"), Color("#c99a3f"), Color("#ecca6c"), Color("#fbe9a6")]
const ROOF := [Color("#4a1f33"), Color("#7e2c3a"), Color("#b5443e"), Color("#de7449"), Color("#f4a868")]
const CANVAS := [Color("#7d6a5c"), Color("#b4a088"), Color("#ddcdaf"), Color("#f6ecd2")]
const METAL := [Color("#2c2f45"), Color("#555c78"), Color("#8b94ad"), Color("#c9d2df"), Color("#f2f6f8")]
const ROPE := [Color("#6b4a2e"), Color("#a67b45"), Color("#d6ad6a")]

# --- Fire and light ------------------------------------------------------------------------
const FIRE := [Color("#7a1f2a"), Color("#d4432c"), Color("#f2862e"), Color("#ffc94a"), Color("#fff3b8")]
const EMBER := Color("#ff9a3c")
const GLOW := Color("#ffb45a")         # campfire light colour (used by the grade/light pass)

# --- Creatures and people ------------------------------------------------------------------
const SKIN := [Color("#6e3b36"), Color("#a8634a"), Color("#d99a72"), Color("#f4c9a0")]
const HAIR := [Color("#2b1c24"), Color("#553128"), Color("#8a5232"), Color("#b97c45")]
const CLOTH_TEAL := [Color("#1d3a4a"), Color("#245f6e"), Color("#2f8c8e"), Color("#5cbfa8")]   # colonists
const CLOTH_CREAM := [Color("#7a6656"), Color("#b5a184"), Color("#e2d3b2"), Color("#fbf1d8")]
const CLOTH_RED := [Color("#4a1730"), Color("#8c2438"), Color("#c93f3f"), Color("#f07a55")]    # the hero
const LEATHER := [Color("#3b2330"), Color("#66393a"), Color("#935a45"), Color("#bd8259")]
const WOOL := [Color("#7c7590"), Color("#b9b3c6"), Color("#e6e2ea"), Color("#fffbf4")]
const SHEEP_FACE := [Color("#2a2433"), Color("#463c50"), Color("#665a70")]
const STALKER := [Color("#1a1530"), Color("#2f2550"), Color("#4c3a78"), Color("#7b5fae")]
const EYE_GLOW := Color("#ffe27a")

# --- UI --------------------------------------------------------------------------------------
const PARCHMENT := [Color("#a98a62"), Color("#d3b885"), Color("#ecd9ac"), Color("#faf0d2")]
const UI_WOOD := [Color("#3a2130"), Color("#5f3634"), Color("#8a5640"), Color("#b47c52"), Color("#d9a56c")]
const BRASS := [Color("#5e3424"), Color("#a3632a"), Color("#dc9e36"), Color("#ffd86b"), Color("#fff3bf")]
const HEALTH := [Color("#4d1229"), Color("#9c2340"), Color("#e0445a"), Color("#ff8a86")]
const STAMINA := [Color("#1e3f4a"), Color("#2b7a6e"), Color("#4fb586"), Color("#a6e39a")]
const UI_TEXT := Color("#2b1d24")      # dark text on parchment
const UI_TEXT_LIGHT := Color("#fbf1d8")  # light text on wood/ink
const UI_DIM := Color(0.11, 0.07, 0.13, 0.72)  # console/tooltip backdrop

# --- Grade (day/night tint keys used by game/art/grade.gdshader) ------------------------------
const TINT_DAWN := Color("#ffd0b0")
const TINT_DAY := Color("#fff6e6")
const TINT_DUSK := Color("#ffb07a")
const TINT_NIGHT := Color("#4a5a9a")

## Ramp tone by fractional index (0 = darkest). Clamped.
static func tone(ramp: Array, i: int) -> Color:
	return ramp[clampi(i, 0, ramp.size() - 1)]

# --- Building levels (v0.2.4 LV-E; game/art/levels_art.gd draws L3-L7) ------------------------
# Materials by stage: brick + slate (s3), tan brick (s4 early), concrete (s4 late), curtain glass (s6),
# white ceramic + violet glass + solar (s8). L7 is bright solarpunk, never dark neon.
const BRICK := [Color("#3b1d2d"), Color("#6a3033"), Color("#94463c"), Color("#b9634a"), Color("#d98b63")]
const TAN := [Color("#5b3b36"), Color("#8c6248"), Color("#b98d5c"), Color("#dbb47c"), Color("#f1d9a4")]
const CONCRETE := [Color("#36324a"), Color("#5a5668"), Color("#85808e"), Color("#b0aaa8"), Color("#d9d2c4")]
const SLATE := [Color("#20223a"), Color("#33395a"), Color("#4a5679"), Color("#687897"), Color("#8fa0ba")]
const GLASS := [Color("#16284a"), Color("#1d4676"), Color("#2a6ea4"), Color("#4a9fcb"), Color("#90d5e6"), Color("#ddf6f2")]
const SCIFI := [Color("#1a1c46"), Color("#2a3478"), Color("#3c56a8"), Color("#5a8ccd"), Color("#9ccff0"), Color("#e4f5ff")]
const CERAMIC := [Color("#57546e"), Color("#9590a6"), Color("#c9c4cf"), Color("#e9e3e0"), Color("#fdf8ef")]
const SOLAR := [Color("#131a3c"), Color("#22316c"), Color("#3a56a0")]

# Reserved light colours: lit glass, light strips, grow lights, beacons. ONLY level sprites may use them; the grade
# pass lights every pixel that matches one at night (grade.gdshader key_*; tests/test_levels_art.gd checks that no
# other sprite contains one).
const LIT := Color("#ffcd7c")          # lit window glass
const LIT_HI := Color("#fff0c4")       # its highlight
const NEON_LO := Color("#1d8bb0")      # a strip's dark edge (not keyed)
const NEON_MID := Color("#5ce6f5")
const NEON_HI := Color("#d2fffa")
const GROW := Color("#ff8fe0")         # vertical-farm grow lights
const BEACON := Color("#ff6b5b")       # aviation beacons
const KEYED := [LIT, LIT_HI, NEON_MID, NEON_HI, GROW, BEACON]
