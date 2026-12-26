extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const Emission := preload("res://trace_route_cabinet_bloom_emission.gdshader")
const RightEmission := preload("res://trace_route_right_bloom.gdshader")
const StripEmission := preload("res://trace_route_cabinet_strip_bloom.gdshader")
const Reduction := preload("res://trace_route_cabinet_bloom_reduce.gdshader")
const Depth := preload("res://trace_route_cabinet_depth.gdshader")
const ProgressGlow := preload("res://trace_route_cabinet_progress_glow.gdshader")
const SOURCE_SIZE := Vector2i(640, 360)
const STRIP_FIRST_SLOT := 64
const TRACK_FIRST_SLOT := 80
const PROGRESS_SLOT := 86
# Both reductions and the last half-texel linear sample extend the source.
const COMPOSITE_MARGIN := 24.0 * Vector2(1.0 / 1280.0, 1.0 / 720.0)

var _viewports: Array[SubViewport] = []
var _meshes: Dictionary[int, MeshInstance3D] = {}
var _right_slots: Dictionary[int, bool] = {}
var _last_state: Dictionary = {}
var _next_state: Dictionary = {}
var _regions: Array[Rect2] = []
var _depth_viewport: SubViewport
var _depth_meshes: Dictionary[int, Dictionary]
var _last_depth: Dictionary = {}
var _next_depth: Dictionary = {}
var _depth_active := false
var _signed_ndc_depth := false

func configure(parent: Node, has_depth_sources := false) -> void:
	if has_depth_sources:
		_signed_ndc_depth = RenderingServer.get_current_rendering_method() == "gl_compatibility"
		_depth_viewport = SubViewport.new()
		_depth_viewport.size = SOURCE_SIZE * 2
		_depth_viewport.own_world_3d = true
		_depth_viewport.transparent_bg = true
		_depth_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		parent.add_child(_depth_viewport)
		_depth_viewport.add_child(Camera3D.new())
	var source := _make_viewport(parent, SOURCE_SIZE)
	source.own_world_3d = true
	source.add_child(Camera3D.new())
	var last := source
	for level: Vector2i in [SOURCE_SIZE / 2, SOURCE_SIZE / 4]:
		var pass_viewport := _make_viewport(parent, level)
		pass_viewport.disable_3d = true
		var rectangle := ColorRect.new()
		rectangle.size = level
		var material := ShaderMaterial.new()
		material.shader = Reduction
		material.set_shader_parameter("glow_source", last.get_texture())
		rectangle.material = material
		pass_viewport.add_child(rectangle)
		last = pass_viewport

func register_mesh(slot: int, source: Mesh, atlas: Texture2D, right_emitter := false, core := false) -> void:
	var material := ShaderMaterial.new()
	if right_emitter:
		_right_slots[slot] = true
		material.shader = RightEmission
		material.set_shader_parameter("atlas", atlas)
		material.set_shader_parameter("core", core)
	else:
		material.shader = Emission
		material.set_shader_parameter("trim_mask", atlas)
	_register_emission(slot, source, material)

func register_strip(slot: int, source: Mesh, atlas: Texture2D, cutout_map: Texture2D) -> void:
	var material := ShaderMaterial.new()
	material.shader = StripEmission
	material.set_shader_parameter("atlas_wrap", atlas)
	material.set_shader_parameter("atlas_clamp", atlas)
	material.set_shader_parameter("cutout_map", cutout_map)
	material.set_shader_parameter("cutout", slot % 3 == 2)
	_register_emission(STRIP_FIRST_SLOT + slot, source, material)

func register_track(slot: int, source: Mesh, atlas: Texture2D) -> void:
	var material := ShaderMaterial.new()
	material.shader = Emission
	material.set_shader_parameter("trim_mask", atlas)
	material.set_shader_parameter("invert_mesh_v", true)
	material.set_shader_parameter("test_intensity", true)
	_register_emission(TRACK_FIRST_SLOT + slot, source, material)

