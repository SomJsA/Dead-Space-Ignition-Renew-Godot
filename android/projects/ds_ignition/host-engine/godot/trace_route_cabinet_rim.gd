extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const RimMaterial := preload("res://trace_route_cabinet_rim.gdshader")
const DRAW_COUNT := 4
const LEGACY_SLOT := 1
const RIGHT_CAP_SLOT := 4

var source_draws: Array[MeshInstance3D]
var has_depth_sources := false

func configure(viewport: SubViewport, folder: String, environment_low: Cubemap) -> bool:
	var manifest_path := folder.path_join("scene-cabinet-rim.json")
	if not FileAccess.file_exists(manifest_path):
		return false
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or int(manifest.get("schema", 0)) not in [1, 2, 3]:
		return false
	var atlases := _images(folder, "scene-cabinet-rim-atlas-%d.dds", manifest.get("atlas", []), 2, 9)
	var faces := _images(folder, "scene-cabinet-rim-cube-%d.dds", manifest.get("cube", []), 6, 0)
	if atlases.is_empty() or faces.is_empty():
		return false
	var reflection := Cubemap.new()
	if reflection.create_from_images(faces) != OK:
		return false
	var legacy: bool = manifest.schema == 1
	var path := folder.path_join("scene-cabinet-rim-mesh.json" if legacy else "scene-cabinet-rim-meshes.json")
	if not manifest.has("mesh") or FileAccess.get_sha256(path) != manifest.mesh:
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var rows: Variant = [data] if legacy else data
	var count := 1 if legacy else DRAW_COUNT + int(manifest.schema == 3)
	if not rows is Array or rows.size() != count:
		return false
	var meshes: Array[ArrayMesh]
	for i in range(count):
		var row: Variant = rows[i]
		if not row is Dictionary:
			return false
		var mesh := _mesh(row, i == RIGHT_CAP_SLOT)
		if mesh == null:
			return false
		meshes.append(mesh)
	var albedo := ImageTexture.create_from_image(atlases[0])
	var normal := ImageTexture.create_from_image(atlases[1])
	source_draws.resize(DRAW_COUNT + 1)
	for i in range(meshes.size()):
		var slot := LEGACY_SLOT if legacy else i
		var material := ShaderMaterial.new()
		material.shader = RimMaterial
		material.set_shader_parameter("source_y", Vector2(368, 720) if slot in [2, 3] else Vector2(0, 368))
		material.set_shader_parameter("albedo_atlas", albedo)
		material.set_shader_parameter("normal_atlas", normal)
		material.set_shader_parameter("environment_low", environment_low)
		material.set_shader_parameter("environment_detail", reflection)
		var draw := MeshInstance3D.new()
		draw.mesh = meshes[i]
		draw.extra_cull_margin = 10000.0
		draw.material_override = material
		draw.hide()
		viewport.add_child(draw)
		source_draws[slot] = draw
	has_depth_sources = not legacy
	return true

func apply_exchange(packet: Dictionary) -> bool:
	var changed := false
	for draw in source_draws:
		if draw != null and draw.visible:
			draw.hide()
			changed = true
	var entries: Array = packet.get("cabinet_rims", [])
	for entry: Dictionary in entries:
		var slot := int(entry.get("slot", -1))
		if slot >= 0 and slot < source_draws.size() and source_draws[slot] != null:
			changed = _apply_draw(source_draws[slot], entry) or changed
	if entries.is_empty() and packet.get("cabinet_rim") is Dictionary:
		changed = _apply_draw(source_draws[LEGACY_SLOT], packet.cabinet_rim) or changed
	return changed

func _apply_draw(draw: MeshInstance3D, entry: Dictionary) -> bool:
	var pose: Dictionary = entry.get("pose", {})
	var columns: Array = pose.get("columns", [])
	var basis: Array = entry.get("basis", [])
	var pixel: Array = entry.get("pixel", [])
	if columns.size() != 32 or basis.size() != 12 or pixel.size() != 64:
		return false
	var material := draw.material_override as ShaderMaterial
	material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
	material.set_shader_parameter("source_world", Geometry.projection(columns, 16))
	material.set_shader_parameter("source_normal_basis", Basis(_vec3(basis, 0), _vec3(basis, 4), _vec3(basis, 8)))
	material.set_shader_parameter("eye", _vec3(pixel, 0))
	material.set_shader_parameter("ambient", _vec3(pixel, 4))
	material.set_shader_parameter("angle_response", Vector2(pixel[8], pixel[9]))
	material.set_shader_parameter("light_dirs", _vectors(pixel, 12))
	material.set_shader_parameter("light_colors", _vectors(pixel, 28))
	material.set_shader_parameter("texture_weight", Vector2(pixel[47], pixel[51]))
	material.set_shader_parameter("base_mix", Geometry.vector4(pixel.slice(52, 56)))
	material.set_shader_parameter("grazing_mix", Geometry.vector4(pixel.slice(56, 60)))
	material.set_shader_parameter("environment_weight", _vec3(pixel, 60))
	draw.show()
	return true

func _images(folder: String, name: String, hashes: Array, count: int, mipmaps: int) -> Array[Image]:
	var images: Array[Image]
	if hashes.size() != count:
		return images
	for i in range(count):
		var path := folder.path_join(name % i)
		if FileAccess.get_sha256(path) != hashes[i]:
			return []
		var image := Geometry.read_dds_image(path, mipmaps)
		if image == null:
			return []
		images.append(image)
	return images

func _mesh(data: Dictionary, side_cap: bool) -> ArrayMesh:
	var count := 627 if side_cap else 1390
	if data.get("positions", []).size() != count * 3 or data.get("normals", []).size() != count * 3 or \
		data.get("uv", []).size() != count * 2 or data.get("tangents", []).size() != count * 4 or \
		data.get("colors", []).size() != count * 4 or data.get("indices", []).size() != (1332 if side_cap else 2640):
		return null
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var tints := PackedColorArray()
	var handedness := PackedFloat32Array()
	for i in range(count):
		vertices.append(_vec3(data.positions, 3 * i))
		normals.append(_vec3(data.normals, 3 * i))
		uvs.append(Vector2(data.uv[2 * i], data.uv[2 * i + 1]))
		var tint := Geometry.vector4(data.colors.slice(4 * i, 4 * i + 4)) / 255.0
		tints.append(Color(tint.x, tint.y, tint.z, tint.w))
		handedness.append(data.tangents[4 * i + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array(data.tangents)
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = tints
	arrays[Mesh.ARRAY_CUSTOM0] = handedness
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(data.indices)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
		Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh

func _vec3(words: Array, offset: int) -> Vector3:
	return Vector3(words[offset], words[offset + 1], words[offset + 2])

func _vectors(words: Array, offset: int) -> PackedVector3Array:
	return PackedVector3Array([_vec3(words, offset), _vec3(words, offset + 4),
		_vec3(words, offset + 8), _vec3(words, offset + 12)])
