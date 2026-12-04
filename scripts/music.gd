extends Node
## Autoload: the soundtrack. One pre-mixed file (tools/mix_music.py) holds all three
## tracks back to back with beat-matched, tempo-gliding DJ crossfades between them; it
## loops back into track 1 at `loop_offset` with no seam, so the cabinet can run all day.
## It plays from boot through the attract loop and every game without restarting.

const DIR := "res://assets/music/"
const BASE_DB := -9.0
const FADE_IN := 2.5

var player: AudioStreamPlayer
var enabled := true
var _fade := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	player = AudioStreamPlayer.new()
	add_child(player)
	var meta := {}
	var f := FileAccess.open(DIR + "soundtrack.json", FileAccess.READ)
	if f:
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Dictionary:
			meta = parsed
	var stream: AudioStreamOggVorbis = load(DIR + str(meta.get("file", "soundtrack.ogg")))
	if stream == null:
		return
	stream.loop = true
	stream.loop_offset = float(meta.get("loop_offset", 0.0))
	player.stream = stream
	player.volume_db = -60.0
	if "--nomusic" in OS.get_cmdline_user_args():
		enabled = false
	if enabled:
		player.play()

func _process(delta: float) -> void:
	if not enabled or not player.playing:
		return
	_fade = minf(_fade + delta / FADE_IN, 1.0)
	player.volume_db = lerpf(-40.0, BASE_DB, sqrt(_fade))

func toggle() -> void:
	enabled = not enabled
	if enabled:
		_fade = 0.0
		player.play()
	else:
		player.stop()
