extends Node

const StateFeed = preload("res://act13_state_feed.gd")
const RayLayer = preload("res://act13_world_rays.gd")
const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const MirrorLayer = preload("res://act13_mirrors.gd")
const ReceiverLayer = preload("res://act13_receivers.gd")
const HudTools = preload("res://act13_hud_tools.gd")
const LiveBloom = preload("res://act13_live_bloom.gd")
const ACT13_CAMERA := "res://act13_camera.json"
const CAPTURE_ROOT := "res://act13_capture/"
const CAPTURE_PAD_Y := 620.0
const PAD_BUTTONS := {"Start": 0x10, "A": 0x1000, "B": 0x2000, "X": 0x4000, "Y": 0x8000,
	"Up": 0x01, "Down": 0x02, "Left": 0x04, "Right": 0x08}

var _feed := StateFeed.new()
var _original: Object
var _original_status := ""
var _status_elapsed := 0.0
var _buttons := 0
var _visible_generation := 0
var _printed_cursor := Vector2i(-1, -1)
var _rays: RayLayer
var _ray_draw: Dictionary
var _capture: Dictionary
var _capture_layer: TextureRect
var _capture_rendered := false
var _capture_dirty := false
var _mirrors: MirrorLayer
var _receivers: ReceiverLayer
var _hud_tools: HudTools
var _bloom: LiveBloom
var _mirror_draw: Dictionary
var _receiver_draw: Dictionary
var _hud_draw: Dictionary
var _completion_draw: Dictionary
var _diagnostic_cells := PackedByteArray()
@onready var _pad_home_y: float = $Pad.position.y

func _ready() -> void:
	if not ClassDB.class_exists("HleigAct13Feed") and FileAccess.file_exists("res://hleig_act13.gdextension"):
		GDExtensionManager.load_extension("res://hleig_act13.gdextension")
	if not _feed.attach():
		$State.text = "Native state interface unavailable"
		set_process(false)
		return
	print("HLEIG_ACT13_FEED_ATTACHED")
	if FileAccess.file_exists(ACT13_CAMERA):
		var calibration = JSON.parse_string(FileAccess.get_file_as_string(ACT13_CAMERA))
		var layer := RayLayer.new()
		if (calibration is Dictionary and calibration.get("source") == "retired_draw_constants"
				and layer.configure_projection(calibration)):
			_rays = layer
			add_child(_rays)
			move_child(_rays, 0)
			RenderingServer.frame_post_draw.connect(_ray_frame_drawn)
		else:
			layer.free()
			printerr("Invalid Act 13 camera calibration")
	if _rays != null and FileAccess.file_exists(CAPTURE_ROOT + "geometry-manifest.json"):
		_load_captured_geometry()
	if Engine.has_singleton("HleigHostedTitle"):
		_original = Engine.get_singleton("HleigHostedTitle")
		for name: String in PAD_BUTTONS:
			var button := Button.new()
			button.text = name
			button.custom_minimum_size = Vector2(80, 58)
			button.focus_mode = Control.FOCUS_NONE
			button.button_down.connect(_set_button.bind(PAD_BUTTONS[name], true))
			button.button_up.connect(_set_button.bind(PAD_BUTTONS[name], false))
			$Pad.add_child(button)
		_show_original_status(_original.startOriginal())

