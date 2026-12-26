extends RefCounted

const Layers := preload("res://system_override_draw_layers.gd")
const SHADER := preload("res://system_override_display_footer.gdshader")
const NAMES := ["footer-authored", "footer-emissive"]
const CAPACITY := 120
const PACKED_BYTES := 15
const SEGMENTS := 115
const RECORD_SLOT := 0xFFFFFFFC
const PROOF_DRAW := 485
const TRIM_BINDINGS := [0x2DF80, 0x2E430]

var visible_segments := 0
var _assets := []
var _meshes: Array[MeshInstance3D] = []
var _trim_assets: Array[ArrayMesh] = []
var _trim_meshes: Array[MeshInstance3D] = []
var _trim_texture: Texture2D
var visible_trim_draws := 0
var _selection: ImageTexture
var _last_bits := PackedByteArray()

static func create(folder: String, layout: Dictionary) -> RefCounted:
	var view := new()
	var part_first := 0
	for name: String in NAMES:
		var definition := folder.path_join(name + ".json")
		if not FileAccess.file_exists(definition):
			return null
		var part: Variant = JSON.parse_string(FileAccess.get_file_as_string(definition))
		if not part is Dictionary or not part.get("layout") is Dictionary:
			return null
		for key in ["path", "rows", "even_width", "tile_count"]:
			if part.layout.get(key) != layout.get(key):
				return null
		var filename := folder.path_join(name + ".dds")
		if FileAccess.get_sha256(filename) != part.get("dds_sha256"):
			return null
		var image := Layers.read_dds(filename)
		if image == null:
			return null
		var geometry: ArrayMesh = Layers.mesh(part)
		var data := geometry.surface_get_arrays(0)
		var segment_ids := PackedVector2Array()
		segment_ids.resize(part.xyz.size())
		var next_vertex := 0
		for slot: Dictionary in part.provenance:
			var count := int(slot.vertex_count)
			if int(slot.first_vertex) != next_vertex or count < 1 or next_vertex + count > segment_ids.size():
				return null
			var coord := (float(part_first) + 0.5) / CAPACITY
			for index in range(next_vertex, next_vertex + count):
				segment_ids[index] = Vector2(coord, 0.5)
			next_vertex += count
			part_first += 1
		if next_vertex != segment_ids.size():
			return null
		data[Mesh.ARRAY_TEX_UV2] = segment_ids
		var surface := ArrayMesh.new()
		surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		var texture := ImageTexture.create_from_image(image)
		view._assets.append({"mesh":surface, "map":texture})
		if name == "footer-emissive" and not view._load_trim(part, texture):
			return null
	return view if part_first == SEGMENTS else null

func _load_trim(part: Dictionary, texture: Texture2D) -> bool:
	if not part.has("trim_draws"):
		return true
	var draws: Variant = part.trim_draws
	if not draws is Array or draws.size() != TRIM_BINDINGS.size():
		return false
	for slot in TRIM_BINDINGS.size():
		var record: Variant = draws[slot]
		if not record is Dictionary or record.get("offset") != TRIM_BINDINGS[slot] or \
				not record.get("xyz") is Array or not record.get("uv") is Array or \
				not record.get("triangles") is Array or record.xyz.is_empty() or \
				record.xyz.size() != record.uv.size() or record.triangles.size() != [84, 156][slot]:
			return false
		_trim_assets.append(Layers.mesh(record))
	_trim_texture = texture
	return true

func attach(viewport: SubViewport, priority: int, pixel_center: Vector2) -> void:
	var mask := PackedByteArray()
	mask.resize(CAPACITY)
	_selection = ImageTexture.create_from_image(Image.create_from_data(CAPACITY, 1, false, Image.FORMAT_R8, mask))
	for asset: Dictionary in _assets:
		_meshes.append(_add_mesh(viewport, asset.mesh, asset.map, priority, pixel_center, true))
	for mesh in _trim_assets:
		_trim_meshes.append(_add_mesh(viewport, mesh, _trim_texture, priority + 1, pixel_center, false))

func _add_mesh(viewport: SubViewport, asset: ArrayMesh, texture: Texture2D, priority: int,
		pixel_center: Vector2, animated: bool) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.custom_aabb = AABB(Vector3(-128, -128, -128), Vector3(256, 256, 256))
	mesh.mesh = asset
	var material := Layers.material(SHADER, Projection(), texture, 1.0, pixel_center)
	material.set_shader_parameter("active_segments", _selection)
	material.set_shader_parameter("use_active_segments", animated)
	material.set_shader_parameter("original_opacity", 1.0 if animated else 0.7)
	material.render_priority = priority
	mesh.material_override = material
	mesh.hide()
	viewport.add_child(mesh)
	return mesh

func hide() -> void:
	visible_segments = 0
	for mesh in _meshes:
		mesh.hide()
	visible_trim_draws = 0
	for mesh in _trim_meshes:
		mesh.hide()

func warm_up(active: bool, clip: Projection, code_blend: bool) -> void:
	for mesh: MeshInstance3D in _meshes + _trim_meshes:
		mesh.material_override.set_shader_parameter("original_camera_clip", clip)
		mesh.material_override.set_shader_parameter("original_code_blend", code_blend)
		mesh.visible = active

func submit(data: PackedByteArray, at: int, camera: Projection, code_blend: bool) -> void:
	var selection := PackedByteArray()
	selection.resize(CAPACITY)
	var segments := 0
	for j in PACKED_BYTES:
		var encoded := data.decode_float(at + 112 + j * 4)
		if encoded < 0 or encoded > 255 or encoded != floorf(encoded):
			return
		var active := int(encoded)
		for bit in 8:
			if active & (1 << bit):
				var slot := 8 * j + bit
				if slot >= SEGMENTS:
					return
				selection[slot] = 255
				segments += 1
	if segments > 0:
		if selection != _last_bits:
			_selection.update(Image.create_from_data(CAPACITY, 1, false, Image.FORMAT_R8, selection))
			_last_bits = selection
		visible_segments = segments
		for mesh in _meshes:
			mesh.material_override.set_shader_parameter("original_camera_clip", camera)
			mesh.material_override.set_shader_parameter("original_code_blend", code_blend)
			mesh.show()
	var trim_bits := data.decode_float(at + 100)
	if not is_finite(trim_bits) or trim_bits < 0.0 or trim_bits > 3.0 or trim_bits != floorf(trim_bits):
		return
	for slot in _trim_meshes.size():
		var mesh := _trim_meshes[slot]
		if int(trim_bits) & (1 << slot):
			mesh.material_override.set_shader_parameter("original_camera_clip", camera)
			mesh.material_override.set_shader_parameter("original_code_blend", code_blend)
			mesh.show()
			visible_trim_draws += 1
