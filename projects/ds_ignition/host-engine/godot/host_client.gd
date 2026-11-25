extends Node

const StateFeed = preload("res://act13_state_feed.gd")
const RayLayer = preload("res://act13_world_rays.gd")
const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const MirrorLayer = preload("res://act13_mirrors.gd")
const BeamFlares = preload("res://act13_beam_flares.gd")
const Particles = preload("res://act13_particles.gd")
const ReceiverLayer = preload("res://act13_receivers.gd")
const HudTools = preload("res://act13_hud_tools.gd")
const LiveBloom = preload("res://act13_live_bloom.gd")
const Cabinet = preload("res://act13_cabinet_calibration.gd")
const BoardBacking = preload("res://act13_board_backing.gd")
const Components = preload("res://hardware_crack_components.gd")
const PointerInput = preload("res://act13_pointer_input.gd")
const ACT13_CAMERA := "res://act13_camera.json"
const CAPTURE_ROOT := "res://act13_capture/"
const CLIENT_CONFIG := "user://client.cfg"
const WINDOWS_LIVE_ARG := "--windows-live"
const WINDOWS_TITLE_STATUS := ["starting", "starting", "running", "stopped", "failed"]
const CAPTURE_PAD_Y := 620.0
const BOARD_PIXEL_CENTER := Vector2(0.5, 0.5)
const HALF_PIXEL := Projection(Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0),
	Vector4(0, 0, 1, 0), Vector4(2.0 * BOARD_PIXEL_CENTER.x / LiveBloom.SIZE.x,
		-2.0 * BOARD_PIXEL_CENTER.y / LiveBloom.SIZE.y, 0, 1))
const PAD_BUTTONS := {"Start": 0x10, "A": 0x1000, "B": 0x2000, "X": 0x4000, "Y": 0x8000,
	"Up": 0x01, "Down": 0x02, "Left": 0x04, "Right": 0x08}
const KEY_BUTTONS := {KEY_UP: 0x01, KEY_DOWN: 0x02, KEY_LEFT: 0x04, KEY_RIGHT: 0x08,
	KEY_ENTER: 0x10, KEY_ESCAPE: 0x20, KEY_A: 0x1000, KEY_B: 0x2000, KEY_X: 0x4000, KEY_Y: 0x8000}
const JOYPAD_BUTTONS := {JOY_BUTTON_DPAD_UP: 0x01, JOY_BUTTON_DPAD_DOWN: 0x02,
	JOY_BUTTON_DPAD_LEFT: 0x04, JOY_BUTTON_DPAD_RIGHT: 0x08, JOY_BUTTON_START: 0x10, JOY_BUTTON_BACK: 0x20,
	JOY_BUTTON_A: 0x1000, JOY_BUTTON_B: 0x2000, JOY_BUTTON_X: 0x4000, JOY_BUTTON_Y: 0x8000}

var _feed := StateFeed.new()
var _original: Object
var _windows_hosted := false
var _original_status := ""
var _status_elapsed := 0.0
var _buttons := 0
var _keyboard_buttons := 0
var _controller_buttons: Dictionary = {}
var _sent_buttons := 0
var _pointer := PointerInput.new()
var _feed_silence := 0.0
var _selected_tool := -1
var _pressed_tool := -1
var _pointer_down := false
var _touch_index := -1
var _board_keyboard_active := false
var _visible_generation := 0
var _printed_cursor := Vector2i(-1, -1)
var _rays: RayLayer
var _ray_reference: Projection
var _camera_reference: Dictionary
var _camera_packet := PackedByteArray()
var _camera_delta := Projection.IDENTITY
var _camera_draw: Dictionary
var _ray_draw: Dictionary
var _capture: Dictionary
var _capture_layer: TextureRect
var _capture_rendered := false
var _capture_dirty := false
var _components: Components
var _component_revision := 0
var _component_generation := 0
var _component_layout := ""
var _component_draw := ""
var _mirrors: MirrorLayer
var _beam_flares: BeamFlares
var _particles: Particles
var _receivers: ReceiverLayer
var _hud_tools: HudTools
var _cabinet: Cabinet
var _cabinet_animated := false
var _mirror_scan_animated := false
var _beam_flares_live := false
var _bloom: LiveBloom
var _mirror_draw: Dictionary
var _receiver_draw: Dictionary
var _hud_draw: Dictionary
var _completion_draw: Dictionary
var _diagnostic_cells := PackedByteArray()
var _board_preparation_started := false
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
			_ray_reference = layer.camera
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
	elif OS.get_name() == "Windows":
		_start_windows_title()
	if _original != null or _windows_hosted:
		Input.joy_connection_changed.connect(_controller_connection_changed)
		for name: String in PAD_BUTTONS:
			var button := Button.new()
			button.text = name
			button.custom_minimum_size = Vector2(80, 58)
			button.focus_mode = Control.FOCUS_NONE
			button.button_down.connect(_set_button.bind(PAD_BUTTONS[name], true))
			button.button_up.connect(_set_button.bind(PAD_BUTTONS[name], false))
			$Pad.add_child(button)
		if _original != null:
			_show_original_status(_original.startOriginal())

