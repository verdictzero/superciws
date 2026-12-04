class_name Hud
extends Control
## Every screen of the game, drawn in logical pixels (half the render size: 256x192 in
## landscape, 192 x 256..342 on a portrait monitor) so it all goes through the palette and
## the CRT/LCD filter. Layouts are anchored to W, H and the centre line CX rather than
## fixed coordinates, so each screen adapts to either orientation. Reads state from Main.

var main: Node
var logo: Texture2D
var title_bg: Texture2D
var _time := 0.0

const S := 2.0   # viewport pixels per HUD pixel
var W := 256.0   # logical width / height of the current screen, set every frame
var H := 192.0
var CX := 128.0

var reels_node: SlotReels   # the loot machine's 3D reels
var roster_node: RosterView # the attract mode's turning enemy models

func _ready() -> void:
	reels_node = SlotReels.new()
	add_child(reels_node)
	roster_node = RosterView.new()
	add_child(roster_node)
	logo = load("res://assets/textures/logo.png")
	title_bg = load("res://assets/textures/title_bg.png")
	mouse_filter = Control.MOUSE_FILTER_IGNORE

# --- 2D particles for the upgrade and loot screens ----------------------------
var particles: Array = []     # {pos, vel, grav, life, max, col, size, kind, phase}
var _spark_acc := 0.0
var _last_state := -1
var _lvl_t := 0.0          # seconds since the level-up screen opened
var _last_cursor := -1

func _process(delta: float) -> void:
	_time += delta
	_update_particles(delta)
	queue_redraw()

func _add_particle(pos: Vector2, vel: Vector2, grav: float, life: float, col: int, size: Vector2, kind: String = "dot") -> void:
	particles.append({"pos": pos, "vel": vel, "grav": grav, "life": life, "max": life, "col": col, "size": size, "kind": kind, "phase": randf() * TAU})

func _confetti(n: int, from_top: bool = true) -> void:
	var cols := [Palette.YELLOW, Palette.ORANGE, Palette.CYAN, Palette.PINK, Palette.GREEN, Palette.WHITE, Palette.LIGHT_BLUE, Palette.PURPLE]
	for i in n:
		var p := Vector2(randf() * W, randf_range(-20.0, -2.0) if from_top else randf_range(H * 0.3, H * 0.6))
		var v := Vector2(randf_range(-12.0, 12.0), randf_range(18.0, 40.0) if from_top else randf_range(-70.0, -30.0))
		var sz := Vector2(3, 1) if randf() < 0.5 else Vector2(2, 2)
		_add_particle(p, v, 14.0, randf_range(3.0, 5.5), cols[randi() % cols.size()], sz, "confetti")

func _card_spark() -> void:
	var i: int = main.levelup_cursor
	var r := card_rect(i)
	var t := randf() * 2.0 * (r.size.x + r.size.y)
	var p: Vector2
	var out: Vector2
	if t < r.size.x: p = Vector2(r.position.x + t, r.position.y); out = Vector2(0, -1)
	elif t < r.size.x + r.size.y: p = Vector2(r.end.x, r.position.y + t - r.size.x); out = Vector2(1, 0)
	elif t < 2.0 * r.size.x + r.size.y: p = Vector2(r.end.x - (t - r.size.x - r.size.y), r.end.y); out = Vector2(0, 1)
	else: p = Vector2(r.position.x, r.end.y - (t - 2.0 * r.size.x - r.size.y)); out = Vector2(-1, 0)
	var cols := [Palette.YELLOW, Palette.WHITE, Palette.ORANGE, Palette.GOLD]
	_add_particle(p, out * randf_range(6.0, 16.0) + Vector2(randf_range(-4, 4), randf_range(-6, 0)), -18.0, randf_range(0.4, 0.9), cols[randi() % cols.size()], Vector2.ONE * (1 if randf() < 0.6 else 2))

func _card_burst(i: int, n: int) -> void:
	var r := card_rect(i)
	var cols := [Palette.YELLOW, Palette.WHITE, Palette.CYAN, Palette.ORANGE]
	for k in n:
		var a := randf() * TAU
		_add_particle(r.get_center() + Vector2(randf_range(-30, 30), randf_range(-50, 50)), Vector2(cos(a), sin(a)) * randf_range(30.0, 80.0), 40.0, randf_range(0.4, 0.8), cols[randi() % cols.size()], Vector2.ONE * (1 if randf() < 0.5 else 2))

## Called by main when a card is taken: big burst from that card.
func take_burst(i: int) -> void:
	_card_burst(i, 70)
	_confetti(30, false)

func _title_star() -> void:
	_add_particle(Vector2(randf_range(CX - 78.0, CX + 78.0), randf_range(26.0, 34.0)), Vector2(randf_range(-3, 3), -randf_range(8.0, 16.0)), 0.0, randf_range(0.8, 1.6), Palette.WHITE if randf() < 0.5 else Palette.YELLOW, Vector2.ONE, "star")

func _update_particles(delta: float) -> void:
	var st: int = main.state if main != null else -1
	if st != _last_state:
		_last_state = st
		if st == main.State.LEVELUP:
			_confetti(70)
			_lvl_t = 0.0
			_last_cursor = main.levelup_cursor
	if st == main.State.LEVELUP:
		_lvl_t += delta
		if main.levelup_cursor != _last_cursor:
			_last_cursor = main.levelup_cursor
			_card_burst(main.levelup_cursor, 18)
		_spark_acc += delta * 40.0
		while _spark_acc >= 1.0:
			_spark_acc -= 1.0
			_card_spark()
		if randf() < delta * 7.0:
			_title_star()
		if randf() < delta * 12.0:
			_confetti(1)
	elif st == main.State.SLOT and main.slot.get("done", false) and int(main.slot.get("count", 1)) >= 3:
		if not main.slot.get("_burst", false):
			main.slot["_burst"] = true
			_confetti(90, false)
			_confetti(40, true)
		if randf() < delta * 25.0:
			_confetti(1)
	elif particles.is_empty():
		return
	for p in particles:
		p["vel"].y += p["grav"] * delta
		p["pos"] += p["vel"] * delta
		if p["kind"] == "confetti":
			p["pos"].x += sin(_time * 4.0 + p["phase"]) * 20.0 * delta
		p["life"] -= delta
	particles = particles.filter(func(p): return p["life"] > 0.0 and p["pos"].y < H + 8.0)
	if st != main.State.LEVELUP and st != main.State.SLOT:
		particles.clear()

