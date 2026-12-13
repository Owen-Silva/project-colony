extends RefCounted
## Film only. Procedural low-poly ships, built in code with SurfaceTool (no imported models).
## Ships point along -Z (nose at -Z). Each material key becomes one mesh surface.
## Faces carry explicit outward normals (flat shading); the toon shader bands them into palette tones.

var sts := {}            # key -> SurfaceTool
var glows: Array = []    # [Vector3 local pos, float radius]
var lights: Array = []   # [Vector3 local pos, int kind (0 red port, 1 green starboard, 2 white strobe), float radius]
var trails: Array = []   # [Vector3 local pos (engine exit), float half-width, float length along +Z]
var keys: Array = []     # surface order of the committed mesh

func _st(key: String) -> SurfaceTool:
	if not sts.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		sts[key] = st
	return sts[key]

func tri(key: String, a: Vector3, b: Vector3, c: Vector3, inside: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	if n.dot((a + b + c) / 3.0 - inside) < 0.0:
		n = -n
	var st := _st(key)
	for v in [a, b, c]:
		st.set_normal(n)
		st.add_vertex(v)

func quad(key: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, inside: Vector3) -> void:
	# one normal for the whole quad so both halves band the same
	var n := (c - a).cross(d - b)
	if n.length_squared() < 1e-10:
		tri(key, a, b, c, inside)
		tri(key, a, c, d, inside)
		return
	n = n.normalized()
	if n.dot((a + b + c + d) / 4.0 - inside) < 0.0:
		n = -n
	var st := _st(key)
	for v in [a, b, c, a, c, d]:
		st.set_normal(n)
		st.add_vertex(v)

## Loft along Z. stations: Array of [z, rx, ry] (front to back) with an optional 4th entry = key for the
## segment that starts at this station. sides-gon rings, rotated by rot radians.
func loft(key: String, xf: Transform3D, stations: Array, sides: int, rot: float, cap_front := "", cap_back := "") -> void:
	var rings: Array = []
	for s in stations:
		var ring: Array = []
		for j in sides:
			var th := rot + TAU * float(j) / float(sides)
			ring.append(xf * Vector3(cos(th) * float(s[1]), sin(th) * float(s[2]), float(s[0])))
		rings.append(ring)
	for i in stations.size() - 1:
		var k: String = key
		if stations[i].size() > 3:
			k = String(stations[i][3])
		var mid := xf * Vector3(0, 0, (float(stations[i][0]) + float(stations[i + 1][0])) * 0.5)
		for j in sides:
			var j2 := (j + 1) % sides
			quad(k, rings[i][j], rings[i][j2], rings[i + 1][j2], rings[i + 1][j], mid)
	if cap_front != "":
		var z0 := float(stations[0][0])
		var c0 := xf * Vector3(0, 0, z0)
		var in0 := xf * Vector3(0, 0, z0 + 1.0)
		for j in sides:
			tri(cap_front, c0, rings[0][j], rings[0][(j + 1) % sides], in0)
	if cap_back != "":
		var zl := float(stations[-1][0])
		var cl := xf * Vector3(0, 0, zl)
		var inl := xf * Vector3(0, 0, zl - 1.0)
		var last: Array = rings[-1]
		for j in sides:
			tri(cap_back, cl, last[j], last[(j + 1) % sides], inl)

func box(key: String, xf: Transform3D, size: Vector3) -> void:
	var h := size * 0.5
	var c: Array = []
	for i in 8:
		var sx := 1.0 if (i & 1) != 0 else -1.0
		var sy := 1.0 if (i & 2) != 0 else -1.0
		var sz := 1.0 if (i & 4) != 0 else -1.0
		c.append(xf * Vector3(h.x * sx, h.y * sy, h.z * sz))
	var o := xf.origin
	quad(key, c[0], c[1], c[3], c[2], o)   # -z
	quad(key, c[4], c[5], c[7], c[6], o)   # +z
	quad(key, c[0], c[2], c[6], c[4], o)   # -x
	quad(key, c[1], c[3], c[7], c[5], o)   # +x
	quad(key, c[0], c[1], c[5], c[4], o)   # -y
	quad(key, c[2], c[3], c[7], c[6], o)   # +y

## Flat panel (window) on a side: centre, plane axes u (along) and v (up), size, outward normal.
func panel(key: String, centre: Vector3, u: Vector3, v: Vector3, w: float, h: float, out: Vector3) -> void:
	var a := centre - u * w * 0.5 - v * h * 0.5
	var b := centre + u * w * 0.5 - v * h * 0.5
	var c := centre + u * w * 0.5 + v * h * 0.5
	var d := centre - u * w * 0.5 + v * h * 0.5
	quad(key, a, b, c, d, centre - out)

func commit() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	keys.clear()
	for k in sts.keys():
		sts[k].commit(mesh)
		keys.append(k)
	return mesh

## Cross-section radii of a loft at z (linear between stations).
static func loft_rad(stations: Array, z: float) -> Vector2:
	for i in stations.size() - 1:
		var a: Array = stations[i]
		var b: Array = stations[i + 1]
		if z >= float(a[0]) and z <= float(b[0]):
			var k := (z - float(a[0])) / maxf(float(b[0]) - float(a[0]), 1e-4)
			return Vector2(lerpf(float(a[1]), float(b[1]), k), lerpf(float(a[2]), float(b[2]), k))
	var l: Array = stations[-1]
	return Vector2(float(l[1]), float(l[2]))

## Point at fraction s across face j of a loft ring (between ring vertices j and j+1), the face's across
## direction and its outward normal (all in the loft's XY plane).
static func ring_face(rx: float, ry: float, sides: int, rot: float, j: int, s: float) -> Array:
	var th0 := rot + TAU * float(j) / float(sides)
	var th1 := rot + TAU * float(j + 1) / float(sides)
	var a := Vector3(cos(th0) * rx, sin(th0) * ry, 0)
	var b := Vector3(cos(th1) * rx, sin(th1) * ry, 0)
	var p := a.lerp(b, s)
	var v := (b - a).normalized()
	var n := Vector3(v.y, -v.x, 0)
	if n.dot(p) < 0.0:
		n = -n
	return [p, v, n]

## A row along a lofted hull: one panel every `step` from z0 to z1 on face j at fraction s, following the taper.
## key "" = lit windows (a few dark, a few orange) on a darker backing strip; any other key = solid plates
## (width w, or a continuous stripe when w is 0).
func hull_row(stations: Array, sides: int, rot: float, j: int, s: float, z0: float, z1: float, step: float,
		w: float, h: float, lift: float, seed_i: int, key := "") -> void:
	var z := z0
	var i := 0
	while z <= z1 + 0.001:
		var r := loft_rad(stations, z)
		var f := ring_face(r.x, r.y, sides, rot, j, s)
		var n: Vector3 = f[2]
		var p: Vector3 = f[0] + Vector3(0, 0, z)
		if key != "":
			panel(key, p + n * lift, Vector3(0, 0, 1), f[1], w if w > 0.0 else step * 1.04, h, n)
		else:
			panel("dark", p + n * lift * 0.5, Vector3(0, 0, 1), f[1], step * 1.04, h * 1.9, n)
			var hsh := (i * 7 + seed_i * 13) % 11
			var k := "win"
			if hsh == 0 or hsh == 6:
				k = "winoff"
			elif hsh == 3:
				k = "win2"
			panel(k, p + n * lift, Vector3(0, 0, 1), f[1], w, h, n)
		z += step
		i += 1

## Lit windows on a flat face: n windows from p0 along u every step (with a darker backing strip).
func flat_row(p0: Vector3, u: Vector3, v: Vector3, out: Vector3, n: int, step: float, w: float, h: float,
		lift: float, seed_i: int) -> void:
	var span := step * float(n - 1)
	panel("dark", p0 + u * span * 0.5 + out * lift * 0.5, u, v, span + w * 1.7, h * 1.9, out)
	for i in n:
		var hsh := (i * 7 + seed_i * 13) % 11
		var k := "win"
		if hsh == 0 or hsh == 6:
			k = "winoff"
		elif hsh == 3:
			k = "win2"
		panel(k, p0 + u * step * float(i) + out * lift, u, v, w, h, out)

## Dish antenna at pos facing dir (shallow open cone plus a feed stalk).
func dish(pos: Vector3, dir: Vector3, r: float) -> void:
	var d := dir.normalized()
	var up := Vector3.UP if absf(d.y) < 0.95 else Vector3(0, 0, 1)
	var xf := Transform3D(Basis.looking_at(-d, up), pos)
	loft("hull", xf, [[0.0, r * 0.15, r * 0.15], [r * 0.18, r * 0.62, r * 0.62], [r * 0.32, r, r]], 8, 0.0, "dark", "")
	box("dark", Transform3D(Basis.looking_at(-d, up), pos + d * r * 0.5), Vector3(r * 0.08, r * 0.08, r * 0.7))
	box("dark", Transform3D(Basis.looking_at(-d, up), pos - d * r * 0.4), Vector3(r * 0.25, r * 0.25, r * 0.8))

## Engine bell at e (local XY offset), from z0 back to z1, with its glow and exhaust trail.
func engine(e: Vector3, z0: float, z1: float, r0: float, r1: float, glow_r: float, trail_w: float, trail_len: float) -> void:
	loft("dark", Transform3D(Basis(), e), [[z0, r0, r0], [z1, r1, r1]], 8, 0.0, "", "eng")
	glows.append([e + Vector3(0, 0, z1 + glow_r * 0.15), glow_r])
	trails.append([e + Vector3(0, 0, z1 + 0.05), trail_w, trail_len])

## Flagship engine (film-a7): a nozzle that reads at the flagship's size. A dark bell with an ink band round its
## mouth, a flat aft lip, and an ink-walled recess down to a pale hot core ("eng2"). The glow (white centre) sits
## inside the core and the trail leaves from it, so the bell's dark rim stays visible round the light.
func nozzle(e: Vector3, z0: float, z1: float, r0: float, r1: float, trail_len: float) -> void:
	var n := 12
	var xf := Transform3D(Basis(), e)
	var rc := r1 * 0.72
	loft("dark", xf, [[z0, r0, r0], [z1 - 0.4, r1 * 0.97, r1 * 0.97, "ink"], [z1, r1, r1]], n, 0.0)
	var mouth := e + Vector3(0, 0, z1)
	var fwd := e + Vector3(0, 0, z1 - 1.0)
	for j in n:
		var a0 := TAU * float(j) / float(n)
		var a1 := TAU * float(j + 1) / float(n)
		var u0 := Vector3(cos(a0), sin(a0), 0.0)
		var u1 := Vector3(cos(a1), sin(a1), 0.0)
		quad("dark", mouth + u0 * r1, mouth + u1 * r1, mouth + u1 * rc, mouth + u0 * rc, fwd)
	loft("ink", xf, [[z1, rc, rc], [z1 - 0.6, rc, rc]], n, 0.0, "", "eng2")
	var gr := rc * 0.7
	glows.append([e + Vector3(0, 0, z1 + gr * 0.15), gr])
	trails.append([e + Vector3(0, 0, z1 + 0.05), rc * 0.8, trail_len])

static func T(pos: Vector3, rot_z := 0.0, rot_x := 0.0) -> Transform3D:
	var b := Basis(Vector3(0, 0, 1), rot_z) * Basis(Vector3(1, 0, 0), rot_x)
	return Transform3D(b, pos)


# --- Ship designs ----------------------------------------------------------------------------------------------------
# Ships point along -Z (nose) with +Y up; +X is starboard (green light), -X is port (red light). The camera sees
# most ships from their port quarter, a little from behind, so window rows and markings sit on the -X faces.

## Escort / freight hauler: a spine carrying cargo containers.
func hauler(detail: bool, seed_i: int) -> void:
	var I := Transform3D.IDENTITY
	box("dark", T(Vector3(0, 0, 0)), Vector3(0.7, 0.7, 15.0))
	loft("hull", I, [[-9.6, 0.0, 0.0], [-9.0, 0.7, 0.6], [-7.5, 1.15, 1.0], [-6.2, 1.15, 1.0]], 6, 0.0, "", "hull")
	var slots := [Vector3(-1.15, 0, 0), Vector3(1.15, 0, 0), Vector3(0, 1.05, 0), Vector3(0, -1.05, 0)]
	for zi in 4:
		var z := -4.6 + float(zi) * 2.9
		for si in slots.size():
			if (seed_i + zi * 3 + si) % 5 == 0:
				continue
			var key := "hull"
			if (seed_i + zi + si * 2) % 4 == 0:
				key = "dark"
			elif (seed_i * 3 + zi + si) % 7 == 0:
				key = "cargo"
			box(key, T(Vector3(0, 0, z) + slots[si]), Vector3(1.55, 1.4, 2.6))
	box("hull", T(Vector3(0, 0, 8.4)), Vector3(2.2, 1.8, 2.0))
	for e in [Vector3(-0.55, 0, 0), Vector3(0.55, 0, 0)]:
		engine(e, 9.4, 10.4, 0.4, 0.6, 0.6, 0.45, 9.0)
	if detail:
		for i in 3:
			panel("win", Vector3(-1.0, 0.25, -8.2 + float(i) * 0.5), Vector3(0, 0, 1), Vector3(0, 1, 0), 0.3, 0.22, Vector3(-1, 0, 0))
		box("dark", T(Vector3(0, 1.3, -7.0)), Vector3(0.1, 1.2, 0.1))
		lights.append([Vector3(-1.15, 0.0, 8.4), 0, 0.12])
		lights.append([Vector3(1.15, 0.0, 8.4), 1, 0.12])
		lights.append([Vector3(0, 1.95, -7.0), 2, 0.1])

## Small shuttle / tender.
func shuttle(detail: bool) -> void:
	var I := Transform3D.IDENTITY
	loft("hull", I, [[-3.6, 0.0, 0.0], [-2.8, 0.55, 0.38], [-1.0, 1.0, 0.6], [2.2, 1.1, 0.65, "dark"], [3.4, 1.0, 0.6]],
		4, PI * 0.25, "", "dark")
	box("dark", T(Vector3(0, 0.75, 1.6)), Vector3(0.15, 0.9, 1.6))
	box("hull", T(Vector3(-1.2, -0.2, 1.4)), Vector3(1.0, 0.18, 1.4))
	box("hull", T(Vector3(1.2, -0.2, 1.4)), Vector3(1.0, 0.18, 1.4))
	glows.append([Vector3(0, 0, 3.6), 0.45])
	trails.append([Vector3(0, 0, 3.45), 0.32, 5.0])
	if detail:
		panel("win", Vector3(0, 0.33, -2.3), Vector3(1, 0, 0), Vector3(0, 0.6, -0.8).normalized(), 0.55, 0.25, Vector3(0, 0.8, -0.6))
		lights.append([Vector3(-1.75, -0.2, 1.4), 0, 0.1])
		lights.append([Vector3(1.75, -0.2, 1.4), 1, 0.1])

## Ours: a mid-size family ship (200 aboard). Red band, red nose and a red stripe; rows of lit windows; one big
## observation window with a young man's silhouette standing in it. Seen from its port (-X) side.
const OURS_ST := [[-9.0, 0.0, 0.0, "red"], [-8.0, 1.0, 0.85], [-6.0, 1.9, 1.6], [-2.4, 1.9, 1.6, "red"], [-1.2, 1.9, 1.6],
	[3.4, 1.9, 1.6, "dark"], [4.4, 1.5, 1.3], [5.0, 1.75, 1.5], [8.0, 1.75, 1.5]]

func ours() -> void:
	var I := Transform3D.IDENTITY
	var R := PI / 8.0
	var X := Vector3(1, 0, 0)
	var Y := Vector3(0, 1, 0)
	var Z := Vector3(0, 0, 1)
	loft("hull", I, OURS_ST, 8, R, "", "dark")
	# window rows: two on the flat port face (j=3), one smaller row on the upper port face (j=2)
	for s in [0.27, 0.68]:
		hull_row(OURS_ST, 8, R, 3, s, -5.6, -5.05, 0.55, 0.32, 0.24, 0.016, 1)
		hull_row(OURS_ST, 8, R, 3, s, -3.0, -3.0, 0.55, 0.32, 0.24, 0.016, 2)
		hull_row(OURS_ST, 8, R, 3, s, -0.9, 3.0, 0.55, 0.32, 0.24, 0.016, 3 + int(s * 10.0))
	hull_row(OURS_ST, 8, R, 2, 0.5, -5.6, -2.8, 0.7, 0.26, 0.18, 0.016, 5)
	hull_row(OURS_ST, 8, R, 2, 0.5, -0.8, 2.7, 0.7, 0.26, 0.18, 0.016, 6)
	# red stripe under the windows, brass band behind the red nose, lighter raised plates along the top
	hull_row(OURS_ST, 8, R, 3, 0.93, -5.9, 3.2, 0.55, 0.0, 0.1, 0.012, 0, "red")
	for j in [2, 3, 4]:
		hull_row(OURS_ST, 8, R, j, 0.5, -7.3, -7.3, 0.45, 0.45, 0.62, 0.012, 0, "mark")
	hull_row(OURS_ST, 8, R, 1, 0.5, -3.4, 3.0, 1.6, 1.2, 0.95, 0.012, 0, "paint")
	# observation window and the young man standing in it
	var fx := -1.9 * cos(R)
	panel("dark", Vector3(fx - 0.008, 0.05, -4.1), Z, Y, 1.42, 1.06, -X)
	panel("winhot", Vector3(fx - 0.016, 0.05, -4.1), Z, Y, 1.2, 0.88, -X)
	var sx := fx - 0.028
	var inside := Vector3(0, 0, -4.1)
	quad("ink", Vector3(sx, -0.39, -4.42), Vector3(sx, -0.39, -3.78), Vector3(sx, -0.17, -3.91), Vector3(sx, -0.17, -4.29), inside)
	panel("ink", Vector3(sx, -0.13, -4.1), Z, Y, 0.1, 0.1, -X)
	var hc := Vector3(sx, 0.0, -4.1)
	for k in 8:
		var a0 := TAU * float(k) / 8.0
		var a1 := TAU * float(k + 1) / 8.0
		tri("ink", hc, hc + Vector3(0, sin(a0) * 0.125, cos(a0) * 0.105), hc + Vector3(0, sin(a1) * 0.125, cos(a1) * 0.105), inside)
	# bridge hump with its window strip, a whip antenna
	box("hull", T(Vector3(0, 1.62, -5.0)), Vector3(1.1, 0.55, 1.8))
	box("dark", T(Vector3(0, 1.94, -5.2)), Vector3(0.75, 0.12, 1.1))
	panel("win", Vector3(-0.56, 1.7, -5.0), Z, Y, 1.4, 0.13, -X)
	box("dark", T(Vector3(0.2, 2.6, -5.5)), Vector3(0.05, 1.3, 0.05))
	lights.append([Vector3(0.2, 3.28, -5.5), 2, 0.07])
	# dorsal mast with a crossbar (port red / starboard green at its ends), a dish
	box("dark", T(Vector3(0, 2.3, 0.6)), Vector3(0.14, 1.7, 0.14))
	box("dark", T(Vector3(0, 2.95, 0.6)), Vector3(1.3, 0.08, 0.08))
	lights.append([Vector3(-0.66, 2.95, 0.6), 0, 0.08])
	lights.append([Vector3(0.66, 2.95, 0.6), 1, 0.08])
	dish(Vector3(0.55, 1.75, 2.2), Vector3(-0.6, 0.75, 0.35), 0.6)
	# cargo pods strapped round the neck
	for a in [PI * 0.62, PI * 0.95, PI * 1.28]:
		var c := Vector3(cos(a) * 1.55, sin(a) * 1.3, 3.9)
		loft("cargo", Transform3D(Basis(), c), [[-0.9, 0.3, 0.3], [-0.75, 0.42, 0.42], [0.75, 0.42, 0.42], [0.9, 0.3, 0.3]],
			6, 0.0, "cargo", "cargo")
		loft("dark", Transform3D(Basis(), c), [[-0.12, 0.44, 0.44], [0.12, 0.44, 0.44]], 6, 0.0, "", "")
	# docking arm with a collar, forward on the lower port side
	box("dark", T(Vector3(-2.15, -0.75, -6.4)), Vector3(1.1, 0.22, 0.22))
	loft("hull", Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-2.62, -0.75, -6.4)),
		[[0.0, 0.36, 0.36], [0.28, 0.36, 0.36]], 8, 0.0, "", "dark")
	# radiator fins port and starboard over the engine section
	box("dark", T(Vector3(0, 0, 6.5)), Vector3(8.6, 0.16, 0.16))
	box("solar", T(Vector3(-3.0, 0, 6.5)), Vector3(2.5, 0.07, 2.2))
	box("solar", T(Vector3(3.0, 0, 6.5)), Vector3(2.5, 0.07, 2.2))
	lights.append([Vector3(-4.32, 0, 6.5), 0, 0.09])
	lights.append([Vector3(4.32, 0, 6.5), 1, 0.09])
	lights.append([Vector3(0, 1.62, 7.6), 2, 0.07])
	# three engines
	engine(Vector3(0, 0.6, 0), 8.0, 9.2, 0.45, 0.7, 0.55, 0.42, 7.0)
	engine(Vector3(-0.65, -0.42, 0), 8.0, 9.2, 0.45, 0.7, 0.55, 0.42, 7.0)
	engine(Vector3(0.65, -0.42, 0), 8.0, 9.2, 0.45, 0.7, 0.55, 0.42, 7.0)

