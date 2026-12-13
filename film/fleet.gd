extends RefCounted
## Film only. Procedural low-poly ships, built in code with SurfaceTool (no imported models).
## Ships point along -Z (nose at -Z). Each material key becomes one mesh surface.
## Faces carry explicit outward normals (flat shading); the toon shader bands them into palette tones.

var sts := {}            # key -> SurfaceTool
var glows: Array = []    # [Vector3 local pos, float radius]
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

static func T(pos: Vector3, rot_z := 0.0, rot_x := 0.0) -> Transform3D:
	var b := Basis(Vector3(0, 0, 1), rot_z) * Basis(Vector3(1, 0, 0), rot_x)
	return Transform3D(b, pos)

# --- Ship designs ----------------------------------------------------------------------------------------------------

## Big colony ark: hex spine, habitat ring, cargo pods, three engines.
func ark(detail: bool) -> void:
	var I := Transform3D.IDENTITY
	loft("hull", I, [[-15, 0.0, 0.0], [-13.5, 1.0, 0.9], [-11, 2.0, 1.7], [-6, 2.0, 1.7, "dark"], [-5, 2.0, 1.7],
		[6, 2.0, 1.7, "dark"], [7, 2.6, 2.2], [12, 2.6, 2.2], [13, 2.0, 1.7]], 6, 0.0, "", "dark")
	# habitat ring
	var n := 18
	for i in n:
		var th := TAU * float(i) / float(n)
		var p := Vector3(cos(th) * 5.2, sin(th) * 5.2, -3.0)
		var xf := Transform3D(Basis(Vector3(0, 0, 1), th + PI * 0.5), p)
		box("hull" if i % 3 else "dark", xf, Vector3(1.9, 0.75, 1.5))
	for i in 3:
		var th := TAU * float(i) / 3.0 + 0.5
		var xf := Transform3D(Basis(Vector3(0, 0, 1), th), Vector3(cos(th) * 3.5, sin(th) * 3.5, -3.0))
		box("dark", xf, Vector3(3.2, 0.35, 0.5))
	# cargo pods
	for i in 4:
		var th := PI * 0.25 + PI * 0.5 * float(i)
		var xf := Transform3D(Basis(Vector3(0, 0, 1), th), Vector3(cos(th) * 2.5, sin(th) * 2.5, 2.5))
		box("dark" if i % 2 else "hull", xf, Vector3(1.4, 1.4, 5.0))
	# engines
	for e in [Vector3(-1.3, -0.6, 0), Vector3(1.3, -0.6, 0), Vector3(0, 1.2, 0)]:
		loft("dark", Transform3D(Basis(), e), [[13, 0.55, 0.55], [14.6, 0.85, 0.85]], 6, 0.0, "", "eng")
		glows.append([e + Vector3(0, 0, 14.8), 0.9])
	if detail:
		for i in 9:
			var z := -9.5 + float(i) * 1.6
			panel("win" if (i * 7) % 5 != 0 else "winoff", Vector3(-1.75, 0.45, z), Vector3(0, 0, 1), Vector3(0, 1, 0), 0.5, 0.32, Vector3(-1, 0, 0))
			panel("win" if (i * 3) % 4 != 0 else "winoff", Vector3(1.75, 0.45, z), Vector3(0, 0, 1), Vector3(0, 1, 0), 0.5, 0.32, Vector3(1, 0, 0))

## Cargo hauler: thin spine, container stacks, cockpit and engine block.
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
			var key := "cargo"
			if (seed_i + zi + si * 2) % 3 == 0:
				key = "hull"
			box(key, T(Vector3(0, 0, z) + slots[si]), Vector3(1.55, 1.4, 2.6))
		# a bulkhead frame between the stacks: the containers read as cargo on a ship, not a heap of boxes
		box("dark", T(Vector3(0, 0, z - 1.45)), Vector3(3.9, 3.7, 0.22))
	box("dark", T(Vector3(0, 0, 5.55)), Vector3(3.9, 3.7, 0.22))
	# a bridge block up on the nose and a mast: gives the hauler a front, a top and a scale
	box("hull", T(Vector3(0, 1.45, -7.1)), Vector3(1.4, 0.8, 1.5))
	box("dark", T(Vector3(0, 2.25, -6.9)), Vector3(0.12, 0.9, 0.12))
	box("hull", T(Vector3(0, 0, 8.4)), Vector3(2.2, 1.8, 2.0))
	for e in [Vector3(-0.55, 0, 0), Vector3(0.55, 0, 0)]:
		loft("dark", Transform3D(Basis(), e), [[9.4, 0.4, 0.4], [10.4, 0.6, 0.6]], 6, 0.0, "", "eng")
		glows.append([e + Vector3(0, 0, 10.6), 0.6])
	if detail:
		for i in 3:
			panel("win", Vector3(-1.0, 0.25, -8.2 + float(i) * 0.5), Vector3(0, 0, 1), Vector3(0, 1, 0), 0.3, 0.22, Vector3(-1, 0, 0))