func _draw_particles() -> void:
	for p in particles:
		var k: float = p["life"] / p["max"]
		var col: Color = c(p["col"])
		var pos: Vector2 = p["pos"].floor()
		match p["kind"]:
			"star":
				if fmod(_time * 10.0 + p["phase"], 2.0) < 1.0:
					draw_rect(Rect2(pos - Vector2(1, 0), Vector2(3, 1)), col)
					draw_rect(Rect2(pos - Vector2(0, 1), Vector2(1, 3)), col)
				else:
					draw_rect(Rect2(pos, Vector2(1, 1)), col)
			"confetti":
				if k < 0.3 and fmod(_time * 12.0 + p["phase"], 2.0) < 1.0:
					continue
				var sz: Vector2 = p["size"] if fmod(_time * 3.0 + p["phase"], 2.0) < 1.0 else Vector2(p["size"].y, p["size"].x)
				draw_rect(Rect2(pos, sz), col)
			_:
				if k < 0.35 and fmod(_time * 16.0 + p["phase"], 2.0) < 1.0:
					continue
				draw_rect(Rect2(pos, p["size"]), col)

func c(i: int) -> Color:
	return Palette.c(i)

func txt(x: float, y: float, s: String, col: int, scale: int = 1, shadow: bool = true) -> void:
	PixelFont.draw(self, Vector2(x, y), s, c(col), scale, shadow)

func ctxt(y: float, s: String, col: int, scale: int = 1, shadow: bool = true) -> void:
	PixelFont.draw_centered(self, CX, y, s, c(col), scale, shadow)

func rtxt(right_x: float, y: float, s: String, col: int, scale: int = 1, shadow: bool = true) -> void:
	PixelFont.draw(self, Vector2(right_x - PixelFont.width(s, scale), y), s, c(col), scale, shadow)

func bar(x: float, y: float, w: float, h: float, frac: float, col: int, bg: int = Palette.NIGHT) -> void:
	draw_rect(Rect2(x - 1, y - 1, w + 2, h + 2), c(Palette.BLACK))
	draw_rect(Rect2(x, y, w, h), c(bg))
	var fw := floorf(w * clampf(frac, 0.0, 1.0))
	if fw > 0:
		draw_rect(Rect2(x, y, fw, h), c(col))

func panel(r: Rect2, border: int = Palette.LIGHT, fill: int = Palette.NIGHT) -> void:
	draw_rect(Rect2(r.position + Vector2(2, 2), r.size), c(Palette.BLACK))
	draw_rect(r, c(border))
	draw_rect(Rect2(r.position + Vector2(1, 1), r.size - Vector2(2, 2)), c(fill))

func dim() -> void:
	draw_rect(Rect2(0, 0, W, H), Color(0.06, 0.06, 0.2, 0.6))

## Centred text wrapped to the screen width; returns the y after the last line.
func ctxt_wrap(y: float, s: String, col: int) -> float:
	for line in wrap_text(s, int(W / PixelFont.ADV) - 2):
		ctxt(y, line, col)
		y += 8
	return y

## The title picture, scaled to cover the screen and centred (crops the sides upright).
func draw_cover(tex: Texture2D) -> void:
	var k := maxf(W / tex.get_width(), H / tex.get_height())
	var sz := Vector2(tex.get_width(), tex.get_height()) * k
	draw_texture_rect(tex, Rect2((Vector2(W, H) - sz) * 0.5, sz), false)

## Vertical offset that centres a block designed for a 192-tall screen.
func oy() -> float:
	return floorf((H - 192.0) * 0.5)

func blink(period: float = 0.8) -> bool:
	return fmod(_time, period) < period * 0.6

func wrap_text(s: String, max_chars: int) -> Array:
	var lines: Array = []
	var cur := ""
	for word in s.split(" "):
		if cur.length() + word.length() + 1 > max_chars and cur != "":
			lines.append(cur)
			cur = word
		else:
			cur = word if cur == "" else cur + " " + word
	if cur != "":
		lines.append(cur)
	return lines

func _draw() -> void:
	if main == null:
		return
	W = size.x / S
	H = size.y / S
	CX = floorf(W * 0.5)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(S, S))
	PixelFont.unit = S
	roster_node.set_active(main.state == main.State.ROSTER)
	match main.state:
		main.State.TITLE: _draw_title()
		main.State.SCORES: _draw_scores()
		main.State.ROSTER: _draw_roster()
		main.State.PLAYING: _draw_playing(); _draw_ready_go()
		main.State.LEVELUP: _draw_playing(); _draw_levelup()
		main.State.SLOT: _draw_playing(); _draw_slot()
		main.State.DESTROYED: _draw_playing(); _draw_destroyed()
		main.State.CONTINUE: _draw_continue()
		main.State.GAMEOVER: _draw_gameover()
		main.State.NAME_ENTRY: _draw_name_entry()
	if main.demo:
		_draw_demo_overlay()
	if main.state in [main.State.SCORES, main.State.ROSTER, main.State.CONTINUE, main.State.GAMEOVER, main.State.NAME_ENTRY]:
		_draw_credits()

