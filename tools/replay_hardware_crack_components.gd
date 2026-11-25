extends SceneTree

const Components = preload("res://hardware_crack_components.gd")
const Geometry = preload("res://act13_captured_geometry.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 5 or not args[2].is_valid_int() or not args[3].is_valid_int():
		printerr("Expected component directory, original cubemap, first capture, capture count and output directory")
		quit(2)
		return
	var viewport := SubViewport.new()
	viewport.size = Geometry.SIZE
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_2X
	root.add_child(viewport)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var reflection := Geometry.cubemap_from_rgba(FileAccess.get_file_as_bytes(args[1]), 64)
	var layer := Components.new()
	RenderingServer.global_shader_parameter_set("act13_camera_delta", Projection())
	var count := int(args[3])
	if count < 1 or not layer.configure(args[0], viewport, reflection):
		printerr("Invalid component resources or capture count")
		quit(1)
		return
	var first := int(args[2])
	for index in range(first, first + count):
		if not layer.select_capture(index):
			printerr("Invalid component capture ", index)
			quit(1)
			return
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var frame := viewport.get_texture().get_image()
		if frame == null or frame.is_empty() or frame.get_used_rect().size == Vector2i.ZERO \
				or frame.save_png(args[4].path_join("components-%d.png" % index)) != OK:
			printerr("Missing component render for capture ", index)
			quit(1)
			return
		print("Rendered component capture ", index)
	quit()
