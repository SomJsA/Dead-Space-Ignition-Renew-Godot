extends RefCounted

const PanelShader := preload("res://trace_route_field_panel.gdshader")
const IntroScan := preload("res://trace_route_field_intro_scan.gdshader")
const Geometry := preload("res://act13_captured_geometry.gd")
const SIZE := Vector2i(820, 536)

var origin := Vector2.ZERO
var _viewport: SubViewport
var _materials: Array[ShaderMaterial]
var _active := false
var _intro_active := false
var _intro_viewport: SubViewport
var _intro_materials: Array[ShaderMaterial]

func configure(parent: Node, mesh_data: Dictionary, mask: Texture2D, coverage: Texture2D) -> bool:
	if mask == null or coverage == null:
		return false
	var mesh := _mesh(mesh_data)
	if mesh == null:
		return false
	_viewport = SubViewport.new()
	_viewport.size = SIZE * Vector2i(2, 1)
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_viewport.add_child(Camera3D.new())
	for pass_id in range(2):
		var material := ShaderMaterial.new()
		material.shader = PanelShader
		material.set_shader_parameter("plaid", mask)
		material.set_shader_parameter("coverage_map", coverage)
		material.set_shader_parameter("crop_extent", Vector2(SIZE))
		material.set_shader_parameter("coverage_pass", pass_id == 1)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.extra_cull_margin = 10000.0
		node.material_override = material
		_viewport.add_child(node)
		_materials.append(material)
	parent.add_child(_viewport)
	return true

func add_render_input(viewport: SubViewport) -> void:
	_viewport.add_child(viewport)

func bind_intro_scan(mesh: Mesh, atlas: Texture2D) -> void:
	_intro_viewport = SubViewport.new()
	_intro_viewport.size = SIZE * Vector2i(2, 1)
	_intro_viewport.own_world_3d = true
	_intro_viewport.transparent_bg = true
	_intro_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_intro_viewport.add_child(Camera3D.new())
	for pass_id in range(2):
		var material := ShaderMaterial.new()
		material.shader = IntroScan
		material.set_shader_parameter("scan_atlas", atlas)
		material.set_shader_parameter("crop_extent", Vector2(SIZE))
		material.set_shader_parameter("coverage_pass", pass_id == 1)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.extra_cull_margin = 10000.0
		node.material_override = material
		_intro_viewport.add_child(node)
		_intro_materials.append(material)
	add_render_input(_intro_viewport)

func intro_texture() -> Texture2D:
	return _intro_viewport.get_texture() if _active and _intro_active else null

func _apply_intro_scan(state: Dictionary) -> void:
	_intro_active = false
	if _intro_viewport == null or not state.has_all(["pose", "uv", "opacity", "gain", "alpha_reference"]):
		return
	var clip: Array = state.pose.get("columns", [])
	var uv: Array = state.uv
	if clip.size() != 32 or uv.size() != 6 or float(state.opacity) < float(state.alpha_reference):
		return
	var transform := Projection(Geometry.vector4(clip.slice(0, 4)), Geometry.vector4(clip.slice(4, 8)),
		Geometry.vector4(clip.slice(8, 12)), Geometry.vector4(clip.slice(12, 16)))
	var rows := PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))])
	for material: ShaderMaterial in _intro_materials:
		material.set_shader_parameter("source_clip", transform)
		material.set_shader_parameter("crop_origin", origin)
		material.set_shader_parameter("uv_rows", rows)
		material.set_shader_parameter("opacity", float(state.opacity))
		material.set_shader_parameter("gain", float(state.gain))
		material.set_shader_parameter("alpha_reference", float(state.alpha_reference))
	_intro_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_intro_active = true

func set_field_refraction(surface: Texture2D) -> void:
	_materials[0].set_shader_parameter("has_field_refraction", surface != null)
	if surface != null:
		_materials[0].set_shader_parameter("refraction_guide", surface)

func set_field_bloom(levels: Array[Texture2D]) -> void:
	var surface := _materials[0]
	var visible := levels.size() == 3
	surface.set_shader_parameter("has_field_bloom", visible)
	if visible:
		surface.set_shader_parameter("field_light_half", levels[0])
		surface.set_shader_parameter("field_light_quarter", levels[1])
		surface.set_shader_parameter("field_light_eighth", levels[2])

