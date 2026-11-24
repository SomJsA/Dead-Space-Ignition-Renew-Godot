extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")
const Pointer = preload("res://act13_pointer_input.gd")
const CELL_COUNT := Feed.BOARD_COLUMNS * Feed.BOARD_ROWS
const MIRROR_TYPE := 2
const VERIFIED_OWNER := 0

var poses: Dictionary = {}
var _reference := Vector2i.ZERO
var _reference_angle := 0.0
var _pivot := Vector3.ZERO
var _pitch := Vector2.ZERO
var _parts: Array[Dictionary] = []

func configure(path: String, viewport: SubViewport) -> bool:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("mirror-manifest.json")))
	if not data is Dictionary or data.get("schema") != 1 or not data.has_all([
			"mesh_sha256", "textures", "reference_cell", "reference_radians", "pivot", "pitch", "camera", "parts"]):
		return false
	var glb_path := path.path_join("mirror.glb")
	if FileAccess.get_sha256(glb_path) != data.mesh_sha256 or data.parts.size() != 5:
		return false
	var meshes := Geometry.import_meshes(glb_path)
	var camera := _projection(data.camera)
	if meshes.size() != data.parts.size() or not is_finite(camera.determinant()) or is_zero_approx(camera.determinant()):
		return false
	_reference = Vector2i(data.reference_cell[0], data.reference_cell[1])
	_reference_angle = data.reference_radians
	_pivot = Vector3(data.pivot[0], data.pivot[1], data.pivot[2])
	_pitch = Vector2(data.pitch[0], data.pitch[1])
	if not _pitch.is_finite() or not _pivot.is_finite() or not is_finite(_reference_angle) \
			or _pitch.x <= 0 or _pitch.y >= 0:
		return false

	var textures := {}
	for filename: String in data.textures:
		if filename.get_file() != filename or not filename.begins_with("fore_") or not filename.ends_with(".dds"):
			return false
		var dds := path.path_join(filename)
		if FileAccess.get_sha256(dds) != data.textures[filename]:
			return false
		var texture := Geometry.import_base_texture(dds)
		if texture == null:
			return false
		textures[filename] = texture

	var shader := Shader.new()
	shader.code = Geometry.CAPTURE_SHADER
	var parts: Array[Dictionary] = []
	for part: Dictionary in data.parts:
		var mesh: Mesh = meshes.get(part.mesh)
		if mesh == null or mesh.get_surface_count() != 1 or not textures.has(part.texture) \
				or (mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TEX_UV) == 0:
			return false
		var world := _projection(part.world_at_reference)
		var transform := Transform3D(
			Basis(Vector3(world.x.x, world.x.y, world.x.z), Vector3(world.y.x, world.y.y, world.y.z),
				Vector3(world.z.x, world.z.y, world.z.z)), Vector3(world.w.x, world.w.y, world.w.z))
		if not transform.is_finite() or not is_equal_approx(world.w.w, 1.0):
			return false
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("original_clip", camera)
		material.set_shader_parameter("original_scissor", Vector4(0, 0, Geometry.SIZE.x, Geometry.SIZE.y))
		material.set_shader_parameter("original_base", textures[part.texture])
		material.set_shader_parameter("sample_base", true)
		material.set_shader_parameter("apply_model_matrix", true)
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = mesh
		batch.instance_count = CELL_COUNT
		batch.visible_instance_count = 0
		parts.append({"batch": batch, "base": transform, "material": material})
	for part in parts:
		var node := MultiMeshInstance3D.new()
		node.multimesh = part.batch
		node.material_override = part.material
		node.extra_cull_margin = 10000
		viewport.add_child(node)
	_parts = parts
	return true

func pick_cell(pixel: Vector2, camera: Projection) -> Vector2i:
	var origin := _pivot - Vector3(_reference.x * _pitch.x, _reference.y * _pitch.y, 0.0)
	return Pointer.pick(pixel, camera, origin, _pitch)

func update(event: Dictionary) -> bool:
	var next_poses := {}
	if event.phase == Feed.FRAME and event.has("board_cells"):
		var cells: PackedByteArray = event.board_cells
		if cells.size() == CELL_COUNT * Feed.CELL_SIZE:
			for index in range(CELL_COUNT):
				var offset := index * Feed.CELL_SIZE
				if cells[offset] == MIRROR_TYPE and cells.decode_s8(offset + 1) == VERIFIED_OWNER:
					var angle := cells.decode_float(offset + 4)
					if is_finite(angle):
						next_poses[index] = angle
	if next_poses == poses:
		return false
	poses = next_poses
	var instance := 0
	for index: int in poses:
		@warning_ignore("integer_division")
		var cell := Vector2i(index % Feed.BOARD_COLUMNS, index / Feed.BOARD_COLUMNS)
		var offset := Vector2(cell - _reference) * _pitch
		var rotation := Basis(Vector3(0, 0, 1), float(poses[index]) - _reference_angle)
		var actor_offset := Transform3D(rotation, _pivot + Vector3(offset.x, offset.y, 0) - rotation * _pivot)
		for part in _parts:
			part.batch.set_instance_transform(instance, actor_offset * part.base)
		instance += 1
	for part in _parts:
		part.batch.visible_instance_count = instance
	return true

static func _projection(columns: Array) -> Projection:
	return Projection(Geometry.vector4(columns[0]), Geometry.vector4(columns[1]),
		Geometry.vector4(columns[2]), Geometry.vector4(columns[3]))
