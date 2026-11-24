extends SceneTree

const TILE := 32
const COLUMNS := 4

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Expected texture manifest and output report paths")
		quit(2)
		return
	var result: Dictionary = await validate(args[0])
	if result.is_empty():
		quit(1)
		return
	var report := FileAccess.open(args[1], FileAccess.WRITE)
	if report == null:
		quit(1)
		return
	report.store_line(JSON.stringify(result, "\t"))
	report.close()
	print("Godot verified %d original base textures" % result.textures)
	quit()

func validate(manifest_path: String) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or manifest.textures.is_empty():
		printerr("Expected a verified texture manifest")
		return {}
	var images: Array[Image] = []
	var compressed_bytes := 0
	for record: Dictionary in manifest.textures:
		var path: String = manifest_path.get_base_dir().path_join(record.file)
		if FileAccess.get_sha256(path) != record.dds_sha256:
			printerr("DDS hash mismatch: ", record.file)
			return {}
		var image := Image.new()
		var format := Image.FORMAT_DXT1 if record.format == "DXT1" else Image.FORMAT_DXT5
		if (image.load_dds_from_buffer(FileAccess.get_file_as_bytes(path)) != OK
				or image.get_width() != int(record.width) or image.get_height() != int(record.height)
				or image.get_format() != format or image.has_mipmaps()):
			printerr("Godot did not preserve the texture format: ", record.file)
			return {}
		var blocks := image.get_data()
		var hash_context := HashingContext.new()
		hash_context.start(HashingContext.HASH_SHA256)
		hash_context.update(blocks)
		if blocks.size() != int(record.base_block_bytes) or hash_context.finish().hex_encode() != record.base_block_sha256:
			printerr("Godot changed the compressed block bytes: ", record.file)
			return {}
		compressed_bytes += blocks.size()
		images.append(image)
	var result := {"engine": Engine.get_version_info().string, "source_frame": manifest.frame,
		"textures": images.size(), "exact_compressed_bytes": compressed_bytes,
		"renderer": DisplayServer.get_name()}
	if DisplayServer.get_name() != "headless":
		var sampled: Dictionary = await compare_gpu(images)
		if sampled.is_empty():
			return {}
		result.merge(sampled)
	return result

func compare_gpu(images: Array[Image]) -> Dictionary:
	var view := SubViewport.new()
	view.size = Vector2i(COLUMNS * TILE * 2, ceili(float(images.size()) / COLUMNS) * TILE)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child.call_deferred(view)
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
render_mode blend_disabled;
void fragment() {
	vec2 tile_pixel = floor(UV * vec2(64.0, 32.0));
	ivec2 texel = ivec2((vec2(mod(tile_pixel.x, 32.0), tile_pixel.y) + 0.5)
		* vec2(textureSize(TEXTURE, 0)) / 32.0);
	vec4 src = texelFetch(TEXTURE, texel, 0);
	COLOR = vec4(tile_pixel.x < 32.0 ? src.rgb : vec3(src.a), 1.0);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	var references: Array[Image] = []
	for index in range(images.size()):
		var tile := TextureRect.new()
		tile.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tile.position = tile_origin(index)
		tile.size = Vector2(TILE * 2, TILE)
		tile.material = material
		tile.texture = ImageTexture.create_from_image(images[index])
		view.add_child(tile)
		var reference := images[index].duplicate() as Image
		if reference.decompress() != OK:
			printerr("Could not decode a CPU comparison image")
			return {}
		references.append(reference)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var output := view.get_texture().get_image()
	if output == null or output.get_size() != view.size:
		printerr("Missing GPU readback")
		return {}
	var max_rgb := 0
	var max_alpha := 0
	var samples_over_three := 0
	var source_of_largest_difference := {}
	for index in range(references.size()):
		var ref := references[index]
		var origin := tile_origin(index)
		for y in range(TILE):
			for x in range(TILE):
				var sx := floori((x + 0.5) * ref.get_width() / TILE)
				var sy := floori((y + 0.5) * ref.get_height() / TILE)
				var expected := ref.get_pixel(sx, sy)
				var rgb := output.get_pixel(origin.x + x, origin.y + y)
				var alpha := output.get_pixel(origin.x + x + TILE, origin.y + y).r
				var rgb_delta := roundi(255.0 * maxf(
					maxf(absf(expected.r - rgb.r), absf(expected.g - rgb.g)),
					absf(expected.b - rgb.b)))
				if rgb_delta > 3:
					samples_over_three += 1
				if rgb_delta > max_rgb:
					max_rgb = rgb_delta
					source_of_largest_difference = {"texture_index": index, "texel": [sx, sy],
						"cpu": expected.to_html(), "gpu": rgb.to_html()}
				max_alpha = maxi(max_alpha, roundi(255.0 * absf(expected.a - alpha)))
	# This smoke test allows one RGB565 endpoint step between CPU and driver.
	if max_rgb > 8 or max_alpha > 2:
		printerr("Rendered base texture channels differ from CPU decode. RGB ",
			max_rgb, ", alpha ", max_alpha, ", RGB above 3 ", samples_over_three,
			": ", source_of_largest_difference)
		return {}
	return {"gpu_api": RenderingServer.get_current_rendering_driver_name(),
		"gpu_device": RenderingServer.get_video_adapter_name(),
		"rgba_samples": images.size() * TILE * TILE,
		"max_rgb_delta_8bit": max_rgb, "max_alpha_delta_8bit": max_alpha,
		"samples_rgb_delta_over_3": samples_over_three,
		"largest_rgb_difference": source_of_largest_difference}

func tile_origin(index: int) -> Vector2i:
	@warning_ignore("integer_division")
	return Vector2i((index % COLUMNS) * TILE * 2, (index / COLUMNS) * TILE)