func apply_exchange(packet: Dictionary, world: Texture2D, terrain: Texture2D,
		player: Texture2D, player_origin: Vector2) -> void:
	_active = false
	var panel: Dictionary = packet.get("field_panel", {})
	var rect: Array = packet.get("field_rect", [])
	if world == null or not panel.has_all(["uv", "pose", "alpha_reference"]) or rect.size() != 4:
		return
	if panel.uv.size() != 24 or panel.pose.columns.size() != 32:
		return
	var start := Vector2(rect[0], rect[1]) * Vector2(1280, 720)
	var extent := Vector2(rect[2], rect[3]) * Vector2(1280, 720) - start
	if not extent.is_finite() or extent.x <= 0.0 or extent.y <= 0.0 or extent.x > SIZE.x - 8 or extent.y > SIZE.y - 8:
		return
	origin = start.floor() - Vector2(4.0, 4.0)
	var rows := PackedVector3Array()
	for index in range(6):
		rows.append(Geometry.vector3(panel.uv.slice(4 * index, 4 * index + 3)))
	var clip: Array = panel.pose.columns
	var source := Projection(Geometry.vector4(clip.slice(0, 4)), Geometry.vector4(clip.slice(4, 8)),
		Geometry.vector4(clip.slice(8, 12)), Geometry.vector4(clip.slice(12, 16)))
	var transition: Array = panel.get("transition", [])
	var panel_right := 1280.0
	if packet.get("opening", false):
		# The field is uncovered by the animated cyan edge during initialization.
		panel_right = start.x
		for draw: Dictionary in packet.get("scene_draws", []):
			if draw.get("slot", -1) == 37:
				var edge_clip := Geometry.vector4(draw.pose.columns.slice(12, 16))
				if edge_clip.w > 0.0:
					var edge := (0.5 + 0.5 * edge_clip.x / edge_clip.w) * 1280.0
					var full_right := start.x + extent.x
					panel_right = edge if edge < full_right - 4.0 else 1280.0
				break
	for material: ShaderMaterial in _materials:
		material.set_shader_parameter("panel_right", panel_right)
		material.set_shader_parameter("uv_rows", rows)
		material.set_shader_parameter("source_clip", source)
		material.set_shader_parameter("coverage_threshold", panel.alpha_reference)
		material.set_shader_parameter("field_rect", Geometry.vector4(rect))
		material.set_shader_parameter("crop_origin", origin)
		material.set_shader_parameter("field_world", world)
		material.set_shader_parameter("transition", Geometry.vector4(transition) if transition.size() == 4 else Vector4.ZERO)
		material.set_shader_parameter("terrain", terrain)
		material.set_shader_parameter("has_terrain", terrain != null)
		material.set_shader_parameter("player", player)
		material.set_shader_parameter("player_origin", player_origin)
		material.set_shader_parameter("has_player", player != null)
	_apply_intro_scan(packet.get("field_intro_scan", {}))
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_active = true

func texture() -> Texture2D:
	return _viewport.get_texture() if _active else null

func _mesh(source: Dictionary) -> ArrayMesh:
	if not source.has_all(["positions", "colors", "uv", "indices"]) or source.positions.size() != 22 \
			or source.colors.size() != 22 or source.uv.size() != 22 or source.indices.size() != 48:
		return null
	var points := PackedVector3Array()
	var coordinates := PackedVector2Array()
	var detail := PackedVector2Array()
	var extra := PackedFloat32Array()
	var colors := PackedColorArray()
	for i in range(22):
		var p: Array = source.positions[i]
		var t: Array = source.uv[i]
		var c: Array = source.colors[i]
		if p.size() != 3 or t.size() != 8 or c.size() != 4:
			return null
		points.append(Geometry.vector3(p))
		coordinates.append(Vector2(t[0], t[1]))
		detail.append(Vector2(t[2], t[3]))
		extra.append_array(PackedFloat32Array(t.slice(4, 8)))
		colors.append(Color(c[0], c[1], c[2], c[3]))
	var indices := PackedInt32Array(source.indices)
	for index in indices:
		if index < 0 or index >= points.size():
			return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = coordinates
	arrays[Mesh.ARRAY_TEX_UV2] = detail
	arrays[Mesh.ARRAY_CUSTOM0] = extra
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh
