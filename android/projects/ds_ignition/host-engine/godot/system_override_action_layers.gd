extends RefCounted

const Layers := preload("res://system_override_draw_layers.gd")
const WARP := preload("res://system_override_display_action_warp.gdshader")
const GLOW := preload("res://system_override_display_action_glow.gdshader")
const CORE := preload("res://system_override_display_action_core.gdshader")
const FILTER := preload("res://system_override_display_action_filter.gdshader")
const PULSE := preload("res://system_override_display_cursor_pulse.gdshader")
const NEUTRAL := preload("res://system_override_display_action_neutral.gdshader")
const HEADER_SIZE := 40
const DRAW_SIZE := 2320
const VERTEX_OFFSET := 256
const INDEX_OFFSET := VERTEX_OFFSET + 61 * 24
const SIZE := Vector2i(640, 360)
const GRID_SIZE := Vector2i(1280, 720)
const ROLE_GLOW := 1
const ROLE_WARP := 2
const ROLE_CORE := 3
const ROLE_PULSE := 4
const PULSE_DIGEST := "3707cfeb382ed8f353f0cd6a709d5528d58e5992118a43abc6819a0b0c50e00f"
const MAP_DIGEST := "8ac1b5367a6a288dd75391f0ab01c217aac8afed3541a56634cca67cd2fe7da9"

var _atlas: ImageTexture
var _views: Array[SubViewport] = []
var _draws: Array[MeshInstance2D] = []
var _core_draws: Array[MeshInstance2D] = []
var _pulse_draws: Array[MeshInstance2D] = []
var _pulse_atlas: ImageTexture
var pulse_count := 0
var count := 0
var core_count := 0

static func create(folder: String) -> RefCounted:
	var path := folder.path_join("action-warp.dds")
	if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != MAP_DIGEST:
		return null
	var atlas := Layers.read_dds(path)
	if atlas == null:
		return null
	var action := new()
	action._atlas = ImageTexture.create_from_image(atlas)
	for directory: String in [folder, folder.get_base_dir()]:
		var pulse := directory.path_join("cursor-pulse.dds")
		if FileAccess.get_sha256(pulse) == PULSE_DIGEST:
			var image := Layers.read_dds(pulse)
			if image != null:
				action._pulse_atlas = ImageTexture.create_from_image(image)
				break
	return action

func _attach(parent: SubViewport, resolve: ShaderMaterial) -> void:
	var warp := _target(parent, SIZE)
	var low := _target(parent, SIZE / 4)
	var mid := _target(low, SIZE / 2)
	var glow := _target(mid, SIZE)
	var neutral := ColorRect.new()
	neutral.size = Vector2(SIZE)
	neutral.material = _material(NEUTRAL)
	warp.add_child(neutral)
	for i in range(3):
		var part := MeshInstance2D.new()
		part.material = _material(WARP if i == 2 else GLOW)
		part.hide()
		(warp if i == 2 else glow).add_child(part)
		_draws.append(part)
	_draws[2].material.set_shader_parameter("field_atlas", _atlas)
	_filter(glow, mid)
	_filter(mid, low)
	resolve.set_shader_parameter("action_warp", warp.get_texture())
	resolve.set_shader_parameter("action_glow_1", glow.get_texture())
	resolve.set_shader_parameter("action_glow_2", mid.get_texture())
	resolve.set_shader_parameter("action_glow_3", low.get_texture())
	_views.assign([warp, glow, mid, low])

