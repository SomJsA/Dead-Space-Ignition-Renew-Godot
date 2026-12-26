extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const Surface := preload("res://trace_route_field_label.gdshader")
const Emission := preload("res://trace_route_field_sign_glow.gdshader")
const SIGN_PRIORITY := 14

var _signs: Array[MeshInstance3D] = []
var _glows: Array[MeshInstance3D] = []

func configure(parent: Node, folder: String) -> bool:
	var prefix := folder.path_join("scene-field-signs.")
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefix + "json"))
	if not manifest is Dictionary:
		return false
	var expected: int = {1: 14, 2: 18}.get(int(manifest.get("schema", 0)), 0)
	if expected == 0 or int(manifest.get("meshes", 0)) != expected:
		return false
	for suffix: String in ["glb", "stripe.dds", "sign.dds"]:
		if FileAccess.get_sha256(prefix + suffix) != manifest.get(suffix):
			return false
	var stripe := Geometry.import_base_texture(prefix + "stripe.dds", 6)
	var sign := Geometry.import_base_texture(prefix + "sign.dds", 8)
	var meshes := Geometry.import_meshes(prefix + "glb")
	if stripe == null or sign == null or meshes.size() != int(manifest.meshes):
		return false
	for index in int(manifest.meshes):
		if not meshes.get("sign_%d" % index) is Mesh:
			return false
	for index in int(manifest.meshes):
		var node := MeshInstance3D.new()
		node.mesh = meshes["sign_%d" % index]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.extra_cull_margin = 10000.0
		var material := ShaderMaterial.new()
		material.shader = Surface
		material.render_priority = SIGN_PRIORITY
		material.set_shader_parameter("dual_atlas", true)
		material.set_shader_parameter("label_atlas", stripe)
		material.set_shader_parameter("sign_atlas", sign)
		node.material_override = material
		node.hide()
		parent.add_child(node)
		_signs.append(node)
	return true

func present(draws: Array, field_rect: Array) -> bool:
	var changed := false
	for node in _signs:
		changed = changed or node.visible
		node.hide()
	if field_rect.size() != 4:
		return changed
	var ordered := draws.duplicate()
	ordered.sort_custom(_original_draw_order)
	for rank in ordered.size():
		var draw: Dictionary = ordered[rank]
		var slot := int(draw.get("mesh", -1))
		var pose: Array = draw.get("pose", {}).get("columns", [])
		var uv: Array = draw.get("uv", [])
		if slot < 0 or slot >= _signs.size() or pose.size() != 32 or uv.size() != 6:
			continue
		var node := _signs[slot]
		var material := node.material_override as ShaderMaterial
		material.render_priority = SIGN_PRIORITY + rank
		material.set_shader_parameter("source_clip", Geometry.projection(pose, 0))
		material.set_shader_parameter("field_rect", Geometry.vector4(field_rect))
		material.set_shader_parameter("uv_rows",
			PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))]))
		material.set_shader_parameter("gain", float(draw.gain))
		material.set_shader_parameter("stripe_gain", float(draw.stripe_gain))
		material.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
		node.show()
		changed = true
	return changed


func bind_emission(parent: SubViewport) -> void:
	for sign in _signs:
		var material := ShaderMaterial.new()
		material.shader = Emission
		var surface := sign.material_override as ShaderMaterial
		material.set_shader_parameter("stripe_atlas", surface.get_shader_parameter("label_atlas"))
		material.set_shader_parameter("sign_atlas", surface.get_shader_parameter("sign_atlas"))
		var node := MeshInstance3D.new()
		node.mesh = sign.mesh
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.extra_cull_margin = 10000.0
		node.hide()
		parent.add_child(node)
		_glows.append(node)


func present_emission(draws: Array) -> bool:
	for node in _glows:
		node.hide()
	var visible := false
	for draw: Dictionary in draws:
		var slot := int(draw.get("mesh", -1))
		var pose: Array = draw.get("pose", {}).get("columns", [])
		var uv: Array = draw.get("uv", [])
		var eye: Array = draw.get("eye", [])
		var fade: Array = draw.get("fade", [])
		var gains: Array = draw.get("gains", [])
		if (slot < 0 or slot >= _glows.size() or pose.size() != 32 or uv.size() != 6
				or eye.size() != 4 or fade.size() != 2 or gains.size() != 2):
			continue
		var node := _glows[slot]
		var material := node.material_override as ShaderMaterial
		material.set_shader_parameter("source_clip", Geometry.projection(pose, 0))
		material.set_shader_parameter("source_world", Geometry.projection(pose, 16))
		material.set_shader_parameter("uv_rows", Geometry.vectors3([uv.slice(0, 3), uv.slice(3, 6)]))
		material.set_shader_parameter("eye", Geometry.vector4(eye))
		material.set_shader_parameter("fade", Vector2(fade[0], fade[1]))
		material.set_shader_parameter("gains", Vector2(gains[0], gains[1]))
		material.set_shader_parameter("alpha_reference", float(draw.get("alpha_reference", 0.0)))
		node.show()
		visible = true
	return visible

static func _original_draw_order(first: Dictionary, second: Dictionary) -> bool:
	return int(first.get("pose", {}).get("ordinal", 0)) < int(second.get("pose", {}).get("ordinal", 0))