func _start_windows_title() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args[0] != WINDOWS_LIVE_ARG:
		return
	if args.size() != 4:
		printerr("Usage: -- --windows-live <game directory> <user directory> <cache directory>")
		_show_original_status("failed")
		return
	for directory in args.slice(1):
		if not directory.is_absolute_path() or not DirAccess.dir_exists_absolute(directory):
			_show_original_status("data_missing")
			return
	_windows_hosted = _feed.start_windows_title(args[1], args[2], args[3])
	_show_original_status("starting" if _windows_hosted else "failed")

func _process(delta: float) -> void:
	if _original != null:
		var movie_token := int(_original.pendingMovieToken())
		if movie_token != 0 and _original.playPendingMovie(movie_token):
			print("HLEIG_MOVIE_DISPATCHED token=%d" % movie_token)
		_status_elapsed += delta
		if _status_elapsed >= 0.25:
			_status_elapsed = 0.0
			_show_original_status(_original.originalStatus())
	elif _windows_hosted:
		_status_elapsed += delta
		if _status_elapsed >= 0.25:
			_status_elapsed = 0.0
			_show_original_status(WINDOWS_TITLE_STATUS[_feed.windows_title_phase()])
	if not _completion_draw.is_empty():
		return
	var event := _feed.poll()
	if event.is_empty():
		_prepare_loaded_board()
		_feed_silence += delta
		if _feed_silence >= 0.25:
			if _pointer.buttons != 0 or _pointer.cursor != PointerInput.INVALID:
				_pointer.update({"phase": StateFeed.WAITING})
				_clear_pointer_gesture()
				_sync_board_keyboard()
				_send_buttons()
			if _particles != null and _particles.suspend_live():
				_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
				if _bloom != null:
					_bloom.output.render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	_feed_silence = 0.0
	var particles_changed := _particles != null and _particles.update_live(_feed, event)
	var render_event := event
	if _particles != null and not _particles.render_frame.is_empty():
		render_event = _particles.render_frame
	if _rays != null:
		_present_camera(render_event)
		_present_rays(render_event)
	if _capture_layer != null:
		_present_captured_geometry(render_event, particles_changed)
		_trace_original_board(event)
	_pointer.update(event)
	if event.phase != StateFeed.FRAME or event.reason == StateFeed.COMPLETION_REASON:
		_clear_pointer_gesture()
	_sync_board_keyboard()
	if _manual_buttons() != 0 or (_original != null and OS.has_feature("android")
			and _original.controllerConfirmPressed()):
		_pointer.cancel()
	_send_buttons()
	match event.phase:
		StateFeed.WAITING:
			if _original == null and _original_status.is_empty():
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

func _present_camera(event: Dictionary) -> void:
	if _camera_reference.is_empty():
		return
	var packet: PackedByteArray = event.get("camera", PackedByteArray()) if event.phase == StateFeed.FRAME \
		else PackedByteArray()
	if _camera_packet == packet:
		return
	var delta := Projection.IDENTITY
	var live := _ray_reference
	if not packet.is_empty():
		live = HALF_PIXEL * StateFeed.camera_clip(packet)
		delta = live * _camera_reference.inverse
	_camera_packet = packet
	_rays.camera = live
	_camera_delta = delta
	RenderingServer.global_shader_parameter_set("act13_camera_delta", delta)
	_capture_dirty = true
	if not packet.is_empty():
		_camera_draw = {"generation": event.generation, "update": event.epoch, "pose": live.w}
		if not RenderingServer.frame_post_draw.is_connected(_camera_frame_drawn):
			RenderingServer.frame_post_draw.connect(_camera_frame_drawn, CONNECT_ONE_SHOT)