# --- title / attract -------------------------------------------------------
func _draw_title() -> void:
	draw_cover(title_bg)
	# the logo at its own pixel size when it fits, scaled to the width when it doesn't;
	# it drops in on a bounce when the title comes round in the attract loop
	var lw := minf(float(logo.get_width()), W - 8.0)
	var lh := lw * logo.get_height() / logo.get_width()
	var ly := 8.0 if H <= 192.0 else floorf(H * 0.16)
	var k := _ease_out_back(clampf(_since() / 0.7, 0.0, 1.0))
	ly = floorf(lerpf(-lh - 8.0, ly, k))
	draw_texture_rect(logo, Rect2(floorf(CX - lw * 0.5), ly, lw, lh), false)
	_score_strip()
	var py := H - 46 if H <= 192.0 else floorf(H * 0.7)
	if blink(1.0):
		ctxt(py, _start_prompt(), Palette.YELLOW, 2)
	ctxt(py + 20, _credit_text(), Palette.OFFWHITE)
	ctxt(H - 8, "(C) 2026 ARMY SOFTWARE & INNOVATION CENTER", Palette.LIGHT, 1, true)

## The arcade top strip: 1UP, HI-SCORE, both always lit on the attract screens.
func _score_strip() -> void:
	txt(4, 3, "1UP", Palette.RED if blink(0.6) else Palette.ORANGE)
	txt(4, 10, "%07d" % Game.score, Palette.WHITE)
	ctxt(3, "HI-SCORE", Palette.RED)
	ctxt(10, "%07d" % Game.top_score(), Palette.YELLOW)

func _start_prompt() -> String:
	if main.free_play or main.credits > 0:
		return "PUSH START"
	return "INSERT COIN"

func _since() -> float:
	return main._time - main.state_entered_at

## Bottom line on every attract / menu screen, like a real cabinet.
func _draw_credits() -> void:
	ctxt(H - 8, _credit_text(), Palette.OFFWHITE)

func _credit_text() -> String:
	return "FREE PLAY" if main.free_play else "CREDIT %d" % main.credits

const ORDINALS := ["1ST", "2ND", "3RD", "4TH", "5TH", "6TH", "7TH", "8TH", "9TH", "10TH"]
const RAINBOW := [Palette.RED, Palette.ORANGE, Palette.YELLOW, Palette.GREEN, Palette.CYAN, Palette.PURPLE, Palette.PINK]

func _rank_color(i: int) -> int:
	match i:
		0: return Palette.YELLOW
		1: return Palette.OFFWHITE
		2: return Palette.ORANGE
	return Palette.CYAN if i % 2 == 1 else Palette.PALE_BLUE

func _draw_scores() -> void:
	draw_cover(title_bg)
	dim()
	_score_strip()
	var o := oy()
	var t := _since()
	ctxt(24 + o, "HIGH SCORES", RAINBOW[int(t * 8.0) % RAINBOW.size()], 2)
	ctxt(42 + o, "BEST CIWS CREWS", Palette.LIGHT)
	# RANK  SCORE    NAME  LV  = 23 columns; centred on the screen
	var cw := float(PixelFont.ADV)
	var tx := floorf(CX - 23.0 * cw * 0.5)
	txt(tx, 54 + o, "RANK", Palette.RED)
	txt(tx + 6 * cw, 54 + o, "SCORE", Palette.RED)
	txt(tx + 15 * cw, 54 + o, "NAME", Palette.RED)
	txt(tx + 21 * cw, 54 + o, "LV", Palette.RED)
	for i in Game.high_scores.size():
		var e: Dictionary = Game.high_scores[i]
		var y := 65 + o + i * 10
		# rows slide in one after another, alternating sides
		var k := clampf((t - 0.25 - i * 0.09) / 0.3, 0.0, 1.0)
		if k <= 0.0:
			continue
		var slide := pow(1.0 - k, 3.0) * W * (1.0 if i % 2 == 0 else -1.0)
		var x := floorf(tx + slide)
		var col := _rank_color(i)
		if i == main.rank:
			col = RAINBOW[int(t * 12.0) % RAINBOW.size()]
			if blink(0.4):
				draw_rect(Rect2(x - 4, y - 2, 23.0 * cw + 8, 9), c(Palette.DEEP_BLUE))
		elif i == 0 and blink(0.5):
			col = Palette.WHITE
		txt(x, y, ORDINALS[i], col)
		txt(x + 6 * cw, y, "%07d" % int(e["score"]), col)
		txt(x + 15 * cw, y, str(e["name"]).rpad(3), col)
		txt(x + 21 * cw, y, "%2d" % int(e["level"]), col)
	if blink(1.0):
		ctxt(172 + o, _start_prompt(), Palette.YELLOW)

## The enemy roster: each hostile turning on its own row with its name and value.
const ROSTER := [
	["QUAD DRONE", "100", "HOVERS IN SLOW"],
	["STRIKE DRONE", "150", "DIVES ON THE GUN"],
	["CRUISE MISSILE", "120", "FAST. KILL IT FIRST"],
	["MOTHERSHIP", "3000", "DROPS RARE LOOT"],
]

func _draw_roster() -> void:
	draw_cover(title_bg)
	dim()
	_score_strip()
	var t := _since()
	roster_node.pose(t)
	var o := oy()
	ctxt(24 + o, "THREAT ROSTER", Palette.RED if blink(0.5) else Palette.ORANGE, 2)
	var tex := roster_node.texture()
	var vw := float(RosterView.VIEW.x) / S
	var vh := float(RosterView.VIEW.y) / S
	var row := vh / RosterView.ROWS
	var bw := minf(W - 12.0, 200.0)
	var left := floorf(CX - bw * 0.5)
	var top := 42.0 + o
	draw_texture_rect(tex, Rect2(left, top, vw, vh), false)
	for i in ROSTER.size():
		var k := clampf((t - 0.3 - i * 0.5) / 0.35, 0.0, 1.0)
		if k <= 0.0:
			continue
		var y := floorf(top + row * i + row * 0.5 - 9.0)
		var x := floorf(left + vw + 4.0 + pow(1.0 - k, 3.0) * W)
		var e: Array = ROSTER[i]
		txt(x, y, e[0], Palette.OFFWHITE)
		txt(x, y + 8, "%s PTS" % e[1], Palette.YELLOW)
		txt(x, y + 16, e[2], Palette.SLATE)
	var ny := top + vh + 4.0
	if t > 2.6:
		var tier := Palette.GOLD if blink(0.3) else Palette.RED
		txt(left, ny, "ELITE", tier)
		txt(left + 6 * PixelFont.ADV, ny, "X5 PTS", Palette.YELLOW)
		var ace := Palette.PURPLE if blink(0.3) else Palette.RED
		txt(left, ny + 9, "ACE", ace)
		txt(left + 6 * PixelFont.ADV, ny + 9, "X8 PTS", Palette.YELLOW)
		rtxt(left + bw, ny, "FLASHING", Palette.SLATE)
		rtxt(left + bw, ny + 9, "= TOUGHER", Palette.SLATE)

