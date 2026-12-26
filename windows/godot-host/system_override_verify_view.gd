extends SceneTree

const Reader := preload("res://system_override_state_reader.gd")
const Campaign := preload("res://system_override_campaign.tscn")
const View := preload("res://system_override_campaign_view.gd")
const Board := preload("res://system_override_board_view.gd")
# GridEntryBlob_005 in PacketAttack/Hack_1_2.tur.
const FIRST_ENTRY_TILE := Vector2i(3, 10)
const VIRUS_GROUP := 3
const A := 0x1000

var _scene: View
var _first_step := 0
var _pressed := 0
var _released := 0
var _actors_seen := {}
var _deployed_id := 0
var _frames := 0
var _before := {}
var _birth := {}
var _moved := {}
var _birth_px := Vector2.INF
var _moved_px := Vector2.INF
var _moved_tile := Vector2i(-1, -1)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 5 or not DirAccess.dir_exists_absolute(args[4]):
		printerr("Usage: -- <game directory> <staged user directory> <cache directory> <input trace> <existing report directory>")
		quit(2)
		return
	_scene = Campaign.instantiate()
	_scene.boot_from_arguments = false
	root.add_child(_scene)
	_scene.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_scene.size = Vector2(1280, 720)
	_scene.snapshot_committed.connect(_observe)
	if not _scene.start_windows(args[0], args[1], args[2], args[3]):
		printerr(_scene.error)
		quit(2)
		return
	var deadline := Time.get_ticks_msec() + 160000
	while Time.get_ticks_msec() < deadline and _moved.is_empty() and _scene.error.is_empty():
		await process_frame
	var stopped := _scene.stop()
	var image_paths := {}
	var projection_match := false
	var colors_match := false
	var board := _scene.board_view
	if not _moved.is_empty():
		var entry_px := board.tile_screen_position(FIRST_ENTRY_TILE)
		projection_match = entry_px.distance_to(_birth_px) < 1.0 and _moved_px.distance_to(_birth_px) > 10.0
		board.configure(_scene.layout)
		colors_match = true
		for sample: Array in [["before", _before, Vector2.INF], ["birth", _birth, _birth_px],
				["moved", _moved, _moved_px]]:
			var label: String = sample[0]
			if not board.commit(sample[1]):
				colors_match = false
				break
			var image := board.export_probe_image()
			var png := args[4].path_join(label + ".png")
			if image == null or image.save_png(png) != OK:
				colors_match = false
				break
			image_paths[label] = png
			var position: Vector2 = sample[2]
			if position.is_finite():
				var pixel := Vector2i(position)
				if not Rect2i(Vector2i.ZERO, image.get_size()).has_point(pixel) or \
						image.get_pixelv(pixel).to_rgba32() != Board.ACTOR_COLORS[VIRUS_GROUP].to_rgba32():
					colors_match = false
	var passed := stopped == 0 and _scene.error.is_empty() and projection_match and colors_match and \
		_released > 0 and board.tile_count() == 351
	var report := {"passed": passed, "error": _scene.error, "runtime_exit": stopped,
		"layout": _scene.layout, "observed_frames": _frames, "polygons": board.tile_count(),
		"a_pressed_after_step": _pressed, "a_released_after_step": _released,
		"birth_step": _birth.get("step", 0), "moved_step": _moved.get("step", 0),
		"actor_group": VIRUS_GROUP, "entry_tile": _xy(FIRST_ENTRY_TILE), "moved_tile": _xy(_moved_tile),
		"birth_screen_px": _xy(_birth_px), "moved_screen_px": _xy(_moved_px),
		"projection_matches": projection_match, "probe_pixels_match": colors_match, "images": image_paths}
	var output := FileAccess.open(args[4].path_join("report.json"), FileAccess.WRITE)
	if output == null:
		quit(2)
		return
	output.store_string(JSON.stringify(report, "\t") + "\n")
	output.close()
	quit(0 if passed else 1)

func _xy(point: Vector2) -> Array:
	return [point.x, point.y] if point.is_finite() else []

func _observe(event: Dictionary) -> void:
	if event.phase != Reader.PLAYING or not event.actors_available:
		return
	var step: int = event.step
	_frames += 1
	if _first_step == 0:
		_first_step = step
	if _pressed == 0:
		for actor: Dictionary in event.actors:
			_actors_seen[actor.id] = true
		if step >= _first_step + 36:
			_before = event
			_pressed = step
			_scene.set_original_buttons(A)
		return
	if _released == 0 and step >= _pressed + 10:
		_released = step
		_scene.set_original_buttons(0)
	if _moved.is_empty():
		for actor: Dictionary in event.actors:
			if actor.group != VIRUS_GROUP:
				continue
			var position := _scene.board_view.actor_screen_position(actor.id)
			if _deployed_id == 0 and actor.tile == FIRST_ENTRY_TILE and not _actors_seen.has(actor.id):
				_deployed_id = actor.id
				_birth = event
				_birth_px = position
			if _deployed_id == actor.id and actor.tile.x >= 0 and actor.tile != FIRST_ENTRY_TILE and _released != 0:
				_moved = event
				_moved_px = position
				_moved_tile = actor.tile
