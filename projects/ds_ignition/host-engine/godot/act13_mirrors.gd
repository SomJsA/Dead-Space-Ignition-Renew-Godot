extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")
const Pointer = preload("res://act13_pointer_input.gd")
const MirrorOptics = preload("res://act13_mirror_optics.gd")
const CELL_COUNT := Feed.BOARD_COLUMNS * Feed.BOARD_ROWS
const MIRROR_TYPE := 2
const VERIFIED_OWNER := 0

const MIRROR_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform mat3 normal_correction;
uniform sampler2D original_base : repeat_enable, filter_linear;
uniform samplerCube original_detail : filter_linear_mipmap;
uniform samplerCube reflection_map : filter_linear;
uniform vec3 eye;
uniform vec3 directional[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
uniform vec3 reflection_tint;
uniform float diffuse_gain;
uniform float specular_exponent;
uniform float base_tint;
uniform float detail_gain;
varying vec3 world_position;
varying vec3 source_normal;

void vertex() {
	vec4 point = MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * (original_clip * point);
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
	world_position = point.xyz;
	source_normal = normalize(mat3(MODEL_MATRIX) * (normal_correction * NORMAL));
}

void fragment() {
	vec3 normal = normalize(source_normal);
	vec3 reflected = reflect(normalize(world_position - eye), normal);
	vec3 illumination = COLOR.rgb;
	vec3 reflection = texture(reflection_map, reflected).rgb;
	vec3 surface = texture(original_base, UV).rgb * base_tint
		+ texture(original_detail, reflected).rgb * detail_gain;
	for (int i = 0; i < 3; ++i) {
		illumination += clamp(directional_colors[i] * dot(normal, directional[i]), 0.0, 1.0);
	}
	for (int i = 0; i < 2; ++i) {
		vec3 light_dir = normalize((point_positions[i] - world_position) * point_scales[i]);
		illumination += clamp(point_colors[i] * dot(normal, light_dir), 0.0, 1.0);
		reflection += point_colors[i] * pow(clamp(dot(reflected, light_dir), 0.0, 1.0), specular_exponent);
	}
	ALBEDO = surface * illumination * diffuse_gain + reflection * reflection_tint;
}
"""

var poses: Dictionary = {}
var _reference := Vector2i.ZERO
var _reference_angle := 0.0
var _pivot := Vector3.ZERO
var _pitch := Vector2.ZERO
var _parts: Array[Dictionary] = []
var _optics: MirrorOptics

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
	var lighting := _load_materials(path, data)
	if not lighting.is_empty():
		meshes = lighting.meshes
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
		if lighting.is_empty():
			material.shader = shader
			material.set_shader_parameter("original_scissor", Vector4(0, 0, Geometry.SIZE.x, Geometry.SIZE.y))
			material.set_shader_parameter("sample_base", true)
			material.set_shader_parameter("apply_model_matrix", true)
		else:
			_apply_material(material, lighting, part.mesh)
		material.set_shader_parameter("original_clip", camera)
		material.set_shader_parameter("original_base", textures[part.texture])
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
	if FileAccess.file_exists(path.path_join("mirror-optics.json")):
		var optics := MirrorOptics.new()
		if optics.configure(path, data.mesh_sha256, camera, viewport):
			_optics = optics
		else:
			printerr("Invalid Act 13 mirror optical layers")
	if not lighting.is_empty():
		print("HLEIG_ACT13_MIRROR_MATERIAL_READY parts=%d profiles=%d" % [parts.size(), lighting.profiles.size()])
	return true

func _load_materials(root: String, base: Dictionary) -> Dictionary:
	var manifest_path := root.path_join("mirror-material.json")
	if not FileAccess.file_exists(manifest_path):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	var mesh_path := root.path_join("mirror-material.glb")
	if (not data is Dictionary or data.get("schema") != 1 or data.get("base_model_sha256") != base.mesh_sha256
			or FileAccess.get_sha256(mesh_path) != data.get("model_sha256")
			or not data.has_all(["parts", "profiles", "authored_cube", "scene_cubes"])):
		printerr("Invalid Act 13 mirror material")
		return {}
	var meshes := Geometry.import_meshes(mesh_path)
	const MESH_FORMAT := Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV
	for part: Dictionary in base.parts:
		var mesh: Mesh = meshes.get(part.mesh)
		var row: Dictionary = data.parts.get(part.mesh, {})
		if (mesh == null or mesh.get_surface_count() != 1 or mesh.surface_get_format(0) & MESH_FORMAT != MESH_FORMAT
				or not row.has_all(["profile", "normal_correction"]) or not data.profiles.has(row.profile)):
			return {}
	if data.authored_cube.faces.size() != 6:
		return {}
	var faces: Array[Image] = []
	for index in range(6):
		var row: Dictionary = data.authored_cube.faces[index]
		var face := root.path_join("mirror-detail-%d.dds" % index)
		if FileAccess.get_sha256(face) != row.get("sha256"):
			return {}
		var image := Geometry.read_dds_image(face, 8)
		if image == null or image.get_size() != Vector2i(256, 256):
			return {}
		faces.append(image)
	var detail := Cubemap.new()
	if detail.create_from_images(faces) != OK:
		return {}
	var environments := {}
	for key in ["component", "shell"]:
		var row: Dictionary = data.scene_cubes.get(key, {})
		var path := root.path_join("mirror-environment-%s.rgba" % key)
		if FileAccess.get_sha256(path) != row.get("sha256") or row.get("size") != 64:
			return {}
		var environment := Geometry.cubemap_from_rgba(FileAccess.get_file_as_bytes(path), 64)
		if environment == null:
			return {}
		environments[key] = environment
	var shader := Shader.new()
	shader.code = MIRROR_SHADER
	return {"meshes": meshes, "parts": data.parts, "profiles": data.profiles,
		"detail": detail, "environments": environments, "shader": shader}

func _apply_material(material: ShaderMaterial, lighting: Dictionary, name: String) -> void:
	var part: Dictionary = lighting.parts[name]
	var profile: Dictionary = lighting.profiles[part.profile]
	var basis: Array = part.normal_correction
	material.shader = lighting.shader
	material.set_shader_parameter("normal_correction", Basis(Geometry.vector3(basis[0]),
		Geometry.vector3(basis[1]), Geometry.vector3(basis[2])))
	material.set_shader_parameter("reflection_map", lighting.environments[part.profile])
	material.set_shader_parameter("original_detail", lighting.detail)
	material.set_shader_parameter("base_tint", profile.base_tint)
	material.set_shader_parameter("detail_gain", profile.detail_gain)
	Geometry.set_material_lights(material, profile)

func pick_cell(pixel: Vector2, camera: Projection) -> Vector2i:
	var origin := _pivot - Vector3(_reference.x * _pitch.x, _reference.y * _pitch.y, 0.0)
	return Pointer.pick(pixel, camera, origin, _pitch)

func update_scan_phases(feed: Feed) -> bool:
	return _optics != null and not poses.is_empty() and _optics.apply_scan_phases(poses, feed.mirror_scan_phases())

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
		if _optics != null:
			_optics.place(instance, Vector3(offset.x, offset.y, 0.0))
		instance += 1
	for part in _parts:
		part.batch.visible_instance_count = instance
	if _optics != null:
		_optics.show_instances(instance)
	return true

static func _projection(columns: Array) -> Projection:
	return Projection(Geometry.vector4(columns[0]), Geometry.vector4(columns[1]),
		Geometry.vector4(columns[2]), Geometry.vector4(columns[3]))