## The attract demo: blinking DEMO PLAY plus the prompt, the HUD underneath is live.
func _draw_demo_overlay() -> void:
	var y := floorf(H * 0.36)
	if blink(1.2):
		ctxt(y, "DEMO PLAY", Palette.WHITE, 2)
	if blink(0.8):
		ctxt(y + 20, _start_prompt(), Palette.YELLOW)
	ctxt(y + 30, _credit_text(), Palette.OFFWHITE)

## PLAYER 1 / READY / GO at the start of a real run (the first three seconds).
func _draw_ready_go() -> void:
	if main.demo or Game.continues_used > 0:
		return
	var t: float = Game.run_time
	var y := floorf(H * 0.36)
	if t < 1.2:
		ctxt(y, "PLAYER 1", Palette.CYAN, 2)
		if blink(0.3):
			ctxt(y + 20, "READY", Palette.YELLOW, 2)
	elif t < 2.4:
		ctxt(y + 10, "READY", Palette.YELLOW, 2)
	elif t < 3.2:
		var s := 2 + int((t - 2.4) / 0.27)
		ctxt(y + 10 - (s - 2) * 4, "GO!", Palette.RED if blink(0.15) else Palette.WHITE, s)

# --- gameplay --------------------------------------------------------------
func _draw_playing() -> void:
	var cam: Camera3D = main.turret.camera
	var enemies := get_tree().get_nodes_in_group("enemies")
	var radar: int = Game.radar_level

	# target brackets + lead reticle (AESA radar)
	if radar >= 1:
		for e in enemies:
			if e.dead:
				continue
			var p: Vector3 = e.global_position
			if cam.is_position_behind(p):
				continue
			var sp := cam.unproject_position(p) / S
			var col := Palette.GREEN
			if e.type == e.Type.MISSILE: col = Palette.RED
			if e.advanced == 1: col = Palette.YELLOW
			if e.advanced == 2: col = Palette.PURPLE
			if e.is_boss: col = Palette.WHITE
			var onscreen := sp.x >= 0 and sp.x < W and sp.y >= 0 and sp.y < H
			if not onscreen:
				if radar >= 3 and (e.type == e.Type.MISSILE or e.is_boss):
					var ep := Vector2(clampf(sp.x, 4, W - 5), clampf(sp.y, 4, H - 5))
					draw_rect(Rect2(ep - Vector2(2, 2), Vector2(4, 4)), c(col))
				continue
			var dist := p.distance_to(cam.global_position)
			var s := clampf(e.radius * 180.0 / maxf(dist, 1.0), 3.0, 14.0)
			_bracket(sp, s, c(col))
			if e.is_boss or e.advanced > 0:
				bar(sp.x - 8, sp.y - s - 4, 16, 2, e.hp / e.max_hp, Palette.RED, Palette.DARK)
	if radar >= 2:
		var t = main.best_target()
		if t != null:
			var lp: Vector3 = main.lead_point(t)
			if not cam.is_position_behind(lp):
				var sp := cam.unproject_position(lp) / S
				_diamond(sp, 3, c(Palette.CYAN))
	if radar >= 1:
		_scope(enemies)

	# crosshair sits where the gun line projects, not the screen centre
	var aim_pt: Vector3 = main.turret.muzzle_pos() + main.turret.aim_dir() * 300.0
	var ap := cam.unproject_position(aim_pt) / S
	var cx := floorf(clampf(ap.x, 8, W - 8))
	var cy := floorf(clampf(ap.y, 8, H - 8))
	var wc := c(Palette.WHITE)
	draw_rect(Rect2(cx - 6, cy, 4, 1), wc)
	draw_rect(Rect2(cx + 3, cy, 4, 1), wc)
	draw_rect(Rect2(cx, cy - 6, 1, 4), wc)
	draw_rect(Rect2(cx, cy + 3, 1, 4), wc)

	# HP + lives
	txt(3, 3, "HP", Palette.OFFWHITE)
	var hf: float = Game.hp / Game.max_hp
	bar(14, 3, 50, 5, hf, Palette.GREEN if hf > 0.5 else (Palette.YELLOW if hf > 0.25 else Palette.RED))
	for i in Game.lives:
		draw_rect(Rect2(14 + i * 6, 11, 4, 4), c(Palette.LIGHT))
		draw_rect(Rect2(15 + i * 6, 10, 2, 1), c(Palette.LIGHT))
	if Game.continues_used > 0:
		txt(40, 10, "C%d" % Game.continues_used, Palette.SLATE)

	# XP + level (shortened on a narrow screen so it clears the score column)
	bar(72, 3, minf(112.0, W - 72.0 - 36.0), 3, float(Game.xp) / Game.xp_needed(), Palette.CYAN)
	txt(72, 9, "LV %d" % Game.level, Palette.CYAN)
	if main.laser_locked:
		pass

	# score / time
	var rx := W - 4
	rtxt(rx, 3, "%07d" % Game.score, Palette.WHITE)
	rtxt(rx, 10, "HI %07d" % Game.top_score(), Palette.YELLOW)
	rtxt(rx, 17, Game.fmt_time(Game.run_time), Palette.LIGHT)
	var th: float = Game.threat()
	rtxt(rx, 24, "THREAT X%.1f" % th, Palette.GREEN if th < 1.8 else (Palette.YELLOW if th < 3.0 else Palette.RED))
	if Game.multiplier > 1:
		rtxt(rx, 33, "X%d" % Game.multiplier, Palette.ORANGE, 2)
		bar(rx - 20, 49, 20, 2, Game.combo_timer / 2.5, Palette.ORANGE)

	# weapon status (bottom centre)
	var by := H - 9.0
	var wx := CX - 44.0
	if Game.laser_heat_cap > 0.0:
		txt(wx, by, "HEAT", Palette.CYAN if not main.laser_locked else Palette.RED)
		bar(wx + 20, by, 48, 4, main.laser_heat / Game.laser_heat_cap, Palette.RED if main.laser_locked else Palette.CYAN)
		by -= 8
	elif Game.evolved.has("laser"):
		txt(wx, by, "PRISM LANCE READY", Palette.CYAN)
		by -= 8
	if Game.missile_count > 0:
		var ready: bool = main.missile_timer <= 0.0
		txt(wx, by, "MSL", Palette.ORANGE if ready else Palette.SLATE)
		bar(wx + 20, by, 48, 4, 1.0 - main.missile_timer / max(Game.missile_cooldown, 0.01), Palette.ORANGE)
		if ready and blink(0.5):
			txt(wx + 72, by, "READY", Palette.ORANGE)
		by -= 8

	# items (bottom right)
	var ids: Array = Game.items.keys()
	for i in ids.size():
		var id: String = ids[i]
		var d := Items.get_def(id)
		var col: int = d["color"]
		var row := i % 6
		var colx := W - 4 - (i / 6) * 18 - 14
		var y := H - 52 + row * 7
		var lvl := Game.item_level(id)
		var label := "%s%d" % [d["icon"], lvl]
		if Game.evolved.has(id):
			label = "%s*" % d["icon"]
		txt(colx, y, label, col)

	# messages / warnings
	if main.message_timer > 0.0:
		ctxt(58 if H <= 192.0 else floorf(H * 0.28), main.message, Palette.YELLOW, 2)
	if main.threat and radar >= 3 and blink(0.3):
		ctxt(30, "!! MISSILE !!", Palette.RED, 1)

