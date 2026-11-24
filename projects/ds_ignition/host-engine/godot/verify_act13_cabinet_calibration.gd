extends SceneTree

const Cabinet = preload("res://act13_cabinet_calibration.gd")
const Hud = preload("res://act13_hud_tools.gd")
const Feed = preload("res://act13_state_feed.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 5 or not DirAccess.dir_exists_absolute(args[2]):
		printerr("Expected cabinet directory, backdrop PNG, output directory, replay JSON and tools directory")
		quit(1)
		return
	var path := args[0]
	var original := Image.load_from_file(args[1])
	if original == null or original.get_size() != Vector2i(1280, 720):
		printerr("Expected the original 1280 × 720 Act 13 backdrop")
		quit(2)
		return
	var backdrop := ImageTexture.create_from_image(original)
	var cabinet := Cabinet.new()
	if not cabinet.configure(path, backdrop, Rect2i(Vector2i.ZERO, original.get_size())):
		quit(2)
		return
	root.add_child(cabinet.viewport)
	await process_frame
	await RenderingServer.frame_post_draw
	var now := cabinet.viewport.get_texture().get_image()
	if now.save_png(args[2].path_join("native-registers.png")) != OK:
		quit(3)
		return
	var hud := Hud.new()
	var tools: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[4].path_join("hud-tools.json")))
	if not hud.configure(args[4], tools.board_capture_sha256, ImageTexture.create_from_image(now)):
		quit(4)
		return
	root.add_child(hud.viewport)
	hud.update({"phase": Feed.FRAME, "player": 0,
		"tools": [Vector3i(8, 8, 0), Vector3i(0, 0, 1), Vector3i(0, 0, 1)]})
	await process_frame
	await RenderingServer.frame_post_draw
	if hud.viewport.get_texture().get_image().save_png(args[2].path_join("integrated-tools.png")) != OK:
		quit(5)
		return
	var samples: Array = JSON.parse_string(FileAccess.get_file_as_string(args[3]))
	for row: Dictionary in samples:
		if not cabinet.set_original_registers(row.registers):
			quit(6)
			return
		await process_frame
		await RenderingServer.frame_post_draw
		if cabinet.viewport.get_texture().get_image().save_png(args[2].path_join("%d.png" % int(row.counter))) != OK:
			quit(7)
			return
		print("replayed ", int(row.counter))
	quit()