func _process(delta: float) -> void:
	if _original != null:
		var movie_token := int(_original.pendingMovieToken())
		if movie_token != 0 and _original.playPendingMovie(movie_token):
			print("HLEIG_MOVIE_DISPATCHED token=%d" % movie_token)
		_status_elapsed += delta
		if _status_elapsed >= 0.25:
			_status_elapsed = 0.0
			_show_original_status(_original.originalStatus())
	if not _completion_draw.is_empty():
		return
	var event := _feed.poll()
	if event.is_empty():
		return
	if _rays != null:
		_present_rays(event)
	if _capture_layer != null:
		_present_captured_geometry(event)
		_trace_original_board(event)
	match event.phase:
		StateFeed.WAITING:
			if _original == null:
				$State.text = "Waiting for the original runtime"
		StateFeed.FRAME:
			if _visible_generation != event.generation:
				_visible_generation = event.generation
				_printed_cursor = Vector2i(-1, -1)
				print("HLEIG_ACT13_LIVE_FRAME scene=%s generation=%d update=%d" %
					[event.scene, event.generation, event.epoch])
			if _printed_cursor != event.cursor:
				_printed_cursor = event.cursor
				print("HLEIG_ACT13_CURSOR update=%d column=%d row=%d" %
					[event.epoch, _printed_cursor.x, _printed_cursor.y])
			$State.text = "Act 13 · Scene %d · Logic step %d" % [event.generation, event.epoch]
			if event.reason == StateFeed.COMPLETION_REASON:
				_completion_draw = event
				RenderingServer.frame_post_draw.connect(_completion_frame_drawn, CONNECT_ONE_SHOT)
		StateFeed.HIDDEN:
			$State.text = "Act 13 paused"
		StateFeed.RETIRED:
			if event.reason == StateFeed.COMPLETION_REASON:
				$State.text = "Act 13 complete"
				print("HLEIG_ACT13_COMPLETED scene=%s generation=%d last_update=%d" %
					[event.scene, event.generation, event.epoch])
			else:
				$State.text = "Original scene ended"
		StateFeed.CLOSED:
			$State.text = "Original scene ended"

func _trace_original_board(event: Dictionary) -> void:
	if event.phase != StateFeed.FRAME or not event.has("board_cells"):
		_diagnostic_cells.clear()
		return
	var cells: PackedByteArray = event.board_cells
	if cells == _diagnostic_cells:
		return
	var mirrors := []
	var receivers := []
	for index in range(StateFeed.BOARD_COLUMNS * StateFeed.BOARD_ROWS):
		var type := cells[index * StateFeed.CELL_SIZE]
		if type == 2:
			var mirror := StateFeed.board_cell(cells, index)
			mirrors.append([index, mirror.owner, mirror.angle, mirror.target_angle, mirror.animating])
		elif type in [4, 5, 6, 13, 14]:
			receivers.append([index, type, cells[index * StateFeed.CELL_SIZE + 2] != 0])
	_diagnostic_cells = cells
	var trace := {
		"generation": event.generation, "update": event.epoch, "mirrors": mirrors, "receivers": receivers,
	}
	if event.has("camera"):
		trace["camera"] = event.camera.hex_encode()
	print("HLEIG_ACT13_BOARD " + JSON.stringify(trace))

func _present_rays(event: Dictionary) -> void:
	var previous := _rays.projected
	if not _rays.update_from_native(event):
		return
	if event.phase != StateFeed.FRAME:
		_ray_draw.clear()
		return
	if previous == _rays.projected and _visible_generation == event.generation:
		return
	var projected_pixels := []
	for beam: PackedVector2Array in _rays.projected:
		var pixels := []
		for point: Vector2 in beam:
			pixels.append([point.x, point.y])
		projected_pixels.append(pixels)
	_ray_draw = {"generation": event.generation, "update": event.epoch,
		"scene": event.scene, "owner": event.owner, "pixels": projected_pixels}

func _ray_frame_drawn() -> void:
	if not _ray_draw.is_empty():
		if _bloom != null:
			_ray_draw["composited_levels"] = 3
		print("HLEIG_ACT13_RAYS_DRAWN " + JSON.stringify(_ray_draw))
		_ray_draw.clear()