## Flagship, front half (z -78..-3). Built as two meshes sharing one origin so a later shot can break it in two.
## Pass 3: octagonal hull (face 3 = the vertical port belt, face 2 = the upper port slope, face 4 = the under-slope)
## carrying rows of tiny windows, a lit hangar, a stacked "city" superstructure, turrets and masts.
const FR := PI / 8.0
const FF_ST := [[-78.0, 0.0, 0.0], [-70.0, 3.2, 1.6], [-56.0, 7.0, 3.4], [-36.0, 10.5, 4.8], [-14.0, 11.5, 5.2, "paint"],
	[-11.5, 11.5, 5.2], [-3.0, 11.5, 5.2]]

func flag_fore() -> void:
	var I := Transform3D.IDENTITY
	var X := Vector3(1, 0, 0)
	var Y := Vector3(0, 1, 0)
	var Z := Vector3(0, 0, 1)
	loft("hull", I, FF_ST, 8, FR, "", "dark")
	# the port belt: three rows of tiny windows split by the hangar, two rows on the upper slope, one below
	for r in 3:
		var s := 0.22 + 0.28 * float(r)
		hull_row(FF_ST, 8, FR, 3, s, -54.0, -33.0, 1.15, 0.55, 0.42, 0.06, 3 * r + 1)
		hull_row(FF_ST, 8, FR, 3, s, -21.5, -4.5, 1.15, 0.55, 0.42, 0.06, 3 * r + 2)
	for r in 2:
		hull_row(FF_ST, 8, FR, 2, 0.3 + 0.36 * float(r), -46.0, -4.5, 1.4, 0.6, 0.42, 0.06, 3 * r + 11)
	hull_row(FF_ST, 8, FR, 4, 0.3, -42.0, -5.0, 1.6, 0.6, 0.4, 0.06, 17)
	# hatch plates on the under-slope, brass trim on the belt's top edge, a red stripe under it, brass bow band
	hull_row(FF_ST, 8, FR, 4, 0.7, -50.0, -6.0, 3.0, 1.6, 0.9, 0.05, 0, "dark")
	hull_row(FF_ST, 8, FR, 3, 0.03, -60.0, -4.0, 2.0, 0.0, 0.28, 0.05, 0, "mark")
	hull_row(FF_ST, 8, FR, 4, 0.06, -60.0, -4.0, 2.0, 0.0, 0.4, 0.05, 0, "red")
	for j in [1, 2, 3, 4]:
		hull_row(FF_ST, 8, FR, j, 0.5, -65.0, -63.0, 2.0, 0.0, 1.2, 0.05, 0, "mark")
	# hangar mouth on the belt: an ink bay with a warm lit strip and a brass frame
	var rh := loft_rad(FF_ST, -27.0)
	var fh: Array = ring_face(rh.x, rh.y, 8, FR, 3, 0.5)
	var hn: Vector3 = fh[2]
	var hp: Vector3 = fh[0] + Vector3(0, 0, -27.0)
	panel("mark", hp + hn * 0.08, Z, fh[1], 10.4, 3.4, hn)
	panel("ink", hp + hn * 0.12, Z, fh[1], 9.6, 2.8, hn)
	panel("win2", hp + hn * 0.16 - Vector3(0, 0.8, 0), Z, fh[1], 8.8, 0.35, hn)
	for k in 4:
		panel("winhot", hp + hn * 0.16 + Vector3(0, 0.2, -3.3 + 2.2 * float(k)), Z, fh[1], 0.5, 0.5, hn)
	# stacked superstructure ("the city"): four decks stepping up toward the bridge, windows on every port face
	box("hull", T(Vector3(0, 5.2, -24.5)), Vector3(8.6, 2.2, 31.0))
	box("paint", T(Vector3(-0.3, 7.0, -22.0)), Vector3(6.6, 1.6, 24.0))
	box("hull", T(Vector3(-0.5, 8.5, -17.5)), Vector3(5.0, 1.4, 13.0))
	box("hull", T(Vector3(-0.5, 10.2, -13.5)), Vector3(3.6, 2.0, 5.0))
	box("dark", T(Vector3(-0.5, 11.35, -13.5)), Vector3(3.0, 0.3, 4.2))
	for r in 2:
		flat_row(Vector3(-4.3, 4.95 + 0.75 * float(r), -39.0), Z, Y, -X, 27, 1.1, 0.55, 0.4, 0.04, 21 + r)
	flat_row(Vector3(-3.6, 7.0, -33.0), Z, Y, -X, 20, 1.1, 0.55, 0.4, 0.04, 25)
	flat_row(Vector3(-3.0, 8.5, -23.0), Z, Y, -X, 10, 1.1, 0.55, 0.4, 0.04, 27)
	panel("winhot", Vector3(-2.34, 10.4, -13.5), Z, Y, 4.4, 0.45, -X)
	# aft faces of the decks (the camera sees them from behind, in shadow)
	flat_row(Vector3(-3.7, 5.25, -8.96), X, Y, Z, 7, 1.1, 0.55, 0.4, 0.04, 29)
	flat_row(Vector3(-3.4, 7.0, -9.96), X, Y, Z, 6, 1.1, 0.55, 0.4, 0.04, 31)
	flat_row(Vector3(-2.7, 8.5, -10.96), X, Y, Z, 5, 1.1, 0.55, 0.4, 0.04, 33)
	panel("win", Vector3(-0.5, 10.4, -10.96), X, Y, 3.0, 0.45, Z)
	# mast, yard, antennas and dishes
	box("dark", T(Vector3(0.3, 14.5, -14.0)), Vector3(0.3, 6.6, 0.3))
	box("dark", T(Vector3(0.3, 16.0, -14.0)), Vector3(3.4, 0.2, 0.2))
	box("dark", T(Vector3(0.3, 13.6, -14.0)), Vector3(2.2, 0.2, 0.2))
	lights.append([Vector3(0.3, 18.1, -14.0), 2, 0.35])
	box("dark", T(Vector3(2.0, 10.4, -20.0)), Vector3(0.2, 2.4, 0.2))
	box("dark", T(Vector3(-2.4, 8.9, -27.0)), Vector3(0.2, 2.2, 0.2))
	dish(Vector3(1.6, 8.6, -29.0), Vector3(-0.3, 1.0, 0.4), 1.6)
	dish(Vector3(-1.8, 6.9, -37.5), Vector3(-0.7, 1.0, 0.3), 1.3)
	dish(Vector3(2.2, 8.4, -11.5), Vector3(0.2, 1.0, 0.6), 1.0)
	# vents on the deck tops
	for k in 5:
		box("dark", T(Vector3(1.2 - 0.6 * float(k % 2), 6.45, -38.5 + 1.2 * float(k))), Vector3(1.6, 0.3, 0.6))
	# three turrets on the forward spine
	for i in 3:
		var tz := -60.0 + 6.5 * float(i)
		var ty := loft_rad(FF_ST, tz).y * 0.924
		box("dark", T(Vector3(0, ty + 0.35, tz)), Vector3(2.4, 0.8, 2.8))
		box("hull", T(Vector3(0, ty + 0.95, tz)), Vector3(1.7, 0.5, 2.0))
		box("dark", T(Vector3(-0.38, ty + 0.95, tz - 2.3)), Vector3(0.24, 0.24, 3.0))
		box("dark", T(Vector3(0.38, ty + 0.95, tz - 2.3)), Vector3(0.24, 0.24, 3.0))
	# keel, bow spike, running lights
	box("dark", T(Vector3(0, -4.6, -25.0)), Vector3(3.6, 1.4, 38.0))
	box("dark", T(Vector3(0, 0, -84.0)), Vector3(0.4, 0.4, 12.0))
	lights.append([Vector3(0, 0, -90.2), 2, 0.35])
	lights.append([Vector3(-11.7, 0, -8.0), 0, 0.4])
	lights.append([Vector3(11.7, 0, -8.0), 1, 0.4])

## Flagship, back half (neck truss, engine section, radiators, five engines).
const FA_ST := [[3.0, 10.0, 5.0], [8.0, 12.0, 5.6], [20.0, 12.2, 5.8, "mark"], [22.5, 12.25, 5.85], [50.0, 12.5, 6.0, "dark"],
	[56.0, 13.5, 6.6], [66.0, 13.5, 6.6], [72.0, 11.0, 5.8]]

func flag_aft() -> void:
	var I := Transform3D.IDENTITY
	var X := Vector3(1, 0, 0)
	var Y := Vector3(0, 1, 0)
	var Z := Vector3(0, 0, 1)
	box("dark", T(Vector3(0, 0, 0)), Vector3(5.0, 3.5, 9.0))
	for e in [Vector3(-3.0, 2.2, 0), Vector3(3.0, 2.2, 0), Vector3(-3.0, -2.2, 0), Vector3(3.0, -2.2, 0)]:
		box("hull", T(e), Vector3(0.6, 0.6, 9.0))
	loft("hull", I, FA_ST, 8, FR, "dark", "dark")
	for r in 3:
		var s := 0.22 + 0.28 * float(r)
		hull_row(FA_ST, 8, FR, 3, s, 9.0, 19.0, 1.15, 0.55, 0.42, 0.06, 3 * r + 2)
		hull_row(FA_ST, 8, FR, 3, s, 24.0, 48.5, 1.15, 0.55, 0.42, 0.06, 3 * r + 5)
	for r in 2:
		hull_row(FA_ST, 8, FR, 2, 0.3 + 0.36 * float(r), 9.0, 48.5, 1.4, 0.6, 0.42, 0.06, 3 * r + 13)
	hull_row(FA_ST, 8, FR, 4, 0.3, 9.0, 48.0, 1.6, 0.6, 0.4, 0.06, 19)
	hull_row(FA_ST, 8, FR, 3, 0.03, 4.0, 49.0, 2.0, 0.0, 0.28, 0.05, 0, "mark")
	hull_row(FA_ST, 8, FR, 4, 0.06, 4.0, 49.0, 2.0, 0.0, 0.4, 0.05, 0, "red")
	hull_row(FA_ST, 8, FR, 4, 0.7, 8.0, 48.0, 3.0, 1.6, 0.9, 0.05, 0, "dark")
	hull_row(FA_ST, 8, FR, 1, 0.5, 26.0, 46.0, 5.0, 3.6, 2.6, 0.06, 0, "paint")
	# engine block plating (pass 4): hatches, a conduit and vents so its big plates match the busy front half
	hull_row(FA_ST, 8, FR, 3, 0.2, 57.2, 64.8, 1.9, 1.25, 0.7, 0.05, 0, "dark")
	hull_row(FA_ST, 8, FR, 3, 0.47, 61.0, 61.0, 1.0, 9.4, 0.36, 0.03, 0, "dark")
	hull_row(FA_ST, 8, FR, 3, 0.47, 61.0, 61.0, 1.0, 9.0, 0.16, 0.08, 0, "paint")
	hull_row(FA_ST, 8, FR, 3, 0.88, 56.8, 59.2, 0.8, 0.45, 0.3, 0.04, 0, "dark")
	hull_row(FA_ST, 8, FR, 3, 0.88, 62.8, 65.2, 0.8, 0.45, 0.3, 0.04, 0, "dark")
	hull_row(FA_ST, 8, FR, 2, 0.5, 57.5, 64.5, 3.5, 1.8, 1.0, 0.05, 0, "dark")
	hull_row(FA_ST, 8, FR, 4, 0.7, 57.5, 64.5, 3.5, 1.6, 0.9, 0.05, 0, "dark")
	box("hull", T(Vector3(-12.72, -0.95, 58.6)), Vector3(0.55, 1.2, 2.2))
	box("dark", T(Vector3(-12.68, -0.95, 63.6)), Vector3(0.45, 1.2, 1.5))
	# aft deckhouse with its own window rows and a beacon mast
	box("hull", T(Vector3(-0.5, 6.2, 30.0)), Vector3(6.0, 1.6, 14.0))
	flat_row(Vector3(-3.5, 6.2, 24.0), Z, Y, -X, 11, 1.1, 0.55, 0.4, 0.04, 37)
	flat_row(Vector3(-3.0, 6.2, 37.04), X, Y, Z, 5, 1.1, 0.55, 0.4, 0.04, 39)
	box("dark", T(Vector3(0.5, 8.4, 34.0)), Vector3(0.25, 3.0, 0.25))
	# radiator panel on the starboard side only (seen from below, a port panel read as a dark slab over the hull)
	box("dark", T(Vector3(13.0, -1.0, 59.0)), Vector3(26.0, 0.7, 1.0))
	box("solar", T(Vector3(19.5, -1.0, 59.0)), Vector3(11.0, 0.35, 13.0))
	for k in 3:
		box("dark", T(Vector3(19.5, -1.0, 54.5 + 4.5 * float(k))), Vector3(11.2, 0.6, 0.3))
	# fuel tanks slung under the flanks
	for e in [Vector3(-10.0, -4.0, 0), Vector3(10.0, -4.0, 0)]:
		loft("paint", Transform3D(Basis(), e), [[12.0, 0.0, 0.0], [13.5, 2.4, 2.4], [42.0, 2.4, 2.4], [43.5, 0.0, 0.0]], 8, PI / 8.0)
		loft("dark", Transform3D(Basis(), e), [[26.0, 2.5, 2.5], [27.5, 2.5, 2.5]], 8, PI / 8.0)
	dish(Vector3(3.0, 6.0, 14.0), Vector3(-0.2, 1.0, 0.6), 1.8)
	# five nozzles (film-a7) spaced so their bells no longer overlap; the centre one is the largest
	nozzle(Vector3(0, 0, 0), 72.0, 77.0, 2.0, 2.7, 22.0)
	for e in [Vector3(-6.2, 2.4, 0), Vector3(6.2, 2.4, 0), Vector3(-6.2, -2.4, 0), Vector3(6.2, -2.4, 0)]:
		nozzle(e, 72.0, 77.0, 1.6, 2.2, 22.0)
	lights.append([Vector3(-13.8, -1.0, 61.0), 0, 0.2])
	lights.append([Vector3(25.2, -1.0, 59.0), 1, 0.45])
	lights.append([Vector3(0.5, 10.1, 34.0), 2, 0.3])
	lights.append([Vector3(0, 6.6, 60.0), 2, 0.4])