## Small shuttle / tender.
func shuttle(detail: bool) -> void:
	var I := Transform3D.IDENTITY
	loft("hull", I, [[-3.6, 0.0, 0.0], [-2.8, 0.55, 0.38], [-1.0, 1.0, 0.6], [2.2, 1.1, 0.65, "dark"], [3.4, 1.0, 0.6]],
		4, PI * 0.25, "", "dark")
	box("dark", T(Vector3(0, 0.75, 1.6)), Vector3(0.15, 0.9, 1.6))
	box("hull", T(Vector3(-1.2, -0.2, 1.4)), Vector3(1.0, 0.18, 1.4))
	box("hull", T(Vector3(1.2, -0.2, 1.4)), Vector3(1.0, 0.18, 1.4))
	glows.append([Vector3(0, 0, 3.6), 0.45])
	if detail:
		panel("win", Vector3(0, 0.33, -2.3), Vector3(1, 0, 0), Vector3(0, 0.6, -0.8).normalized(), 0.55, 0.25, Vector3(0, 0.8, -0.6))

## Ours: a mid-size family ship with the hero's red band and one lit observation window
## (a small figure stands in it). Seen from its -X side.
func ours() -> void:
	var I := Transform3D.IDENTITY
	var r8 := PI / 8.0
	loft("hull", I, [[-6.2, 0.0, 0.0], [-5.5, 0.7, 0.6], [-4.3, 1.35, 1.2], [-1.0, 1.35, 1.2, "red"], [-0.2, 1.35, 1.2],
		[2.6, 1.35, 1.2, "dark"], [3.6, 1.0, 0.9], [4.2, 1.2, 1.05], [6.2, 1.2, 1.05]], 8, r8, "", "dark")
	# radiator fins + dorsal mast
	box("dark", T(Vector3(0, 1.45, 3.0)), Vector3(0.18, 0.7, 2.2))
	box("hull", T(Vector3(0, -1.5, 1.2)), Vector3(2.6, 0.12, 1.6))
	box("dark", T(Vector3(1.9, 0, 4.9)), Vector3(1.0, 0.16, 1.6))
	box("dark", T(Vector3(-1.9, 0, 4.9)), Vector3(1.0, 0.16, 1.6))
	for e in [Vector3(-0.5, -0.2, 0), Vector3(0.5, -0.2, 0), Vector3(0, 0.55, 0)]:
		loft("dark", Transform3D(Basis(), e), [[6.2, 0.32, 0.32], [7.0, 0.45, 0.45]], 6, 0.0, "", "eng")
		glows.append([e + Vector3(0, 0, 7.15), 0.5])
	# -X side face sits at x = -1.35*cos(22.5deg) = -1.247, spanning y -0.46..0.46
	var sx := -1.262
	var U := Vector3(0, 0, 1)
	var V := Vector3(0, 1, 0)
	var OUT := Vector3(-1, 0, 0)
	var row := [-3.6, -2.8, 0.6, 1.4, 2.1]
	for i in row.size():
		panel("win" if i != 3 else "winoff", Vector3(sx, 0.12, row[i]), U, V, 0.42, 0.3, OUT)
	# the observation window: bright, with a figure in it
	panel("winhot", Vector3(sx, 0.05, -1.95), U, V, 0.95, 0.62, OUT)
	var fx := sx - 0.012
	panel("ink", Vector3(fx, 0.17, -1.86), U, V, 0.15, 0.17, OUT)    # head
	panel("ink", Vector3(fx, 0.05, -1.86), U, V, 0.07, 0.06, OUT)    # neck
	panel("ink", Vector3(fx, -0.12, -1.86), U, V, 0.36, 0.3, OUT)    # shoulders / chest
	# hull plates on the visible side (darker panels)
	panel("dark", Vector3(sx + 0.004, -0.3, -3.2), U, V, 1.1, 0.12, OUT)
	panel("dark", Vector3(sx + 0.004, -0.3, 1.0), U, V, 1.6, 0.12, OUT)
