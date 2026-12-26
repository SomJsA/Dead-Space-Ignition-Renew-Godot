extends SceneTree

const SHADER := preload("res://system_override_verified_draw.gdshader")
const SIZE := Vector2i(1280, 720)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or DisplayServer.get_name() == "headless":
		printerr("Usage with a GPU display driver: -- <verified draw directory>")
		quit(2)
		return
	var folder := args[0]
	var draw: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("draw.json")))
	var source := Image.new()
	if not draw is Dictionary or draw.get("material") != "CrackForeGrndGreen" or \
			source.load_dds_from_buffer(FileAccess.get_file_as_bytes(folder.path_join("material.dds"))) != OK:
		printerr("Verified System Override draw or local material is missing")
		quit(2)
		return
	var viewport := SubViewport.new()
	viewport.size = SIZE
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("original_material", ImageTexture.create_from_image(source))
	# Projection stores columns. Transposing the original row-vector matrices reverses the product.
	var camera_clip := _projection(draw.projection) * _projection(draw.view) * _projection(draw.xyz_world)
	material.set_shader_parameter("original_camera_clip", camera_clip)
	material.set_shader_parameter("fragment_gain", draw.fragment_gain)
	var mesh := MeshInstance3D.new()
	mesh.mesh = _mesh(draw)
	mesh.material_override = material
	mesh.custom_aabb = AABB(Vector3(-128, -128, -128), Vector3(256, 256, 256))
	viewport.add_child(mesh)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var gpu := viewport.get_texture().get_image()
	var report := _check_coverage(gpu, draw.screen_xy, draw.triangles)
	report["logic_step"] = draw.logic_step
	report["original_draw"] = draw.original_draw
	report["camera_clip_max_error"] = draw.clip_camera_max_error
	report["godot_clip_max_error"] = _clip_error(camera_clip, draw.original_clip)
	report["display_driver"] = DisplayServer.get_name()
	report["adapter"] = RenderingServer.get_video_adapter_name()
	report["adapter_api"] = RenderingServer.get_video_adapter_api_version()
	report["passed"] = report.coverage_iou >= 0.99 and report.shades >= 32 and \
			report.godot_clip_max_error < 0.00002 and not report.adapter.is_empty()
	report["passed"] = gpu.save_png(folder.path_join("gpu.png")) == OK and report.passed
	var output := FileAccess.open(folder.path_join("gpu-proof.json"), FileAccess.WRITE)
	if output == null:
		quit(2)
		return
	output.store_string(JSON.stringify(report, "\t") + "\n")
	output.close()
	print(JSON.stringify(report))
	quit(0 if report.passed else 1)

func _projection(rows: Array) -> Projection:
	var columns: Array[Vector4] = []
	for row: Array in rows:
		columns.append(Vector4(row[0], row[1], row[2], row[3]))
	return Projection(columns[0], columns[1], columns[2], columns[3])

func _clip_error(actual: Projection, original: Array) -> float:
	var error := 0.0
	var columns := [actual.x, actual.y, actual.z, actual.w]
	for x in 4:
		for y in 4:
			error = maxf(error, absf(columns[x][y] - original[x][y]))
	return error

func _mesh(draw: Dictionary) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices := PackedVector3Array()
	var texcoords := PackedVector2Array()
	for xyz: Array in draw.xyz:
		vertices.append(Vector3(xyz[0], xyz[1], xyz[2]))
	for uv: Array in draw.uv:
		texcoords.append(Vector2(uv[0], uv[1]))
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = texcoords
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(draw.triangles)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _check_coverage(gpu: Image, projected: Array, indices: Array) -> Dictionary:
	var mask := PackedByteArray()
	mask.resize(SIZE.x * SIZE.y)
	for at in range(0, indices.size(), 3):
		var a := _point(projected[int(indices[at])])
		var b := _point(projected[int(indices[at + 1])])
		var c := _point(projected[int(indices[at + 2])])
		if absf((b - a).cross(c - a)) <= 0.000001:
			continue
		var minimum := Vector2i(a.min(b).min(c).floor()).max(Vector2i.ZERO)
		var maximum := Vector2i(a.max(b).max(c).ceil()).min(SIZE)
		for y in range(minimum.y, maximum.y):
			for x in range(minimum.x, maximum.x):
				if Geometry2D.point_is_inside_triangle(Vector2(x + 0.5, y + 0.5), a, b, c):
					mask[y * SIZE.x + x] = 1
	var expected := 0
	var observed := 0
	var intersection := 0
	var shades := {}
	var bounds := gpu.get_used_rect()
	for y in SIZE.y:
		for x in SIZE.x:
			var covered := mask[y * SIZE.x + x] != 0
			var pixel := gpu.get_pixel(x, y)
			var rendered := pixel.a > 0.5
			expected += int(covered)
			observed += int(rendered)
			intersection += int(covered and rendered)
			if rendered:
				shades[pixel.to_rgba32()] = true
	var union := expected + observed - intersection
	return {"expected_pixels": expected, "gpu_pixels": observed, "intersection_pixels": intersection,
		"coverage_iou": float(intersection) / maxi(1, union), "shades": shades.size(),
		"bounds": [bounds.position.x, bounds.position.y, bounds.size.x, bounds.size.y]}

func _point(xy: Array) -> Vector2:
	return Vector2(xy[0], xy[1])
