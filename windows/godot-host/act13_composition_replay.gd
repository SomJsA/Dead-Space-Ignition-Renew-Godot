extends SceneTree

const COMPOSITOR = preload("res://act13_composition.gdshader")
const SLOTS := ["board", "distortion", "glow0", "glow1", "glow2"]
const SIZE := Vector2i(1280, 720)

func _initialize() -> void:
	run.call_deferred()

func fail(message: String) -> void:
	printerr(message)
	quit(1)

static func load_material(manifest_path: String) -> ShaderMaterial:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or manifest.get("schema") != 1 \
			or not manifest.get("size") is Array or manifest.size.size() != 2 \
			or Vector2i(manifest.size[0], manifest.size[1]) != SIZE:
		return null
	var material := ShaderMaterial.new()
	material.shader = COMPOSITOR
	for name: String in SLOTS:
		var path := manifest_path.get_base_dir().path_join(name + ".png")
		var bitmap := Image.new()
		if FileAccess.get_sha256(path) != manifest.textures[name].sha256 \
				or bitmap.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
			return null
		material.set_shader_parameter(name, ImageTexture.create_from_image(bitmap))

	for name: String in manifest.uniforms:
		var value = manifest.uniforms[name]
		if value is bool:
			material.set_shader_parameter(name, value)
		else:
			match value.size():
				2: material.set_shader_parameter(name, Vector2(value[0], value[1]))
				3: material.set_shader_parameter(name, Vector3(value[0], value[1], value[2]))
				4: material.set_shader_parameter(name, Vector4(value[0], value[1], value[2], value[3]))
	return material

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		fail("Expected a local composition.json and an output PNG path")
		return
	var material := load_material(args[0])
	if material == null:
		fail("Invalid original compositor inputs")
		return
	var viewport := SubViewport.new()
	viewport.size = SIZE
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	root.add_child(viewport)
	var screen_quad := ColorRect.new()
	screen_quad.size = SIZE
	screen_quad.material = material
	viewport.add_child(screen_quad)
	await RenderingServer.frame_post_draw
	var output := viewport.get_texture().get_image()
	if output == null or output.get_size() != SIZE or output.save_png(args[1]) != OK:
		fail("Could not read back the Godot compositor viewport")
		return
	print("HLEIG_ACT13_COMPOSITION_REPLAY rendered_size=1280x720")
	quit()