func _camera_frame_drawn() -> void:
	var translation: Vector4 = _camera_draw.pose
	print("HLEIG_ACT13_CAMERA_DRAWN generation=%d update=%d clip_translation=%s" %
		[_camera_draw.generation, _camera_draw.update, translation])
	_camera_draw.clear()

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
	var camera_path := CAPTURE_ROOT.path_join("camera-reference.json")
	_camera_reference = CapturedGeometry.load_camera_reference(CAPTURE_ROOT)
	if _camera_reference.is_empty() and FileAccess.file_exists(camera_path):
		printerr("Invalid Act 13 live camera reference")
	_capture = CapturedGeometry.build(CAPTURE_ROOT + "act13-original-geometry.glb",
		CAPTURE_ROOT + "geometry-manifest.json", CAPTURE_ROOT + "texture-manifest.json",
		_camera_reference.get("wide_draws", {}))
	if _capture.is_empty():
		_camera_reference.clear()
		printerr("Invalid Act 13 draw capture")
		return
	var viewport: SubViewport = _capture.viewport
	var samples := 2 if OS.has_feature("android") else 4
	var config := ConfigFile.new()
	if config.load(CLIENT_CONFIG) == OK:
		var configured = config.get_value("rendering", "act13_msaa", samples)
		if configured is int and configured in [0, 2, 4]:
			samples = configured
	viewport.msaa_3d = {0: Viewport.MSAA_DISABLED, 2: Viewport.MSAA_2X, 4: Viewport.MSAA_4X}[samples]
	print("HLEIG_ACT13_BOARD_MSAA samples=%d" % samples)
	if _capture.region.size == CapturedGeometry.SIZE and FileAccess.file_exists(CAPTURE_ROOT + "board-backing.json"):
		if not BoardBacking.attach(CAPTURE_ROOT, _capture):
			printerr("Invalid Act 13 backing capture")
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
		if _capture.get("premultiplied", false):
			var material := CanvasItemMaterial.new()
			material.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
			_capture_layer.material = material
	if _mirrors == null or _receivers == null or _hud_tools == null:
		_camera_reference.clear()
	var component_path := CAPTURE_ROOT.path_join("components")
	if not _camera_reference.is_empty() and FileAccess.file_exists(component_path.path_join("component-draws.json")):
		var components := Components.new()
		if components.configure(component_path, viewport, _capture.component_reflection, _capture.component_reflection_fetch):
			_components = components
			print("HLEIG_HARDWARE_CRACK_COMPONENT_CATALOGUE_READY")
		else:
			printerr("Invalid Hardware Crack component catalogue")
	if not _camera_reference.is_empty() and FileAccess.file_exists(CAPTURE_ROOT.path_join("beam-flares.json")):
		var layer := BeamFlares.new()
		var inverse: Projection = _camera_reference.inverse
		if layer.configure(CAPTURE_ROOT, _capture.capture_sha256, inverse.inverse(), viewport):
			_beam_flares = layer
		else:
			printerr("Invalid Act 13 beam flare capture")
	var particle_path := CAPTURE_ROOT.path_join("particles")
	if not _camera_reference.is_empty() and FileAccess.file_exists(particle_path.path_join("particle-textures.json")):
		var layer := Particles.new()
		if layer.configure(particle_path, viewport, _capture.pack_sha256):
			_particles = layer
		else:
			printerr("Invalid Act 13 particle assets")

func _configure_live_bloom(board: SubViewport, backdrop: Texture2D) -> bool:
	var path := CAPTURE_ROOT + "bloom-manifest.json"
	if not FileAccess.file_exists(path):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	var layer := LiveBloom.new()
	var board_premultiplied: bool = _capture.get("premultiplied", false)
	if not data is Dictionary or not layer.configure(data, board, backdrop, board_premultiplied):
		printerr("Invalid Act 13 bloom calibration")
		return false
	_bloom = layer
	var hud_path := CAPTURE_ROOT.path_join("hud")
	if FileAccess.file_exists(hud_path.path_join("hud-tools.json")):
		var tools_layer := HudTools.new()
		var live_region: Rect2i = _camera_reference.get("hud_rect", Rect2i())
		var cabinet_path := CAPTURE_ROOT.path_join("cabinet")
		var cabinet_calibrated := (_camera_reference.has("cabinet_rect")
			and FileAccess.file_exists(cabinet_path.path_join("cabinet.json")))
		if cabinet_calibrated:
			live_region = live_region.merge(_camera_reference.cabinet_rect)
		var live_board: SubViewport = board if live_region.has_area() else null
		if tools_layer.configure(hud_path, _capture.capture_sha256, backdrop,
				live_board.get_texture() if live_board != null else null, live_region, 6 if cabinet_calibrated else 0,
				board_premultiplied):
			_hud_tools = tools_layer
			if cabinet_calibrated:
				var cabinet := Cabinet.new()
				if cabinet.attach(cabinet_path, _hud_tools.viewport, _hud_tools.region):
					_cabinet = cabinet
					print("HLEIG_ACT13_TOOL_SCANLINES_READY")
				else:
					printerr("Invalid Act 13 cabinet scanline capture")
			_bloom.attach_hud(_hud_tools.viewport, _hud_tools.region, live_board)
		else:
			printerr("Invalid Act 13 tool HUD capture")
	add_child(_bloom.output)
	_capture_layer.texture = _bloom.output.get_texture()
	_rays.hide()
	return true