## Corvette (pass 3): a small, fast escort that flies close to a capital. Wedge hull, dorsal fin, two engine pods.
const CV_ST := [[-5.5, 0.0, 0.0], [-4.2, 0.8, 0.45], [-1.5, 1.4, 0.75], [2.6, 1.55, 0.8, "dark"], [4.2, 1.35, 0.7]]

func corvette(detail: bool, seed_i: int) -> void:
	var I := Transform3D.IDENTITY
	loft("hull", I, CV_ST, 6, 0.0, "", "dark")
	box("paint", T(Vector3(0, 1.05, 2.2)), Vector3(0.22, 1.0, 2.4))
	for sx in [-1.0, 1.0]:
		box("hull", T(Vector3(sx * 1.75, -0.15, 1.6)), Vector3(0.7, 0.5, 4.2))
		engine(Vector3(sx * 1.75, -0.15, 0), 3.7, 4.5, 0.28, 0.38, 0.5, 0.32, 8.0)
	hull_row(CV_ST, 6, 0.0, 2, 0.82, -3.6, 2.2, 0.9, 0.0, 0.2, 0.04, 0, "red" if seed_i % 2 == 0 else "mark")
	if detail:
		hull_row(CV_ST, 6, 0.0, 2, 0.45, -2.6, 0.6, 0.8, 0.32, 0.2, 0.04, seed_i)
		lights.append([Vector3(-2.15, -0.15, 3.0), 0, 0.12])
		lights.append([Vector3(2.15, -0.15, 3.0), 1, 0.12])
		lights.append([Vector3(0, 1.6, 2.8), 2, 0.1])

## Ark A, "the Wheel": a long spine with a command module, two spinning habitat rings (built separately by
## ark_ring so they can turn), a cargo cluster and three engines.
const AA_ST := [[-36.0, 0.0, 0.0], [-35.0, 2.2, 2.2], [-33.0, 4.2, 4.2], [-27.0, 4.2, 4.2], [-25.0, 3.2, 3.2],
	[-24.0, 3.2, 3.2, "mark"], [-22.5, 3.2, 3.2], [28.0, 3.2, 3.2], [29.0, 4.6, 4.6], [35.0, 4.6, 4.6]]

func ark_a() -> void:
	var I := Transform3D.IDENTITY
	var R := PI / 8.0
	loft("hull", I, AA_ST, 8, R, "", "dark")
	for s in [0.3, 0.7]:
		hull_row(AA_ST, 8, R, 3, s, -32.5, -27.5, 0.9, 0.5, 0.36, 0.04, int(s * 10.0))
	hull_row(AA_ST, 8, R, 2, 0.5, -32.5, -27.5, 0.9, 0.5, 0.36, 0.04, 2)
	for zr in [[-22.0, -17.0], [-10.0, -4.0], [6.0, 12.0]]:
		hull_row(AA_ST, 8, R, 3, 0.5, zr[0], zr[1], 1.0, 0.45, 0.3, 0.04, int(zr[0]))
	# ring hubs
	for zc in [-14.0, 2.0]:
		loft("dark", I, [[zc - 2.5, 4.4, 4.4], [zc + 2.5, 4.4, 4.4]], 8, R, "dark", "dark")
	# cargo cluster
	for k in 6:
		var a := TAU * float(k) / 6.0 + 0.3
		for zi in 2:
			var key := "cargo"
			if (k + zi) % 3 == 0:
				key = "paint"
			elif (k * 2 + zi) % 5 == 0:
				key = "hull"
			box(key, Transform3D(Basis(Vector3(0, 0, 1), a), Vector3(cos(a) * 4.6, sin(a) * 4.6, 15.0 + float(zi) * 5.5)),
				Vector3(2.6, 2.6, 4.6))
	# mast, dish, radiators
	box("dark", T(Vector3(0, 6.5, -30.0)), Vector3(0.25, 5.0, 0.25))
	lights.append([Vector3(0, 9.1, -30.0), 2, 0.25])
	lights.append([Vector3(0, 0, -36.3), 2, 0.2])
	dish(Vector3(-2.5, 4.0, -20.0), Vector3(-0.5, 1.0, 0.2), 2.0)
	box("dark", T(Vector3(0, 0, 31.0)), Vector3(32.0, 0.4, 0.6))
	box("solar", T(Vector3(-10.5, 0, 31.0)), Vector3(11.0, 0.25, 5.0))
	box("solar", T(Vector3(10.5, 0, 31.0)), Vector3(11.0, 0.25, 5.0))
	lights.append([Vector3(-16.2, 0, 31.0), 0, 0.3])
	lights.append([Vector3(16.2, 0, 31.0), 1, 0.3])
	for e in [Vector3(0, 2.0, 0), Vector3(-1.8, -1.1, 0), Vector3(1.8, -1.1, 0)]:
		engine(e, 35.0, 38.5, 1.2, 1.9, 2.0, 1.6, 26.0)

