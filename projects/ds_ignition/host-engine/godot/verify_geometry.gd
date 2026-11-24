extends SceneTree

const CapturedGeometry = preload("res://act13_captured_geometry.gd")

# Validate original object-space geometry independently of the guest renderer.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or args.size() > 5:
		printerr("Expected GLB, geometry manifest, report, optional projection image and texture manifest")
		quit(2)
		return
	var result := validate(args[0], args[1])
	if result.is_empty():
		quit(1)
		return
	if args.size() >= 4:
		var textures := args[4] if args.size() == 5 else ""
		var projected: Dictionary = await render_projection(args[0], args[1], args[3], textures)
		if projected.is_empty():
			quit(1)
			return
		result["render_projection"] = projected
	var file := FileAccess.open(args[2], FileAccess.WRITE)
	if file == null:
		printerr("Cannot write the Godot geometry report")
		quit(1)
		return
	file.store_line(JSON.stringify(result, "\t"))
	file.close()
	print("Godot imported %d original mesh streams" % result.meshes)
	quit()

func validate(glb_path: String, manifest_path: String) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or FileAccess.get_sha256(glb_path) != manifest.mesh_library_sha256:
		printerr("Geometry manifest does not match GLB")
		return {}
	var state := GLTFState.new()
	var document := GLTFDocument.new()
	if document.append_from_file(glb_path, state) != OK:
		printerr("Godot rejected the GLB")
		return {}
	var scene := document.generate_scene(state)
	if scene == null:
		printerr("Godot could not instantiate the GLB")
		return {}

	var by_name := {}
	for node: Node in scene.find_children("*", "MeshInstance3D", true, false):
		by_name[String(node.name)] = node
	var vertices := 0
	var triangles := 0
	var reversed_winding := 0
	var verified_uv_meshes := 0
	var names := {}
	for record: Dictionary in manifest.meshes:
		var mesh_name: String = record.mesh
		if not by_name.has(mesh_name) or names.has(mesh_name):
			printerr("Missing or repeated imported node: ", mesh_name)
			scene.free()
			return {}
		names[mesh_name] = true
		var resource: Mesh = by_name[mesh_name].mesh
		var arrays := resource.surface_get_arrays(0)
		var count: int = arrays[Mesh.ARRAY_VERTEX].size()
		var indices: int = arrays[Mesh.ARRAY_INDEX].size()
		if count != int(record.vertices) or indices != int(record.triangles) * 3:
			printerr("Vertex or index count differs: ", mesh_name)
			scene.free()
			return {}
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index_array: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if sha256(positions.to_byte_array()) != record.position_le_sha256:
			printerr("Original positions differ: ", mesh_name)
			scene.free()
			return {}
		if record.has("uv_le_sha256"):
			var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			if uv.size() != count or sha256(uv.to_byte_array()) != record.uv_le_sha256:
				printerr("Original texture coordinates differ: ", mesh_name)
				scene.free()
				return {}
			verified_uv_meshes += 1
		if sha256(index_array.to_byte_array()) != record.triangle_index_le32_sha256:
			# glTF and Godot use opposite front-face winding conventions.
			for index in range(0, index_array.size(), 3):
				var swap := index_array[index + 1]
				index_array[index + 1] = index_array[index + 2]
				index_array[index + 2] = swap
			if sha256(index_array.to_byte_array()) != record.triangle_index_le32_sha256:
				printerr("Original triangles differ: ", mesh_name)
				scene.free()
				return {}
			reversed_winding += 1
		vertices += count
		triangles += indices / 3
	scene.free()
	if by_name.size() != names.size() or names.size() != int(manifest.mesh_count):
		printerr("Imported geometry library has unexpected nodes")
		return {}
	return {"engine": Engine.get_version_info().string,
		"meshes": names.size(), "vertices": vertices, "triangles": triangles,
		"meshes_with_godot_winding_conversion": reversed_winding,
		"meshes_with_exact_uv": verified_uv_meshes,
		"glb_sha256": manifest.mesh_library_sha256,
		"source_frame": manifest.frame, "scope": "Godot geometry import and exact position/index/selected UV comparison"}

