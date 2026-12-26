extends TextureRect

const Layers := preload("res://system_override_draw_layers.gd")
const RESOLVE_SHADER := preload("res://system_override_display_resolve.gdshader")
const BACKDROP_SHADER := preload("res://system_override_display_backdrop.gdshader")
const HUD_BACKDROP_SHADER := preload("res://system_override_display_hud_backdrop.gdshader")
const GRID_COVERAGE_SHADER := preload("res://system_override_display_grid_coverage.gdshader")
const POINT_PANEL_SHADER := preload("res://system_override_display_panel_point.gdshader")
const Action := preload("res://system_override_action_layers.gd")
const Hud := preload("res://system_override_hud_layers.gd")
const Room := preload("res://system_override_room_layers.gd")
const DRAW_FEED := "HleigSystemOverrideDrawFeed"
const DISPLAY_SIZE := Vector2i(1280, 720)
const FRAME_HEADER_SIZE := 40
const HEADER_SIZE := 120
const QUAD_SIZE := 164
const MIX_QUAD_SIZE := 184
const SCANLINE_SIZE := 148
const ATLAS_NAMES := ["grid-1024.dds", "grid-256.rgba"]
const CAMERA_EPSILON := 0.00002
const CLIP_ROUNDING_BUDGET := 4.0 * 0.00000011920928955078125

var source_action_draws := 0
var source_action_core_draws := 0
var source_step := 0
var source_swap := 0
var source_revision := 0
var quad_count := 0
var source_room_visible := false
var source_room_capture_status := -1
var source_hud_capture_status := -1
var source_room_capture_counts := 0
var source_room_binding_rejected := false
var hud_binding_count := 0
var campaign_pending_reason := "waiting_for_draw_exchange"
var source_footer_segments := 0
var camera_error := INF
var _feed: Object
var _serial := 0
var _generation := 0
var _grid: SubViewport
var _mix: SubViewport
var _grid_resolve: Dictionary = {}
var _grid_texture_filter := CanvasItem.TEXTURE_FILTER_LINEAR
var _resolve_material: ShaderMaterial
var _action: RefCounted
var _scene_pixel_center := Vector2.ZERO
var _scene_msaa := Viewport.MSAA_DISABLED
var _grid_msaa := Viewport.MSAA_DISABLED
var _grid_coverage := false
var _point_panel_grid := false
var _display: SubViewport
var _textures := {}
var _parts := []
var _scanlines := {}
var _hud: RefCounted
var _room: RefCounted
var _layers: Array[Dictionary] = []
var _room_composited := false
var _polygons: Array[Polygon2D] = []
var _previous_grid := PackedByteArray()
var _previous_quad_size := 0
var _previous_quad_count := 0