func _load_captured_geometry() -> void:
	_capture = CapturedGeometry.build(CAPTURE_ROOT + "act13-original-geometry.glb",
		CAPTURE_ROOT + "geometry-manifest.json", CAPTURE_ROOT + "texture-manifest.json")
	if _capture.is_empty():
		printerr("Invalid Act 13 draw capture")
		return
	var viewport: SubViewport = _capture.viewport
	var mirror_path := CAPTURE_ROOT.path_join("mirror")
	if FileAccess.file_exists(mirror_path.path_join("mirror-manifest.json")):
		var mirror_layer := MirrorLayer.new()
		if _capture.region.size == CapturedGeometry.SIZE and mirror_layer.configure(mirror_path, viewport):
			_mirrors = mirror_layer
		else:
			printerr("Invalid Act 13 mirror calibration")
	for material: ShaderMaterial in _capture.materials:
		material.set_shader_parameter("sample_base", true)
	var receiver_path := CAPTURE_ROOT.path_join("receivers")
	if FileAccess.file_exists(receiver_path.path_join("receiver-optics.json")):
		var receiver_layer := ReceiverLayer.new()
		if _capture.region.size == CapturedGeometry.SIZE and receiver_layer.configure(receiver_path, _capture):
			_receivers = receiver_layer
		else:
			printerr("Invalid Act 13 receiver optic calibration")
	var atlas := AtlasTexture.new()
	atlas.atlas = viewport.get_texture()
	atlas.region = Rect2(_capture.region)
	atlas.filter_clip = true
	_capture_layer = TextureRect.new()
	_capture_layer.texture = atlas
	_capture_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_capture_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_capture_layer.hide()
	add_child(_capture_layer)
	move_child(_capture_layer, 0)
	if _capture.region.size == CapturedGeometry.SIZE and FileAccess.file_exists(CAPTURE_ROOT + "backdrop-manifest.json"):
		var backdrop := CapturedGeometry.load_backdrop(CAPTURE_ROOT)
		if backdrop.is_empty():
			printerr("Invalid Act 13 original backdrop")
		else:
			_capture["backdrop_frame"] = backdrop.frame
			var backdrop_node: TextureRect = backdrop.node
			if _configure_live_bloom(viewport, backdrop_node.texture):
				backdrop_node.free()
			else:
				_capture_layer.add_child(backdrop_node)
	if _bloom == null:
		add_child(viewport)

func _configure_live_bloom(board: SubViewport, backdrop: Texture2D) -> bool:
	var path := CAPTURE_ROOT + "bloom-manifest.json"
	if not FileAccess.file_exists(path):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	var layer := LiveBloom.new()
	if not data is Dictionary or not layer.configure(data, board, backdrop):
		printerr("Invalid Act 13 bloom calibration")
		return false
	_bloom = layer
	var hud_path := CAPTURE_ROOT.path_join("hud")
	if FileAccess.file_exists(hud_path.path_join("hud-tools.json")):
		var tools_layer := HudTools.new()
		if tools_layer.configure(hud_path, _capture.capture_sha256, backdrop):
			_hud_tools = tools_layer
			_bloom.attach_hud(_hud_tools.viewport, _hud_tools.region)
		else:
			printerr("Invalid Act 13 tool HUD capture")
	add_child(_bloom.output)
	_capture_layer.texture = _bloom.output.get_texture()
	_rays.hide()
	return true