func register_progress(source: Mesh, colors: Texture2D) -> void:
	var material := ShaderMaterial.new()
	material.shader = ProgressGlow
	material.set_shader_parameter("lamp_colors", colors)
	_register_emission(PROGRESS_SLOT, source, material)


func observe_progress(clip: Projection, world: Projection, eye: Vector4, fade: Vector2,
		pixels: PackedFloat32Array) -> void:
	_next_state[PROGRESS_SLOT] = [clip, world, eye, fade, pixels]


func _register_emission(slot: int, source: Mesh, material: ShaderMaterial) -> void:
	if _depth_viewport != null:
		material.set_shader_parameter("scene_depth", _depth_viewport.get_texture())
		material.set_shader_parameter("signed_ndc_depth", _signed_ndc_depth)
	var mesh := MeshInstance3D.new()
	mesh.mesh = source
	mesh.extra_cull_margin = 16384
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.hide()
	mesh.material_override = material
	_viewports[0].add_child(mesh)
	_meshes[slot] = mesh

func register_depth(slot: int, source: Mesh, scissor: Vector4, coverage: Texture2D = null) -> void:
	if _depth_viewport == null:
		return
	var mesh := MeshInstance3D.new()
	mesh.mesh = source
	mesh.extra_cull_margin = 16384
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.hide()
	var material := ShaderMaterial.new()
	material.shader = Depth
	material.set_shader_parameter("signed_ndc_depth", _signed_ndc_depth)
	material.set_shader_parameter("source_scissor", scissor)
	material.set_shader_parameter("cutout_cabinet", coverage != null)
	if coverage != null:
		material.set_shader_parameter("cabinet_coverage", coverage)
	mesh.material_override = material
	_depth_viewport.add_child(mesh)
	_depth_meshes[slot] = {"mesh": mesh, "material": material, "cutout": coverage != null}

func observe_depth(slot: int, material: ShaderMaterial) -> bool:
	if not _depth_meshes.has(slot):
		return false
	var values: Array = [material.get_shader_parameter("source_clip")]
	if _depth_meshes[slot].cutout:
		values.append(material.get_shader_parameter("coverage_rows"))
		values.append(material.get_shader_parameter("alpha_test"))
	_next_depth[slot] = values
	return true

func observe(slot: int, draw: Dictionary, clip: Projection, world: Projection) -> void:
	var rows: Array = draw.texture_rows
	_next_state[slot] = [clip, world, Geometry.vector3(draw.eye),
		PackedVector3Array([Geometry.vector3(rows.slice(0, 3)), Geometry.vector3(rows.slice(4, 7))]),
		float(draw.tint_alpha)]

func observe_right(slot: int, draw: Dictionary, clip: Projection, world: Projection) -> void:
	if not _right_slots.has(slot):
		return
	var source: Dictionary = draw.get("right_bloom", {})
	if not source.has_all(["eye", "fade", "uv", "color", "gain", "alpha_reference"]):
		return
	var uv: Array = source.uv
	var fade: Array = source.fade
	if source.eye.size() != 4 or source.color.size() != 4 or uv.size() != 6 or fade.size() != 2:
		return
	_next_state[slot] = [clip, world, Geometry.vector4(source.eye),
		PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))]),
		Vector2(float(fade[0]), float(fade[1])), Geometry.vector4(source.color),
		float(source.gain), float(source.alpha_reference)]

