class_name SlotReels
extends Node
## The loot slot machine's three reels, as real 3D drums. Each drum is an 8-sided barrel
## whose facets carry item icons from a strip drawn once at startup; the reels live in
## their own little 3D world (camera, key light, fill) rendered into a SubViewport that
## the HUD draws inside the cabinet. Reels spin downward and land exactly on their
## result, then settle with a small damped bounce like mechanical stops.

const FACETS := 8
const RADIUS := 0.95
const WIDTH := 0.74              # = facet height, so the square icon cells are not squashed
const SPACING := 1.0
const CELL := 32                 # icon strip cell, texels
const SPIN_SPEED := 11.0         # rad/s while spinning
const VIEW := Vector2i(192, 120) # render size in HUD canvas pixels (logical 96 x 60)

var symbols: Array = []          # ids in strip order, "repair" last
var strip_vp: SubViewport
var reel_vp: SubViewport
var drums: Array[MeshInstance3D] = []
var mat: StandardMaterial3D
var _targets := ["", "", ""]
var _stops := [1.0, 1.0, 1.0]

func _ready() -> void:
	symbols = Items.all_ids()
	symbols.append("repair")
	_build_strip()
	_build_reels()

func texture() -> Texture2D:
	return reel_vp.get_texture()

# --- icon strip ------------------------------------------------------------
func _build_strip() -> void:
	strip_vp = SubViewport.new()
	strip_vp.size = Vector2i(CELL * symbols.size(), CELL)
	strip_vp.disable_3d = true
	strip_vp.transparent_bg = false
	strip_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var painter := _StripPainter.new()
	painter.symbols = symbols
	strip_vp.add_child(painter)
	add_child(strip_vp)

class _StripPainter extends Node2D:
	var symbols: Array
	func _draw() -> void:
		PixelFont.unit = 1.0
		for i in symbols.size():
			var x := float(i * SlotReels.CELL)
			var id: String = symbols[i]
			# reel paper with printed borders between facets
			draw_rect(Rect2(x, 0, SlotReels.CELL, SlotReels.CELL), Palette.c(Palette.BONE))
			draw_rect(Rect2(x, 0, SlotReels.CELL, 2), Palette.c(Palette.UMBER))
			draw_rect(Rect2(x, SlotReels.CELL - 2, SlotReels.CELL, 2), Palette.c(Palette.UMBER))
			var d := Items.get_def(id)
			var icon: String = d["icon"] if not d.is_empty() else "+"
			var col: int = d["color"] if not d.is_empty() else Palette.GREEN
			PixelFont.draw_centered(self, x + SlotReels.CELL * 0.5, 4.0, icon, Palette.c(col), 3, true)

# --- drums -------------------------------------------------------------------
func _build_reels() -> void:
	reel_vp = SubViewport.new()
	reel_vp.size = VIEW
	reel_vp.own_world_3d = true
	reel_vp.transparent_bg = true
	reel_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(reel_vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = float(VIEW.y) / 63.0       # ~63 px per unit: a reel is about 63 px wide
	cam.position = Vector3(0, 0, 6)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.5, 0.48)
	env.ambient_light_energy = 0.6
	cam.environment = env
	reel_vp.add_child(cam)
	cam.current = true
	var key := DirectionalLight3D.new()
	key.light_energy = 1.1
	key.light_color = Color(1.0, 0.95, 0.85)
	reel_vp.add_child(key)
	key.look_at_from_position(Vector3(0.6, 2.2, 4.0), Vector3.ZERO, Vector3.UP)

	mat = StandardMaterial3D.new()
	mat.albedo_texture = strip_vp.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	mat.roughness = 0.45
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Palette.c(Palette.GOLD)
	rim.metallic = 0.6
	rim.roughness = 0.35
	for i in 3:
		var drum := MeshInstance3D.new()
		drum.position = Vector3((i - 1) * SPACING, 0, 0)
		drum.material_override = mat
		reel_vp.add_child(drum)
		drums.append(drum)
		for side in [-1.0, 1.0]:
			var ring := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = RADIUS * 1.04
			cm.bottom_radius = RADIUS * 1.04
			cm.height = 0.07
			cm.radial_segments = FACETS
			cm.rings = 1
			ring.mesh = cm
			ring.material_override = rim
			ring.rotation = Vector3(0, 0, PI * 0.5)    # axis along X, like the drum
			ring.position = Vector3((i - 1) * SPACING + side * WIDTH * 0.5, 0, 0)
			reel_vp.add_child(ring)
	set_result(["vulcan", "vulcan", "vulcan"], [0.0, 0.0, 0.0])

## A new spin: each reel gets a fresh random facet order with its result on facet 0.
func set_result(targets: Array, stops: Array) -> void:
	_targets = targets.duplicate()
	_stops = stops.duplicate()
	for i in 3:
		var order: Array = []
		var pool := symbols.filter(func(s): return s != targets[i])
		pool.shuffle()
		order.append(targets[i])
		for k in FACETS - 1:
			order.append(pool[k % pool.size()])
		drums[i].mesh = _drum_mesh(order)

func _drum_mesh(order: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := PI / FACETS
	var n := float(symbols.size())
	for k in FACETS:
		var psi := TAU * k / FACETS
		var a0 := psi - half      # lower edge (facets further round sit lower once rotated)
		var a1 := psi + half      # upper edge
		var cell := float(symbols.find(order[k]))
		var u0 := cell / n
		var u1 := (cell + 1.0) / n
		var nrm := Vector3(0, sin(psi), cos(psi))
		var tl := Vector3(-WIDTH * 0.5, RADIUS * sin(a1), RADIUS * cos(a1))
		var tr := Vector3(WIDTH * 0.5, RADIUS * sin(a1), RADIUS * cos(a1))
		var bl := Vector3(-WIDTH * 0.5, RADIUS * sin(a0), RADIUS * cos(a0))
		var br := Vector3(WIDTH * 0.5, RADIUS * sin(a0), RADIUS * cos(a0))
		for v in [[tl, Vector2(u0, 0)], [tr, Vector2(u1, 0)], [br, Vector2(u1, 1)],
				[tl, Vector2(u0, 0)], [br, Vector2(u1, 1)], [bl, Vector2(u0, 1)]]:
			st.set_normal(nrm)
			st.set_uv(v[1])
			st.add_vertex(v[0])
	return st.commit()

## Pose every reel for time t (seconds since the spin started).
## Rotating a drum by +theta about X carries its facets downward; facet 0 faces the
## camera whenever theta is a whole number of turns, which is where each reel lands.
func pose(t: float) -> void:
	for i in 3:
		var stop: float = _stops[i]
		var land := TAU * 40.0
		var theta: float
		if t < stop:
			theta = land - SPIN_SPEED * (stop - t)
		else:
			var s := t - stop
			theta = land + 0.16 * sin(s * 20.0) * exp(-s * 7.0)   # mechanical settle
		drums[i].rotation = Vector3(theta, 0, 0)

func spinning(i: int, t: float) -> bool:
	return t < _stops[i]