func _prepare_loaded_board() -> void:
	if (_board_preparation_started or _capture_rendered or _capture_layer == null
			or not _feed.board_preparation_requested()):
		return
	_board_preparation_started = true
	# Warm the real render targets while the original supplies its first playable state.
	_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _hud_tools != null:
		_hud_tools.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _bloom != null:
		var paths: Array[PackedVector2Array] = []
		_bloom.update(paths, true)
	var started := Time.get_ticks_usec()
	print("HLEIG_ACT13_BOARD_PREPARATION_STARTED")
	RenderingServer.frame_post_draw.connect(_board_preparation_drawn.bind(started), CONNECT_ONE_SHOT)

func _board_preparation_drawn(started: int) -> void:
	print("HLEIG_ACT13_BOARD_PREPARATION_DRAWN ms=%.2f" % ((Time.get_ticks_usec() - started) / 1000.0))

func _update_live_components(event: Dictionary) -> bool:
	if _components == null:
		return false
	var changed := false
	if event.generation != _component_generation or event.phase in [StateFeed.RETIRED, StateFeed.CLOSED]:
		_component_generation = event.generation
		_component_revision = 0
		if not _component_layout.is_empty():
			_show_component_baseline()
			changed = true
	if event.phase != StateFeed.FRAME or not event.has("camera"):
		return changed
	var swap: Dictionary = event.get("draw_swap", {})
	var paired := not swap.is_empty()
	var revision: int = swap.get("component_revision", 0)
	if paired and revision == 0:
		_component_revision = 0
		if not _component_layout.is_empty():
			_show_component_baseline()
			return true
		return changed
	if paired and revision == _component_revision and not _component_layout.is_empty():
		return changed
	var packet := _feed.component_draws_at(revision) if paired else _feed.component_draws(_component_revision)
	if packet.is_empty():
		if paired and not _component_layout.is_empty():
			_show_component_baseline()
			return true
		return changed
	if packet.size() < Components.PACKET_HEADER or (paired and packet.decode_u64(8) != revision):
		_show_component_baseline()
		return true
	_component_revision = packet.decode_u64(8)
	var inverse: Projection = _camera_reference.inverse
	if not _components.apply_live(packet, inverse.inverse()):
		if not _component_layout.is_empty():
			_show_component_baseline()
		if packet.decode_u32(4) != 0:
			printerr("HLEIG_ACT13_COMPONENTS_REJECTED revision=%d draws=%d" %
				[_component_revision, packet.decode_u32(4)])
		return true
	if _component_layout.is_empty():
		for instance: MeshInstance3D in _capture.component_nodes:
			instance.hide()
	if _component_layout != _components.layout_sha256:
		_component_layout = _components.layout_sha256
		_component_draw = "generation=%d update=%d swap_revision=%d draws=%d layout=%s" % [
			event.generation, event.epoch, _component_revision, packet.decode_u32(4), _component_layout]
		if not RenderingServer.frame_post_draw.is_connected(_component_frame_drawn):
			RenderingServer.frame_post_draw.connect(_component_frame_drawn, CONNECT_ONE_SHOT)
	return true

func _component_frame_drawn() -> void:
	if not _component_draw.is_empty() and _capture_layer.visible:
		print("HLEIG_ACT13_COMPONENTS_DRAWN " + _component_draw)
	_component_draw = ""