func _bracket(p: Vector2, s: float, col: Color) -> void:
	var x := floorf(p.x)
	var y := floorf(p.y)
	var l := maxf(2.0, floorf(s / 2.0))
	draw_rect(Rect2(x - s, y - s, l, 1), col); draw_rect(Rect2(x - s, y - s, 1, l), col)
	draw_rect(Rect2(x + s - l + 1, y - s, l, 1), col); draw_rect(Rect2(x + s, y - s, 1, l), col)
	draw_rect(Rect2(x - s, y + s, l, 1), col); draw_rect(Rect2(x - s, y + s - l + 1, 1, l), col)
	draw_rect(Rect2(x + s - l + 1, y + s, l, 1), col); draw_rect(Rect2(x + s, y + s - l + 1, 1, l), col)

func _diamond(p: Vector2, r: int, col: Color) -> void:
	var x := floorf(p.x)
	var y := floorf(p.y)
	for i in r + 1:
		draw_rect(Rect2(x - i, y - r + i, 1, 1), col)
		draw_rect(Rect2(x + i, y - r + i, 1, 1), col)
		draw_rect(Rect2(x - i, y + r - i, 1, 1), col)
		draw_rect(Rect2(x + i, y + r - i, 1, 1), col)

func _scope(enemies: Array) -> void:
	var center := Vector2(24, H - 25)
	var r := 20.0
	draw_circle(center, r + 1, c(Palette.BLACK))
	draw_circle(center, r, Color(0.06, 0.2, 0.1, 0.9))
	draw_arc(center, r, 0, TAU, 20, c(Palette.GREEN), 1.0)
	draw_rect(Rect2(center.x, center.y - r, 1, r), Color(0.13, 0.75, 0.25, 0.5))
	draw_rect(Rect2(center - Vector2(1, 1), Vector2(2, 2)), c(Palette.OFFWHITE))
	var yaw: float = deg_to_rad(main.turret.yaw)
	var half: float = deg_to_rad(Game.attack_arc() * 0.5)
	if half < PI:
		for sgn in [-1.0, 1.0]:
			var b: float = sgn * half - yaw
			# world +X is screen left from behind the gun, so the scope mirrors x
			draw_line(center, center + Vector2(-sin(b), -cos(b)) * r, c(Palette.YELLOW), 1.0)
	var rng := 400.0 if Game.radar_level >= 3 else 300.0
	for e in enemies:
		if e.dead:
			continue
		var rel: Vector3 = e.global_position.rotated(Vector3.UP, -yaw)
		var v := Vector2(-rel.x, -rel.z) / rng * r
		if v.length() > r:
			continue
		var col := Palette.GREEN
		if e.type == e.Type.MISSILE: col = Palette.RED
		if e.advanced > 0: col = Palette.YELLOW
		if e.is_boss: col = Palette.WHITE
		var sz := 2 if (e.advanced > 0 or e.is_boss) else 1
		draw_rect(Rect2(center + v - Vector2(sz / 2.0, sz / 2.0), Vector2(sz, sz)), c(col))

