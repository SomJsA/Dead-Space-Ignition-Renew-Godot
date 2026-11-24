extends SceneTree

const RayLayer = preload("res://act13_world_rays.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Expected world replay and output report paths")
		quit(2)
		return
	var result: Dictionary = await verify(args[0], args[1].get_base_dir())
	if result.is_empty():
		quit(1)
		return
	var file := FileAccess.open(args[1], FileAccess.WRITE)
	if file == null:
		quit(1)
		return
	file.store_line(JSON.stringify(result, "\t"))
	file.close()
	print("Verified %d original Act 13 updates through Godot" % result.original_updates)
	quit()

func verify(path: String, output: String) -> Dictionary:
	var fixture = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not fixture is Dictionary or fixture.frames.is_empty():
		printerr("Missing world-space fixture")
		return {}
	var camera: Array = fixture.camera
	var layer := RayLayer.new()
	layer.camera = Projection(vector(camera[0]), vector(camera[1]), vector(camera[2]), vector(camera[3]))
	layer.viewport_pixels = Vector2(fixture.viewport[0], fixture.viewport[1])
	var view := SubViewport.new()
	view.size = Vector2i(layer.viewport_pixels)
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child.call_deferred(view)
	view.add_child(layer)
	var expected_error := 0.0
	var overlaps := 0
	var pairs := 0
	var observed_legs := 0
	var rendered: Array[Dictionary] = []
	var sparse: bool = fixture.source == "sparse_log_3_decimal"
	var has_gpu := DisplayServer.get_name() != "headless"
	var incomplete: Dictionary = fixture.frames[0].duplicate(true)
	incomplete["scene"] = "test"
	incomplete.world[1].clear()
	if layer.apply_update(incomplete):
		printerr("Incomplete runtime update was accepted")
		return {}
	for frame: Dictionary in fixture.frames:
		if not layer.apply_update(frame, sparse):
			printerr("Godot rejected valid ray update ", frame.epoch)
			return {}
		pairs += int(not frame.world[0].is_empty() and not frame.world[1].is_empty())
		for beam in range(frame.projected.size()):
			var points: PackedVector2Array = layer.projected[beam]
			var reference: Array = frame.projected[beam]
			if points.size() != reference.size() * 2:
				return {}
			observed_legs += reference.size()
			for i in range(reference.size()):
				var segment: Array = reference[i]
				expected_error = maxf(expected_error, maxf(
					points[i * 2].distance_to(Vector2(segment[0], segment[1])),
					points[i * 2 + 1].distance_to(Vector2(segment[2], segment[3]))))
		var key := str(int(frame.epoch))
		if has_gpu and fixture.selected.has(key):
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var image := view.get_texture().get_image()
			var sample := verify_pixels(image, layer.projected)
			if sample.is_empty():
				return {}
			overlaps += int(sample.overlap_fallbacks)
			var label: String = fixture.selected[key]
			if not label.is_valid_identifier() or image.save_png(output.path_join("world-rays-%s.png" % label)) != OK:
				return {}
			rendered.append({"epoch": int(frame.epoch), "label": label, "ray_legs": sample.ray_legs})
	if expected_error > 0.001 or layer.apply_update(fixture.frames.back(), sparse):
		printerr("Projection differs from source camera or duplicate updates were accepted")
		return {}
	layer.retire_scene()
	if (not layer.projected[0].is_empty() or not layer.projected[1].is_empty()
			or layer.apply_update(fixture.frames.back(), sparse)):
		printerr("Retired scene still has geometry")
		return {}
	if has_gpu:
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if view.get_texture().get_image().get_used_rect().has_area():
			printerr("Raster retained the retired scene")
			return {}
	return {"engine": Engine.get_version_info().string, "source": fixture.source,
		"camera_sources": fixture.camera_captures, "maximum_camera_shift": fixture.maximum_camera_shift,
		"original_updates": fixture.frames.size(), "complete_paired_updates": pairs,
		"projected_legs": observed_legs, "maximum_endpoint_error_px": expected_error,
		"gpu_verified": has_gpu, "gpu_overlap_fallbacks": overlaps, "rasterized_updates": rendered,
		"incomplete_rejected": true, "duplicate_rejected": true, "retired_scene_cleared": true}

func verify_pixels(image: Image, beams: Array[PackedVector2Array]) -> Dictionary:
	var fallbacks := 0
	var lengths := []
	for beam in range(beams.size()):
		var points := beams[beam]
		@warning_ignore("integer_division")
		lengths.append(points.size() / 2)
		for i in range(0, points.size(), 2):
			for weight: float in [0.2, 0.5, 0.8]:
				var location := points[i].lerp(points[i + 1], weight)
				if sample_exists(image, location, RayLayer.RAY_COLORS[beam]):
					continue
				# The second line can cover the first where the two paths cross.
				if beam == 0 and sample_exists(image, location, RayLayer.RAY_COLORS[1]):
					fallbacks += 1
					continue
				printerr("Missing original ray sample near ", location)
				return {}
	return {"ray_legs": lengths, "overlap_fallbacks": fallbacks}

func sample_exists(image: Image, point: Vector2, color: Color) -> bool:
	var center := Vector2i(point.floor())
	for y in range(maxi(0, center.y - 2), mini(image.get_height(), center.y + 3)):
		for x in range(maxi(0, center.x - 2), mini(image.get_width(), center.x + 3)):
			var pixel := image.get_pixel(x, y)
			if pixel.a > 0.9 and absf(pixel.r - color.r) + absf(pixel.g - color.g) < 0.08:
				return true
	return false

func vector(values: Array) -> Vector4:
	return Vector4(values[0], values[1], values[2], values[3])
