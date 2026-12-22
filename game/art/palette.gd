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
## Look-lk3 ground ramps (new names; the tones above stay as they are). Picked through the warm day grade
## (grade.gdshader: +red, -blue, +saturation, TINT_DAY) so they land on screen as a clean lawn green (~hue 105):
## here, before the grade, they look cooler than they play.
const LAWN := [Color("#296355"), Color("#429062"), Color("#64b269"), Color("#87cb7a"), Color("#bae8aa")]
## Look-lk3 water: a Tiny Swords teal, picked through the same day grade (on screen ~#1d566e, #24718a, #3195a8,
## #42aab5, #8fd8d2); the old WATER ramp stays for everything else (shallows, foam, art).
const TEAL := [Color("#1b567d"), Color("#2671a2"), Color("#3495c7"), Color("#45abd7"), Color("#8cdbfe")]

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
## Look-lk1 homes: era-stage and variant ramps (dark -> light, light from the top-left). Roofs 5 tones, walls 4
## tones (drop-in for CANVAS: [1] eave shadow, [2] body, [3] lit specks).
const THATCH_OLD := [Color("#3f3528"), Color("#6b5a3f"), Color("#94805a"), Color("#b9a77a"), Color("#ddd0a4")]
const SHAKE := [Color("#3a2528"), Color("#5c3b33"), Color("#80583f"), Color("#a57a52"), Color("#c9a173")]
const SLATE := [Color("#1f2433"), Color("#353d52"), Color("#4f5a72"), Color("#73809a"), Color("#a3afc2")]
const TILE_OCHRE := [Color("#4a2a1c"), Color("#7a4529"), Color("#a8663a"), Color("#cf8f52"), Color("#ecbd82")]
const TILE_BROWN := [Color("#3b1a1f"), Color("#5e2a2a"), Color("#874036"), Color("#ad5f48"), Color("#d28c68")]
const ROOF_CHARCOAL := [Color("#1b1d24"), Color("#2c2f3a"), Color("#434755"), Color("#61677a"), Color("#8d94a6")]
const BRICK := [Color("#3d1c1f"), Color("#6b2f2a"), Color("#94443a"), Color("#b9654f"), Color("#d99577")]
const SANDSTONE := [Color("#4a3a35"), Color("#7d6450"), Color("#ad8f6a"), Color("#d2b78c"), Color("#eedcb4")]
const DAUB := [Color("#6e5236"), Color("#a5814f"), Color("#cfac74"), Color("#ead19c")]
const LIMEWASH := [Color("#7f7a6c"), Color("#bdb7a3"), Color("#e9e3cf"), Color("#fdfaee")]
const PLASTER_ROSE := [Color("#80585a"), Color("#bb8a82"), Color("#e2b8a8"), Color("#f6dbcb")]
const PLASTER_SAGE := [Color("#56634f"), Color("#8a9c80"), Color("#b9c9aa"), Color("#dfe9d0")]
const SIDING_BLUE := [Color("#3c4f66"), Color("#6683a0"), Color("#93b0c8"), Color("#c3d8e6")]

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
const UI_TEXT_MUTED := Color("#5b4034")  # look-lk5 #13: secondary text on parchment (~6.8:1 on PARCHMENT[2]; the old #7d5c47 was ~4.3:1)
const UI_DIM := Color(0.11, 0.07, 0.13, 0.72)  # console/tooltip backdrop

# --- Grade (day/night tint keys used by game/art/grade.gdshader) ------------------------------
const TINT_DAWN := Color("#ffd0b0")
const TINT_DAY := Color("#fff6e6")
const TINT_DUSK := Color("#ffb07a")
const TINT_NIGHT := Color("#4a5a9a")