func _show_component_baseline() -> void:
	_components.clear()
	for instance: MeshInstance3D in _capture.component_nodes:
		instance.show()
	_component_layout = ""
	_component_draw = ""

func _present_captured_geometry(event: Dictionary, particles_changed: bool) -> void:
	var visible_frame: bool = event.phase == StateFeed.FRAME
	var components_changed := _update_live_components(event)
	var changed := _mirrors != null and _mirrors.update(event)
	var swap: Dictionary = event.get("draw_swap", {})
	var flare_snapshot := PackedFloat32Array()
	var scan_phases := PackedFloat32Array()
	var cabinet_phases := Vector2.INF
	if visible_frame:
		if not swap.is_empty():
			flare_snapshot = swap.flares
			scan_phases = swap.mirrors
			cabinet_phases = swap.cabinet
		else:
			if _beam_flares != null:
				flare_snapshot = _feed.beam_flares()
			scan_phases = _feed.mirror_scan_phases()
			if _cabinet != null:
				cabinet_phases = _feed.cabinet_scan_phases()
	var flares_changed := _beam_flares != null and _beam_flares.update(flare_snapshot)
	if flares_changed and not flare_snapshot.is_empty() and not _beam_flares_live:
		_beam_flares_live = true
		print("HLEIG_ACT13_BEAM_FLARES_LIVE generation=%d update=%d" % [event.generation, event.epoch])
	var mirror_scan_changed := _mirrors != null and _mirrors.update_scan_phases(scan_phases)
	if mirror_scan_changed and not _mirror_scan_animated:
		_mirror_scan_animated = true
		print("HLEIG_ACT13_MIRROR_SCAN_LIVE generation=%d update=%d" % [event.generation, event.epoch])
	var receivers_changed := _receivers != null and _receivers.update(event)
	var receiver_scan_changed := _receivers != null and _receivers.update_scan_phases(scan_phases)
	var hud_changed := _hud_tools != null and _hud_tools.update(event)
	var scan_changed := visible_frame and _cabinet != null and _cabinet.set_scan_phases(cabinet_phases)
	if scan_changed and not _cabinet_animated:
		_cabinet_animated = true
		print("HLEIG_ACT13_TOOL_SCANLINES_LIVE generation=%d update=%d" % [event.generation, event.epoch])
	if hud_changed:
		_bloom.show_hud(not _hud_tools.counts.is_empty())
	_capture_dirty = (_capture_dirty or components_changed or changed or flares_changed or particles_changed
		or mirror_scan_changed or receivers_changed or receiver_scan_changed)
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
		if not _camera_reference.is_empty() and _hud_tools != null and not _hud_tools.counts.is_empty():
			_hud_tools.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		_capture_dirty = false
	if _bloom != null:
		if _visible_generation != event.generation:
			_bloom.invalidate()
		# The original fine glow samples the unshifted ray projection.
		var emission_offset := Vector2.ZERO if _camera_packet.is_empty() else -BOARD_PIXEL_CENTER
		_bloom.update(_rays.projected, redraw or hud_changed or scan_changed, emission_offset)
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
		"live_camera": not _camera_reference.is_empty(),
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
	if _original == null and not _windows_hosted:
		return
	_reset_buttons()
	if _original != null:
		_original.stopOriginal()
	else:
		_feed.stop_windows_title()
	$Stop.hide()
	$Pad.hide()
	$State.text = "Stopping the original runtime"

func _set_button(mask: int, down: bool) -> void:
	_buttons = _buttons | mask if down else _buttons & ~mask
	_pointer.cancel()
	_send_buttons()

func _reset_buttons() -> void:
	_buttons = 0
	_keyboard_buttons = 0
	_controller_buttons.clear()
	_pointer.update({"phase": StateFeed.WAITING})
	_clear_pointer_gesture()
	_sync_board_keyboard()
	_send_buttons()

func _manual_buttons() -> int:
	var buttons := _buttons | _keyboard_buttons
	for controller: int in _controller_buttons.values():
		buttons |= controller
	return buttons

func _send_buttons() -> void:
	var next := _manual_buttons() | _pointer.buttons
	if next == _sent_buttons or (_original == null and not _windows_hosted):
		return
	_sent_buttons = next
	if _original != null:
		_original.setOriginalButtons(next)
	elif _windows_hosted:
		_feed.set_windows_title_buttons(next)

func _controller_connection_changed(device: int, connected: bool) -> void:
	if not connected and _controller_buttons.erase(device):
		_send_buttons()

