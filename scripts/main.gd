extends Node
## SUPER CIWS - root node. Builds the low-res 3D viewport, the retro post filter
## and runs the arcade state machine (title / play / level-up / loot / lives / continue / scores).

enum State { TITLE, SCORES, PLAYING, LEVELUP, SLOT, DESTROYED, CONTINUE, GAMEOVER, NAME_ENTRY, ROSTER }

# Low-res render size. Landscape is the original 4:3 512x384; a portrait window (an
# upright arcade monitor) switches to 384 wide by 512..684 tall to fill it, 3:4 to 9:16.
# The HUD is always half this, in logical pixels.
var view_w := 512
var view_h := 384
const LANDSCAPE := Vector2i(512, 384)
const PORTRAIT_W := 384
const PORTRAIT_MAX_H := 684
const WING_SPACING := 17.0   # metres between linked CIWS mounts
const HUD_SCALE := 2
# initials: letters, digits, a little punctuation, then rub-out (<) and END (~)
const ALPHABET := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.!? <~"
const NAME_TIME := 30.0      # seconds to enter initials before the entry is taken as is
const DEMO_TIME := 32.0      # seconds of demo play in the attract loop

var state: int = State.TITLE
var view: SubViewport
var screen: ColorRect
# Final picture (filter + CRT) lives on its own layer so it can be turned for a monitor
# mounted on its side while the PC still outputs landscape: --rotate=90 or --rotate=270.
var output_layer: CanvasLayer
var rotate_deg := 0
var screen_mat: ShaderMaterial
# CRT post effect (ported from verdictzero/super-mb): palette pass -> composite signal ->
# phosphor afterglow -> halation blur -> curved tube. C toggles it against the LCD look.
var crt_on := true
var crt_rect: ColorRect
var crt_passes: Array[SubViewport] = []
var crt_blur_h: Array
var crt_blur_v: Array
var pal_mat: ShaderMaterial
var mat_signal: ShaderMaterial
var mat_tube: ShaderMaterial
var crt_frame := 0.0
var degauss := 0.0
var world: World
var turret: Turret                 # main mount: camera + player input
var wings: Array[Turret] = []      # LINKED MOUNT wing guns, shown as the upgrade levels up
var enemies: Node3D
var projectiles: Node3D
var fx: Node3D
var casings: Casings
var hud: Hud
var laser: LaserBeam
var lasers: Array[LaserBeam] = []  # one beam per mount, lasers[0] == laser

var mouse_delta := Vector2.ZERO
var state_timer := 0.0
var attract_timer := 0.0
var spawn_timer := 2.0
var next_boss_time := 240.0
var fire_accum := 0.0
var laser_heat := 0.0
var laser_locked := false
var missile_timer := 0.0
var levelup_choices: Array = []
var levelup_cursor := 0
var pending_levelups := 0
var slot: Dictionary = {}
var continue_timer := 0.0
var name_letters: Array = [0, 0, 0]
var name_cursor := 0
var name_timer := 0.0
# Arcade attract loop: TITLE -> SCORES -> demo game -> ROSTER -> TITLE. The demo is a
# real run steered by the autoaim bot (it takes its own upgrades) with the sound turned
# down; START at any point drops the player into a real game. Credits: FREE PLAY by
# default; --coin makes each game and continue cost a credit (COIN key = 5 / Insert).
var demo := false
var free_play := true
var credits := 0
var state_entered_at := 0.0
var rank := -1
var message := ""
var message_timer := 0.0
var flash := 0.0
var damage_flash := 0.0
var threat := false
var invuln := 0.0
var _time := 0.0

# --- touch ---------------------------------------------------------------
var touch_enabled := false
var touches: Dictionary = {}        # finger index -> {zone, start, pos, t}
var touch_stick := Vector2.ZERO     # virtual stick vector, -1..1
var touch_btn1_held := false
var touch_tap := false              # one-frame edge: a short tap was released
var touch_tap_pos := Vector2.ZERO
var touch_btn2_tap := false
var touch_nav := Vector2i.ZERO      # swipe direction released this frame
var game_rect := Rect2()
var overlay: TouchOverlay
var lut_view: SubViewport

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Sfx.process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_input()
	_build_scene()
	if OS.has_feature("template") and not OS.has_feature("editor"):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	_enter(State.TITLE)
	_apply_debug_args()

## Command line (after "--"): --autostart  --fast-forward=SECONDS  --state=levelup|slot|scores|continue|nameentry|destroyed  --autoaim  --touch  --mounts=1..3
func _apply_debug_args() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		return
	for a in args:
		if a == "--autostart" or a.begins_with("--fast-forward") or a.begins_with("--state"):
			start_run()
			break
	for a in args:
		if a.begins_with("--fast-forward="):
			var secs := float(a.get_slice("=", 1))
			Game.run_time = secs
			for i in 10:
				var lvl_up := Game.add_xp(Game.xp_needed())
				if lvl_up:
					var ch := Game.offer_choices(1)
					if not ch.is_empty():
						Game.grant(ch[0])
			for id in ["radar", "laser", "missiles"]:
				if Game.item_level(id) == 0:
					Game.grant(id)
			_refresh_mounts()
			for i in 12:
				spawn_enemy(Enemy.Type.values()[i % 3], 1 if i == 3 else 0)
			for e in enemies.get_children():
				e.global_position *= 0.45
				e.global_position.y = max(e.global_position.y, 12.0)
			pending_levelups = 0
		elif a.begins_with("--mounts="):
			while Game.mount_count() < clampi(int(a.get_slice("=", 1)), 1, 3):
				Game.grant("linked")
			_refresh_mounts()
		elif a.begins_with("--rotate="):
			rotate_deg = posmod(int(a.get_slice("=", 1)), 360)
			_layout()
		elif a == "--nocrt":
			set_crt(false)
		elif a == "--coin":
			free_play = false
		elif a == "--demo":
			_start_demo()
		elif a == "--bot":
			debug_autoaim = true
			debug_bot = true
		elif a == "--autoaim":
			debug_autoaim = true
		elif a == "--touch":
			touch_enabled = true
			_layout()
		elif a.begins_with("--state="):
			match a.get_slice("=", 1):
				"levelup": _enter(State.LEVELUP)
				"slot": _start_slot("purple")
				"scores": rank = 2; _enter(State.SCORES)
				"continue": Game.lives = 0; _enter(State.CONTINUE)
				"nameentry": _enter(State.NAME_ENTRY)
				"destroyed": _enter(State.DESTROYED)
				"roster": _enter(State.ROSTER)

