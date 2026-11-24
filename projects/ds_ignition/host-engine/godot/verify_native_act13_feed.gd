extends SceneTree

const Replay = preload("res://act13_feed_replay.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 and (args.size() != 3 or args[2] != "present"):
		printerr("Expected original paired capture fixture, output report and optional present mode")
		quit(2)
		return
	var replay := Replay.new()
	var result: Dictionary = await replay.verify(root, args[0], args.size() == 3)
	if result.is_empty():
		quit(1)
		return
	var report := FileAccess.open(args[1], FileAccess.WRITE)
	if report == null:
		quit(1)
		return
	report.store_line(JSON.stringify(result, "\t"))
	report.close()
	print("Native extension accepted %d original paired updates" % result.original_paired_updates)
	if args.size() == 3:
		print("HLEIG_ACT13_ANDROID " + JSON.stringify(result))
	quit()
