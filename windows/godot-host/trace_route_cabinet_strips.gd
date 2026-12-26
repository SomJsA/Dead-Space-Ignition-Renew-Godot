extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const Surface := preload("res://trace_route_cabinet_strip.gdshader")
const CabinetBloom := preload("res://trace_route_cabinet_bloom.gd")
const STRIP_COUNT := 6
const MATERIALS := ["geometry.glb", "atlas.dds", "surface.dds", "cutout.dds", "cube.rgba"]

var _strips: Array[MeshInstance3D] = []
var _bloom: CabinetBloom

func configure(parent: Node, folder: String) -> bool:
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("scene-cabinet-strips.json")))
	if not source is Dictionary or source.get("schema") != 1 or not source.get("hashes") is Dictionary:
		return false
	var paths: Array[String] = []
	for file: String in MATERIALS:
		var path := folder.path_join("scene-cabinet-strip-" + file)
		if not source.hashes.has(file) or FileAccess.get_sha256(path) != source.hashes[file]:
			return false
		paths.append(path)
	var meshes := Geometry.import_meshes(paths[0])
	var atlas := Geometry.import_base_texture(paths[1], 8)
	var detail := Geometry.import_base_texture(paths[2])
	var mask := Geometry.import_base_texture(paths[3])
	var cube := Geometry.cubemap_from_rgba(FileAccess.get_file_as_bytes(paths[4]), 64)
	if meshes.size() != STRIP_COUNT or atlas == null or detail == null or mask == null or cube == null:
		return false
	for i in STRIP_COUNT:
		if not meshes.get("strip_%d" % i) is Mesh:
			return false
	for i in STRIP_COUNT:
		var material := ShaderMaterial.new()
		material.shader = Surface
		material.set_shader_parameter("scissor", Vector4(0, 0, 1280, 368) if i < 3 else Vector4(0, 368, 1280, 720))
		material.set_shader_parameter("cutout", i % 3 == 2)
		material.set_shader_parameter("atlas_wrap", atlas)
		material.set_shader_parameter("atlas_clamp", atlas)
		material.set_shader_parameter("surface_map", detail)
		material.set_shader_parameter("cutout_map", mask)
		material.set_shader_parameter("environment_map", cube)
		var strip := MeshInstance3D.new()
		strip.mesh = meshes["strip_%d" % i]
		strip.material_override = material
		strip.extra_cull_margin = 10000.0
		strip.hide()
		parent.add_child(strip)
		_strips.append(strip)
	return true

func bind_bloom(bloom: CabinetBloom) -> void:
	if _strips.size() != STRIP_COUNT:
		return
	_bloom = bloom
	for i in _strips.size():
		var material := _strips[i].material_override as ShaderMaterial
		_bloom.register_strip(i, _strips[i].mesh, material.get_shader_parameter("atlas_wrap"),
			material.get_shader_parameter("cutout_map"))

func apply_exchange(draws: Array) -> void:
	for strip in _strips:
		strip.hide()
	for draw: Dictionary in draws:
		var slot := int(draw.get("slot", -1))
		if slot < 0 or slot >= _strips.size() or not draw.has_all(["pose", "normal_basis", "uv_rows", "lighting", "surface_gain", "alpha_reference"]):
			continue
		var columns: Array = draw.pose.get("columns", [])
		var basis: Array = draw.normal_basis
		var light: Array = draw.lighting
		var uv: Array = draw.uv_rows
		if columns.size() != 32 or basis.size() != 12 or light.size() != 33 or uv.size() != 30:
			continue
		var strip := _strips[slot]
		var material := strip.material_override as ShaderMaterial
		var clip := Geometry.projection(columns, 0)
		var world := Geometry.projection(columns, 16)
		material.set_shader_parameter("source_clip", clip)
		material.set_shader_parameter("source_world", world)
		material.set_shader_parameter("source_normal_basis", Basis(Geometry.vector3(basis.slice(0, 3)),
			Geometry.vector3(basis.slice(4, 7)), Geometry.vector3(basis.slice(8, 11))))
		material.set_shader_parameter("uv_rows", _rows(uv))
		material.set_shader_parameter("eye", Geometry.vector3(light.slice(0, 3)))
		material.set_shader_parameter("ambient", Geometry.vector3(light.slice(3, 6)))
		material.set_shader_parameter("lights", _rows(light.slice(6, 18)))
		material.set_shader_parameter("light_colors", _rows(light.slice(18, 30)))
		material.set_shader_parameter("reflection_gain", Geometry.vector3(light.slice(30, 33)))
		material.set_shader_parameter("surface_gain", float(draw.surface_gain))
		material.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
		strip.show()
		if _bloom != null and draw.has("bloom"):
			_bloom.observe_strip(slot, draw.bloom, clip, world)

func _rows(words: Array) -> PackedVector3Array:
	var rows := PackedVector3Array()
	for offset in range(0, words.size(), 3):
		rows.append(Geometry.vector3(words.slice(offset, offset + 3)))
	return rows