func observe_strip(slot: int, source: Dictionary, clip: Projection, world: Projection) -> void:
	var key := STRIP_FIRST_SLOT + slot
	if not _meshes.has(key) or not source.has_all(["eye", "fade", "uv", "off", "on", "mix", "opacity", "alpha_reference"]):
		return
	var uv: Array = source.uv
	var fade: Array = source.fade
	if source.eye.size() != 4 or uv.size() != 30 or fade.size() != 2 or source.off.size() != 3 or source.on.size() != 3:
		return
	var rows := PackedVector3Array()
	for index in range(0, uv.size(), 3):
		rows.append(Vector3(uv[index], uv[index + 1], uv[index + 2]))
	_next_state[key] = [clip, world, Geometry.vector4(source.eye), rows, Vector2(fade[0], fade[1]),
		Geometry.vector3(source.off), Geometry.vector3(source.on), float(source.mix),
		float(source.opacity), float(source.alpha_reference)]

func observe_track(draw: Dictionary) -> void:
	var key := TRACK_FIRST_SLOT + int(draw.get("slot", -1))
	var columns: Array = draw.get("pose", {}).get("columns", [])
	var uv: Array = draw.get("uv", [])
	var tint: Array = draw.get("tint", [])
	var eye: Array = draw.get("eye", [])
	var fade: Array = draw.get("fade", [])
	if not _meshes.has(key) or columns.size() != 32 or uv.size() != 6 or tint.size() != 3 \
			or eye.size() != 3 or fade.size() != 2:
		return
	_next_state[key] = [Geometry.projection(columns, 0), Geometry.projection(columns, 16), Geometry.vector3(eye),
		PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))]),
		Vector2(float(fade[0]), float(fade[1])), Geometry.vector3(tint), float(draw.alpha_reference)]

func submit(depth_available := false) -> void:
	var depth_changed := _submit_depth(depth_available)
	var next := _next_state
	_next_state = {}
	if next == _last_state:
		if depth_changed:
			_update_bloom()
		return
	_last_state = next
	_regions.clear()
	var bands: Dictionary[int, Rect2] = {}
	var strips: Dictionary[int, Rect2] = {}
	var side := Rect2()
	var track := Rect2()
	for slot: int in _meshes:
		var mesh := _meshes[slot]
		mesh.visible = next.has(slot)
		if not mesh.visible:
			continue
		var state: Array = next[slot]
		var material := mesh.material_override as ShaderMaterial
		material.set_shader_parameter("source_clip", state[0])
		material.set_shader_parameter("source_world", state[1])
		material.set_shader_parameter("eye", state[2])
		var bounds := _project_bounds(mesh.mesh.get_aabb(), state[0])
		if slot == PROGRESS_SLOT:
			material.set_shader_parameter("distance_fade", state[3])
			track = track.merge(bounds) if track.has_area() else bounds
			continue
		material.set_shader_parameter("uv_rows", state[3])
		if _right_slots.has(slot):
			material.set_shader_parameter("distance_fade", state[4])
			material.set_shader_parameter("emitter_tint", state[5])
			material.set_shader_parameter("atlas_gain", state[6])
			material.set_shader_parameter("alpha_test", state[7])
			side = side.merge(bounds) if side.has_area() else bounds
			continue
		if slot >= TRACK_FIRST_SLOT:
			material.set_shader_parameter("distance_fade", state[4])
			material.set_shader_parameter("on_color", state[5])
			material.set_shader_parameter("alpha_test", state[6])
			track = track.merge(bounds) if track.has_area() else bounds
			continue
		var band := int(bounds.get_center().y >= 0.5)
		if slot >= STRIP_FIRST_SLOT:
			material.set_shader_parameter("distance_fade", state[4])
			material.set_shader_parameter("off_color", state[5])
			material.set_shader_parameter("on_color", state[6])
			material.set_shader_parameter("color_mix", state[7])
			material.set_shader_parameter("opacity", state[8])
			material.set_shader_parameter("alpha_test", state[9])
			strips[band] = strips[band].merge(bounds) if strips.has(band) else bounds
			continue
		material.set_shader_parameter("alpha_scale", state[4])
		bands[band] = bands[band].merge(bounds) if bands.has(band) else bounds
	for band: int in bands:
		var visible := _padded_region(bands[band])
		if visible.has_area():
			_regions.append(visible)
	if _regions.size() == 2 and _regions[0].intersects(_regions[1]):
		_regions = [_regions[0].merge(_regions[1])]
	if side.has_area():
		_append_region(_padded_region(side))
	# Keep the established emitter regions fixed when a strip becomes visible.
	# Adjacent draw rectangles can round their interpolants differently.
	for band: int in strips:
		_append_region(_padded_region(strips[band]))
	if track.has_area():
		_append_region(_padded_region(track))
	_update_bloom()

func _padded_region(bounds: Rect2) -> Rect2:
	return Rect2(bounds.position - COMPOSITE_MARGIN, bounds.size + 2 * COMPOSITE_MARGIN).intersection(
		Rect2(Vector2.ZERO, Vector2.ONE))

func _append_region(bounds: Rect2) -> void:
	var uncovered: Array[Rect2] = [bounds]
	for region: Rect2 in _regions:
		var remaining: Array[Rect2] = []
		for part: Rect2 in uncovered:
			remaining.append_array(_uncovered_rects(part, region))
		uncovered = remaining
	for part: Rect2 in uncovered:
		if part.has_area():
			_regions.append(part)

func _uncovered_rects(part: Rect2, existing: Rect2) -> Array[Rect2]:
	var overlap := part.intersection(existing)
	if not overlap.has_area():
		return [part]
	return [
		Rect2(part.position, Vector2(part.size.x, overlap.position.y - part.position.y)),
		Rect2(Vector2(part.position.x, overlap.end.y), Vector2(part.size.x, part.end.y - overlap.end.y)),
		Rect2(Vector2(part.position.x, overlap.position.y), Vector2(overlap.position.x - part.position.x, overlap.size.y)),
		Rect2(Vector2(overlap.end.x, overlap.position.y), Vector2(part.end.x - overlap.end.x, overlap.size.y)),
	]

func _submit_depth(available: bool) -> bool:
	var next := _next_depth
	_next_depth = {}
	var enabled := available and _depth_viewport != null
	var toggled := enabled != _depth_active
	if toggled:
		_depth_active = enabled
		for mesh in _meshes.values():
			(mesh.material_override as ShaderMaterial).set_shader_parameter("use_scene_depth", enabled)
	if not enabled:
		return toggled
	if next == _last_depth and not toggled:
		return false
	_last_depth = next
	for slot in _depth_meshes:
		var binding := _depth_meshes[slot]
		binding.mesh.visible = next.has(slot)
		if not binding.mesh.visible:
			continue
		var values: Array = next[slot]
		var material: ShaderMaterial = binding.material
		material.set_shader_parameter("source_clip", values[0])
		if binding.cutout:
			material.set_shader_parameter("coverage_rows", values[1])
			material.set_shader_parameter("alpha_test", values[2])
	_depth_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func _update_bloom() -> void:
	if not _regions.is_empty():
		for viewport in _viewports:
			viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

func regions() -> Array[Rect2]:
	return _regions

func levels() -> Array[Texture2D]:
	return [_viewports[0].get_texture(), _viewports[1].get_texture(), _viewports[2].get_texture()]

func _make_viewport(parent: Node, extent: Vector2i) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = extent
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	parent.add_child(viewport)
	_viewports.append(viewport)
	return viewport

func _project_bounds(bounds: AABB, projection: Projection) -> Rect2:
	var min_pos := Vector2.INF
	var max_pos := -Vector2.INF
	for i in 8:
		var position := bounds.get_endpoint(i)
		var clip := projection * Vector4(position.x, position.y, position.z, 1.0)
		if clip.w <= 0.0:
			return Rect2(Vector2.ZERO, Vector2.ONE)
		var uv := Vector2(clip.x, -clip.y) / (2.0 * clip.w) + Vector2(0.5, 0.5)
		min_pos = min_pos.min(uv)
		max_pos = max_pos.max(uv)
	return Rect2(min_pos, max_pos - min_pos)
