extends SubViewport

const Board := preload("res://act13_board_backing.gd")
const Cabinet := preload("res://act13_cabinet_calibration.gd")
const Components := preload("res://hardware_crack_components.gd")
const Geometry := preload("res://act13_captured_geometry.gd")
const Feed := preload("res://act13_state_feed.gd")
const Shafts := preload("res://act13_board_shafts.gd")
const LightField := preload("res://act13_board_light_field.gd")
const Bloom := preload("res://act13_live_bloom.gd")
const Rays := preload("res://act13_world_rays.gd")
const Packet := preload("res://mp1_hmd_packet.gd")
const RoomLayers := preload("res://system_override_room_layers.gd")
const HudTools := preload("res://act13_hud_tools.gd")
const Cursor := preload("res://hardware_crack_cursor.gd")
const Mirrors := preload("res://act13_mirrors.gd")
const FixedFixtures := preload("res://hardware_crack_fixture_layer.gd")
const BOARD_GRID := Vector2i(12, 10)
const HUD_WORDS := 13
const HUD_BOARD_ROOT := "res://hardware_crack_campaign/Hack_1_5"
const ROOM_FEED_EXTENSION := "res://system_override_draw_feed.gdextension"
const ROOM_FEED_CLASS := &"HleigSystemOverrideDrawFeed"
const FIXED_FEED_EXTENSION := "res://mp1_fixed_reflector_feed.gdextension"
const FIXED_FEED_CLASS := &"HleigMp1FixedReflectorFeed"
const ROOM_COMPOSITION := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D backdrop : repeat_disable, filter_linear;
uniform sampler2D tool_hud : repeat_disable, filter_linear;
uniform sampler2D glow0 : repeat_disable, filter_linear;
uniform sampler2D glow1 : repeat_disable, filter_linear;
uniform sampler2D glow2 : repeat_disable, filter_linear;
uniform vec4 board_clear : source_color;
uniform vec4 tool_hud_crop;
uniform bool backdrop_ready = false;
uniform bool tool_hud_ready = false;
uniform bool beam_glow_ready = false;
uniform float flat_mid_glow_gain = 1.0;

vec3 read_glow(sampler2D image, vec2 coordinate) {
	return texture(image, coordinate + 0.5 / vec2(textureSize(image, 0))).rgb;
}