static func create(folder: String, layout: Dictionary) -> Control:
	if folder.is_empty() or DisplayServer.get_name() == "headless":
		return null
	if not ClassDB.class_exists(DRAW_FEED):
		if FileAccess.file_exists("res://system_override_draw_feed.gdextension"):
			GDExtensionManager.load_extension("res://system_override_draw_feed.gdextension")
	if not ClassDB.class_exists(DRAW_FEED):
		return null
	var sample: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("display.json")))
	if not sample is Dictionary or not sample.get("layout") is Dictionary:
		return null
	var source_layout: Dictionary = sample.layout
	if source_layout.get("path") != layout.path or int(source_layout.get("rows", 0)) != layout.rows or \
			int(source_layout.get("even_width", 0)) != layout.even_width or \
			int(source_layout.get("tile_count", 0)) != layout.tile_count:
		return null
	if not sample.get("parts") is Array:
		return null
	var scanline_version := int(sample.get("live_scanline_version", 0))
	var live_scanline := scanline_version > 0
	if scanline_version not in [0, 1, 2]:
		return null
	if sample.parts.size() != 5 + scanline_version:
		return null
	var expected := ["foreground", "cabinet", "cabinet", "cabinet", "panel"]
	if live_scanline:
		expected.append("backdrop")
	if scanline_version >= 2:
		expected.append("hud_backdrop")
	for index in expected.size():
		var part: Variant = sample.parts[index]
		var tex_name: String = "panel.dds" if expected[index] in ["backdrop", "hud_backdrop"] else expected[index] + ".dds"
		if not part is Dictionary or part.get("kind") != expected[index] or part.get("texture") != tex_name:
			return null
	var textures := Layers.textures(folder)
	if textures.is_empty():
		return null
	if live_scanline:
		var backdrop := Layers.read_dds(folder.path_join("panel-backdrop.dds"))
		if backdrop == null:
			return null
		textures["panel-backdrop.dds"] = ImageTexture.create_from_image(backdrop)
		if not sample.parts[4].get("uv_original") is Array or sample.parts[4].uv_original.size() != sample.parts[4].xyz.size():
			return null
	var display := new()
	display._feed = ClassDB.instantiate(DRAW_FEED)
	display._textures = textures
	display._parts = sample.parts
	display._point_panel_grid = sample.get("panel_grid_sampler") == "point" and OS.has_feature("windows")
	var resolve: Variant = sample.get("grid_resolve")
	if resolve is Dictionary and resolve.get("input_size") == [1280.0, 720.0] and resolve.get("target_size") == [900.0, 720.0] and \
			resolve.get("pixel_center") == [0.5, 0.5] and is_equal_approx(float(resolve.get("alpha_gain", 0.0)), 0.8):
		display._grid_resolve = resolve
		if sample.get("grid_sampler") == "point":
			display._grid_texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			if resolve.get("msaa_2d") == 2.0:
				if RenderingServer.get_current_rendering_method() == "gl_compatibility":
					display._grid_coverage = true
				elif OS.has_feature("windows"):
					display._grid_msaa = Viewport.MSAA_2X
		display._action = Action.create(folder)
	if sample.get("scene_pixel_center") == [0.5, 0.5]:
		display._scene_pixel_center = Layers.point(sample.scene_pixel_center)
		if scanline_version == 2 and sample.get("scene_msaa") == 2.0 and OS.has_feature("windows"):
			display._scene_msaa = Viewport.MSAA_2X
	display._hud = Hud.create(folder, layout)
	display._room = Room.create(folder, layout, sample.get("present_gamma"))
	return display

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hide()
	_display = Layers.display_viewport(self, DISPLAY_SIZE)
	_display.own_world_3d = true
	_display.msaa_3d = _scene_msaa
	# Render dependent targets before the display in the same engine frame.
	_mix = Layers.display_viewport(_display, Vector2i(900, 720))
	_mix.disable_3d = true
	_grid = Layers.display_viewport(_mix, DISPLAY_SIZE)
	_grid.disable_3d = true
	if _grid_msaa != Viewport.MSAA_DISABLED:
		_grid.msaa_2d = _grid_msaa
	var blit := TextureRect.new()
	blit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	blit.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	blit.size = Vector2(_mix.size)
	blit.texture = _grid.get_texture()
	if not _grid_resolve.is_empty():
		_resolve_material = ShaderMaterial.new()
		_resolve_material.shader = RESOLVE_SHADER
		_resolve_material.set_shader_parameter("source_alpha_gain", float(_grid_resolve.alpha_gain))
		blit.material = _resolve_material
	_mix.add_child(blit)

	var camera := Camera3D.new()
	_display.add_child(camera)
	camera.current = true
	var live_scanline := _textures.has("panel-backdrop.dds")
	var layers := _parts.duplicate()
	var order: Array[int] = []
	for part: Dictionary in layers:
		order.append(int(part.draws[0]))
	if _hud != null:
		order.append_array(_hud.draw_order())
	order.sort()
	if live_scanline:
		layers.sort_custom(func(a: Dictionary, b: Dictionary): return int(a.draws[0]) < int(b.draws[0]))
	for part: Dictionary in layers:
		var mesh := MeshInstance3D.new()
		mesh.custom_aabb = AABB(Vector3(-128, -128, -128), Vector3(256, 256, 256))
		var mesh_part := part
		if live_scanline and part.kind == "panel":
			mesh_part = part.duplicate()
			mesh_part.uv = part.uv_original
		mesh.mesh = Layers.panel_mesh(mesh_part) if part.kind in ["panel", "backdrop", "hud_backdrop"] else Layers.mesh(mesh_part)
		var shader := Layers.SHADER
		if part.kind == "panel":
			shader = POINT_PANEL_SHADER if _point_panel_grid else Layers.PANEL_SHADER
		elif part.kind == "cabinet":
			shader = Layers.CABINET_SHADER
		elif part.kind == "backdrop":
			shader = BACKDROP_SHADER
		elif part.kind == "hud_backdrop":
			shader = HUD_BACKDROP_SHADER
		var material := Layers.material(shader, Projection(), _textures[part.texture],
			part.fragment_gain, _scene_pixel_center)
		if live_scanline:
			material.render_priority = order.find(int(part.draws[0]))
		if part.kind == "panel":
			material.set_shader_parameter("live_scanline", live_scanline)
			material.set_shader_parameter("original_grid", _mix.get_texture())
			material.set_shader_parameter("scanline_mix", part.scanline_mix)
		elif part.kind in ["backdrop", "hud_backdrop"]:
			material.set_shader_parameter("original_backdrop", _textures["panel-backdrop.dds"])
		elif part.kind == "cabinet":
			material.set_shader_parameter("original_opacity", part.opacity)
		mesh.material_override = material
		_display.add_child(mesh)
		var layer := {"world": Layers.projection(part.world), "material": material, "mesh": mesh, "kind": part.kind}
		_layers.append(layer)
		if live_scanline and part.kind in ["panel", "backdrop", "hud_backdrop"]:
			_scanlines[part.kind] = layer
	if _hud != null:
		_hud.attach(_display, order, _scene_pixel_center)
	if _room != null:
		_room.attach(self, _display, _scene_pixel_center)
	texture = _display.get_texture()
	for viewport: SubViewport in [_grid, _mix, _display]:
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED

func warm_up() -> void:
	# Build the offscreen pipelines before starting the original game clock.
	# The control is still hidden and no input or original swap is published.
	var started := Time.get_ticks_msec()
	var clip := Projection(Vector4(.02, 0, 0, 0), Vector4(0, .02, 0, 0),
		Vector4(0, 0, .01, 0), Vector4(0, 0, .5, 1))
	var code_blend := _room != null and RenderingServer.get_current_rendering_method() != "gl_compatibility"
	_room_composited = code_blend
	for layer: Dictionary in _layers:
		layer.material.set_shader_parameter("original_camera_clip", clip)
		layer.material.set_shader_parameter("original_code_blend", code_blend)
	if _hud != null:
		_hud.warm_up(true, clip, code_blend)
	if _room != null:
		_room.warm_up(true)
	var polygon := Polygon2D.new()
	polygon.polygon = PackedVector2Array([Vector2.ZERO, Vector2(16, 0), Vector2(16, 16), Vector2(0, 16)])
	polygon.uv = polygon.polygon
	polygon.texture = _textures[ATLAS_NAMES[0]]
	polygon.texture_filter = _grid_texture_filter
	var material := ShaderMaterial.new()
	material.shader = Layers.GRID_SHADER
	material.set_shader_parameter("atlas_bounds", Vector4(0, 1, 0, 1))
	polygon.material = material
	_grid.add_child(polygon)
	var coverage_polygon: Polygon2D
	if _grid_coverage:
		coverage_polygon = polygon.duplicate() as Polygon2D
		coverage_polygon.material = material.duplicate()
		_set_grid_coverage(coverage_polygon, polygon.polygon, polygon.uv,
			PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]))
		coverage_polygon.material.set_shader_parameter("atlas_bounds", Vector4(0, 1, 0, 1))
		_grid.add_child(coverage_polygon)
	for viewport: SubViewport in [_grid, _mix, _display]:
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var draw_calls := _display.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
	await RenderingServer.frame_post_draw
	polygon.queue_free()
	if coverage_polygon != null:
		coverage_polygon.queue_free()
	if _hud != null:
		_hud.warm_up(false, clip, code_blend)
	if _room != null:
		_room.warm_up(false)
	print("HLEIG_SYSTEM_OVERRIDE_WARMUP_COMPLETE elapsed_ms=%d draw_calls=%d" % [Time.get_ticks_msec() - started, draw_calls])

