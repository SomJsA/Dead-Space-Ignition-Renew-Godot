extends Node

const StateFeed = preload("res://act13_state_feed.gd")

var _feed := StateFeed.new()

func _ready() -> void:
	if not ClassDB.class_exists("HleigAct13Feed") and FileAccess.file_exists("res://hleig_act13.gdextension"):
		GDExtensionManager.load_extension("res://hleig_act13.gdextension")
	if not _feed.attach():
		$State.text = "Native state interface unavailable"
		set_process(false)
		return
	print("HLEIG_ACT13_FEED_ATTACHED")

func _process(_delta: float) -> void:
	var event := _feed.poll()
	if event.is_empty():
		return
	match event.phase:
		StateFeed.WAITING:
			$State.text = "Waiting for the original runtime"
		StateFeed.FRAME:
			$State.text = "Act 13 · Scene %d · Logic step %d" % [event.generation, event.epoch]
		StateFeed.HIDDEN:
			$State.text = "Act 13 paused"
		StateFeed.RETIRED, StateFeed.CLOSED:
			$State.text = "Original scene ended"

func _exit_tree() -> void:
	_feed.detach()
