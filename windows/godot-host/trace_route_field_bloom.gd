extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const HeadGlow := preload("res://trace_route_field_head_glow.gdshader")
const Sparks := preload("res://trace_route_field_sparks.gd")
const Lines := preload("res://trace_route_field_glow_lines.gdshader")
const Reduction := preload("res://trace_route_cabinet_bloom_reduce.gdshader")
const ColoredMesh := preload("res://trace_route_opening_colored_mesh.gd")
const OpeningStreaks := preload("res://trace_route_opening_streaks.gd")
const FieldRodCaps := preload("res://trace_route_field_rod_caps.gd")
const FieldSigns := preload("res://trace_route_field_signs.gd")
const OPENING_DRAWS := ["opening_flash_emission", "opening_ribbon_emission"]

var _sparks: Sparks
var _lines: MeshInstance3D
var _opening_meshes: Array[ColoredMesh] = []
var _rod_caps: FieldRodCaps
var _signs: FieldSigns
var _opening_streaks: OpeningStreaks
var _head_meshes: Array[Mesh]
var _head_atlases: Array[Texture2D]
var _head_draws: Array[MeshInstance3D]
var _viewports: Array[SubViewport] = []

func configure(panel: RefCounted, reference: MultiMeshInstance3D, has_lines: bool, opening_meshes: Array[Mesh] = [], rod_caps: Array[Mesh] = []) -> void:
	var size := Vector2i(640, 360)
	var source_view := _viewport(panel, size)
	source_view.own_world_3d = true
	source_view.add_child(Camera3D.new())
	if reference != null:
		_sparks = Sparks.new()
		_sparks.configure_emission(reference)
		source_view.add_child(_sparks)
	if has_lines:
		var material := ShaderMaterial.new()
		material.shader = Lines
		_lines = MeshInstance3D.new()
		_lines.material_override = material
		_lines.custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
		source_view.add_child(_lines)
	for mesh: Mesh in opening_meshes:
		var draw := ColoredMesh.new()
		draw.configure(mesh, true, _opening_meshes.size())
		source_view.add_child(draw)
		_opening_meshes.append(draw)
	if not opening_meshes.is_empty():
		_opening_streaks = OpeningStreaks.new()
		_opening_streaks.configure(true, 2)
		source_view.add_child(_opening_streaks)
	if not rod_caps.is_empty():
		_rod_caps = FieldRodCaps.new()
		_rod_caps.configure(rod_caps, true)
		source_view.add_child(_rod_caps)
	var last := source_view
	for level: Vector2i in [size / 2, size / 4]:
		var reduced := _viewport(panel, level)
		reduced.disable_3d = true
		var material := ShaderMaterial.new()
		material.shader = Reduction
		material.set_shader_parameter("glow_source", last.get_texture())
		var rect := ColorRect.new()
		rect.size = level
		rect.material = material
		reduced.add_child(rect)
		last = reduced

func bind_signs(signs: FieldSigns) -> void:
	_signs = signs
	signs.bind_emission(_viewports[0])


func bind_head_glow(core_mesh: Mesh, core_atlas: Texture2D, halo_meshes: Array[Mesh], halo_atlas: Texture2D) -> void:
	if core_mesh == null or core_atlas == null or halo_meshes.size() != 3 or halo_atlas == null:
		return
	_head_meshes = [core_mesh]
	_head_meshes.append_array(halo_meshes)
	_head_atlases = [core_atlas, halo_atlas]