void fragment() {
	vec4 board = texture(TEXTURE, UV);
	vec3 behind = board_clear.rgb;
	// Preserve the opaque viewport's PCB base under the board's translucent draws.
	if (backdrop_ready && board.a == 0.0) {
		behind = texture(backdrop, UV).rgb;
	}
	vec3 composed = board.rgb + behind * (1.0 - board.a);
	if (beam_glow_ready) {
		composed += read_glow(glow2, UV) + read_glow(glow1, UV) * flat_mid_glow_gain + read_glow(glow0, UV);
	}
	if (tool_hud_ready) {
		vec2 hud_uv = (UV - tool_hud_crop.xy) / tool_hud_crop.zw;
		if (all(greaterThanEqual(hud_uv, vec2(0.0))) && all(lessThan(hud_uv, vec2(1.0)))) {
			vec4 tools = texture(tool_hud, hud_uv);
			composed = tools.rgb + composed * (1.0 - tools.a);
		}
	}
	COLOR = vec4(composed, 1.0);
}
"""
const SHAFT_RADIUS := 0.1025622

var last_swap := 0
var _components := Components.new()
var _mirrors: Mirrors
var _fixed_reflectors: FixedFixtures
var _room_receivers: FixedFixtures
var _cabinet_rails: Array[MeshInstance3D] = []
var _cabinet_rail_frame_drawn := false
var _reported_rail_counts := Vector2i(-1, -1)
var _fixed_pose_feed: RefCounted
var _shafts := Shafts.new()
var _light_field: LightField
var _bloom_calibration: Dictionary
var _bloom: Bloom
var _bloom_rays: Rays
var _bloom_colors: Array[Color] = []
var _latest_paths: Array = []
var _latest_bloom_sources: Variant
var _native_bloom_active := false
var _logged_bloom_counts := Vector2i(-1, -1)
var _reference: Projection
var _room: RefCounted
var _room_feed: RefCounted
var _room_swap := 0
var _room_composition: ShaderMaterial
var _room_pending_logged := false
var _room_rejection_logged := false
var _tools: HudTools
var _cursor: Cursor
var _board_camera: Projection
var _focus_camera: Projection
var _focus_cell := Vector2i(-1, -1)
var _focus_seat := 0
var _room_state_source: Callable
var _room_seat := 0
var _state_frame := -1
var _state_ready := false
var _configured := false


func configure(backing: String, shared: String) -> bool:
	if _configured:
		return false
	var export := _json(backing.path_join("board-export-proof.json"))
	var reflection := _json(shared.path_join("component-reflection.json"))
	if (export.get("path") != "HardwareCrack/mp_test1.crack"
			or export.get("grid") != [12.0, 10.0] or not reflection.has("reflection_fetch")):
		return false
	var source_camera := str(export.get("camera", "")).hex_decode()
	if source_camera.size() != 128:
		return false
	_reference = Feed.camera_clip(source_camera)
	var cube := Geometry.load_reflection(shared, "component-reflection",
		reflection.get("board_capture_sha256", ""), reflection.reflection_fetch)
	if cube == null:
		return false
	size = Geometry.SIZE
	own_world_3d = true
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	add_child(camera)
	camera.current = true
	var board := {
		"viewport": self,
		"capture_sha256": export.get("capture_sha256", ""),
	}
	var component_directory := backing.path_join("components")
	if not FileAccess.file_exists(component_directory.path_join("component-draws.json")):
		component_directory = shared.path_join("components")
	if (not Board.attach(backing, board)
			or not _components.configure(component_directory, self, cube, reflection.reflection_fetch)):
		return false
	_cabinet_rails = Cabinet.attach_mp1_board_rail(shared.path_join("cabinet"), self, _reference)
	var mirrors := Mirrors.new()
	if mirrors.configure(shared.path_join("mirror"), self, null, {}, {
			"origin": Cursor.DENSE_ORIGIN, "pitch": Cursor.DENSE_PITCH,
			"grid": BOARD_GRID, "camera": _reference}):
		_mirrors = mirrors
	else:
		push_warning("MP1 reflector presentation resources are unavailable")
	var fixtures_path := backing.path_join("fixtures")
	if FileAccess.file_exists(fixtures_path.path_join("fixtures.json")):
		var fixtures := FixedFixtures.new()
		if fixtures.configure(fixtures_path, str(export.path), BOARD_GRID, _reference, self, shared, true):
			_fixed_reflectors = fixtures
			if not ClassDB.class_exists(FIXED_FEED_CLASS) and FileAccess.file_exists(FIXED_FEED_EXTENSION):
				GDExtensionManager.load_extension(FIXED_FEED_EXTENSION)
			if ClassDB.class_exists(FIXED_FEED_CLASS):
				_fixed_pose_feed = ClassDB.instantiate(FIXED_FEED_CLASS)
		else:
			push_warning("MP1 fixed reflector presentation resources are invalid")
	var receiver_path := backing.path_join("receivers")
	if FileAccess.file_exists(receiver_path.path_join("fixtures.json")):
		var receivers := FixedFixtures.new()
		if receivers.configure(receiver_path, str(export.path), BOARD_GRID, _reference, self, shared, false, true):
			_room_receivers = receivers
		else:
			push_warning("MP1 receiver presentation resources are invalid")
	_shafts.configure(SHAFT_RADIUS, [], Packet.MAX_PATHS)
	add_child(_shafts)
	_light_field = LightField.new()
	_light_field.configure(SHAFT_RADIUS, board.get("light_pcb", {}), [], Packet.MAX_PATHS)
	add_child(_light_field)
	_bloom_calibration = _json(shared.path_join("bloom-manifest.json"))
	_cursor = Cursor.new()
	_cursor.load_atlas(shared.path_join("board-focus.dds"))
	_cursor.load_atlas(backing.path_join("focus/board-focus-green.dds"), 1)
	_cursor.load_atlas(backing.path_join("focus/board-focus-red.dds"), 2)
	_cursor.hide()
	add_child(_cursor)
	var hud := HudTools.new()
	var hud_board := _json(HUD_BOARD_ROOT.path_join("board-export-proof.json"))
	if hud.configure(HUD_BOARD_ROOT.path_join("hud"), hud_board.get("capture_sha256", ""),
			null, null, Rect2i(), 0, false, true):
		_tools = hud
		# This viewport is a separate pass and must render before the preview.
		add_child(hud.viewport)
	_room = RoomLayers.create_campaign_plate(self)
	transparent_bg = _room != null or _tools != null
	if _room != null:
		if not ClassDB.class_exists(ROOM_FEED_CLASS) and FileAccess.file_exists(ROOM_FEED_EXTENSION):
			var extension_status := GDExtensionManager.load_extension(ROOM_FEED_EXTENSION)
			print("HLEIG_MP1_BACKDROP_EXTENSION status=%d" % extension_status)
		if ClassDB.class_exists(ROOM_FEED_CLASS):
			_room_feed = ClassDB.instantiate(ROOM_FEED_CLASS)
	print("HLEIG_MP1_BACKDROP_INIT catalog=%s feed=%s" % [_room != null, _room_feed != null])
	_configured = true
	return true


func configure_preview(preview: TextureRect) -> void:
	preview.texture = get_texture()
	if _room_composition != null:
		preview.material = _room_composition
		return
	if _room == null and _tools == null and _bloom_calibration.is_empty():
		return
	var shader := Shader.new()
	shader.code = ROOM_COMPOSITION
	_room_composition = ShaderMaterial.new()
	_room_composition.shader = shader
	if _room != null:
		_room_composition.set_shader_parameter("backdrop", _room.plate_texture())
	if _tools != null:
		var crop := _tools.region
		_room_composition.set_shader_parameter("tool_hud", _tools.viewport.get_texture())
		_room_composition.set_shader_parameter("tool_hud_crop", Vector4(
			float(crop.position.x) / size.x, float(crop.position.y) / size.y,
			float(crop.size.x) / size.x, float(crop.size.y) / size.y))
	_room_composition.set_shader_parameter("board_clear", RenderingServer.get_default_clear_color())
	_room_composition.set_shader_parameter("backdrop_ready", _room_swap > 0)
	_room_composition.set_shader_parameter("tool_hud_ready", _tools != null and _state_ready)
	if float(_bloom_calibration.get("core_radius", 0.0)) > 0.0:
		var bloom := Bloom.new()
		if bloom.configure(_bloom_calibration, self, null, true, _room_composition):
			_bloom = bloom
			_bloom_rays = Rays.new()
			_bloom_rays.viewport_pixels = Vector2(size)
			_bloom_rays.core_radius = bloom.core_radius
			_bloom_rays.hide()
			add_child(_bloom_rays)
			_room_composition.set_shader_parameter("beam_glow_ready", true)
			if last_swap > 0:
				_present_room_glow(_latest_paths)
			print("HLEIG_MP1_BEAM_GLOW_READY radius=%f" % bloom.core_radius)
	preview.material = _room_composition

func bind_room_state(seat: int, source: Callable) -> void:
	_room_seat = seat
	_room_state_source = source


func pull(feed: Feed) -> bool:
	var board_changed := present_packet(feed.mp1_hmd(last_swap))
	if last_swap == 0:
		return false
	if _room_feed != null:
		var raw: PackedByteArray = _room_feed.read_campaign_room(_room_swap)
		if raw.is_empty() and _room_swap == 0 and not _room_pending_logged:
			_room_pending_logged = true
			print("HLEIG_MP1_BACKDROP_WAIT board_swap=%d" % last_swap)
		elif not raw.is_empty():
			present_room_packet(raw)
	if _room_state_source.is_valid():
		var raw_state: Variant = _room_state_source.call()
		if raw_state is PackedInt32Array and raw_state.size() in [HUD_WORDS, HUD_WORDS + BOARD_GRID.x * BOARD_GRID.y]:
			var state := {"frame": raw_state[0], "local_seat": raw_state[1], "active_seat": raw_state[2],
				"tool_counts": [Array(raw_state.slice(3, 6)), Array(raw_state.slice(6, 9))],
				"cursors": [Vector2i(raw_state[9], raw_state[10]), Vector2i(raw_state[11], raw_state[12])]}
			if raw_state.size() != HUD_WORDS:
				state["mirror_angles"] = raw_state.slice(HUD_WORDS)
			present_room_state(state)
	else:
		present_room_state(feed.mp1_room_state())
	if _fixed_reflectors != null:
		var prev := _fixed_reflectors.live_swap
		var raw_pose: PackedByteArray = (_fixed_pose_feed.read_pose(prev) if _fixed_pose_feed != null
			else feed.mp1_fixed_reflector_pose(prev))
		if _fixed_reflectors.present_fixed_pose(raw_pose):
			if prev == 0:
				print("HLEIG_MP1_FIXED_REFLECTORS_READY swap=%d" % _fixed_reflectors.live_swap)
			render_target_update_mode = SubViewport.UPDATE_ONCE
	if not board_changed:
		_update_room_glow(false)
	# The host counts returned swaps as new board frames. Independent HUD and
	# backdrop updates must not increment that sample count.
	return board_changed

func present_room_state(state: Dictionary) -> void:
	var frame := int(state.get("frame", -1))
	var active := int(state.get("active_seat", 0))
	var cursors: Array = state.get("cursors", [])
	if (last_swap == 0 or frame < 0 or frame < _state_frame or _room_seat not in [1, 2]
			or int(state.get("local_seat", 0)) != _room_seat or active not in [1, 2] or cursors.size() != 2):
		return
	if not cursors[active - 1] is Vector2i:
		return
	var angles: Variant = state.get("mirror_angles")
	if (frame > _state_frame and _mirrors != null and angles is PackedInt32Array
			and _mirrors.update_room_angles(angles)):
		render_target_update_mode = SubViewport.UPDATE_ONCE
	_state_frame = frame
	var cell: Vector2i = cursors[active - 1]
	_update_focus(cell, active)
	if _tools != null and _tools.update_room(state.get("tool_counts", []), active):
		if _tools.viewport.render_target_update_mode == SubViewport.UPDATE_ONCE:
			render_target_update_mode = SubViewport.UPDATE_ONCE
		if not _state_ready:
			_state_ready = true
			if _room_composition != null:
				_room_composition.set_shader_parameter("tool_hud_ready", true)
			print("HLEIG_MP1_TOOL_HUD_READY seat=%d frame=%d" % [_room_seat, frame])


func _update_focus(cell: Vector2i, seat: int) -> void:
	if _focus_cell == cell and _focus_seat == seat and _focus_camera == _board_camera:
		return
	_focus_cell = cell
	_focus_seat = seat
	_focus_camera = _board_camera
	_cursor.present(cell, Vector2i(12, 10), _board_camera, Vector2(size), Vector2i(seat, 0))
	_cursor.visible = Rect2i(0, 0, 12, 10).has_point(cell)
	render_target_update_mode = SubViewport.UPDATE_ONCE


func _present_room_glow(paths: Array) -> void:
	if _bloom == null:
		return
	var native := _latest_bloom_sources is Array
	if native != _native_bloom_active:
		_native_bloom_active = native
		_room_composition.set_shader_parameter("flat_mid_glow_gain", 1.0 if native else Bloom.MID_GLOW_GAIN)
	var world: Array = []
	var colors: Array[Color] = []
	var counts := Vector2i(paths.size(), _latest_bloom_sources.size() if native else -1)
	if counts != _logged_bloom_counts:
		_logged_bloom_counts = counts
		print("HLEIG_MP1_BEAM_INPUT shafts=%d emissive=%d" % [counts.x, counts.y])
	if native:
		for source: Dictionary in _latest_bloom_sources:
			world.append([source.world])
			colors.append(source.color)
	else:
		for path: Dictionary in _legacy_shaft_paths(paths):
			world.append([path.world])
			var rgb: Array = path.rgb
			colors.append(Color8(int(rgb[0]), int(rgb[1]), int(rgb[2])))
	if _bloom_rays.project_room_world(world, _board_camera):
		_bloom_colors.assign(colors)
	else:
		_bloom_rays.clear_rays()
		_bloom_colors.clear()
	_update_room_glow(true)


func _update_room_glow(board_changed: bool) -> void:
	if _bloom != null:
		_bloom.update(_bloom_rays.projected, board_changed, Vector2.ZERO, _bloom_rays.core_polygons, _bloom_colors)


func present_room_packet(raw: PackedByteArray) -> bool:
	if _room == null or raw.size() < 24:
		return false
	var swap := raw.decode_u64(16)
	if swap <= _room_swap:
		return false
	if not _room.submit(raw, swap, 0, 0):
		if not _room_rejection_logged:
			_room_rejection_logged = true
			print("HLEIG_MP1_BACKDROP_REJECTED swap=%d bytes=%d" % [swap, raw.size()])
		return false
	if _room_swap == 0:
		if _room_composition != null:
			_room_composition.set_shader_parameter("backdrop_ready", true)
		print("HLEIG_MP1_BACKDROP_READY swap=%d" % swap)
	_room_swap = swap
	return true


func _mark_cabinet_rail_frame_drawn() -> void:
	_cabinet_rail_frame_drawn = true


func _legacy_shaft_paths(paths: Array) -> Array:
	if not _cabinet_rail_frame_drawn or _cabinet_rails.size() != 2:
		return paths
	for rail: MeshInstance3D in _cabinet_rails:
		if not is_instance_valid(rail) or not rail.is_visible_in_tree():
			return paths
	var strokes: Array = []
	for path: Dictionary in paths:
		if not path.get("is_fixed_rail", false):
			strokes.append(path)
	return strokes


func present_packet(raw: PackedByteArray) -> bool:
	if not _configured or raw.is_empty():
		return false
	var packet := Packet.decode(raw)
	if (packet.is_empty() or int(packet.swap) <= last_swap or
			not _components.apply_live(packet.components, _reference, true)):
		return false
	var shaft_paths := _legacy_shaft_paths(packet.paths)
	var legs: Array = []
	for path: Dictionary in shaft_paths:
		legs.append(path.world)
	var rail_counts := Vector2i(packet.paths.size(), shaft_paths.size())
	if rail_counts != _reported_rail_counts:
		_reported_rail_counts = rail_counts
		print("HLEIG_MP1_RAIL_ROUTE raw=%d cylinders=%d" % [rail_counts.x, rail_counts.y])
	_shafts.update([legs, []], packet.camera)
	if _shafts.multimesh.visible_instance_count != legs.size():
		return false
	for index in legs.size():
		var rgb: Array = shaft_paths[index].rgb
		_shafts.multimesh.set_instance_color(index, Color8(int(rgb[0]), int(rgb[1]), int(rgb[2])))
	_light_field.update_room_paths(packet.paths, packet.camera)
	_board_camera = packet.camera
	_latest_paths = packet.paths
	_latest_bloom_sources = packet.get("bloom_sources")
	if _focus_seat != 0:
		_update_focus(_focus_cell, _focus_seat)
	_present_room_glow(_latest_paths)
	RenderingServer.global_shader_parameter_set("act13_camera_delta", packet.camera * _reference.inverse())
	if last_swap == 0:
		for rail: MeshInstance3D in _cabinet_rails:
			rail.show()
		if _room_receivers != null:
			_room_receivers.show_steady_room_receivers()
		if _cabinet_rails.size() == 2:
			RenderingServer.frame_post_draw.connect(_mark_cabinet_rail_frame_drawn, CONNECT_ONE_SHOT)
			print("HLEIG_MP1_NATIVE_CABINET_RAIL_READY swap=%d draws=%d" % [packet.swap, _cabinet_rails.size()])
	last_swap = int(packet.swap)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	return true


static func _json(path: String) -> Dictionary:
	var decoded = JSON.parse_string(FileAccess.get_file_as_string(path))
	return decoded if decoded is Dictionary else {}