# --- level up --------------------------------------------------------------
func _ease_out_back(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	var s := 1.7
	t -= 1.0
	return t * t * ((s + 1.0) * t + s) + 1.0

func _sunburst(center: Vector2, rays: int, len: float, col: Color, speed: float) -> void:
	for i in rays:
		var a := _time * speed + i * TAU / rays
		var w := 0.06 + 0.04 * sin(_time * 2.0 + i)
		var p1 := center + Vector2(cos(a - w), sin(a - w)) * len
		var p2 := center + Vector2(cos(a + w), sin(a + w)) * len
		draw_colored_polygon(PackedVector2Array([center, p1, p2]), col)

## An upgrade's icon letter on its own dark tile, framed in the item's colour with a
## small bevel, so it reads against the card and the busy background behind it.
const TILE := 32.0   # icon tile size: a 14 px glyph with 9 px clear on every side
## Press Start 2P inks most glyphs in the top-left 7x7 of their 8x8 cell; these few sit
## one column further right, so they skip the horizontal correction.
const INK_FROM_COL1 := ["T", "L", "+", "I", "1", "J"]

func _icon_tile(center: Vector2, icon: String, col: int, sel: bool) -> void:
	var r := Rect2(floorf(center.x - TILE * 0.5), floorf(center.y - TILE * 0.5), TILE, TILE)
	draw_rect(Rect2(r.position + Vector2(2, 2), r.size), c(Palette.BLACK))          # drop shadow
	if sel:
		draw_rect(r.grow(1), Color(c(col), 0.55))                                      # glow on the chosen card
	draw_rect(r, c(col))                                                               # colour frame
	draw_rect(r.grow(-1), c(Palette.BLACK))
	var inner := r.grow(-2)
	draw_rect(inner, c(Palette.DARK if sel else Palette.NIGHT))
	draw_rect(Rect2(inner.position, Vector2(inner.size.x, 1)), Color(1, 1, 1, 0.16))   # bevel: lit top-left,
	draw_rect(Rect2(inner.position, Vector2(1, inner.size.y)), Color(1, 1, 1, 0.16))
	draw_rect(Rect2(inner.position + Vector2(0, inner.size.y - 1), Vector2(inner.size.x, 1)), Color(0, 0, 0, 0.35))  # shaded bottom-right
	draw_rect(Rect2(inner.position + Vector2(inner.size.x - 1, 0), Vector2(1, inner.size.y)), Color(0, 0, 0, 0.35))
	# centre the ink, not the cell: at scale 4 the ink spans x -8..+6 and y -1..+13 from
	# the draw point, so nudge right 1 and draw 6 above the centre
	var dx := 0.0 if INK_FROM_COL1.has(icon) else 1.0
	PixelFont.draw_centered(self, r.get_center().x + dx, r.get_center().y - 6, icon, c(col), 4, true)

## Where card i sits: three side by side in landscape, a column of wide cards upright.
func card_rect(i: int) -> Rect2:
	if H <= W:
		return Rect2(CX - 120 + i * 82, 42, 76, 112)
	var top := 40.0
	var gap := 6.0
	var ch := floorf((H - top - 22.0 - gap * 2.0) / 3.0)
	return Rect2(8, top + i * (ch + gap), W - 16, ch)

func _draw_levelup() -> void:
	dim()
	# rotating sunburst behind everything, like a slot-machine win
	_sunburst(Vector2(CX, 26), 14, 400.0, Color(1.0, 0.85, 0.2, 0.10), 0.25)
	_sunburst(Vector2(CX, 26), 10, 400.0, Color(1.0, 0.5, 0.1, 0.07), -0.17)
	var bob := sin(_time * 5.0) * 2.0
	var head := "LEVEL UP!  LV %d" % Game.level
	if PixelFont.width(head, 2) > W - 4:
		head = "LEVEL UP! %d" % Game.level
	ctxt(20 + int(bob), head, Palette.YELLOW if blink(0.3) else Palette.LIGHT_YELLOW, 2)
	var upright := H > W
	var choices: Array = main.levelup_choices
	for i in choices.size():
		var id: String = choices[i]
		var d := Items.get_def(id)
		var sel: bool = i == main.levelup_cursor
		var r := card_rect(i)
		# cards bounce in from below (landscape) or slide in from the side (upright), staggered
		var k := _ease_out_back((_lvl_t - i * 0.12) / 0.45)
		var x := int(r.position.x + ((1.0 - k) * W if upright else 0.0))
		var y := int(r.position.y + (0.0 if upright else (1.0 - k) * 160.0))
		var cw := int(r.size.x)
		var chh := int(r.size.y)
		if sel:
			y -= 2 if upright else 4
		var lvl := Game.item_level(id)
		var frame := Palette.SLATE
		if d["kind"] == "weapon": frame = Palette.RUST
		if d["kind"] == "mount": frame = Palette.GOLD
		if sel:
			frame = Palette.YELLOW if blink(0.25) else Palette.WHITE
		panel(Rect2(x, y, cw, chh), frame, Palette.NIGHT if not sel else Palette.DARK)
		if sel:
			# second pulsing border and a shine sweep across the card
			var pulse := 1 + int(fmod(_time * 6.0, 2.0))
			draw_rect(Rect2(x - pulse, y - pulse, cw + pulse * 2, chh + pulse * 2), c(Palette.YELLOW), false, 1.0)
			var sx := fmod(_time * 90.0, cw + 114.0) - 60.0
			for row in chh:
				var px := x + int(sx + row * 0.5)
				if px >= x + 1 and px + 4 <= x + cw - 1:
					draw_rect(Rect2(px, y + row, 4, 1), Color(1, 1, 1, 0.16))
					draw_rect(Rect2(px + 1, y + row, 2, 1), Color(1, 1, 1, 0.22))
		var icon_bob := int(sin(_time * 4.0 + i) * 1.5) if sel else 0
		var kind_txt := "WEAPON" if d["kind"] == "weapon" else ("MOUNT" if d["kind"] == "mount" else "PASSIVE")
		var kind_col := Palette.ORANGE if d["kind"] == "weapon" else (Palette.GOLD if d["kind"] == "mount" else Palette.PALE_BLUE)
		var status := ""
		var status_col := Palette.CYAN
		if lvl == 0:
			status = "* NEW! *"
			status_col = Palette.GREEN if blink(0.3) else Palette.LEAF
		else:
			status = "LV %d %s %d" % [lvl, ">" if blink(0.4) else ">>", lvl + 1]
		var desc := Items.desc_for(id, lvl + 1)
		if not upright:
			var mx := x + 38
			_icon_tile(Vector2(mx, y + 21 + icon_bob), d["icon"], d["color"], sel)
			var names := wrap_text(d["name"], 18)
			for li in names.size():
				PixelFont.draw_centered(self, mx, y + 42 + li * 7, names[li], c(Palette.WHITE), 1, true)
			PixelFont.draw_centered(self, mx, y + (56 if lvl == 0 else 57), status, c(status_col), 1, true)
			var lines := wrap_text(desc, 18)
			for li in mini(lines.size(), 4):
				PixelFont.draw_centered(self, mx, y + 69 + li * 7, lines[li], c(Palette.LIGHT_SAND), 1, true)
			PixelFont.draw_centered(self, mx, y + 100, kind_txt, c(kind_col), 1, false)
			if lvl + 1 >= int(d["max"]):
				PixelFont.draw_centered(self, mx, y + 92, "MAX", c(Palette.PINK), 1, false)
		else:
			# wide card: big icon on the left, text column on the right
			_icon_tile(Vector2(x + 24, y + floorf(chh * 0.5) - 5 + icon_bob), d["icon"], d["color"], sel)
			PixelFont.draw_centered(self, x + 24, y + chh - 9, kind_txt, c(kind_col), 1, false)
			var tx := x + 48
			var cols := int((cw - 52) / PixelFont.ADV)
			txt(tx, y + 4, d["name"], Palette.WHITE)
			txt(tx, y + 12, status, status_col)
			if lvl + 1 >= int(d["max"]):
				rtxt(x + cw - 4, y + 12, "MAX", Palette.PINK, 1, false)
			var lines := wrap_text(desc, cols)
			for li in mini(lines.size(), int((chh - 24) / 7)):
				txt(tx, y + 22 + li * 7, lines[li], Palette.LIGHT_SAND)
	_draw_particles()
	var ev := Game.evolution_available()
	if ev != "":
		ctxt(H - 18, "EVOLUTION READY: FIND A CRATE", Palette.PINK if blink() else Palette.PURPLE)

# --- loot slot machine -----------------------------------------------------
func _draw_slot() -> void:
	dim()
	var s: Dictionary = main.slot
	var count: int = s["count"]
	var done: bool = s["done"]
	var t: float = s["t"]
	var title := "LOOT CRATE"
	var tcol := Palette.YELLOW
	if done and count >= 5:
		title = "JACKPOT!!!"
		tcol = Palette.YELLOW if blink(0.25) else Palette.PINK
	elif done and count >= 3:
		title = "TRIPLE!"
		tcol = Palette.CYAN
	var o := oy()
	ctxt(22 + o, title, tcol, 2)

	# cabinet, centred: chrome frame, gold trim, chasing marquee bulbs
	var cab := Rect2(CX - 70, 38 + o, 140, 80)
	panel(cab, Palette.GOLD, Palette.DARK_BROWN)
	draw_rect(Rect2(cab.position + Vector2(3, 3), cab.size - Vector2(6, 6)), c(Palette.STEEL), false, 1.0)
	var bulbs := 0
	var step := 8.0
	var chase := int(t * 12.0)
	for i in int(cab.size.x / step):
		for yy in [cab.position.y + 1.5, cab.end.y - 2.5]:
			var on := (i + bulbs + chase) % 3 == 0 or done and blink(0.15)
			draw_rect(Rect2(cab.position.x + 4 + i * step, yy - 0.5, 2, 2), c(Palette.YELLOW if on else Palette.RUST))
		bulbs += 1
	for i in int(cab.size.y / step) - 1:
		for xx in [cab.position.x + 1.5, cab.end.x - 2.5]:
			var on2 := (i + chase) % 3 == 1 or done and blink(0.15)
			draw_rect(Rect2(xx - 0.5, cab.position.y + 6 + i * step, 2, 2), c(Palette.YELLOW if on2 else Palette.RUST))

	# reel window: the 3D drums, curved shading, glass and the payline
	var win := Rect2(CX - 48, 48 + o, 96, 60)
	draw_rect(win.grow(2), c(Palette.BLACK))
	draw_rect(win, c(Palette.NIGHT))
	var reels: SlotReels = reels_node
	reels.pose(t)
	draw_texture_rect(reels.texture(), win, false)
	for k in 6:      # drums curve away top and bottom
		var a := 0.42 * (1.0 - k / 6.0)
		draw_rect(Rect2(win.position.x, win.position.y + k, win.size.x, 1), Color(0, 0, 0, a))
		draw_rect(Rect2(win.position.x, win.end.y - 1 - k, win.size.x, 1), Color(0, 0, 0, a))
	for sx in [-1.0, 1.0]:  # dividers between reels
		draw_rect(Rect2(CX + sx * 15.75 - 1.5, win.position.y, 3, win.size.y), c(Palette.BLACK))
		draw_rect(Rect2(CX + sx * 15.75 - 0.5, win.position.y, 1, win.size.y), c(Palette.STEEL))
	var gl := fmod(t * 0.35, 1.0)    # slow glare sweeping across the glass
	for row in int(win.size.y):
		var gx := win.position.x + (gl * 1.6 - 0.3) * win.size.x + row * 0.6
		if gx > win.position.x and gx + 6 < win.end.x:
			draw_rect(Rect2(gx, win.position.y + row, 6, 1), Color(1, 1, 1, 0.07))
	var pay_y := win.position.y + win.size.y * 0.5
	var pay_col := c(Palette.RED) if not done or blink(0.2) else c(Palette.YELLOW)
	draw_rect(Rect2(win.position.x, pay_y - 0.5, win.size.x, 1), Color(pay_col, 0.55))
	for sx in [-1.0, 1.0]:  # payline arrows outside the window
		var ax: float = CX + sx * 52.0
		var pts := PackedVector2Array([Vector2(ax, pay_y - 4), Vector2(ax, pay_y + 4), Vector2(ax - sx * 5, pay_y)])
		draw_colored_polygon(pts, pay_col)
	# winners light up: every reel on a triple or jackpot, the first reel on a single
	if done and blink(0.3):
		var winners := 3 if count >= 3 else 1
		for i in winners:
			var cx := CX + (i - 1) * 31.5
			draw_rect(Rect2(cx - 13.5, win.position.y - 1, 27, win.size.y + 2), c(Palette.YELLOW), false, 1.0)

	if done:
		var rewards: Array = s["rewards"]
		var y := 126.0 + o
		for i in rewards.size():
			var r: Dictionary = rewards[i]
			if r.has("evolve"):
				var ev: Dictionary = Items.EVOLUTIONS[r["id"]]
				y = ctxt_wrap(y, "EVOLVED > " + ev["name"], Palette.PINK)
				y = ctxt_wrap(y, ev["desc"], Palette.LIGHT_PINK)
			elif r["id"] == "repair":
				y = ctxt_wrap(y, "FULL REPAIR +1000", Palette.GREEN)
			else:
				var lvl: int = r["level"]
				y = ctxt_wrap(y, "%s LV %d: %s" % [Items.get_def(r["id"])["name"], lvl, Items.desc_for(r["id"], lvl)], Palette.WHITE)
	else:
		ctxt(128 + o, "SPINNING...", Palette.LIGHT)
	_draw_particles()

# --- death / continue / game over ------------------------------------------
func _draw_destroyed() -> void:
	dim()
	var o := oy()
	ctxt(70 + o, "UNIT DESTROYED", Palette.RED, 2)
	if Game.lives > 0:
		ctxt(96 + o, "LIVES LEFT: %d" % Game.lives, Palette.WHITE)
		ctxt(106 + o, "BACKUP UNIT ONLINE IN %d" % int(ceil(main.state_timer)), Palette.LIGHT)
	else:
		ctxt(96 + o, "NO UNITS LEFT", Palette.ORANGE)

func _draw_continue() -> void:
	draw_rect(Rect2(0, 0, W, H), c(Palette.NIGHT))
	var o := oy()
	ctxt(40 + o, "CONTINUE?", Palette.YELLOW, 3)
	var n := int(ceil(main.continue_timer))
	ctxt(80 + o, "%d" % n, Palette.WHITE if n > 3 else Palette.RED, 6)
	ctxt(156 + o, "SCORE %07d   LV %d" % [Game.score, Game.level], Palette.LIGHT)
	if blink(0.6):
		ctxt(130 + o, _start_prompt(), Palette.YELLOW)

func _draw_gameover() -> void:
	draw_rect(Rect2(0, 0, W, H), c(Palette.BLACK))
	var o := oy()
	ctxt(56 + o, "GAME OVER", Palette.RED, 3)
	ctxt(100 + o, "SCORE %07d" % Game.score, Palette.WHITE)
	ctxt_wrap(110 + o, "LEVEL %d   TIME %s   KILLS %d" % [Game.level, Game.fmt_time(Game.run_time), Game.kills], Palette.LIGHT)

func _draw_name_entry() -> void:
	draw_cover(title_bg)
	dim()
	_score_strip()
	var o := oy()
	var t := _since()
	ctxt(24 + o, "CONGRATULATIONS!", RAINBOW[int(t * 10.0) % RAINBOW.size()], 2)
	var place := _rank_preview()
	ctxt(44 + o, "YOUR SCORE IS %s BEST" % ORDINALS[place], Palette.OFFWHITE)
	ctxt(54 + o, "%07d" % Game.score, Palette.YELLOW, 2)
	ctxt(74 + o, "ENTER YOUR INITIALS", Palette.LIGHT)
	var cell := 26.0
	for i in 3:
		var x := floorf(CX - cell * 1.5 + i * cell)
		var ch: String = main.ALPHABET[main.name_letters[i]]
		var col := Palette.YELLOW if i < main.name_cursor else Palette.WHITE
		if i > main.name_cursor:
			ch = " "
		if i != main.name_cursor:
			draw_rect(Rect2(x + 4, 118 + o, cell - 8, 2), c(Palette.SLATE))   # empty / locked slot
		if i == main.name_cursor:
			col = Palette.CYAN
			if blink(0.5):
				draw_rect(Rect2(x + 2, 118 + o, cell - 4, 2), c(Palette.CYAN))
			_diamond(Vector2(x + cell * 0.5, 87 + o), 2, c(Palette.CYAN))
			_diamond(Vector2(x + cell * 0.5, 123 + o), 2, c(Palette.CYAN))
		var shown := ch
		if ch == "<": shown = "RUB"
		elif ch == "~": shown = "END"
		if shown.length() > 1:
			PixelFont.draw_centered(self, x + cell * 0.5, 100 + o, shown, c(col), 1, true)
		else:
			PixelFont.draw_centered(self, x + cell * 0.5, 94 + o, shown, c(col), 3, true)
	# character strip: the letters either side of the cursor's, so the stick's reach shows
	if main.name_cursor < 3:
		var cur: int = main.name_letters[main.name_cursor]
		var n: int = main.ALPHABET.length()
		for d in range(-4, 5):
			var ch2: String = main.ALPHABET[posmod(cur + d, n)]
			var col2 := Palette.CYAN if d == 0 else (Palette.SLATE if absi(d) > 2 else Palette.LIGHT)
			if ch2 == "~": ch2 = "E"
			elif ch2 == " ": ch2 = "_"
			PixelFont.draw_centered(self, CX + d * 10, 132 + o, ch2, c(col2), 1, d == 0)
	var secs := int(ceil(main.name_timer))
	ctxt(146 + o, "TIME %02d" % maxi(secs, 0), Palette.RED if secs <= 10 and blink(0.4) else Palette.OFFWHITE)
	ctxt(158 + o, "STICK: LETTER   FIRE: OK", Palette.SLATE)
	ctxt(166 + o, "MSL: BACK   < RUB  E END", Palette.SLATE)

## Where the current score would land on the table (0 based).
func _rank_preview() -> int:
	var place := 0
	for e in Game.high_scores:
		if Game.score > int(e["score"]):
			break
		place += 1
	return mini(place, 9)
