extends "res://system_override_verify_gpu_draw.gd"

const Layers := preload("res://system_override_draw_layers.gd")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or DisplayServer.get_name() == "headless":
		printerr("Usage with a GPU display driver: -- <verified display directory>")
		quit(2)
		return
	var folder := args[0]
	var sample: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("display.json")))
	if not sample is Dictionary or sample.get("parts", []).size() != 5 or sample.get("tiles", []).is_empty():
		printerr("Missing verified System Override display inputs")
		quit(2)
		return
	var textures := Layers.textures(folder)
	if textures.is_empty():
		printerr("Missing original System Override textures")
		quit(2)
		return
	var grid_viewport := Layers.display_viewport(root, SIZE)
	for tile: Dictionary in sample.tiles:
		grid_viewport.add_child(Layers.tile(tile, textures[tile.texture]))

	var mix_size := Vector2i(sample.panel_resolve_size[0], sample.panel_resolve_size[1])
	var mix_viewport := Layers.display_viewport(root, mix_size)
	var grid_blit := TextureRect.new()
	grid_blit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	grid_blit.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	grid_blit.size = Vector2(mix_size)
	grid_blit.texture = grid_viewport.get_texture()
	mix_viewport.add_child(grid_blit)

	var viewport := Layers.display_viewport(root, SIZE)
	viewport.own_world_3d = true
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var model_camera := Layers.projection(sample.projection) * Layers.projection(sample.view)
	var layers: Array[Dictionary] = []
	var projected := []
	var witness_indices := []
	var max_clip_error := 0.0
	for part: Dictionary in sample.parts:
		var clip := model_camera * Layers.projection(part.world)
		max_clip_error = maxf(max_clip_error, _clip_error(clip, part.clip))
		for index in part.triangles:
			witness_indices.append(projected.size() + int(index))
		projected.append_array(part.screen_xy)
		var mesh := MeshInstance3D.new()
		mesh.mesh = Layers.panel_mesh(part) if part.kind == "panel" else Layers.mesh(part)
		mesh.custom_aabb = AABB(Vector3(-128, -128, -128), Vector3(256, 256, 256))
		mesh.material_override = Layers.material(SHADER, clip, textures[part.texture], part.fragment_gain)
		viewport.add_child(mesh)
		layers.append({"mesh": mesh, "part": part, "clip": clip})
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var geometry := viewport.get_texture().get_image()
	var report := _check_coverage(geometry, projected, witness_indices)
	var panel_mesh: MeshInstance3D

	for layer: Dictionary in layers:
		var part: Dictionary = layer.part
		if part.kind == "foreground":
			continue
		var shader := Layers.PANEL_SHADER if part.kind == "panel" else Layers.CABINET_SHADER
		var material := Layers.material(shader, layer.clip, textures[part.texture], part.fragment_gain)
		if part.kind == "panel":
			panel_mesh = layer.mesh
			material.set_shader_parameter("original_grid", mix_viewport.get_texture())
			material.set_shader_parameter("scanline_mix", part.scanline_mix)
		else:
			material.set_shader_parameter("original_opacity", part.opacity)
		layer.mesh.material_override = material
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var grid := grid_viewport.get_texture().get_image()
	var combined := viewport.get_texture().get_image()
	panel_mesh.hide()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var without_panel := viewport.get_texture().get_image()
	var grid_bounds := grid.get_used_rect()
	var composite_bounds := combined.get_used_rect()
	report["grid_bounds"] = _bounds(grid_bounds)
	report["composite_bounds"] = _bounds(composite_bounds)
	report["panel_contribution_pixels"] = _changed_pixels(combined, without_panel, composite_bounds)
	report["parts"] = sample.parts.map(func(part: Dictionary): return [part.kind, part.draws])
	report["copy_draws"] = sample.copy_draws
	report["logic_step"] = sample.logic_step
	report["layout"] = sample.layout
	report["grid_quads"] = sample.tiles.size()
	report["godot_clip_max_error"] = max_clip_error
	report["adapter"] = RenderingServer.get_video_adapter_name()
	report["passed"] = max_clip_error < 0.00002 and report.coverage_iou >= 0.99 and \
			grid_bounds.size.x >= 900 and grid_bounds.size.y >= 550 and composite_bounds.size.x >= 760 and \
			report.panel_contribution_pixels >= 40000
	report["passed"] = combined.save_png(folder.path_join("combined.png")) == OK and report.passed
	report["passed"] = grid.save_png(folder.path_join("grid-source.png")) == OK and report.passed
	var log := FileAccess.open(folder.path_join("gpu-display-proof.json"), FileAccess.WRITE)
	if log == null:
		quit(2)
		return
	log.store_string(JSON.stringify(report, "\t") + "\n")
	log.close()
	print(JSON.stringify(report))
	quit(0 if report.passed else 1)

func _bounds(rect: Rect2i) -> Array[int]:
	return [rect.position.x, rect.position.y, rect.size.x, rect.size.y]

func _changed_pixels(combined: Image, without_panel: Image, bounds: Rect2i) -> int:
	var changed := 0
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			changed += int(combined.get_pixel(x, y) != without_panel.get_pixel(x, y))
	return changed