func poll(state: Dictionary, history: Dictionary = {}) -> bool:
	var original_camera: PackedFloat32Array = state.get("original_camera", PackedFloat32Array())
	if original_camera.size() != 32 or state.get("phase") not in [1, 2]:
		hide()
		return false
	if _generation != int(state.generation) or (history.is_empty() and int(state.step) - source_step > 6):
		hide()
	if _hud != null and _hud.has_opaque_layers and _feed.has_method("read_scene_frame"):
		var extended: Variant = _feed.read_scene_frame(_serial)
		if extended is PackedByteArray:
			return _submit_frame(state, original_camera, extended, history)
	if _feed.has_method("read_frame"):
		var packet: Variant = _feed.read_frame(_serial)
		if packet is PackedByteArray:
			return _submit_frame(state, original_camera, packet, history)
	var grid: PackedByteArray = _feed.read_grid(_serial)
	var hud_draws := PackedByteArray()
	var room_draws := PackedByteArray()
	var action_draws := PackedByteArray()
	if _hud != null and grid.size() >= HEADER_SIZE and _feed.has_method("read_hud"):
		hud_draws = _feed.read_hud(grid.decode_u64(16))
	if _room != null and grid.size() >= HEADER_SIZE and _feed.has_method("read_room"):
		room_draws = _feed.read_room(grid.decode_u64(16))
	if _action != null and grid.size() >= HEADER_SIZE and _feed.has_method("read_action"):
		action_draws = _feed.read_action(grid.decode_u64(16))
	return _submit(state, original_camera, grid, hud_draws, room_draws, action_draws)

func _submit_frame(state: Dictionary, camera: PackedFloat32Array, data: PackedByteArray, history: Dictionary) -> bool:
	if data.size() < FRAME_HEADER_SIZE or data.decode_u32(0) != 0x31464f53 or data.decode_u32(4) != data.size():
		return visible
	var grid_end := FRAME_HEADER_SIZE + data.decode_u32(8)
	var hud_end := grid_end + data.decode_u32(12)
	var room_end := hud_end + data.decode_u32(16)
	var action_end := room_end + data.decode_u32(20)
	if action_end != data.size() or grid_end - FRAME_HEADER_SIZE < HEADER_SIZE:
		return visible
	var revision := data.decode_u64(FRAME_HEADER_SIZE + 32)
	if not history.is_empty() and revision != int(state.revision):
		var event: Dictionary = history.get(revision, {})
		if event.is_empty() or event.generation != state.generation:
			campaign_pending_reason = "missing_state_for_draw_revision"
			return visible
		var source_camera: PackedFloat32Array = event.get("original_camera", PackedFloat32Array())
		if source_camera.size() != 32:
			return visible
		state = event
		camera = source_camera
	return _submit(state, camera, data.slice(FRAME_HEADER_SIZE, grid_end), data.slice(grid_end, hud_end),
		data.slice(hud_end, room_end), data.slice(room_end, action_end), data.decode_u32(24),
		data.decode_u32(28), data.decode_u32(32))

func _submit(state: Dictionary, original_camera: PackedFloat32Array, data: PackedByteArray,
		hud_draws := PackedByteArray(), room_draws := PackedByteArray(),
		action_draws := PackedByteArray(), room_capture_status := -1, hud_capture_status := -1,
		room_capture_counts := 0) -> bool:
	if data.size() < HEADER_SIZE or data.decode_u32(4) != data.size():
		return visible
	var magic := data.decode_u32(0)
	if magic not in [0x31474F53, 0x32474F53]:
		return visible
	var revision := data.decode_u64(32)
	var step := data.decode_u32(44)
	if revision > int(state.revision):
		return visible
	_serial = data.decode_u64(8)
	var generation := data.decode_u32(40)
	var count := data.decode_u32(48)
	# Camera matrices and the original board state come from the same event revision.
	if data.decode_u64(24) != int(state.session) or generation != int(state.generation) or \
			revision != int(state.revision) or step != int(state.step):
		return visible
	var quad_size := MIX_QUAD_SIZE if magic == 0x32474F53 else QUAD_SIZE
	var quad_end := HEADER_SIZE + count * quad_size
	var scanline_count := (data.size() - quad_end) / float(SCANLINE_SIZE)
	var has_scanline := scanline_count in [2.0, 3.0]
	if count < 1 or count > 1024 or data.decode_u32(52) != 3 or (data.size() != quad_end and not has_scanline):
		return visible
	var view := _camera_matrix(original_camera, 0)
	var projection := _camera_matrix(original_camera, 16)
	var model_camera := projection * view
	var clip: Projection = model_camera * _layers[0].world
	var error := _clip_error(clip, data, 56)
	if error >= CAMERA_EPSILON:
		campaign_pending_reason = "foreground_camera_mismatch:%s" % error
		return visible
	if not _scanlines.is_empty() and (not has_scanline or not _align_scanlines(model_camera, data, quad_end, int(scanline_count))):
		campaign_pending_reason = "scanline_camera_mismatch:%s" % scanline_count
		return visible
	var changed := PackedInt32Array()
	var comparable := mini(_previous_quad_count, count) if _previous_quad_size == quad_size else 0
	if comparable != count or _previous_quad_count != count or \
			data.slice(HEADER_SIZE, quad_end) != _previous_grid.slice(HEADER_SIZE, quad_end):
		for index in count:
			var at := HEADER_SIZE + index * quad_size
			var end := at + quad_size
			if index < comparable and data.slice(at, end) == _previous_grid.slice(at, end):
				continue
			if int(data.decode_u32(at + 160)) >= ATLAS_NAMES.size() or not _quad_valid(data, at):
				return visible
			changed.append(index)
	for index in changed:
		_update_quad(index, data, HEADER_SIZE + index * quad_size, quad_size)
	for index in range(count, _polygons.size()):
		_polygons[index].hide()
	_previous_grid = data
	_previous_quad_size = quad_size
	_previous_quad_count = count
	for layer: Dictionary in _layers:
		if not _scanlines.has(layer.kind):
			layer.material.set_shader_parameter("original_camera_clip", model_camera * layer.world)
	_generation = generation
	source_step = step
	source_revision = revision
	source_swap = data.decode_u64(16)
	camera_error = error
	quad_count = count
	if _action != null:
		_action.submit(action_draws, source_swap, int(state.session), source_revision, _mix, _resolve_material, _grid)
		source_action_draws = _action.count
		source_action_core_draws = _action.core_count
	source_room_capture_status = room_capture_status
	source_hud_capture_status = hud_capture_status
	source_room_capture_counts = room_capture_counts
	source_room_binding_rejected = false
	source_room_visible = false
	if _room != null:
		source_room_visible = _room.submit(room_draws, source_swap, int(state.session), source_revision)
		source_room_binding_rejected = not room_draws.is_empty() and not source_room_visible
		_room.enable_composition(source_room_visible)
		campaign_pending_reason = "room_material_binding_rejected" if source_room_binding_rejected else "frame_received"
		var blend_original_codevalues := source_room_visible and RenderingServer.get_current_rendering_method() != "gl_compatibility"
		if _room_composited != blend_original_codevalues:
			_room_composited = blend_original_codevalues
			for layer: Dictionary in _layers:
				layer.material.set_shader_parameter("original_code_blend", _room_composited)
			if _hud != null:
				_hud.set_code_blending(_room_composited)
		texture = _room.presentation.get_texture() if source_room_visible else _display.get_texture()
	if _hud != null:
		_hud.submit(hud_draws, source_swap, int(state.session), source_revision, source_room_visible, model_camera)
		hud_binding_count = _hud.binding_count
		source_footer_segments = _hud.visible_footer_segments()
	for viewport: SubViewport in [_grid, _mix, _display]:
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	show()
	return true

func readback() -> Image:
	return texture.get_image()