func _clear_pointer_gesture() -> void:
	_selected_tool = -1
	_pressed_tool = -1
	_pointer_down = false
	_touch_index = -1

func _sync_board_keyboard() -> void:
	if _original == null or not OS.has_feature("android"):
		return
	var active := _pointer.cursor != PointerInput.INVALID and _capture_layer != null and _capture_layer.visible
	if active != _board_keyboard_active:
		_board_keyboard_active = active
		_original.setBoardKeyboardEnabled(active)
	if active:
		match _original.takeBoardShortcut():
			1:
				_queue_board_shortcut(false)
			2:
				_queue_board_shortcut(true)

func _queue_board_shortcut(remove: bool) -> void:
	var action := PointerInput.REMOVE if remove else PointerInput.PLACE
	if not remove and _selected_tool >= 0:
		action = PointerInput.TOOL_BUTTONS[_selected_tool]
	if _pointer.request(_pointer.cursor, action):
		print("HLEIG_ACT13_BOARD_SHORTCUT remove=%s column=%d row=%d" %
			[remove, _pointer.cursor.x, _pointer.cursor.y])
	_selected_tool = -1

func _unhandled_input(event: InputEvent) -> void:
	if _original == null and not _windows_hosted:
		return
	var handled := false
	if event is InputEventJoypadButton:
		var mask := int(JOYPAD_BUTTONS.get(event.button_index, 0))
		if mask:
			var previous := int(_controller_buttons.get(event.device, 0))
			_controller_buttons[event.device] = previous | mask if event.pressed else previous & ~mask
			_pointer.cancel()
			_send_buttons()
			handled = true
	elif event is InputEventKey and not event.echo:
		handled = _handle_keyboard(event)
	elif event is InputEventScreenTouch:
		if event.pressed and _touch_index == -1 and _handle_pointer(event.position, true, false):
			_touch_index = event.index
			handled = true
		elif not event.pressed and _touch_index == event.index:
			_touch_index = -1
			if event.canceled:
				_pointer_down = false
				_pressed_tool = -1
			else:
				_handle_pointer(event.position, false, false)
			handled = true
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			handled = _handle_pointer(event.position, event.pressed, event.button_index == MOUSE_BUTTON_RIGHT)
	if handled:
		get_viewport().set_input_as_handled()

func _handle_keyboard(event: InputEventKey) -> bool:
	var key := event.physical_keycode if event.physical_keycode else event.keycode
	if key in [KEY_SPACE, KEY_DELETE, KEY_BACKSPACE] and _pointer.cursor != PointerInput.INVALID:
		if event.pressed:
			_queue_board_shortcut(key != KEY_SPACE)
		return true
	var mask := int(KEY_BUTTONS.get(key, 0))
	if not mask:
		return false
	_keyboard_buttons = _keyboard_buttons | mask if event.pressed else _keyboard_buttons & ~mask
	_pointer.cancel()
	_send_buttons()
	return true

func _handle_pointer(position: Vector2, pressed: bool, remove: bool) -> bool:
	if _capture_layer == null or not _capture_layer.visible or _mirrors == null \
			or _pointer.cursor == PointerInput.INVALID:
		return false
	var pixel := _capture_layer.get_global_transform_with_canvas().affine_inverse() * position
	var cell := _mirrors.pick_cell(pixel, _rays.camera)
	if remove:
		return cell != PointerInput.INVALID and (not pressed or _pointer.request(cell, PointerInput.REMOVE))
	var tool := _hud_tools.tool_at(pixel, _camera_delta) if _hud_tools != null else -1
	if pressed:
		_pointer_down = tool >= 0 or cell != PointerInput.INVALID
		_pressed_tool = tool
		return _pointer_down
	if not _pointer_down:
		return false
	_pointer_down = false
	var picked := _pressed_tool if _pressed_tool >= 0 else _selected_tool
	_pressed_tool = -1
	if cell != PointerInput.INVALID:
		var action: int = PointerInput.TOOL_BUTTONS[picked] if picked >= 0 else 0
		_pointer.request(cell, action)
		_selected_tool = -1
	elif tool >= 0:
		_selected_tool = tool
	return true

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_reset_buttons()

func _exit_tree() -> void:
	if not _camera_packet.is_empty():
		RenderingServer.global_shader_parameter_set("act13_camera_delta", Projection.IDENTITY)
	if _original != null:
		_original.stopOriginal()
	_feed.detach()
