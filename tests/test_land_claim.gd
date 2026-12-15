extends RefCounted
## v0.2.3 LANDFIX (rc-review-player finding 1): a joiner's landing site is refused when the new home square
## (Defs.COLONY_RADIUS + Sim.LAND_HOME_SLACK round the site) meets any player's outpost claim, the reverse of Outposts'
## E_OVERLAP_OTHER. Before the fix only the site's 3x3 had to be outside every claim, so a site 60 tiles from an
## outpost centre landed a home square over about half that claim. The spread search and the one-shot pick use the
## same rule, so they still agree.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Outp = preload("res://sim/outposts.gd")

const R := Defs.OUTPOST_R
const HALF := Defs.COLONY_RADIUS + 6   # the home square half-size round a site (Sim.LAND_HOME_SLACK = 6)
const CAP := 200000

## An outpost row added straight to the colony (no placement checks): a blueprint claim. Returns the claim centre.
static func _put(c, cx: int, cy: int) -> Vector2i:
	var b: Dictionary = c._new_building("outpost", posmod(cx - 1, Defs.WORLD_W), cy - 1)
	c._add_building(b)
	for e: Dictionary in Outp.claims_of(c):
		if int(e["bid"]) == int(b["id"]):
			return e["c"]
	return Vector2i(-1, -1)

static func _clear3(s, t: Vector2i) -> bool:
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			if Outp.claim_owner(s, Vector2i(posmod(t.x + ox, Defs.WORLD_W), t.y + oy)) >= 0:
				return false
	return true

## True when no claim in the world meets the home square round t.
static func _square_clear(s, t: Vector2i) -> bool:
	for e: Dictionary in Outp.claims(s):
		if Outp._circle_square(e["c"], int(e["r"]), t, HALF):
			return false
	return true

func _run(s, ls: Dictionary) -> Vector2i:
	var n := 0
	while n < CAP:
		n += 1
		var got := Player.spread_step(s, ls, Player.spread_budget)
		if got != Player.SPREAD_WAIT:
			return got
	return Player.SPREAD_WAIT

func _game(sd: int):
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	return s

## The rule itself: a site whose 3x3 is clear but whose home square meets the claim is refused; the boundary is exact
## (circle to square, on tiles), and it holds across the world wrap.
func test_site_rule(t) -> void:
	var s = _game(1)
	var c = s.colony
	var cy: int = c.home.y + Defs.COLONY_RADIUS + R + 20
	if cy + R + 4 >= Defs.WORLD_H:
		cy = c.home.y - Defs.COLONY_RADIUS - R - 20
	var cc := _put(c, c.home.x, cy)
	t.check(cc.x >= 0, "outpost claim made at %s" % cc)
	var near := Vector2i(posmod(cc.x + 60, Defs.WORLD_W), cc.y)
	t.check(_clear3(s, near), "site 60 east: its 3x3 is outside the claim (the old rule passed it)")
	t.check(not Player._land_players_ok(s, near, [], []), "site 60 east refused: its home square covers the claim")
	var west := Vector2i(posmod(cc.x - 60, Defs.WORLD_W), cc.y)
	t.check(not Player._land_players_ok(s, west, [], []), "site 60 west refused")
	var edge := Vector2i(posmod(cc.x + HALF + R, Defs.WORLD_W), cc.y)
	t.check(not Player._land_players_ok(s, edge, [], []), "site HALF + R east refused (the square's edge touches the claim)")
	var past := Vector2i(posmod(cc.x + HALF + R + 1, Defs.WORLD_W), cc.y)
	t.check(Player._land_players_ok(s, past, [], []), "site HALF + R + 1 east accepted (clear of the claim)")
	# diagonal: the square's corner (HALF + 30, HALF + 30) away is sqrt(1800) > R = 42 from the centre; one closer meets it
	var diag := Vector2i(posmod(cc.x + HALF + 30, Defs.WORLD_W), cc.y + HALF + 30)
	if diag.y < Defs.WORLD_H:
		t.check(Player._land_players_ok(s, diag, [], []), "diagonal corner 30,30 past the square accepted")
		var diag2 := Vector2i(posmod(cc.x + HALF + 29, Defs.WORLD_W), cc.y + HALF + 30)
		t.check(not Player._land_players_ok(s, diag2, [], []), "diagonal corner 29,30 past the square refused (1741 <= 1764)")
	# the wrap: a claim at the east edge, a site just over it on the west side
	var s2 = _game(1)
	var cw := _put(s2.colony, Defs.WORLD_W - 10, cy)
	var wrap := Vector2i(50, cw.y)   # wrapped dx = 60
	t.check(_clear3(s2, wrap), "wrap site: its 3x3 is outside the claim")
	t.check(not Player._land_players_ok(s2, wrap, [], []), "wrap site 60 across the seam refused")
	t.check(Player._land_players_ok(s2, Vector2i(posmod(cw.x + HALF + R + 1, Defs.WORLD_W), cw.y), [], []),
			"wrap site HALF + R + 1 across the seam accepted")

## End to end: put an outpost claim 60 tiles east of where the joiner would land. The pick must move off it (its home
## square clear of every claim), the spread search must agree with the one-shot pick, and a claim far enough away
## must leave the pick where it was.
func test_pick_moves_off_claim(t) -> void:
	var was: bool = Player.land_water_on
	Player.land_water_on = true
	var moved := 0
	var kept := 0
	for sd in [1, 2, 3]:
		var want := Player.pick_landing(_game(sd), 1)
		t.check(want.x >= 0, "seed %d: the clean world lands (%s)" % [sd, want])
		if want.x < 0:
			continue
		# near claim: 3x3 at the old site is clear, the home square is not
		var a = _game(sd)
		var b = _game(sd)
		_put(a.colony, want.x + 60, want.y)
		_put(b.colony, want.x + 60, want.y)
		t.check(_clear3(b, want), "seed %d: the old site's 3x3 is outside the near claim" % sd)
		var one := Player.pick_landing(b, 1)
		var spread := _run(a, Player.spread_new(1))
		print("  land_claim: seed %d clean %s, near claim -> one-shot %s spread %s" % [sd, want, one, spread])
		t.check(one == spread, "seed %d: spread pick == one-shot pick with the claim (%s vs %s)" % [sd, spread, one])
		t.check(one.x >= 0, "seed %d: the joiner still lands with the claim (%s)" % [sd, one])
		if one.x >= 0:
			t.check(one != want, "seed %d: the pick moved off the old site" % sd)
			t.check(_square_clear(b, one), "seed %d: the new home square meets no claim" % sd)
			if one != want and _square_clear(b, one):
				moved += 1
		# far claim: clear of the home square, the pick stays
		var f = _game(sd)
		_put(f.colony, want.x + HALF + R + 2, want.y)
		var same := Player.pick_landing(f, 1)
		t.check(same == want, "seed %d: a claim clear of the home square leaves the pick (%s vs %s)" % [sd, same, want])
		if same == want:
			kept += 1
	Player.land_water_on = was
	print("  land_claim: %d moved off the claim, %d kept with a far claim" % [moved, kept])