## One spinning habitat ring (axis Z, centred on the origin): flat-faced segments with windows on the outer rim
## and the aft (+Z) face, four spokes, red hazard lights that turn with it.
func ark_ring(r_in: float, r_out: float, d: float, segs: int, seed_i: int) -> void:
	var zf := Vector3(0, 0, -d * 0.5)
	var zb := Vector3(0, 0, d * 0.5)
	var rm := (r_in + r_out) * 0.5
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var am := (a0 + a1) * 0.5
		var d0 := Vector3(cos(a0), sin(a0), 0)
		var d1 := Vector3(cos(a1), sin(a1), 0)
		var dm := Vector3(cos(am), sin(am), 0)
		var tg := Vector3(-sin(am), cos(am), 0)
		var inside := dm * rm
		var o0 := d0 * r_out
		var o1 := d1 * r_out
		var n0 := d0 * r_in
		var n1 := d1 * r_in
		var key := "hull" if i % 4 != 2 else "paint"
		quad(key, o0 + zf, o1 + zf, o1 + zb, o0 + zb, inside)
		quad("dark", n0 + zf, n1 + zf, n1 + zb, n0 + zb, inside)
		quad(key, o0 + zf, o1 + zf, n1 + zf, n0 + zf, inside)
		quad(key, o0 + zb, o1 + zb, n1 + zb, n0 + zb, inside)
		var chord := 2.0 * r_out * sin(PI / float(segs))
		for k in 2:
			var off := (float(k) - 0.5) * chord * 0.45
			var hsh := (i * 5 + k * 3 + seed_i) % 9
			var wk := "win"
			if hsh == 0:
				wk = "winoff"
			elif hsh == 4:
				wk = "win2"
			panel(wk, dm * (r_out + 0.05) + tg * off, tg, Vector3(0, 0, 1), chord * 0.3, d * 0.32, dm)
			panel("dark", dm * rm * cos(PI / float(segs)) + tg * off + zb + Vector3(0, 0, 0.03), tg, dm, chord * 0.34, (r_out - r_in) * 0.5, Vector3(0, 0, 1))
			panel(wk, dm * rm * cos(PI / float(segs)) + tg * off + zb + Vector3(0, 0, 0.06), tg, dm, chord * 0.26, (r_out - r_in) * 0.26, Vector3(0, 0, 1))
		if i % 4 == 0:
			box("dark", Transform3D(Basis(Vector3(0, 0, 1), am), dm * (r_out + 0.35)), Vector3(0.7, chord * 0.35, d * 0.6))
			lights.append([dm * (r_out + 0.8), 0, 0.3])
	for k in 4:
		var a := TAU * float(k) / 4.0 + PI * 0.25
		var dd := Vector3(cos(a), sin(a), 0)
		box("dark", Transform3D(Basis(Vector3(0, 0, 1), a), dd * (4.4 + r_in) * 0.5), Vector3(r_in - 4.4 + 0.4, 0.8, 0.8))

