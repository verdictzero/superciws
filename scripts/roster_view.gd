class_name RosterView
extends Node
## The attract mode's enemy roster: every hostile type turning slowly on its own row,
## rendered like the slot reels into a little 3D world of its own (orthographic camera,
## key light) that the HUD draws next to the names and point values. The models are real
## Enemy nodes, so they carry the same red toon paint, ink outline and beacon lights as
## in the game, but they never join the "enemies" group and never process.

const ROWS := 4
const ROW_H := 1.0               # world units per row
const VIEW := Vector2i(112, 232) # render size in HUD canvas pixels (logical 56 x 116)

var vp: SubViewport
var pivots: Array[Node3D] = []

func _ready() -> void:
	vp = SubViewport.new()
	vp.size = VIEW
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = ROW_H * ROWS   # the whole column: rows VIEW.y / ROWS px apart
	cam.position = Vector3(0, -ROW_H * (ROWS - 1) * 0.5, 8)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.55, 0.55)
	env.ambient_light_energy = 0.5
	cam.environment = env
	vp.add_child(cam)
	cam.current = true
	var key := DirectionalLight3D.new()
	key.light_energy = 1.2
	key.light_color = Color(1.0, 0.95, 0.85)
	vp.add_child(key)
	key.look_at_from_position(Vector3(1.5, 2.5, 4.0), Vector3.ZERO, Vector3.UP)
	var types := [Enemy.Type.QUAD, Enemy.Type.FIXED, Enemy.Type.MISSILE, Enemy.Type.UFO]
	for i in ROWS:
		var pivot := Node3D.new()
		pivot.position = Vector3(0, -ROW_H * i, 0)
		vp.add_child(pivot)
		var e := Enemy.new()
		e.process_mode = Node.PROCESS_MODE_DISABLED
		pivot.add_child(e)
		e.setup(types[i], 0, 1.0)
		e.remove_from_group("enemies")
		# each model fills its row whatever its size in the game: its bounding box's
		# diagonal (a little over) fits the row, so no turn of the turntable can poke into the next one
		var box := _bounds(e)
		var diag := maxf(box.size.length(), 0.001)
		e.scale = Vector3.ONE * (1.2 * ROW_H / diag)
		e.position = -box.get_center() * e.scale.x
		pivots.append(pivot)

## Bounding box of every mesh under `root`, in root's own space.
func _bounds(root: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var inv := root.global_transform.affine_inverse()
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var b: AABB = (inv * mi.global_transform) * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box

func texture() -> Texture2D:
	return vp.get_texture()

## Render on: only while the roster screen is up.
func set_active(on: bool) -> void:
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED

## Pose for time t (seconds since the screen opened): a slow turntable, tipped toward the
## camera so the top of each airframe reads.
func pose(t: float) -> void:
	for i in pivots.size():
		pivots[i].rotation = Vector3(0.45, t * 0.9 + i * 0.8, 0.0)