func apply_exchange(report: Dictionary, line_mesh: ArrayMesh, line_clip: Projection, packet: Dictionary = {}) -> Array[Texture2D]:
	var has_lines := _lines != null and line_mesh != null
	if _lines != null:
		_lines.mesh = line_mesh
		if has_lines:
			_lines.material_override.set_shader_parameter("source_clip", line_clip)
	var has_sparks := _sparks != null and _apply_sparks(report)
	var has_opening := false
	for index in _opening_meshes.size():
		has_opening = _opening_meshes[index].apply_exchange(packet.get(OPENING_DRAWS[index], {})) or has_opening
	if _opening_streaks != null:
		has_opening = _opening_streaks.apply_exchange(packet.get("opening_streaks", {})) or has_opening
	var has_rod_caps := _rod_caps != null and _rod_caps.apply_exchange(packet.get("field_rod_cap_emission", []))
	var has_head := _apply_head_glow(packet.get("field_head_glow", []))
	var has_sign := _signs != null and _signs.present_emission(packet.get("field_sign_emission", []))
	if not has_lines and not has_sparks and not has_opening and not has_rod_caps and not has_head and not has_sign:
		return []
	for view in _viewports:
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
	return [_viewports[0].get_texture(), _viewports[1].get_texture(), _viewports[2].get_texture()]

func _apply_head_glow(rows: Array) -> bool:
	if _head_meshes.is_empty():
		return false
	var used := 0
	for row: Dictionary in rows.slice(0, 16):
		var slot := int(row.get("mesh", -1))
		var columns: Array = row.get("pose", {}).get("columns", [])
		var uv: Array = row.get("uv", [])
		var eye: Array = row.get("eye", [])
		var fade: Array = row.get("fade", [])
		var color: Array = row.get("color", [])
		if (slot < 0 or slot >= _head_meshes.size() or columns.size() != 32 or uv.size() != 6
				or eye.size() != 4 or fade.size() != 2 or color.size() != 4):
			continue
		if used == _head_draws.size():
			var mesh := MeshInstance3D.new()
			mesh.custom_aabb = AABB(Vector3.ONE * -4096.0, Vector3.ONE * 8192.0)
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var shader := ShaderMaterial.new()
			shader.shader = HeadGlow
			shader.render_priority = 5 + used
			mesh.material_override = shader
			_viewports[0].add_child(mesh)
			_head_draws.append(mesh)
		var draw := _head_draws[used]
		var material := draw.material_override as ShaderMaterial
		draw.mesh = _head_meshes[slot]
		material.set_shader_parameter("atlas", _head_atlases[int(slot != 0)])
		material.set_shader_parameter("halo", slot != 0)
		material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
		material.set_shader_parameter("source_world", Geometry.projection(columns, 16))
		material.set_shader_parameter("eye", Geometry.vector4(eye))
		material.set_shader_parameter("fade", Vector2(fade[0], fade[1]))
		material.set_shader_parameter("uv_rows", Geometry.vectors3([uv.slice(0, 3), uv.slice(3, 6)]))
		material.set_shader_parameter("light_color", Geometry.vector3(color.slice(0, 3)))
		material.set_shader_parameter("alpha_reference", float(row.get("alpha_reference", 0.0)))
		draw.show()
		used += 1
	for index in range(used, _head_draws.size()):
		_head_draws[index].hide()
	return used > 0

func _apply_sparks(report: Dictionary) -> bool:
	_sparks.multimesh.visible_instance_count = 0
	var emission: Dictionary = report.get("emission", {})
	var eye: Array = emission.get("eye", [])
	var fade: Array = emission.get("fade", [])
	var order: Array = emission.get("order", [])
	var source: Array = report.get("instances", [])
	if eye.size() != 3 or fade.size() != 2 or order.is_empty() or order.size() > source.size():
		return false
	var draws: Array = []
	for entry in order:
		var i := int(entry)
		if i < 0 or i >= source.size():
			return false
		draws.append(source[i])
	var packet := {"instances": draws, "eye": eye, "fade": fade,
		"gain": report.get("gain"), "alpha_reference": report.get("alpha_reference")}
	return _sparks.apply_exchange(packet, [0, 0, 1, 1])

func _viewport(panel: RefCounted, size: Vector2i) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	panel.add_render_input(viewport)
	_viewports.append(viewport)
	return viewport
