extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const Surface := preload("res://trace_route_cabinet_track.gdshader")
const Bloom := preload("res://trace_route_cabinet_bloom.gd")
const PARTS_PER_STRIP := 3

var _parts: Array[MeshInstance3D] = []

func configure(parent: Node, folder: String) -> bool:
	var model := folder.path_join("scene-cabinet-track.glb")
	var atlas := folder.path_join("scene-cabinet-track.dds")
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("scene-cabinet-track.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 or \
			FileAccess.get_sha256(model) != manifest.get("mesh_sha256") or \
			FileAccess.get_sha256(atlas) != manifest.get("atlas_sha256"):
		return false
	var meshes := Geometry.import_meshes(model)
	var texture := Geometry.import_base_texture(atlas, 8)
	if texture == null or meshes.size() != PARTS_PER_STRIP:
		return false
	for part in PARTS_PER_STRIP:
		if not meshes.get("track_%d" % part) is Mesh:
			return false
	for band in 2:
		for part in PARTS_PER_STRIP:
			var node := MeshInstance3D.new()
			node.mesh = meshes["track_%d" % part]
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.extra_cull_margin = 10000.0
			var material := ShaderMaterial.new()
			material.shader = Surface
			material.render_priority = part
			material.set_shader_parameter("textured", part != 0)
			material.set_shader_parameter("atlas", texture)
			material.set_shader_parameter("scissor", Vector4(0, 0, 1280, 368) if band == 0 else Vector4(0, 368, 1280, 720))
			node.material_override = material
			node.hide()
			parent.add_child(node)
			_parts.append(node)
	return true

func present(draws: Array) -> bool:
	var changed := false
	for node in _parts:
		changed = changed or node.visible
		node.hide()
	for draw: Dictionary in draws:
		var slot := int(draw.get("slot", -1))
		var columns: Array = draw.get("pose", {}).get("columns", [])
		var uv: Array = draw.get("uv", [])
		if slot < 0 or slot >= _parts.size() or columns.size() != 32 or uv.size() != 6 or draw.get("tint", []).size() != 3:
			continue
		var node := _parts[slot]
		var material := node.material_override as ShaderMaterial
		material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
		material.set_shader_parameter("base_tint", Geometry.vector3(draw.tint))
		material.set_shader_parameter("uv_rows",
			PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))]))
		material.set_shader_parameter("gain", float(draw.gain))
		material.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
		node.show()
		changed = true
	return changed

func bind_bloom(bloom: Bloom) -> void:
	for slot in range(1, PARTS_PER_STRIP):
		var part := _parts[slot]
		bloom.register_track(slot - 1, part.mesh, part.material_override.get_shader_parameter("atlas"))