func submit(data: PackedByteArray, swap: int, session: int, revision: int,
		parent: SubViewport, resolve: ShaderMaterial, grid: SubViewport = null) -> void:
	count = 0
	core_count = 0
	pulse_count = 0
	resolve.set_shader_parameter("action_enabled", false)
	for part in _draws:
		part.hide()
	for part in _core_draws:
		part.hide()
	for part in _pulse_draws:
		part.hide()
	if data.size() < HEADER_SIZE or data.decode_u32(4) != data.size() or \
			data.decode_u64(16) != swap or data.decode_u64(24) != session or data.decode_u64(32) != revision:
		return
	var magic := data.decode_u32(0)
	if magic not in [0x31414F53, 0x32414F53]:
		return
	var expected_cores := 2 if magic == 0x32414F53 else 0
	var samples := data.decode_u32(8)
	var expected_pulses := data.decode_u32(12)
	var reduced_samples := samples - expected_pulses - expected_cores
	if samples < 1 or expected_pulses > 4 or reduced_samples < 0 or reduced_samples > 3 or \
			data.size() != HEADER_SIZE + samples * DRAW_SIZE:
		return
	if reduced_samples > 0 and _views.is_empty():
		_attach(parent, resolve)
	if expected_cores > 0:
		if grid == null or grid.size != GRID_SIZE:
			return
		if _core_draws.is_empty():
			for i in range(expected_cores):
				var core := MeshInstance2D.new()
				core.material = _material(CORE)
				core.z_index = 1
				core.hide()
				grid.add_child(core)
				_core_draws.append(core)
	if expected_pulses > 0:
		if grid == null or grid.size != GRID_SIZE:
			return
		if _pulse_atlas != null:
			while _pulse_draws.size() < expected_pulses:
				var pulse := MeshInstance2D.new()
				var material := _material(PULSE)
				material.set_shader_parameter("pulse_atlas", _pulse_atlas)
				pulse.material = material
				pulse.z_index = 1
				pulse.hide()
				grid.add_child(pulse)
				_pulse_draws.append(pulse)
	var glow_count := 0
	var warp_seen := false
	var next_core := 0
	var next_pulse := 0
	var accepted: Array[MeshInstance2D] = []
	for index in range(samples):
		var at := HEADER_SIZE + index * DRAW_SIZE
		var role := data.decode_u32(at)
		var part: MeshInstance2D
		match role:
			ROLE_PULSE:
				if next_pulse >= expected_pulses:
					return
				next_pulse += 1
				if _pulse_atlas == null:
					continue
				part = _pulse_draws[next_pulse - 1]
			ROLE_CORE:
				if next_core >= expected_cores:
					return
				part = _core_draws[next_core]
				next_core += 1
			ROLE_GLOW:
				if glow_count == 2 or reduced_samples == 0:
					return
				part = _draws[glow_count]
				glow_count += 1
			ROLE_WARP:
				if warp_seen or reduced_samples == 0:
					return
				part = _draws[2]
				warp_seen = true
			_:
				return
		if not _submit_draw(part, data, at, role):
			return
		accepted.append(part)
	if next_core != expected_cores or next_pulse != expected_pulses:
		return
	for part in accepted:
		part.show()
	core_count = next_core
	pulse_count = next_pulse if _pulse_atlas != null else 0
	count = reduced_samples
	if count > 0:
		for viewport in _views:
			viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		resolve.set_shader_parameter("action_enabled", true)

func _submit_draw(part: MeshInstance2D, data: PackedByteArray, at: int, role: int) -> bool:
	var count_vertices := data.decode_u32(at + 4)
	var count_indices := data.decode_u32(at + 8)
	var is_warp := role == ROLE_WARP
	var is_core := role == ROLE_CORE
	var is_pulse := role == ROLE_PULSE
	if count_vertices < 3 or count_vertices > 61:
		return false
	if is_pulse:
		if Vector2i(count_vertices, count_indices) not in [Vector2i(6, 12), Vector2i(42, 120)]:
			return false
	elif count_indices != (300 if is_warp else 60):
		return false
	if is_core and count_vertices not in [21, 40]:
		return false
	var clip := _matrix(data, at + 16)
	var world := _matrix(data, at + 80)
	var c := at + 144
	var p0 := _vector(data, c)
	var p1 := _vector(data, c + 16)
	var p2 := _vector(data, c + 32)
	var p3 := _vector(data, c + 48)
	var vertex_xy := PackedVector2Array()
	var uv := PackedVector2Array()
	var weights := PackedColorArray()
	var position := PackedFloat32Array()
	var indices := PackedInt32Array()
	var stride := 24 if is_warp or is_pulse else 20
	var viewport_center := Vector2(GRID_SIZE if is_core or is_pulse else SIZE) * 0.5
	for i in range(count_vertices):
		var start := at + VERTEX_OFFSET + i * stride
		var v := Vector4(data.decode_float(start), data.decode_float(start + 4), data.decode_float(start + 8), 1)
		var projected := clip * v
		if not projected.is_finite() or absf(projected.w - 1.0) > 0.0001:
			return false
		var xy := Vector2(projected.x, -projected.y) * viewport_center + viewport_center
		vertex_xy.append(xy + Vector2(0.5, 0.5) if is_core or is_pulse else xy)
		var argb := data.decode_u32(start + 16)
		var tint := Color(float((argb >> 16) & 255), float((argb >> 8) & 255), float(argb & 255), float(argb >> 24)) / 255.0
		if is_core:
			position.append(projected.z)
		elif is_pulse:
			var texel := Vector3(data.decode_half(start + 22), data.decode_half(start + 20), 1)
			uv.append(Vector2(Vector3(p0.x, p0.y, p0.z).dot(texel), p2.x - Vector3(p1.x, p1.y, p1.z).dot(texel)))
		elif is_warp:
			var point := world * v
			uv.append(Vector2(data.decode_half(start + 22), p0.x - data.decode_half(start + 20)))
			position.append_array(PackedFloat32Array([point.x, point.y, point.z, projected.z]))
		else:
			var point := world * v
			tint.a *= p1.x - clampf((point - p0).length() * p1.z + p1.y, 0.0, 1.0)
		weights.append(tint)
	for i in range(count_indices):
		var v := data.decode_u16(at + INDEX_OFFSET + i * 2)
		if v >= count_vertices:
			return false
		indices.append(v)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertex_xy
	arrays[Mesh.ARRAY_COLOR] = weights
	arrays[Mesh.ARRAY_INDEX] = indices
	var format := Mesh.ARRAY_FLAG_USE_2D_VERTICES
	var material := part.material as ShaderMaterial
	if is_core:
		arrays[Mesh.ARRAY_CUSTOM0] = position
		format |= Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		material.set_shader_parameter("core_color", p0)
		material.set_shader_parameter("core_strength", p1.x)
		material.set_shader_parameter("alpha_reference", data.decode_float(at + 12))
	elif is_pulse:
		arrays[Mesh.ARRAY_TEX_UV] = uv
		material.set_shader_parameter("source_gain", p2.y)
		material.set_shader_parameter("alpha_reference", data.decode_float(at + 12))
	elif is_warp:
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_CUSTOM0] = position
		format |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		var p4 := _vector(data, c + 64)
		var p5 := _vector(data, c + 80)
		var p6 := _vector(data, c + 96)
		material.set_shader_parameter("field_base", Vector2(p4.x, p4.y))
		material.set_shader_parameter("field_mix", p2.x)
		material.set_shader_parameter("sample_gain", p3.w)
		material.set_shader_parameter("red_green_gain", p0.y)
		material.set_shader_parameter("alpha_gain", p5.w)
		material.set_shader_parameter("alpha_ref", data.decode_float(at + 12))
		material.set_shader_parameter("center", Vector3(p1.x, p1.y, p1.z))
		material.set_shader_parameter("falloff", Vector3(p6.x, p6.y, p6.z))
	else:
		material.set_shader_parameter("glow_color", Vector3(p3.x, p3.y, p3.z))
		material.set_shader_parameter("glow_gain", p2.w)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format)
	if mesh.get_surface_count() != 1:
		return false
	part.mesh = mesh
	return true

static func _target(parent: Node, size: Vector2i) -> SubViewport:
	var viewport := Layers.display_viewport(parent, size)
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return viewport

static func _filter(source: SubViewport, target: SubViewport) -> void:
	var blit := TextureRect.new()
	blit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	blit.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	blit.size = Vector2(target.size)
	blit.texture = source.get_texture()
	blit.material = _material(FILTER)
	target.add_child(blit)

static func _material(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	return material

static func _matrix(data: PackedByteArray, at: int) -> Projection:
	return Projection(_vector(data, at), _vector(data, at + 16), _vector(data, at + 32), _vector(data, at + 48))

static func _vector(data: PackedByteArray, at: int) -> Vector4:
	return Vector4(data.decode_float(at), data.decode_float(at + 4), data.decode_float(at + 8), data.decode_float(at + 12))