func _camera_matrix(values: PackedFloat32Array, offset: int) -> Projection:
	return Projection(_column(values, offset), _column(values, offset + 4),
		_column(values, offset + 8), _column(values, offset + 12))

func _column(values: PackedFloat32Array, offset: int) -> Vector4:
	return Vector4(values[offset], values[offset + 1], values[offset + 2], values[offset + 3])

func _clip_error(clip: Projection, data: PackedByteArray, start: int) -> float:
	var error := 0.0
	for column in 4:
		for row in 4:
			var value: float = clip[column][row]
			if not is_finite(value):
				return INF
			error = maxf(error, absf(value - data.decode_float(start + 16 * column + 4 * row)))
	return error

func _scanline_camera_agrees(clip: Projection, data: PackedByteArray, start: int) -> bool:
	for column in 4:
		for row in 4:
			var expected: float = clip[column][row]
			var observed := data.decode_float(start + 16 * column + 4 * row)
			var tolerance := maxf(CAMERA_EPSILON, absf(expected) * CLIP_ROUNDING_BUDGET)
			if not is_finite(expected) or not is_finite(observed) or absf(expected - observed) >= tolerance:
				return false
	return true

func _align_scanlines(camera: Projection, data: PackedByteArray, start: int, available: int) -> bool:
	var scan_types := ["panel", "backdrop", "hud_backdrop"]
	for index in 2:
		var layer: Dictionary = _scanlines[scan_types[index]]
		var at := start + index * SCANLINE_SIZE
		if not _scanline_camera_agrees(camera * layer.world, data, at):
			return false
	for index in _scanlines.size():
		var layer: Dictionary = _scanlines[scan_types[index]]
		layer.mesh.visible = index < available
		if index >= available:
			continue
		var at := start + index * SCANLINE_SIZE
		var material: ShaderMaterial = layer.material
		# Use the source draw transform, including its original float rounding.
		var clip := Projection(_vector(data, at), _vector(data, at + 16), _vector(data, at + 32), _vector(data, at + 48))
		material.set_shader_parameter("original_camera_clip", clip)
		material.set_shader_parameter("scan_u", _vector(data, at + 64))
		material.set_shader_parameter("scan_v", _vector(data, at + 80))
		if index > 0:
			material.set_shader_parameter("backdrop_u", _vector(data, at + 96))
			material.set_shader_parameter("backdrop_v", _vector(data, at + 112))
			material.set_shader_parameter("original_opacity", data.decode_float(at + 144))
		material.set_shader_parameter("flip_v", data.decode_float(at + 128))
		material.set_shader_parameter("fragment_gain", data.decode_float(at + 132))
		material.set_shader_parameter("brightness", data.decode_float(at + 136))
		material.set_shader_parameter("scanline_mix", data.decode_float(at + 140))
	return true

func _quad_valid(data: PackedByteArray, at: int) -> bool:
	var clip_w := _vector(data, at + 112)
	for vertex in 4:
		var xy := _vector(data, at + 16 * vertex)
		if absf(clip_w.dot(Vector4(xy.x, xy.y, 0.0, 1.0))) < 0.00001:
			return false
	return true

func _vector(data: PackedByteArray, at: int) -> Vector4:
	return Vector4(data.decode_float(at), data.decode_float(at + 4),
		data.decode_float(at + 8), data.decode_float(at + 12))