var debug_autoaim := false
var debug_bot := false            # --bot: autoaim plus takes every card and crate (pacing tests)
var last_upgrade_at := -999.0     # Game.run_time when the last upgrade screen opened

# --- scene -----------------------------------------------------------------
func _build_scene() -> void:
	view = SubViewport.new()
	view.size = Vector2i(view_w, view_h)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	view.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	view.handle_input_locally = false
	view.oversampling = false   # keep pixel fonts on their native grids
	# Main is PROCESS_MODE_ALWAYS so menus keep running; the game world must not inherit that.
	view.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(view)

	world = World.new()
	view.add_child(world)
	turret = Turret.new()
	view.add_child(turret)
	# wing mounts stand in a row beside the main gun: first to its right on screen, then left
	for x in [-WING_SPACING, WING_SPACING]:
		var w := Turret.new()
		w.linked = true
		w.position = Vector3(x, 0, 0)
		w.visible = false
		view.add_child(w)
		wings.append(w)
	enemies = Node3D.new()
	view.add_child(enemies)
	projectiles = Node3D.new()
	view.add_child(projectiles)
	fx = Node3D.new()
	view.add_child(fx)
	casings = Casings.new()
	view.add_child(casings)
	laser = LaserBeam.new()
	view.add_child(laser)
	lasers.append(laser)
	for i in wings.size():
		var lb := LaserBeam.new()
		view.add_child(lb)
		lasers.append(lb)

	var layer := CanvasLayer.new()
	# HUD draws in logical pixels (half the render size) at 2x: shapes scaled, fonts on
	# their native grids
	view.add_child(layer)
	hud = Hud.new()
	hud.main = self
	hud.process_mode = Node.PROCESS_MODE_ALWAYS
	hud.size = Vector2(view_w, view_h)
	layer.add_child(hud)

	output_layer = CanvasLayer.new()
	output_layer.layer = -1     # under the touch controls, which stay unrotated on layer 0
	add_child(output_layer)
	screen = ColorRect.new()
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen_mat = ShaderMaterial.new()
	screen_mat.shader = load("res://shaders/retro.gdshader")
	var pal := PackedColorArray(Palette.COLORS)
	while pal.size() < 128:
		pal.append(Color.BLACK)
	screen_mat.set_shader_parameter("palette", pal)
	screen_mat.set_shader_parameter("palette_size", Palette.COLORS.size())
	screen_mat.set_shader_parameter("low_res", Vector2(view_w, view_h))
	screen_mat.set_shader_parameter("screen_tex", view.get_texture())
	screen.material = screen_mat
	output_layer.add_child(screen)

	# palette lookup table, rendered once on the GPU
	lut_view = SubViewport.new()
	lut_view.size = Vector2i(1024, 32)
	lut_view.disable_3d = true
	lut_view.transparent_bg = false
	lut_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var lut_rect := ColorRect.new()
	lut_rect.size = Vector2(1024, 32)
	var lut_mat := ShaderMaterial.new()
	lut_mat.shader = load("res://shaders/palette_lut.gdshader")
	lut_mat.set_shader_parameter("palette", pal)
	lut_mat.set_shader_parameter("palette_size", Palette.COLORS.size())
	lut_rect.material = lut_mat
	lut_view.add_child(lut_rect)
	add_child(lut_view)
	screen_mat.set_shader_parameter("lut_tex", lut_view.get_texture())

	# CRT chain. The palette pass is the same retro shader at native res without the LCD
	# stripes, so the tube sees exactly the dithered palette picture.
	var low := Vector2i(view_w, view_h)
	var pp := _crt_pass(low, "res://shaders/retro.gdshader", false)
	pal_mat = pp[1]
	pal_mat.set_shader_parameter("palette", pal)
	pal_mat.set_shader_parameter("palette_size", Palette.COLORS.size())
	pal_mat.set_shader_parameter("low_res", Vector2(low))
	pal_mat.set_shader_parameter("screen_tex", view.get_texture())
	pal_mat.set_shader_parameter("lut_tex", lut_view.get_texture())
	pal_mat.set_shader_parameter("game_rect", Vector4(0, 0, 1, 1))
	pal_mat.set_shader_parameter("mask_strength", 0.0)
	pal_mat.set_shader_parameter("row_gap", 0.0)
	pal_mat.set_shader_parameter("gain", 1.0)
	var sig := _crt_pass(low, "res://shaders/crt_signal.gdshader", false)
	mat_signal = sig[1]
	mat_signal.set_shader_parameter("u_src", pp[0].get_texture())
	mat_signal.set_shader_parameter("u_res", Vector2(low))
	mat_signal.set_shader_parameter("u_lines", float(view_h / 2))
	# gentler than super-mb's defaults: 8 px text and a bright desert must stay readable
	mat_signal.set_shader_parameter("u_rf", 0.12)
	mat_signal.set_shader_parameter("u_composite", 0.4)
	var pho := _crt_pass(low, "res://shaders/crt_phosphor.gdshader", true)
	pho[1].set_shader_parameter("u_cur", sig[0].get_texture())
	var half := low / 2
	crt_blur_h = _crt_pass(half, "res://shaders/crt_blur.gdshader", false)
	var bh := crt_blur_h
	bh[1].set_shader_parameter("u_tex", pho[0].get_texture())
	bh[1].set_shader_parameter("u_step", Vector2(2.2 / float(half.x), 0.0))
	crt_blur_v = _crt_pass(half, "res://shaders/crt_blur.gdshader", false)
	var bv := crt_blur_v
	bv[1].set_shader_parameter("u_tex", bh[0].get_texture())
	bv[1].set_shader_parameter("u_step", Vector2(0.0, 2.2 / float(half.y)))
	crt_rect = ColorRect.new()
	crt_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mat_tube = ShaderMaterial.new()
	mat_tube.shader = load("res://shaders/crt_tube.gdshader")
	mat_tube.set_shader_parameter("u_tex", pho[0].get_texture())
	mat_tube.set_shader_parameter("u_bloom", bv[0].get_texture())
	mat_tube.set_shader_parameter("u_lines", float(view_h / 2))
	mat_tube.set_shader_parameter("u_curve", 0.45)
	mat_tube.set_shader_parameter("u_round_corners", true)   # the HUD sits at the edges
	mat_tube.set_shader_parameter("u_glow", 0.35)
	mat_tube.set_shader_parameter("u_mask_amt", 0.7)
	mat_tube.set_shader_parameter("u_scan", 0.6)
	mat_tube.set_shader_parameter("u_gain", 0.82)
	crt_rect.material = mat_tube
	output_layer.add_child(crt_rect)

	overlay = TouchOverlay.new()
	overlay.main = self
	overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(overlay)
	touch_enabled = DisplayServer.is_touchscreen_available()
	get_tree().root.size_changed.connect(_layout)
	_layout()

## One off-screen CRT pass: a viewport holding a full-size rect with the shader on it
## (super-mb's construction). Feedback passes keep last frame for the phosphor afterglow.
func _crt_pass(size: Vector2i, shader_path: String, feedback: bool) -> Array:
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if feedback:
		vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	add_child(vp)
	var rect := ColorRect.new()
	rect.size = Vector2(size)
	var mat := ShaderMaterial.new()
	mat.shader = load(shader_path)
	rect.material = mat
	vp.add_child(rect)
	crt_passes.append(vp)
	return [vp, mat, rect]

func set_crt(on: bool) -> void:
	crt_on = on
	crt_rect.visible = on
	for vp in crt_passes:
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	if on:
		degauss = 1.0

## Resize the whole picture chain: the game viewport, the HUD and every CRT pass.
func _apply_view(size: Vector2i) -> void:
	view_w = size.x
	view_h = size.y
	view.size = size
	hud.size = Vector2(size)
	screen_mat.set_shader_parameter("low_res", Vector2(size))
	pal_mat.set_shader_parameter("low_res", Vector2(size))
	mat_signal.set_shader_parameter("u_res", Vector2(size))
	mat_signal.set_shader_parameter("u_lines", float(size.y / 2))
	mat_tube.set_shader_parameter("u_lines", float(size.y / 2))
	var half := size / 2
	for i in crt_passes.size():
		var vp := crt_passes[i]
		var full: bool = vp != crt_blur_h[0] and vp != crt_blur_v[0]
		vp.size = size if full else half
		(vp.get_child(0) as Control).size = Vector2(vp.size)
	crt_blur_h[1].set_shader_parameter("u_step", Vector2(2.2 / float(half.x), 0.0))
	crt_blur_v[1].set_shader_parameter("u_step", Vector2(0.0, 2.2 / float(half.y)))
	turret.set_portrait(size.y > size.x, float(size.y) / float(size.x))

## Pick the render shape for the window and fit it. Landscape windows get the original
## 4:3 picture; portrait windows (an upright arcade monitor, a phone held upright) get
## a portrait picture that fills them, from 3:4 up to 9:16. Touch devices in portrait
## keep 3:4 with the game at the top, so the controls have room underneath.
func _layout() -> void:
	var phys := Vector2(get_viewport().size)
	if phys.x < 1.0 or phys.y < 1.0:
		return
	# a sideways-mounted monitor: lay out for the swapped size, then turn the output layer
	var turned := rotate_deg == 90 or rotate_deg == 270
	var ws := Vector2(phys.y, phys.x) if turned else phys
	output_layer.rotation = deg_to_rad(rotate_deg)
	match rotate_deg:
		90: output_layer.offset = Vector2(phys.x, 0)
		180: output_layer.offset = phys
		270: output_layer.offset = Vector2(0, phys.y)
		_: output_layer.offset = Vector2.ZERO
	screen.position = Vector2.ZERO
	screen.size = ws
	var want := LANDSCAPE
	if ws.y > ws.x:
		var tall := float(PORTRAIT_W) * ws.y / ws.x
		if touch_enabled:
			tall = float(PORTRAIT_W) * 4.0 / 3.0
		want = Vector2i(PORTRAIT_W, int(clampf(roundf(tall / 4.0) * 4.0, PORTRAIT_W * 4.0 / 3.0, PORTRAIT_MAX_H)))
	if want != Vector2i(view_w, view_h):
		_apply_view(want)
	var aspect := float(view_w) / float(view_h)
	var w: float
	var h: float
	if ws.x / ws.y >= aspect:
		h = ws.y
		w = h * aspect
	else:
		w = ws.x
		h = w / aspect
	var pos := Vector2((ws.x - w) * 0.5, (ws.y - h) * 0.5)
	if ws.y > ws.x and touch_enabled:
		pos.y = 0.0
	game_rect = Rect2(pos, Vector2(w, h))
	screen_mat.set_shader_parameter("game_rect", Vector4(pos.x / ws.x, pos.y / ws.y, w / ws.x, h / ws.y))
	crt_rect.position = pos
	crt_rect.size = Vector2(w, h)
	mat_tube.set_shader_parameter("u_out", Vector2(w, h))
	overlay.layout(ws, game_rect, touch_enabled and rotate_deg == 0)

## Window position -> HUD logical coordinates, or (-1,-1) when outside the game.
func window_to_hud(p: Vector2) -> Vector2:
	if not game_rect.has_point(p):
		return Vector2(-1, -1)
	return (p - game_rect.position) / game_rect.size * Vector2(view_w / HUD_SCALE, view_h / HUD_SCALE)

