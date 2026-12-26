extends Node3D

const Geometry := preload("res://act13_captured_geometry.gd")
const Floor := preload("res://trace_route_opening_world.gdshader")
const Arc := preload("res://trace_route_opening_arc.gdshader")
const Overlay := preload("res://trace_route_opening_world_overlay.gdshader")
const ColoredMesh := preload("res://trace_route_opening_colored_mesh.gd")
const FieldTexturedDraws := preload("res://trace_route_field_textured_draws.gd")
const OpeningStreaks := preload("res://trace_route_opening_streaks.gd")
const Detail := preload("res://trace_route_opening_detail.gdshader")
const FIRST_OVERLAY_PART := 3
const PART_PRIORITIES := [0, 1, 2, 5, 7]
var _parts: Array[MeshInstance3D] = []
var _detail: Array[FieldTexturedDraws] = []
var _ribbon: ColoredMesh
var _flash: ColoredMesh
var _streaks: OpeningStreaks
var _arc: MeshInstance3D
var _arc_vertices := ""
var _arc_indices := ""

func configure(meshes: Array[Mesh], atlas: Texture2D, overlay_atlas: Texture2D, ribbon: Mesh, flash: Mesh) -> void:
	for index in meshes.size():
		var material := ShaderMaterial.new()
		var overlay := index >= FIRST_OVERLAY_PART
		material.shader = Overlay if overlay else Floor
		material.render_priority = PART_PRIORITIES[index]
		material.set_shader_parameter("source_atlas", overlay_atlas if overlay else atlas)
		var part := MeshInstance3D.new()
		part.mesh = meshes[index]
		part.material_override = material
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		part.extra_cull_margin = 10000.0
		part.hide()
		add_child(part)
		_parts.append(part)
	_flash = ColoredMesh.new()
	_flash.configure(flash, false, 10)
	add_child(_flash)
	_ribbon = ColoredMesh.new()
	_ribbon.configure(ribbon, false, 11)
	add_child(_ribbon)
	_streaks = OpeningStreaks.new()
	_streaks.configure(false, 3)
	add_child(_streaks)
	_arc = MeshInstance3D.new()
	var arc_material := ShaderMaterial.new()
	arc_material.shader = Arc
	arc_material.render_priority = 1
	_arc.material_override = arc_material
	_arc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_arc.extra_cull_margin = 10000.0
	_arc.hide()
	add_child(_arc)

func configure_detail(meshes: Array[Mesh], atlases: Array[Texture2D]) -> void:
	for priority in [2, 5, 7]:
		var layer := FieldTexturedDraws.new()
		layer.configure(atlases, meshes, priority, Detail)
		add_child(layer)
		_detail.append(layer)

func emission_meshes() -> Array[Mesh]:
	return [_flash.mesh, _ribbon.mesh]

func apply_exchange(packet: Dictionary) -> bool:
	for part: MeshInstance3D in _parts:
		part.hide()
	var rect: Array = packet.get("field_rect", [])
	var has_ribbon := _ribbon.apply_exchange(packet.get("opening_ribbon", {}), rect)
	var has_streaks := _streaks.apply_exchange(packet.get("opening_streaks", {}), rect)
	var has_flash := _flash.apply_exchange(packet.get("opening_flash", {}), rect)
	var layers: Array = [[], [], []]
	for draw: Dictionary in packet.get("opening_detail", []):
		var part := int(draw.get("mesh", -1))
		if part >= 0 and part <= 10:
			var layer := part - 6 if part in [7, 8] else 0
			layers[layer].append(draw)
	var has_detail := false
	for layer in _detail.size():
		has_detail = _detail[layer].apply_exchange(layers[layer], rect) or has_detail
	if rect.size() != 4 or float(rect[2]) <= float(rect[0]) or float(rect[3]) <= float(rect[1]):
		return false
	var field_rect := Geometry.vector4(rect)
	var visible_parts := 0
	for draw: Dictionary in packet.get("opening_world", []):
		var slot := int(draw.get("mesh", -1))
		var columns: Array = draw.get("pose", {}).get("columns", [])
		var lighting: Array = draw.get("lighting", [])
		if slot < 0 or slot >= _parts.size() or columns.size() != 32 or lighting.size() != 28:
			continue
		var part := _parts[slot]
		var material := part.material_override as ShaderMaterial
		material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
		material.set_shader_parameter("field_rect", field_rect)
		_set_lighting(material, lighting)
		part.show()
		visible_parts += 1
	var has_arc := _apply_arc(packet.get("opening_arc", {}), field_rect)
	return visible_parts > 0 or has_ribbon or has_flash or has_detail or has_streaks or has_arc

func _apply_arc(draw: Dictionary, field_rect: Vector4) -> bool:
	_arc.hide()
	var columns: Array = draw.get("pose", {}).get("columns", [])
	var lighting: Array = draw.get("lighting", [])
	var tint: Array = draw.get("tint", [])
	var emission: Array = draw.get("emission", [])
	if columns.size() != 32 or lighting.size() != 28 or tint.size() != 4 or emission.size() != 3:
		return false
	var vertices := String(draw.get("vertices", ""))
	var indices := String(draw.get("indices", ""))
	if vertices != _arc_vertices or indices != _arc_indices:
		_arc.mesh = ColoredMesh.decode_source_mesh(vertices, indices, true)
		_arc_vertices = vertices
		_arc_indices = indices
	if _arc.mesh == null:
		return false
	var material := _arc.material_override as ShaderMaterial
	material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
	material.set_shader_parameter("field_rect", field_rect)
	material.set_shader_parameter("arc_tint", Geometry.vector4(tint))
	material.set_shader_parameter("arc_emission", Geometry.vector3(emission))
	material.set_shader_parameter("alpha_reference", float(draw.get("alpha_reference", 0.0)))
	_set_lighting(material, lighting)
	_arc.show()
	return true

func _set_lighting(material: ShaderMaterial, lighting: Array) -> void:
	material.set_shader_parameter("ambient", Geometry.vector3(lighting.slice(0, 3)))
	material.set_shader_parameter("gain", float(lighting[3]))
	var directions := PackedVector3Array()
	var colors := PackedVector3Array()
	for index in range(4):
		directions.append(Geometry.vector3(lighting.slice(4 + 3 * index, 7 + 3 * index)))
		colors.append(Geometry.vector3(lighting.slice(16 + 3 * index, 19 + 3 * index)))
	material.set_shader_parameter("directions", directions)
	material.set_shader_parameter("colors", colors)