# --- Night-safe twins (look-lk2b) ------------------------------------------------------------
# grade.gdshader lights any pixel in a window band whose chromaticity sits within 0.12 of the glass keys
# (FIRE[2..4]), so warm thatch, canvas, sandstone and brass round a window glowed at night like glass. Each
# twin ramp is its ramp with those tones nudged just past 0.13 from every key (dE94 1.1-5.0: the same
# material by day). buildings.gd _glass_safe swaps them into a lit sprite, so only real glass glows.
const THATCH_GS := [Color("#5c3f2a"), Color("#936d3d"), Color("#c59c53"), Color("#ecca6c"), Color("#fde598")]
const THATCH_OLD_GS := [Color("#3f3528"), Color("#6b5a3f"), Color("#94805a"), Color("#bba572"), Color("#d5d4b4")]
const CANVAS_GS := [Color("#816a5c"), Color("#aea294"), Color("#d9cfb9"), Color("#f6ecd2")]
const SANDSTONE_GS := [Color("#4a3a35"), Color("#7d6450"), Color("#ad8f6a"), Color("#d6b788"), Color("#e6dec4")]
const DAUB_GS := [Color("#6e5236"), Color("#a5814f"), Color("#cfac74"), Color("#eecf94")]
const CLOTH_CREAM_GS := [Color("#7a6656"), Color("#bb9d7a"), Color("#dcd5bc"), Color("#fbf1d8")]
const BRASS_GS := [Color("#5e3424"), Color("#a16530"), Color("#de9c2a"), Color("#ffd86b"), Color("#f7f5d1")]
const SAND_GS := [Color("#9c6b4a"), Color("#c99a62"), Color("#e6c587"), Color("#fcdf9a")]
const WHEAT_GS := [Color("#6e4a26"), Color("#b27e21"), Color("#deb95c"), Color("#f8e08a")]
const PARCHMENT_GS := [Color("#a98a62"), Color("#d3b885"), Color("#f8d59c"), Color("#faf0d2")]
## lv-port: the levels ramp TAN (levels_art / levels_ladder) brings a cream top tone that reads as glass; same twin rule.
const TAN_GS := [Color("#5b3b36"), Color("#8c6248"), Color("#b98d5c"), Color("#dbb47c"), Color("#f7d69a")]
## LK4: quay flagstones (harbour yard), cool grey-buff, light from the top-left.
const FLAGSTONE := [Color("#3e3b4a"), Color("#5f5b68"), Color("#8a848a"), Color("#b3aca6"), Color("#d6cfc6")]
## LK6: ambient campfire smoke puffs (the title's smoke: WOOL shade up to warm white, light from the top-left).
const SMOKE := [Color("#7c7590"), Color("#b9b3c6"), Color("#fbf1d8"), Color("#fff8ea")]
## LK6: dawn mist banks, 3 cel tones (WOOL shade underneath, WOOL mid, CLOTH_CREAM lit rim top-left).
const MIST := [Color("#b9b3c6"), Color("#e6e2ea"), Color("#fbf1d8")]

## Ramp tone by fractional index (0 = darkest). Clamped.
static func tone(ramp: Array, i: int) -> Color:
	return ramp[clampi(i, 0, ramp.size() - 1)]

# --- Building levels (v0.2.4 LV-E; game/art/levels_art.gd draws L3-L7) ------------------------
# Materials by stage: brick + slate (s3), tan brick (s4 early), concrete (s4 late), curtain glass (s6),
# white ceramic + violet glass + solar (s8). L7 is bright solarpunk, never dark neon.
## merge lv-port: BRICK and SLATE are main's look-lk1 ramps above (same names, near-identical tones); the levels
## block's own copies were dropped so the script parses. Levels art draws with them.
const TAN := [Color("#5b3b36"), Color("#8c6248"), Color("#b98d5c"), Color("#dbb47c"), Color("#f1d9a4")]
const CONCRETE := [Color("#36324a"), Color("#5a5668"), Color("#85808e"), Color("#b0aaa8"), Color("#d9d2c4")]
const GLASS := [Color("#16284a"), Color("#1d4676"), Color("#2a6ea4"), Color("#4a9fcb"), Color("#90d5e6"), Color("#ddf6f2")]
const SCIFI := [Color("#1a1c46"), Color("#2a3478"), Color("#3c56a8"), Color("#5a8ccd"), Color("#9ccff0"), Color("#e4f5ff")]
const CERAMIC := [Color("#57546e"), Color("#9590a6"), Color("#c9c4cf"), Color("#e9e3e0"), Color("#fdf8ef")]
const SOLAR := [Color("#131a3c"), Color("#22316c"), Color("#3a56a0")]

# Reserved light colours: lit glass, light strips, grow lights, beacons. ONLY level sprites may use them; the grade
# pass lights every pixel that matches one at night (grade.gdshader key_*; tests/test_levels_art.gd checks that no
# other sprite contains one).
const LIT := Color("#ffc984")          # lit window glass
const LIT_HI := Color("#fffaca")       # its highlight
const NEON_LO := Color("#1d8bb0")      # a strip's dark edge (not keyed)
const NEON_MID := Color("#5ce6f5")
const NEON_HI := Color("#d2fffa")
const GROW := Color("#ff8fe0")         # vertical-farm grow lights
const BEACON := Color("#ff6b5b")       # aviation beacons
const KEYED := [LIT, LIT_HI, NEON_MID, NEON_HI, GROW, BEACON]