# --- input -----------------------------------------------------------------
func _key(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	return e

func _joy(b: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = b
	return e

func _axis(a: JoyAxis, v: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = a
	e.axis_value = v
	return e

func _mouse(b: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = b
	return e

func _action(name: String, events: Array) -> void:
	if not InputMap.has_action(name):
		InputMap.add_action(name, 0.4)
	for e in events:
		InputMap.action_add_event(name, e)

func _setup_input() -> void:
	# Button 1: the one arcade button. Button 2: optional second button.
	_action("btn1", [_key(KEY_SPACE), _key(KEY_ENTER), _key(KEY_Z), _key(KEY_CTRL), _joy(JOY_BUTTON_A), _joy(JOY_BUTTON_START), _mouse(MOUSE_BUTTON_LEFT)])
	_action("btn2", [_key(KEY_X), _key(KEY_SHIFT), _key(KEY_ALT), _joy(JOY_BUTTON_B), _joy(JOY_BUTTON_X), _mouse(MOUSE_BUTTON_RIGHT)])
	_action("aim_left", [_key(KEY_LEFT), _key(KEY_A), _joy(JOY_BUTTON_DPAD_LEFT), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action("aim_right", [_key(KEY_RIGHT), _key(KEY_D), _joy(JOY_BUTTON_DPAD_RIGHT), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_action("aim_up", [_key(KEY_UP), _key(KEY_W), _joy(JOY_BUTTON_DPAD_UP), _axis(JOY_AXIS_LEFT_Y, -1.0)])
	_action("aim_down", [_key(KEY_DOWN), _key(KEY_S), _joy(JOY_BUTTON_DPAD_DOWN), _axis(JOY_AXIS_LEFT_Y, 1.0)])
	# menu navigation re-uses the built-in ui_* actions; add WASD to them
	_action("ui_left", [_key(KEY_A)])
	_action("ui_right", [_key(KEY_D)])
	_action("ui_up", [_key(KEY_W)])
	_action("ui_down", [_key(KEY_S)])
	_action("fullscreen", [_key(KEY_F11)])
	_action("crt", [_key(KEY_C)])
	_action("coin", [_key(KEY_5), _key(KEY_INSERT)])
	_action("music", [_key(KEY_M)])
	_action("quit", [_key(KEY_ESCAPE)])

func _touch_zone(p: Vector2) -> String:
	if p.distance_to(overlay.btn2_center) <= overlay.btn2_radius * 1.3 and state == State.PLAYING and Game.missile_count > 0:
		return "btn2"
	if p.x < get_viewport().size.x * 0.5:
		return "stick"
	return "btn1"

func _handle_touch(event: InputEvent) -> void:
	if not touch_enabled:
		touch_enabled = true
		_layout()
	if event is InputEventScreenTouch:
		if event.pressed:
			var zone := _touch_zone(event.position)
			touches[event.index] = {"zone": zone, "start": event.position, "pos": event.position, "t": _time}
			if zone == "btn2":
				touch_btn2_tap = true
		elif touches.has(event.index):
			var t: Dictionary = touches[event.index]
			var d: Vector2 = event.position - t["start"]
			var ui: float = overlay.ui
			if _time - t["t"] < 0.4 and d.length() < ui * 0.35:
				touch_tap = true
				touch_tap_pos = event.position
			elif d.length() > ui * 0.8 and state != State.PLAYING:
				if absf(d.x) > absf(d.y):
					touch_nav = Vector2i(signi(int(d.x)), 0)
				else:
					touch_nav = Vector2i(0, signi(int(d.y)))
			touches.erase(event.index)
	elif event is InputEventScreenDrag and touches.has(event.index):
		var t: Dictionary = touches[event.index]
		t["pos"] = event.position
		if t["zone"] == "stick":
			var v: Vector2 = (event.position - t["start"]) / overlay.stick_radius
			touch_stick = v.limit_length(1.0)
	# derived states
	touch_btn1_held = false
	var stick_active := false
	for t in touches.values():
		if t["zone"] == "btn1":
			touch_btn1_held = true
		if t["zone"] == "stick":
			stick_active = true
	if not stick_active:
		touch_stick = Vector2.ZERO

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		_handle_touch(event)
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		mouse_delta += event.relative
	if event.is_action_pressed("coin"):
		add_credit()
	if event.is_action_pressed("music"):
		Music.toggle()
	if event.is_action_pressed("crt"):
		set_crt(not crt_on)
	if event.is_action_pressed("fullscreen"):
		var fs := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fs else DisplayServer.WINDOW_MODE_FULLSCREEN)
	if event.is_action_pressed("quit"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif OS.has_feature("template"):
			get_tree().quit()
	if event is InputEventMouseButton and event.pressed and state == State.PLAYING and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func btn1() -> bool:
	if debug_bot and (state == State.LEVELUP or state == State.SLOT or state == State.CONTINUE):
		return true
	if demo and (state == State.LEVELUP or state == State.SLOT):
		return _time - state_entered_at > 1.4    # linger so the attract shows the screen
	return start_pressed()

## The real start button / tap, never the demo bot.
func start_pressed() -> bool:
	return Input.is_action_just_pressed("btn1") or touch_tap

func add_credit() -> void:
	if free_play:
		return
	credits = mini(credits + 1, 99)
	Sfx.play("coin")
	degauss = maxf(degauss, 0.4)

## Spend a credit if the cabinet needs one. False (and a buzz) when there is none.
func use_credit() -> bool:
	if free_play:
		return true
	if credits <= 0:
		Sfx.play("warning", -10.0, 1.6)
		return false
	credits -= 1
	return true

func try_start() -> void:
	if not use_credit():
		return
	if demo:
		_end_demo(false)
	start_run()

func _start_demo() -> void:
	start_run()
	demo = true
	Sfx.attract_db = -14.0
	spawn_timer = 0.5
	# show off a little: missiles, radar and a wing gun from the first second
	for id in ["missiles", "radar", "vulcan", "linked"]:
		Game.grant(id)
	_refresh_mounts()

func _end_demo(to_roster: bool) -> void:
	demo = false
	Sfx.attract_db = 0.0
	for n in enemies.get_children(): n.queue_free()
	for n in projectiles.get_children(): n.queue_free()
	for n in fx.get_children(): n.queue_free()
	Game.new_run()
	_set_destroyed(false)
	_refresh_mounts()
	if to_roster:
		_enter(State.ROSTER)

func btn1_held() -> bool:
	return Input.is_action_pressed("btn1") or touch_btn1_held

func btn2() -> bool:
	return Input.is_action_just_pressed("btn2") or touch_btn2_tap

func nav_left() -> bool:
	return Input.is_action_just_pressed("ui_left") or Input.is_action_just_pressed("aim_left") or touch_nav.x < 0

func nav_right() -> bool:
	return Input.is_action_just_pressed("ui_right") or Input.is_action_just_pressed("aim_right") or touch_nav.x > 0

func nav_up() -> bool:
	return Input.is_action_just_pressed("ui_up") or Input.is_action_just_pressed("aim_up") or touch_nav.y < 0

func nav_down() -> bool:
	return Input.is_action_just_pressed("ui_down") or Input.is_action_just_pressed("aim_down") or touch_nav.y > 0

# --- state machine ---------------------------------------------------------
func _enter(s: int) -> void:
	state = s
	state_timer = 0.0
	state_entered_at = _time
	if OS.has_environment("TRACE_STATES"):
		print("STATE t=%.1f %s demo=%s run=%.1f" % [_time, State.keys()[s], demo, Game.run_time])
	get_tree().paused = state != State.PLAYING
	_stop_lasers()
	Sfx.loop("laser", false)
	turret.firing = state == State.PLAYING
	match state:
		State.TITLE:
			attract_timer = 9.0
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if not OS.has_feature("template") else Input.MOUSE_MODE_HIDDEN
		State.SCORES:
			attract_timer = 9.0
		State.ROSTER:
			attract_timer = 10.0
		State.PLAYING:
			if OS.has_feature("template") and not demo:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		State.LEVELUP:
			if debug_bot:
				print("PACE t=%.0f LEVELUP lv=%d threat=%.2f" % [Game.run_time, Game.level, Game.threat()])
			last_upgrade_at = Game.run_time
			levelup_choices = Game.offer_choices(3)
			levelup_cursor = 0
			if levelup_choices.is_empty():
				Game.hp = Game.max_hp
				Game.add_score(1000)
				pending_levelups = 0
				_enter(State.PLAYING)
				return
			Sfx.play("levelup")
		State.DESTROYED:
			state_timer = 3.0
			Sfx.play("explode_big")
			Sfx.play("lost_life")
			if not demo:
				Input.vibrate_handheld(400)
			for m in mounts():
				Explosion.spawn(fx, m.gun_pos(), 4.0, [Palette.ORANGE, Palette.YELLOW, Palette.WHITE, Palette.RED], 18)
				Debris.spawn(fx, m.gun_pos(), 16, [Palette.SLATE, Palette.LIGHT, Palette.STEEL, Palette.DARK, Palette.RUST], 1.6, 1.4)
			_set_destroyed(true)
			Game.lives -= 1
			for e in get_tree().get_nodes_in_group("enemies"):
				if e.global_position.distance_to(Vector3.ZERO) < 170.0 and not e.is_boss:
					e.die(false)
			for p in projectiles.get_children():
				p.queue_free()
		State.CONTINUE:
			continue_timer = 10.0
			Sfx.play("countdown")
		State.GAMEOVER:
			state_timer = 3.5
		State.NAME_ENTRY:
			name_letters = [0, 0, 0]
			name_cursor = 0
			name_timer = NAME_TIME
			Sfx.play("jackpot")

func start_run() -> void:
	Game.new_run()
	for n in enemies.get_children(): n.queue_free()
	for n in projectiles.get_children(): n.queue_free()
	for n in fx.get_children(): n.queue_free()
	turret.yaw = 0.0; turret.target_yaw = 0.0
	turret.pitch = 10.0; turret.target_pitch = 10.0
	_set_destroyed(false)
	_refresh_mounts()
	spawn_timer = 1.5
	next_boss_time = 240.0
	fire_accum = 0.0
	laser_heat = 0.0
	laser_locked = false
	missile_timer = 0.0
	pending_levelups = 0
	last_upgrade_at = -999.0
	rank = -1
	invuln = 2.0
	Sfx.play("coin")
	degauss = maxf(degauss, 0.8)   # the tube rings as the credit goes in
	spawn_timer = 3.0              # PLAYER 1 / READY / GO before the first contact
	_enter(State.PLAYING)

func show_message(m: String, t: float = 2.0) -> void:
	message = m
	message_timer = t

func _process(delta: float) -> void:
	_time += delta
	if message_timer > 0.0:
		message_timer -= delta
	flash = max(0.0, flash - delta * 4.0)
	damage_flash = max(0.0, damage_flash - delta * 2.5)
	screen_mat.set_shader_parameter("flash", flash)
	screen_mat.set_shader_parameter("damage", damage_flash)
	if crt_on:
		pal_mat.set_shader_parameter("flash", flash)
		pal_mat.set_shader_parameter("damage", damage_flash)
		# wrapped so shader angles stay small (see crt_signal.gdshader): 26000 is even and a
		# whole number of every cycle the passes use, so the wrap never shows
		crt_frame = fmod(crt_frame + 1.0, 26000.0)
		degauss = maxf(0.0, degauss - delta * 0.7)
		mat_signal.set_shader_parameter("u_frame", crt_frame)
		mat_tube.set_shader_parameter("u_frame", crt_frame)
		mat_tube.set_shader_parameter("u_degauss", minf(1.0, degauss))
	if Enemy.pulse_mat:
		World.set_emission(Enemy.pulse_mat, Palette.c(Palette.ORANGE) * (1.0 + 3.0 * max(0.0, sin(_time * 9.0))))
	match state:
		State.TITLE:
			attract_timer -= delta
			if start_pressed():
				try_start()
			elif attract_timer <= 0.0:
				_enter(State.SCORES)
		State.SCORES:
			attract_timer -= delta
			if start_pressed():
				try_start()
			elif attract_timer <= 0.0:
				rank = -1
				_start_demo()
		State.ROSTER:
			attract_timer -= delta
			if start_pressed():
				try_start()
			elif attract_timer <= 0.0:
				_enter(State.TITLE)
		State.PLAYING:
			_update_playing(delta)
		State.LEVELUP:
			_update_levelup()
		State.SLOT:
			_update_slot(delta)
		State.DESTROYED:
			state_timer -= delta
			if state_timer <= 0.0:
				if Game.lives > 0:
					Game.hp = Game.max_hp
					_set_destroyed(false)
					invuln = 3.0
					show_message("BACKUP UNIT ONLINE", 2.0)
					_enter(State.PLAYING)
				else:
					_enter(State.CONTINUE)
		State.CONTINUE:
			var before := int(ceil(continue_timer))
			continue_timer -= delta
			if int(ceil(continue_timer)) != before and continue_timer > 0.0:
				Sfx.play("countdown", 0.0, 1.0 if continue_timer > 3.0 else 1.4)
			if btn1() and use_credit():
				Game.continue_run()
				_set_destroyed(false)
				invuln = 3.0
				Sfx.play("coin")
				show_message("CONTINUE %d" % Game.continues_used, 2.0)
				_enter(State.PLAYING)
			elif continue_timer <= 0.0:
				_enter(State.GAMEOVER)
		State.GAMEOVER:
			state_timer -= delta
			if state_timer <= 0.0 or btn1():
				if Game.qualifies():
					_enter(State.NAME_ENTRY)
				else:
					rank = -1
					_enter(State.SCORES)
		State.NAME_ENTRY:
			_update_name_entry()
	if demo:
		# START drops straight into a real game; the demo ends by itself after a while
		# or as soon as the bot loses a unit
		if start_pressed():
			try_start()
		elif state == State.DESTROYED or state == State.CONTINUE or state == State.GAMEOVER \
				or (state == State.PLAYING and Game.run_time > DEMO_TIME):
			_end_demo(true)
	mouse_delta = Vector2.ZERO
	touch_tap = false
	touch_btn2_tap = false
	touch_nav = Vector2i.ZERO

# --- gameplay --------------------------------------------------------------
func _update_playing(delta: float) -> void:
	Game.tick(delta)
	invuln = max(0.0, invuln - delta)
	# the player steers left/right only; elevation tracks the target ahead by itself
	var steer := clampf(Input.get_axis("aim_left", "aim_right") + touch_stick.x, -1.0, 1.0)
	turret.aim(steer, mouse_delta.x, delta)
	if debug_autoaim or demo:
		var ne := nearest_enemy(turret.gun_pos())
		if ne != null:
			turret.assist_yaw(lead_point(ne), 1.0, delta)
			turret.target_yaw = wrapf(turret.target_yaw, -180.0, 180.0)
	var t := best_target()
	if t != null:
		var lp := lead_point(t)
		turret.track_pitch(lp)
		if Game.auto_track > 0.0:
			turret.assist_yaw(lp, Game.auto_track, delta)
	else:
		turret.idle_pitch()
	turret.update(delta)
	for w in mounts().slice(1):
		w.follow(turret, delta)

	# the gun never stops
	fire_accum += delta * Game.vulcan_rof
	while fire_accum >= 1.0:
		fire_accum -= 1.0
		_fire_round()

	# beam weapon on the button
	if Game.item_level("laser") > 0:
		var want := btn1_held() and not laser_locked
		if want:
			var ms := mounts()
			for i in ms.size():
				lasers[i].fire(ms[i].muzzle_pos(), ms[i].aim_dir(), delta, Game.laser_dps, Game.laser_wide, Game.evolved.has("laser"))
			Sfx.loop("laser", true)
			if Game.laser_heat_cap > 0.0:
				laser_heat += 30.0 * delta
				if laser_heat >= Game.laser_heat_cap:
					laser_heat = Game.laser_heat_cap
					laser_locked = true
					Sfx.play("warning")
		else:
			_stop_lasers()
			Sfx.loop("laser", false)
			laser_heat = max(0.0, laser_heat - Game.laser_cooling * delta)
			if laser_locked and laser_heat < Game.laser_heat_cap * 0.3:
				laser_locked = false

	# missiles: auto when ready and something is in range, button 2 fires early
	if Game.missile_count > 0:
		missile_timer -= delta
		if missile_timer <= 0.0:
			var near := nearest_enemy(Vector3(0, 14, 0))
			var manual := btn2()
			if near != null and (manual or near.global_position.length() < 230.0):
				_launch_salvo()
				missile_timer = Game.missile_cooldown

	_try_level_up()
	_spawn_director(delta)
	threat = false
	for e in get_tree().get_nodes_in_group("enemies"):
		if e.type == e.Type.MISSILE and e.global_position.length() < 140.0:
			threat = true
			break

	if Game.hp <= 0.0:
		_enter(State.DESTROYED)

func _fire_round() -> void:
	var right := turret.camera.global_basis.x
	var back := turret.camera.global_basis.z
	for m in mounts():
		_fire_mount(m, right, back)
	if randi() % 2 == 0:
		Sfx.play("shot" if randf() < 0.5 else "shot2", -12.0, randf_range(0.9, 1.15))

func _fire_mount(mount: Turret, right: Vector3, back: Vector3) -> void:
	var base := mount.aim_dir()
	for i in Game.vulcan_rounds:
		var spread := deg_to_rad(Game.vulcan_spread)
		var axis := base.cross(Vector3.UP).normalized()
		if axis.length_squared() < 0.001:
			axis = Vector3.RIGHT
		var d := base.rotated(axis, randf_range(-spread, spread)).rotated(base, randf() * TAU)
		var b := Bullet.new()
		b.velocity = d * Game.bullet_speed
		b.damage = Game.vulcan_dmg
		projectiles.add_child(b)
		b.global_position = mount.muzzle_pos() + Vector3(randf_range(-0.3, 0.3), randf_range(-0.3, 0.3), 0) + (axis * (i - 0.5) * 1.6 if Game.vulcan_rounds > 1 else Vector3.ZERO)
		casings.eject(mount.eject_pos(right), right, back)

func _launch_salvo() -> void:
	var list := get_tree().get_nodes_in_group("enemies").filter(func(e): return not e.dead)
	list.sort_custom(func(a, b): return a.global_position.length() < b.global_position.length())
	if list.is_empty():
		return
	var k := 0
	for mount in mounts():
		for i in Game.missile_count:
			var m := HomingMissile.new()
			m.target = list[k % list.size()]
			k += 1
			m.damage = 6.0
			m.splash = Game.missile_splash
			projectiles.add_child(m)
			var side := -1.0 if i % 2 == 0 else 1.0
			m.global_position = mount.gun_pos() + mount.yaw_node.global_basis.x * side * 3.0 + Vector3(0, 2, 0)
			m.dir = (Vector3.UP * 1.2 + mount.yaw_node.global_basis.x * side * 0.6 + mount.aim_dir() * 0.4).normalized()
	Sfx.play("missile", 0.0, randf_range(0.9, 1.1))

func _spawn_director(delta: float) -> void:
	var t: float = Game.run_time
	spawn_timer -= delta
	var alive := get_tree().get_nodes_in_group("enemies").size()
	if spawn_timer <= 0.0 and alive < 36:
		spawn_timer = Game.spawn_interval() * randf_range(0.7, 1.3)
		var weights := {Enemy.Type.QUAD: 5.0}
		if t > 40.0: weights[Enemy.Type.FIXED] = 3.0
		if t > 90.0: weights[Enemy.Type.MISSILE] = 1.5 + t / 240.0
		var total := 0.0
		for w in weights.values(): total += w
		var r := randf() * total
		var type: int = Enemy.Type.QUAD
		for k in weights.keys():
			r -= weights[k]
			if r <= 0.0:
				type = k
				break
		var advanced := 0
		if randf() < Game.advanced_chance():
			advanced = 2 if randf() < 0.25 else 1
		spawn_enemy(type, advanced)
		# extra spawns per tick as the threat climbs
		if Game.threat() > 1.8 and randf() < 0.35:
			spawn_enemy(Enemy.Type.QUAD, 0)
		if Game.threat() > 3.0 and randf() < 0.35:
			spawn_enemy(Enemy.Type.FIXED, 0)
	if t >= next_boss_time:
		next_boss_time += 300.0
		spawn_enemy(Enemy.Type.UFO, 0)
		show_message("WARNING: UFO CONTACT", 3.0)
		Sfx.play("warning")

func difficulty() -> float:
	return Game.threat()

func spawn_enemy(type: int, advanced: int, at: Vector3 = Vector3.INF) -> Enemy:
	var e := Enemy.new()
	e.setup(type, advanced, difficulty())
	enemies.add_child(e)
	if at != Vector3.INF:
		e.global_position = at
	else:
		# bearing inside the attack cone, measured from the battery's forward (+Z)
		var half := deg_to_rad(Game.attack_arc() * 0.5)
		var a := randf_range(-half, half)
		var r := 300.0
		var alt := 30.0
		match type:
			Enemy.Type.QUAD: r = randf_range(260, 320); alt = randf_range(15, 45)
			Enemy.Type.FIXED: r = randf_range(330, 390); alt = randf_range(25, 60)
			Enemy.Type.MISSILE: r = randf_range(380, 450); alt = randf_range(60, 130)
			Enemy.Type.UFO: r = 320.0; alt = 75.0
		e.global_position = Vector3(sin(a) * r, alt, cos(a) * r)
	if advanced > 0:
		show_message("ADVANCED CONTACT!", 1.5)
	return e

func spawn_from_boss(pos: Vector3) -> void:
	if get_tree().get_nodes_in_group("enemies").size() < 40:
		var e := spawn_enemy(Enemy.Type.QUAD, 0, pos + Vector3(randf_range(-10, 10), -8, randf_range(-10, 10)))
		e.position.y = max(e.position.y, 10.0)

func nearest_enemy(from: Vector3) -> Node3D:
	var best: Node3D = null
	var bd := INF
	for e in get_tree().get_nodes_in_group("enemies"):
		if e.dead:
			continue
		var d: float = e.global_position.distance_squared_to(from)
		if d < bd:
			bd = d
			best = e
	return best

func best_target() -> Node3D:
	## The enemy the gun is pointed toward: smallest heading error (elevation is ignored,
	## the barrel finds that itself), favouring missiles, the boss and anything close.
	var best: Node3D = null
	var bs := INF
	for e in get_tree().get_nodes_in_group("enemies"):
		if e.dead:
			continue
		var ang := absf(turret.yaw_error(e.global_position))
		if ang > Turret.TRACK_WINDOW:
			continue
		var dist: float = e.global_position.distance_to(turret.gun_pos())
		var s := (ang + 2.0) * (0.5 if e.type == e.Type.MISSILE else 1.0) * (0.7 if e.is_boss else 1.0) \
				* lerpf(0.6, 1.2, clampf(dist / 400.0, 0.0, 1.0))
		if s < bs:
			bs = s
			best = e
	return best

func lead_point(e: Node3D) -> Vector3:
	var m := turret.muzzle_pos()
	var p: Vector3 = e.global_position
	var v: Vector3 = e.velocity
	var s := Game.bullet_speed
	var t := p.distance_to(m) / s
	for i in 3:
		t = (p + v * t).distance_to(m) / s
	return p + v * t

# --- linked mounts ----------------------------------------------------------
## Every CIWS in the row, main mount first.
func mounts() -> Array[Turret]:
	var out: Array[Turret] = [turret]
	for w in wings:
		if w.visible:
			out.append(w)
	return out

## Show as many wing mounts as LINKED MOUNT allows; every mount shows the addons you own.
func _refresh_mounts() -> void:
	turret.refresh_addons()
	var xs: Array[float] = [0.0]
	for i in wings.size():
		var w := wings[i]
		var on := i < Game.mount_count() - 1
		if on and not w.visible:
			w.yaw = turret.yaw
			w.pitch = turret.pitch
			w.set_destroyed(turret.hidden_for_death)
			if state == State.LEVELUP or state == State.SLOT:
				show_message("LINKED MOUNT ONLINE", 2.0)
		w.visible = on
		w.refresh_addons()
		if on:
			xs.append(w.position.x)
	casings.mount_xs = xs
	var center := 0.0
	for x in xs:
		center += x / xs.size()
	turret.frame_mounts(Game.mount_count(), center)

func _set_destroyed(d: bool) -> void:
	turret.set_destroyed(d)
	for w in wings:
		w.set_destroyed(d)

func _stop_lasers() -> void:
	for lb in lasers:
		lb.stop()

# --- callbacks from entities ----------------------------------------------
func on_enemy_killed(e: Node3D, by_player: bool) -> void:
	var size := 1.0
	if e.advanced > 0: size = 1.8
	if e.is_boss: size = 3.2
	Explosion.spawn(fx, e.global_position, size, [Palette.ORANGE, Palette.YELLOW, Palette.WHITE, Palette.RED], 8 + int(size * 4))
	var wreck_cols := [Palette.RED, Palette.DARK, Palette.STEEL, Palette.RUST]
	if e.advanced == 1: wreck_cols.append(Palette.GOLD)
	if e.advanced == 2: wreck_cols.append(Palette.PURPLE)
	Debris.spawn(fx, e.global_position, 4 + int(size * 3), wreck_cols, 0.7 + size * 0.4)
	Sfx.play("explode_big" if e.is_boss else "explode", 0.0 if size > 1.0 else -4.0, randf_range(0.9, 1.2))
	if not by_player:
		return
	Game.register_kill(e.points)
	var chips := 1
	if e.advanced > 0: chips = 4
	if e.is_boss: chips = 8
	for i in chips:
		var c := XpChip.new()
		c.value = max(1, int(round(float(e.xp_value) / chips)))
		fx.add_child(c)
		c.global_position = e.global_position + Vector3(randf_range(-4, 4), randf_range(-2, 4), randf_range(-4, 4))
	if e.advanced > 0 or e.is_boss:
		var crate := Crate.new()
		crate.kind = "ufo" if e.is_boss else ("purple" if e.advanced == 2 else "advanced")
		fx.add_child(crate)
		crate.global_position = e.global_position
		flash = 0.5
		if e.is_boss:
			show_message("UFO DESTROYED  +%d" % e.points, 3.0)

func player_hit(dmg: float, at: Vector3) -> void:
	if state != State.PLAYING or invuln > 0.0:
		Explosion.spawn(fx, at, 1.0)
		return
	Game.hp -= dmg
	damage_flash = 1.0
	Sfx.play("damage")
	if not demo:
		Input.vibrate_handheld(90)
	Explosion.spawn(fx, at, 1.4, [Palette.RED, Palette.ORANGE, Palette.WHITE], 10)
	Game.multiplier = 1

func collect_xp(v: int) -> void:
	Sfx.play("xp", -10.0, randf_range(0.95, 1.2))
	if Game.add_xp(v, pending_levelups == 0):
		pending_levelups = 1
	_try_level_up()

## Upgrade screens are paced: one waits until Game.upgrade_gap() seconds of play have
## passed since the last one, so late runs are not a string of menus.
func _upgrade_ready() -> bool:
	return Game.run_time - last_upgrade_at >= Game.upgrade_gap()

func _try_level_up() -> void:
	if pending_levelups > 0 and state == State.PLAYING and _upgrade_ready():
		_enter(State.LEVELUP)

func open_crate(kind: String) -> void:
	if state != State.PLAYING:
		return
	# the UFO's crate always pays out; others landing inside the gap are salvaged
	if kind != "ufo" and not _upgrade_ready():
		var pts := 500 * (2 if kind == "purple" else 1)
		Game.add_score(pts)
		Game.hp = minf(Game.max_hp, Game.hp + Game.max_hp * 0.1)
		show_message("SALVAGED +%d" % pts, 1.5)
		if debug_bot:
			print("PACE t=%.0f SALVAGE %s" % [Game.run_time, kind])
		Sfx.play("confirm", -6.0)
		return
	_start_slot(kind)

# --- level up --------------------------------------------------------------
func _card_at(window_pos: Vector2) -> int:
	var hp := window_to_hud(window_pos)
	if hp.x < 0:
		return -1
	for i in levelup_choices.size():
		if hud.card_rect(i).has_point(hp):
			return i
	return -1

func _update_levelup() -> void:
	if touch_tap:
		# tap a card to select it; tap the selected card (or OK) to take it
		var idx := _card_at(touch_tap_pos)
		if idx >= 0 and idx != levelup_cursor:
			levelup_cursor = idx
			Sfx.play("select")
			touch_tap = false
		elif idx < 0 and game_rect.has_point(touch_tap_pos):
			touch_tap = false
	# cards sit in a row (landscape) or a column (portrait): either axis moves along them
	if nav_left() or (view_h > view_w and nav_up()):
		levelup_cursor = (levelup_cursor - 1 + levelup_choices.size()) % levelup_choices.size()
		Sfx.play("select")
	if nav_right() or (view_h > view_w and nav_down()):
		levelup_cursor = (levelup_cursor + 1) % levelup_choices.size()
		Sfx.play("select")
	if btn1():
		var id: String = levelup_choices[levelup_cursor]
		Game.grant(id)
		_refresh_mounts()
		Sfx.play("confirm")
		Sfx.play("jackpot", -8.0, 1.6)
		hud.take_burst(levelup_cursor)
		flash = 0.35
		pending_levelups = 0
		_enter(State.PLAYING)

# --- loot slot machine -----------------------------------------------------
func _start_slot(kind: String) -> void:
	var r := randf()
	var p5 := 0.08 + 0.03 * Game.luck
	var p3 := 0.25 + 0.04 * Game.luck
	var count := 1
	match kind:
		"ufo": count = 5
		"purple": count = 5 if r < p5 * 2.0 else 3
		_: count = 5 if r < p5 else (3 if r < p5 + p3 else 1)
	var rewards: Array = []
	var ev := Game.evolution_available()
	if ev != "":
		Game.evolve(ev)
		rewards.append({"id": ev, "evolve": true})
	while rewards.size() < count:
		var ups := Game.upgradable_owned()
		if ups.is_empty():
			Game.hp = Game.max_hp
			Game.add_score(1000)
			rewards.append({"id": "repair"})
		else:
			var id: String = ups[randi() % ups.size()]
			Game.grant(id)
			rewards.append({"id": id, "level": Game.item_level(id)})
	_refresh_mounts()
	var ids := Items.all_ids()
	var symbols: Array = []
	var first: String = rewards[0]["id"] if rewards[0]["id"] != "repair" else "armor"
	if count >= 3:
		symbols = [first, first, first]
	else:
		var others := ids.filter(func(i): return i != first)
		others.shuffle()
		symbols = [first, others[0], others[1]]
	slot = {"kind": kind, "count": count, "rewards": rewards, "t": 0.0, "stops": [1.1, 1.9, 2.7], "symbols": symbols, "done": false, "tick": 0.0, "stopped": 0}
	hud.reels_node.set_result(symbols, slot["stops"])
	Sfx.play("crate")
	last_upgrade_at = Game.run_time
	if debug_bot:
		print("PACE t=%.0f CRATE %s lv=%d" % [Game.run_time, kind, Game.level])
	_enter(State.SLOT)

func _update_slot(delta: float) -> void:
	slot["t"] += delta
	var t: float = slot["t"]
	if not slot["done"]:
		slot["tick"] -= delta
		if slot["tick"] <= 0.0 and t < slot["stops"][2]:
			slot["tick"] = 0.08
			Sfx.play("tick", -6.0)
		var stopped := 0
		for s in slot["stops"]:
			if t >= s:
				stopped += 1
		if stopped > slot["stopped"]:
			slot["stopped"] = stopped
			Sfx.play("reel_stop")
		if t > slot["stops"][2] + 0.3:
			slot["done"] = true
			var count: int = slot["count"]
			if count >= 5:
				Sfx.play("jackpot")
				flash = 1.0
				Game.add_score(5000)
			elif count >= 3:
				Sfx.play("levelup")
				Game.add_score(1500)
			else:
				Sfx.play("confirm")
	elif t > slot["stops"][2] + 0.8 and btn1():
		_enter(State.PLAYING)   # a waiting level-up comes after the gap, not straight after

# --- initials --------------------------------------------------------------
## Classic initials entry: the stick cycles the character under the cursor (left/right or
## up/down), the button locks it in and moves on, button 2 steps back. "<" rubs out the
## last letter, "~" (END) finishes early; after NAME_TIME the entry is taken as it stands.
func _update_name_entry() -> void:
	var n := ALPHABET.length()
	var dt := get_process_delta_time()
	var before := int(ceil(name_timer))
	name_timer -= dt
	if int(ceil(name_timer)) != before and name_timer <= 10.0 and name_timer > 0.0:
		Sfx.play("countdown", -6.0, 1.3)
	if nav_right() or nav_up():
		name_letters[name_cursor] = (name_letters[name_cursor] + 1) % n
		Sfx.play("select")
	if nav_left() or nav_down():
		name_letters[name_cursor] = (name_letters[name_cursor] - 1 + n) % n
		Sfx.play("select")
	if btn2() and name_cursor > 0:
		name_cursor -= 1
		Sfx.play("select", 0.0, 0.7)
	var finish := name_timer <= 0.0
	if btn1() and not finish:
		var ch: String = ALPHABET[name_letters[name_cursor]]
		if ch == "<":
			name_letters[name_cursor] = 0
			if name_cursor > 0:
				name_cursor -= 1
			Sfx.play("select", 0.0, 0.7)
		elif ch == "~":
			finish = true
		else:
			Sfx.play("confirm")
			name_cursor += 1
			if name_cursor >= 3:
				finish = true
			else:
				name_letters[name_cursor] = name_letters[name_cursor - 1]   # start from the last letter
	if finish:
		var initials := ""
		for i in 3:
			var ch: String = ALPHABET[name_letters[i]]
			var locked := i < name_cursor or (name_timer <= 0.0 and i == name_cursor)
			initials += ch if locked and ch != "<" and ch != "~" else " "
		if initials.strip_edges() == "":
			initials = "???"
		rank = Game.submit_score(initials)
		Sfx.play("jackpot", -6.0)
		_enter(State.SCORES)