func _update_quad(index: int, data: PackedByteArray, at: int, quad_size: int) -> void:
	if index == _polygons.size():
		var polygon := Polygon2D.new()
		if not _grid_resolve.is_empty():
			polygon.position = Layers.point(_grid_resolve.pixel_center)
		polygon.texture_filter = _grid_texture_filter
		var material := ShaderMaterial.new()
		material.shader = Layers.GRID_SHADER
		polygon.material = material
		_grid.add_child(polygon)
		_polygons.append(polygon)
	var polygon := _polygons[index]
	var atlas_id := data.decode_u32(at + 160)
	var atlas: Texture2D = _textures[ATLAS_NAMES[atlas_id]]
	var bounds := _vector(data, at + 128)
	var region_size := Vector2(bounds.z - bounds.x, bounds.w - bounds.y) * atlas.get_size()
	# The small symbols occupy their own atlas rectangles. Bilinear sampling
	# keeps them legible after projection and the 900-wide grid resolve.
	var small_symbol := atlas_id == 0 and maxf(region_size.x, region_size.y) <= 40.0
	polygon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if small_symbol else _grid_texture_filter
	var points := PackedVector2Array()
	var texcoords := PackedVector2Array()
	var colors := PackedColorArray()
	var clip_x := _vector(data, at + 64)
	var clip_y := _vector(data, at + 80)
	var clip_w := _vector(data, at + 112)
	for vertex: int in Layers.QUAD_ORDER:
		var xyuv := _vector(data, at + 16 * vertex)
		var point := Vector4(xyuv.x, xyuv.y, 0.0, 1.0)
		var ndc := Vector2(clip_x.dot(point), clip_y.dot(point)) / clip_w.dot(point)
		points.append((ndc * Vector2(1, -1) + Vector2.ONE) * (Vector2(DISPLAY_SIZE) * 0.5))
		texcoords.append(Vector2(xyuv.z, xyuv.w) * atlas.get_size())
		var argb := data.decode_u32(at + 144 + 4 * vertex)
		colors.append(Color8((argb >> 16) & 255, (argb >> 8) & 255, argb & 255, argb >> 24))
	if not _grid_coverage or not _set_grid_coverage(polygon, points, texcoords, colors):
		if polygon.material.shader != Layers.GRID_SHADER:
			polygon.material.shader = Layers.GRID_SHADER
		polygon.polygon = points
		polygon.uv = texcoords
	polygon.vertex_colors = colors
	polygon.texture = atlas
	polygon.material.set_shader_parameter("atlas_bounds", bounds)
	var mix_weight := data.decode_float(at + 164) if quad_size == MIX_QUAD_SIZE else 0.0
	polygon.material.set_shader_parameter("color_mix", mix_weight)
	if mix_weight != 0.0:
		polygon.material.set_shader_parameter("mix_luminance", _vector(data, at + 168))
	polygon.show()

func _set_grid_coverage(polygon: Polygon2D, points: PackedVector2Array, uv: PackedVector2Array,
		colors: PackedColorArray) -> bool:
	if colors[0] != colors[1] or colors[0] != colors[2] or colors[0] != colors[3]:
		return false
	var x := points[1] - points[0]
	var y := points[3] - points[0]
	var u := uv[1] - uv[0]
	var v := uv[3] - uv[0]
	var area := x.cross(y)
	if absf(area) < 0.1 or points[2].distance_squared_to(points[0] + x + y) > 0.0001 or \
			uv[2].distance_squared_to(uv[0] + u + v) > 0.0001:
		return false
	var edges := Projection()
	for i in 4:
		var tangent := (points[(i + 1) % 4] - points[i]).normalized()
		var normal := Vector2(-tangent.y, tangent.x) * signf(area)
		edges[i] = Vector4(normal.x, normal.y, -normal.dot(points[i]), 0.0)
	var expand_x := 0.8 * y.length() / absf(area)
	var expand_y := 0.8 * x.length() / absf(area)
	var dx := x * expand_x
	var dy := y * expand_y
	var du := u * expand_x
	var dv := v * expand_y
	if polygon.material.shader != GRID_COVERAGE_SHADER:
		polygon.material.shader = GRID_COVERAGE_SHADER
	polygon.material.set_shader_parameter("quad_edges", edges)
	polygon.polygon = PackedVector2Array([points[0] - dx - dy, points[1] + dx - dy,
		points[2] + dx + dy, points[3] - dx + dy])
	polygon.uv = PackedVector2Array([uv[0] - du - dv, uv[1] + du - dv,
		uv[2] + du + dv, uv[3] - du + dv])
	return true

func grid_coverage_draw_count() -> int:
	var count := 0
	if _grid_coverage:
		for polygon in _polygons:
			count += int(polygon.visible and polygon.material.shader == GRID_COVERAGE_SHADER)
	return count
