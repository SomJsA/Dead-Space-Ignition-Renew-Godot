extends MultiMeshInstance3D

const Geometry := preload("res://act13_captured_geometry.gd")
const SparkShader := preload("res://trace_route_field_sparks.gdshader")
const EmissionShader := preload("res://trace_route_field_spark_emission.gdshader")
const MAXIMUM_INSTANCES := 256

var _material: ShaderMaterial
var _emission := false

func configure(folder: String, source: Dictionary) -> bool:
	var mesh_path := folder.path_join("scene-field-spark.glb")
	var atlas_path := folder.path_join("scene-field-spark.dds")
	if (FileAccess.get_sha256(mesh_path) != source.get("mesh_sha256")
			or FileAccess.get_sha256(atlas_path) != source.get("texture_sha256")):
		return false
	var mesh: Mesh = Geometry.import_meshes(mesh_path).get("field_spark")
	var atlas := Geometry.read_dds_image(atlas_path, 5)
	if mesh == null or atlas == null:
		return false
	_configure_renderer(mesh, ImageTexture.create_from_image(atlas), SparkShader)
	return true

func configure_emission(source: MultiMeshInstance3D) -> void:
	var material := source.material_override as ShaderMaterial
	_emission = true
	_configure_renderer(source.multimesh.mesh, material.get_shader_parameter("spark_atlas"), EmissionShader)

func _configure_renderer(mesh: Mesh, atlas: Texture2D, shader: Shader) -> void:
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.render_priority = 8
	_material.set_shader_parameter("spark_atlas", atlas)
	material_override = _material
	custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	multimesh.instance_count = MAXIMUM_INSTANCES
	multimesh.visible_instance_count = 0

func apply_exchange(report: Dictionary, field_rect: Array) -> bool:
	multimesh.visible_instance_count = 0
	var instances: Array = report.get("instances", [])
	if (instances.is_empty() or instances.size() > MAXIMUM_INSTANCES or field_rect.size() != 4
			or float(field_rect[2]) <= float(field_rect[0]) or float(field_rect[3]) <= float(field_rect[1])):
		return false
	var gain := float(report.get("gain", NAN))
	var threshold := float(report.get("alpha_reference", NAN))
	if not is_finite(gain) or not is_finite(threshold):
		return false
	var camera: Projection
	for index in instances.size():
		var row: Array = instances[index]
		if row.size() != 2 or not row[1] is Array or row[1].size() != 32:
			return false
		var alpha := float(row[0])
		if not is_finite(alpha) or alpha < 0.0 or alpha > 1.0:
			return false
		var columns: Array = row[1]
		var world := Geometry.projection(columns, 16)
		var transform := Transform3D(Basis(Vector3(world.x.x, world.x.y, world.x.z),
			Vector3(world.y.x, world.y.y, world.y.z), Vector3(world.z.x, world.z.y, world.z.z)),
			Vector3(world.w.x, world.w.y, world.w.z))
		if not transform.is_finite() or absf(transform.basis.determinant()) < 0.000001:
			return false
		var clip := Geometry.projection(columns, 0)
		if index == 0:
			camera = clip * world.inverse()
		elif not _same_matrix(camera * world, clip):
			return false
		multimesh.set_instance_transform(index, transform)
		multimesh.set_instance_custom_data(index, Color(alpha, 0.0, 0.0, 0.0))
	_material.set_shader_parameter("source_camera", camera)
	_material.set_shader_parameter("alpha_reference", threshold)
	if _emission:
		_material.set_shader_parameter("native_eye", Geometry.vector3(report.eye))
		_material.set_shader_parameter("distance_fade", Vector2(report.fade[0], report.fade[1]))
	else:
		_material.set_shader_parameter("field_rect", Geometry.vector4(field_rect))
		_material.set_shader_parameter("gain", gain)
	multimesh.visible_instance_count = instances.size()
	return true

func _same_matrix(a: Projection, b: Projection) -> bool:
	for column in range(4):
		var error: Vector4 = (a[column] - b[column]).abs()
		if not error.is_finite() or maxf(maxf(error.x, error.y), maxf(error.z, error.w)) > 0.008:
			return false
	return true
