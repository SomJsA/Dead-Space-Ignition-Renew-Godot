extends Node

const Replay = preload("res://act13_feed_replay.gd")

func _ready() -> void:
	run_calibration.call_deferred()

func run_calibration() -> void:
	Engine.max_fps = 30
	var replay := Replay.new()
	var result: Dictionary = await replay.verify(get_tree().root, "res://act13_fixture.json", true)
	if result.is_empty():
		printerr("Android Act 13 native feed calibration failed")
		get_tree().quit(1)
		return
	var report := FileAccess.open("user://act13-android.json", FileAccess.WRITE)
	if report == null:
		printerr("Cannot write the Android Act 13 receipt")
		get_tree().quit(1)
		return
	report.store_line(JSON.stringify(result))
	report.close()
	print("HLEIG_ACT13_ANDROID " + JSON.stringify(result))
	get_tree().quit()