## Ark B, "the Stack": terraced habitat blocks on a long spine, a domed bow, wide solar wings, four engines.
func ark_b() -> void:
	var I := Transform3D.IDENTITY
	var X := Vector3(1, 0, 0)
	var Y := Vector3(0, 1, 0)
	var Z := Vector3(0, 0, 1)
	box("dark", T(Vector3(0, 0, 0)), Vector3(5.0, 5.0, 72.0))
	var DOME := [[-46.0, 0.0, 0.0], [-45.0, 2.6, 2.6], [-42.0, 5.5, 5.5], [-38.0, 7.0, 7.0], [-35.0, 7.0, 7.0]]
	loft("hull", I, DOME, 8, PI / 8.0, "", "dark")
	hull_row(DOME, 8, PI / 8.0, 3, 0.5, -41.0, -36.0, 1.2, 0.7, 0.5, 0.05, 3)
	hull_row(DOME, 8, PI / 8.0, 2, 0.5, -41.0, -36.0, 1.2, 0.7, 0.5, 0.05, 4)
	var blocks := [[-27.0, 16.0, 13.0, 11.0], [-14.0, 13.0, 10.0, 12.0], [0.0, 18.0, 15.0, 13.0], [14.0, 12.0, 9.0, 11.0]]
	var bi := 0
	for b in blocks:
		var z: float = b[0]
		var w: float = b[1]
		var h: float = b[2]
		var l: float = b[3]
		box("hull" if bi % 2 == 0 else "paint", T(Vector3(0, 0, z)), Vector3(w, h, l))
		box("dark", T(Vector3(0, 0, z)), Vector3(w + 0.6, h * 0.2, l + 0.6))
		box("dark", T(Vector3(0, h * 0.5 + 0.3, z)), Vector3(w * 0.6, 0.6, l * 0.7))
		for y in [-h * 0.36, -h * 0.22, h * 0.22, h * 0.36]:
			var n_side := int((l - 2.0) / 1.3) + 1
			flat_row(Vector3(-w * 0.5, y, z - l * 0.5 + 1.0), Z, Y, -X, n_side, 1.3, 0.8, 0.55, 0.05, bi * 4 + int(y))
			var n_back := int((w - 2.0) / 1.3) + 1
			flat_row(Vector3(-w * 0.5 + 1.0, y, z + l * 0.5), X, Y, Z, n_back, 1.3, 0.8, 0.55, 0.05, bi * 3 + int(y) + 1)
		bi += 1
	box("dark", T(Vector3(-2.0, 7.5 + 3.0, 0.0)), Vector3(0.35, 6.0, 0.35))
	lights.append([Vector3(-2.0, 13.7, 0.0), 2, 0.3])
	dish(Vector3(4.0, 8.0, -2.0), Vector3(-0.6, 1.0, 0.3), 2.5)
	# tanks under the spine
	for e in [Vector3(-2.3, -4.0, 0), Vector3(2.3, -4.0, 0)]:
		loft("cargo", Transform3D(Basis(), e), [[-34.0, 0.0, 0.0], [-32.5, 1.6, 1.6], [29.0, 1.6, 1.6], [30.5, 0.0, 0.0]], 6, 0.0)
	# solar wings
	box("dark", T(Vector3(0, 0, 26.0)), Vector3(68.0, 0.5, 0.5))
	box("solar", T(Vector3(-22.0, 0, 26.0)), Vector3(24.0, 0.25, 9.0))
	box("solar", T(Vector3(22.0, 0, 26.0)), Vector3(24.0, 0.25, 9.0))
	lights.append([Vector3(-34.3, 0, 26.0), 0, 0.35])
	lights.append([Vector3(34.3, 0, 26.0), 1, 0.35])
	box("dark", T(Vector3(0, 0, 33.0)), Vector3(8.0, 8.0, 6.0))
	for e in [Vector3(-2.0, 2.0, 0), Vector3(2.0, 2.0, 0), Vector3(-2.0, -2.0, 0), Vector3(2.0, -2.0, 0)]:
		engine(e, 36.0, 40.0, 1.1, 1.8, 2.0, 1.7, 30.0)