func _present_captured_geometry(event: Dictionary) -> void:
	var visible_frame: bool = event.phase == StateFeed.FRAME
	var changed := _mirrors != null and _mirrors.update(event)
	var receivers_changed := _receivers != null and _receivers.update(event)
	var hud_changed := _hud_tools != null and _hud_tools.update(event)
	if hud_changed:
		_bloom.show_hud(not _hud_tools.counts.is_empty())
	_capture_dirty = _capture_dirty or changed or receivers_changed
	if _capture_layer.visible != visible_frame:
		_capture_layer.visible = visible_frame
		$Pad.position.y = CAPTURE_PAD_Y if visible_frame else _pad_home_y
	if not visible_frame:
		_mirror_draw.clear()
		_receiver_draw.clear()
		_hud_draw.clear()
		if _bloom != null:
			_bloom.invalidate()
		return
	var redraw := not _capture_rendered or _capture_dirty
	if redraw:
		_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		_capture_dirty = false
	if _bloom != null:
		_bloom.update(_rays.projected, redraw or hud_changed)
	if not _capture_rendered:
		_capture_rendered = true
		RenderingServer.frame_post_draw.connect(_captured_geometry_drawn, CONNECT_ONE_SHOT)
	if changed:
		_mirror_draw = {"session": event.session, "generation": event.generation, "update": event.epoch,
			"poses": _mirrors.poses}
		if not RenderingServer.frame_post_draw.is_connected(_mirror_frame_drawn):
			RenderingServer.frame_post_draw.connect(_mirror_frame_drawn, CONNECT_ONE_SHOT)
	if receivers_changed:
		_receiver_draw = {"generation": event.generation, "update": event.epoch,
			"receivers": _receivers.visible_states()}
		if not RenderingServer.frame_post_draw.is_connected(_receiver_frame_drawn):
			RenderingServer.frame_post_draw.connect(_receiver_frame_drawn, CONNECT_ONE_SHOT)
	if hud_changed and not _hud_tools.counts.is_empty():
		_hud_draw = {"generation": event.generation, "update": event.epoch, "counts": _hud_tools.counts}
		if not RenderingServer.frame_post_draw.is_connected(_hud_frame_drawn):
			RenderingServer.frame_post_draw.connect(_hud_frame_drawn, CONNECT_ONE_SHOT)

func _hud_frame_drawn() -> void:
	if not _hud_draw.is_empty():
		print("HLEIG_ACT13_HUD_TOOLS_DRAWN " + JSON.stringify(_hud_draw))

func _receiver_frame_drawn() -> void:
	if not _receiver_draw.is_empty():
		print("HLEIG_ACT13_RECEIVERS_DRAWN " + JSON.stringify(_receiver_draw))

func _completion_frame_drawn() -> void:
	print("HLEIG_ACT13_FINAL_DRAWN scene=%s generation=%d update=%d" %
		[_completion_draw.scene, _completion_draw.generation, _completion_draw.epoch])
	_completion_draw.clear()

func _mirror_frame_drawn() -> void:
	if not _mirror_draw.is_empty():
		print("HLEIG_ACT13_MIRRORS_DRAWN " + JSON.stringify(_mirror_draw))
		_mirror_draw.clear()

func _captured_geometry_drawn() -> void:
	_capture.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	print("HLEIG_ACT13_GEOMETRY_DRAWN " + JSON.stringify({
		"source_frame": _capture.source_frame, "scissored_draws": _capture.materials.size(),
		"strips_drawn": _capture.strips_drawn, "shared_meshes": _capture.shared_meshes,
		"textures": _capture.texture_count, "viewport_updates": 1,
	}))
	if _capture.has("backdrop_frame"):
		print("HLEIG_ACT13_BACKDROP_DRAWN frame=%d generation=%d" %
			[_capture.backdrop_frame, _visible_generation])

func _show_original_status(status: String) -> void:
	if _original_status == status:
		return
	_original_status = status
	$Stop.visible = status == "starting" or status == "running"
	$Pad.visible = status == "running"
	match status:
		"starting":
			$State.text = "Starting the original runtime"
		"running":
			$State.text = "Original runtime active · Waiting for Act 13"
		"stopped":
			$State.text = "Original runtime stopped"
		"data_missing":
			$State.text = "Original game data is unavailable"
		"failed":
			$State.text = "Original runtime could not start"
	print("HLEIG_HOSTED_STATE " + status)

func _stop_original() -> void:
	if _original != null:
		_reset_buttons()
		_original.stopOriginal()
		$Stop.hide()
		$Pad.hide()
		$State.text = "Stopping the original runtime"

func _set_button(mask: int, down: bool) -> void:
	_buttons = _buttons | mask if down else _buttons & ~mask
	_original.setOriginalButtons(_buttons)

func _reset_buttons() -> void:
	_buttons = 0
	if _original != null:
		_original.setOriginalButtons(0)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_reset_buttons()

func _exit_tree() -> void:
	if _original != null:
		_original.stopOriginal()
	_feed.detach()
