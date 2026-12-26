extends MultiMeshInstance3D

const Geometry := preload("res://act13_captured_geometry.gd")
const DigitShader := preload("res://trace_route_field_digits.gdshader")
const INSTANCES_PER_MESH := 128
const ADDITIONAL_MESHES := 8
const MAX_MATERIAL_BATCHES := 16

var _material: ShaderMaterial
var _mesh_batches: Dictionary = {}
var _mesh_sources: Dictionary
var _digit_texture: Texture2D
var _scan_texture: Texture2D
var _material_peers: Array

func configure(folder: String, source: Dictionary) -> bool:
	var path := folder.path_join("scene-field-digits.glb")
	if FileAccess.get_sha256(path) != source.get("mesh_sha256"):
		return false
	var meshes := Geometry.import_meshes(path)
	var digits: Mesh = meshes.get("field_digits")
	if digits == null:
		return false
	var atlas_receipt: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("live-rail.json")))
	var atlas_path := folder.path_join("track-reference.dds")
	var scan_path := folder.path_join("scan-mask.png")
	if (not atlas_receipt is Dictionary or FileAccess.get_sha256(atlas_path) != atlas_receipt.get("texture_sha256")
			or FileAccess.get_sha256(scan_path) != atlas_receipt.get("scan_sha256")):
		return false
	var atlas := Geometry.read_dds_image(atlas_path)
	var scan := Image.load_from_file(scan_path)
	if atlas == null or scan == null or scan.is_empty():
		return false
	_configure_batches(meshes, ImageTexture.create_from_image(atlas), ImageTexture.create_from_image(scan))
	return true

func _configure_batches(meshes: Dictionary, atlas: Texture2D, scan: Texture2D) -> void:
	_mesh_sources = meshes
	_digit_texture = atlas
	_scan_texture = scan
	_material = ShaderMaterial.new()
	_material.shader = DigitShader
	_material.render_priority = -12
	_material.set_shader_parameter("digit_atlas", atlas)
	_material.set_shader_parameter("scan_mask", scan)
	_add_batch(0, self, meshes["field_digits"])
	for variant in range(1, ADDITIONAL_MESHES + 1):
		var variant_mesh: Mesh = meshes.get("field_digits_%d" % variant)
		if variant_mesh != null:
			var instance := MultiMeshInstance3D.new()
			add_child(instance)
			_add_batch(variant, instance, variant_mesh)

func _add_batch(variant: int, instance: MultiMeshInstance3D, mesh: Mesh) -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = INSTANCES_PER_MESH
	batch.visible_instance_count = 0
	instance.material_override = _material
	instance.custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	instance.multimesh = batch
	_mesh_batches[variant] = batch

func apply_exchange(report: Dictionary, field_rect: Array) -> bool:
	var batches: Array = report.get("batches", [report])
	if batches.size() > MAX_MATERIAL_BATCHES or batches.is_empty():
		batches = [{}]
	var active := _apply_material_batch(batches[0], field_rect)
	while _material_peers.size() + 1 < batches.size():
		var peer: Variant = get_script().new()
		peer._configure_batches(_mesh_sources, _digit_texture, _scan_texture)
		add_child(peer)
		_material_peers.append(peer)
	for i in range(_material_peers.size()):
		var peer: Variant = _material_peers[i]
		if i + 1 < batches.size():
			active = peer._apply_material_batch(batches[i + 1], field_rect) or active
		else:
			peer._clear_instances()
	return active

func _clear_instances() -> void:
	for batch: MultiMesh in _mesh_batches.values():
		batch.visible_instance_count = 0

func _apply_material_batch(report: Dictionary, field_rect: Array) -> bool:
	_clear_instances()
	var instances: Array = report.get("instances", [])
	var variants: Array = report.get("mesh_variants", [])
	var uv: Array = report.get("uv", [])
	var mix_values: Array = report.get("mix", [])
	if (instances.is_empty() or instances.size() > INSTANCES_PER_MESH * (ADDITIONAL_MESHES + 1) or uv.size() != 24 or mix_values.size() != 9
			or (not variants.is_empty() and variants.size() != instances.size())
			or field_rect.size() != 4 or float(field_rect[2]) <= float(field_rect[0])
			or float(field_rect[3]) <= float(field_rect[1])):
		return false
	var camera: Projection
	var counts := PackedInt32Array()
	counts.resize(ADDITIONAL_MESHES + 1)
	for index in range(instances.size()):
		var columns: Array = instances[index].get("columns", [])
		if columns.size() != 32:
			return false
		var world := _matrix(columns, 16)
		var world_transform := Transform3D(Basis(Vector3(world.x.x, world.x.y, world.x.z),
			Vector3(world.y.x, world.y.y, world.y.z), Vector3(world.z.x, world.z.y, world.z.z)),
			Vector3(world.w.x, world.w.y, world.w.z))
		if not world_transform.is_finite() or absf(world_transform.basis.determinant()) < 0.000001:
			return false
		var actual := _matrix(columns, 0)
		if index == 0:
			camera = actual * world.inverse()
		elif not _same_matrix(camera * world, actual):
			return false
		var variant := 0 if variants.is_empty() else int(variants[index])
		var batch: MultiMesh = _mesh_batches.get(variant)
		if batch != null:
			if counts[variant] >= INSTANCES_PER_MESH:
				return false
			batch.set_instance_transform(counts[variant], world_transform)
			counts[variant] += 1
	var rows := PackedVector3Array()
	for offset in range(0, 24, 4):
		rows.append(Geometry.vector3(uv.slice(offset, offset + 3)))
	_material.set_shader_parameter("uv_rows", rows)
	_material.set_shader_parameter("source_camera", camera)
	_material.set_shader_parameter("field_rect", Geometry.vector4(field_rect))
	_material.set_shader_parameter("gain", Geometry.vector3(mix_values.slice(0, 3)))
	_material.set_shader_parameter("backing_color", Geometry.vector3(mix_values.slice(3, 6)))
	_material.set_shader_parameter("tint_color", Geometry.vector3(mix_values.slice(6, 9)))
	_material.set_shader_parameter("alpha_reference", float(report.get("alpha_reference", 1.0)))
	for variant: int in _mesh_batches:
		_mesh_batches[variant].visible_instance_count = counts[variant]
	return true

func _matrix(values: Array, offset: int) -> Projection:
	return Projection(
		Vector4(float(values[offset]), float(values[offset + 1]), float(values[offset + 2]), float(values[offset + 3])),
		Vector4(float(values[offset + 4]), float(values[offset + 5]), float(values[offset + 6]), float(values[offset + 7])),
		Vector4(float(values[offset + 8]), float(values[offset + 9]), float(values[offset + 10]), float(values[offset + 11])),
		Vector4(float(values[offset + 12]), float(values[offset + 13]), float(values[offset + 14]), float(values[offset + 15])))


func _same_matrix(a: Projection, b: Projection) -> bool:
	for column in range(4):
		var error: Vector4 = (a[column] - b[column]).abs()
		if not error.is_finite() or maxf(maxf(error.x, error.y), maxf(error.z, error.w)) > 0.008:
			return false
	return true