func sha256(data: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(data)
	return context.finish().hex_encode()

func render_projection(glb_path: String, manifest_path: String, output: String, texture_path: String) -> Dictionary:
	var capture := CapturedGeometry.build(glb_path, manifest_path, texture_path)
	if capture.is_empty():
		return {}
	var target: SubViewport = capture.viewport
	root.add_child(target)
	target.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var expected := Rect2i()
	var region: Rect2i = capture.region
	var allowed := Image.create_empty(region.size.x, region.size.y, false, Image.FORMAT_L8)
	for draw_bounds: Rect2i in capture.bounds:
		expected = expected.merge(draw_bounds) if expected.has_area() else draw_bounds
		allowed.fill_rect(draw_bounds, Color.WHITE)
	var materials: Array[ShaderMaterial] = capture.materials

	for frame in range(3):
		await RenderingServer.frame_post_draw
	var image := target.get_texture().get_image().get_region(region)
	var actual := Rect2i()
	var pixels := 0
	var outside := 0
	var pixels_by_strip := [0, 0]
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var color := image.get_pixel(x, y)
			if color.r > 0.6 and color.r > color.b + 0.3:
				actual = actual.merge(Rect2i(x, y, 1, 1)) if pixels else Rect2i(x, y, 1, 1)
				pixels += 1
				pixels_by_strip[int(y >= CapturedGeometry.STRIP_SCISSORS[1].position.y)] += 1
				if allowed.get_pixel(x, y).r == 0.0:
					outside += 1
	var min_delta := (actual.position - expected.position).abs()
	var max_delta := (actual.end - expected.end).abs()
	var paired: bool = capture.strips_drawn[1] > 0
	if pixels < 2000 or not expected.encloses(actual) or outside != 0 \
			or pixels_by_strip[0] == 0 or (paired and pixels_by_strip[1] == 0):
		printerr("Projection range differs. Actual ", actual, ", original bounds ", expected, ", pixels ", pixels, ", outside ", outside)
		target.queue_free()
		return {}
	var texture_changes := 0
	var texture_outside := 0
	var texture_changes_by_strip := [0, 0]
	if capture.texture_count > 0:
		for material in materials:
			material.set_shader_parameter("sample_base", true)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var neutral := image
		image = target.get_texture().get_image().get_region(region)
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				if image.get_pixel(x, y) != neutral.get_pixel(x, y):
					texture_changes += 1
					texture_changes_by_strip[int(y >= CapturedGeometry.STRIP_SCISSORS[1].position.y)] += 1
					if allowed.get_pixel(x, y).r == 0.0:
						texture_outside += 1
		if texture_changes < 2000 or texture_outside != 0 or texture_changes_by_strip[0] == 0 \
				or (paired and texture_changes_by_strip[1] == 0):
			printerr("Unexpected texture sampling footprint: ", texture_changes, ", outside: ", texture_outside)
			target.queue_free()
			return {}
	if image.save_png(output) != OK:
		printerr("Cannot save projection image")
		target.queue_free()
		return {}
	target.queue_free()
	return {"projected_draws": materials.size(), "covered_pixels": pixels,
		"projected_draws_by_strip": capture.strips_drawn, "covered_pixels_by_strip": pixels_by_strip,
		"shared_meshes_between_strips": capture.shared_meshes,
		"texture_changes_by_strip": texture_changes_by_strip,
		"out_of_original_guard_pixels": outside,
		"guard_edge_delta_ltrb_px": [min_delta.x, min_delta.y, max_delta.x, max_delta.y],
		"observed_bounds_xywh": [actual.position.x, actual.position.y, actual.size.x, actual.size.y],
		"archive_bounds_xywh": [expected.position.x, expected.position.y, expected.size.x, expected.size.y],
		"bound_textures": capture.texture_count, "texturing_changed_pixels": texture_changes,
		"texturing_out_of_original_guard_pixels": texture_outside,
		"scope": "Verified clip transforms and optional original base texture sampling"}
