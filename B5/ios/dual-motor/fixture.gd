extends SceneTree

const HOST := """extends "res://host_client.gd"
class NativeStub extends RefCounted:
	var sample := {}
	var reads := 0
	func portable_hosted_title_phase() -> int:
		return 2
	func portable_pad_vibration() -> Dictionary:
		assert(OS.get_thread_caller_id() == OS.get_main_thread_id())
		reads += 1
		return sample
	func portable_set_campaign_pad(_buttons: int, _x: int, _y: int, _rt: int, _lt: int) -> bool:
		return true
	func detach() -> void:
		pass

func _ready() -> void:
	set_process(false)
	_feed._native = NativeStub.new()
	_portable_started = true
	_portable_draws_ready = true
	_portable_campaign = true

func _show_original_status(_status: String) -> void:
	pass

func _poll_campaign_views(_delta: float) -> void:
	pass
"""

const UI_PROBE := """
var effects := []
var connected := [7]
func _pad(device, weak, strong, duration):
	effects.append([device, weak, strong, duration])
func _stop(device):
	effects.append(["stop", device])
func _phone(duration):
	effects.append(["phone", duration])
"""

func _initialize() -> void:
	call_deferred("run")

func script_instance(code: String):
	var script := GDScript.new()
	script.source_code = code
	assert(script.reload() == OK)
	return script.new()

func poll(host, seq, left, right):
	host._feed._native.sample = {"seq": seq, "left": left, "right": right}
	host._process(0.016)

func run():
	assert(ProjectSettings.load_resource_pack(OS.get_environment("HLEIG_PAD_PCK")))
	var host = script_instance(HOST)
	var pad := Control.new()
	pad.name = "Pad"
	host.add_child(pad)
	var label := Label.new()
	label.name = "State"
	host.add_child(label)
	root.add_child(host)
	var lobby_script := FileAccess.get_file_as_string(OS.get_environment("HLEIG_PAD_SCRIPT"))
	lobby_script = lobby_script.replace("Input.get_connected_joypads()", "connected")
	lobby_script = lobby_script.replace("Input.start_joy_vibration(", "_pad(")
	lobby_script = lobby_script.replace("Input.stop_joy_vibration(", "_stop(")
	lobby_script = lobby_script.replace("Input.vibrate_handheld(", "_phone(")
	var lobby = script_instance(lobby_script + UI_PROBE)
	host._ios_lan_debug = script_instance("""extends "res://ios_lan_debug.gd"
var observer
func poll_feedback(sample: Dictionary, allow_output: bool) -> void:
	observer.poll_feedback(sample, allow_output)
func note_pad_input(device: int) -> void:
	observer.note_pad_input(device)
func pulse_feedback(device: int) -> void:
	observer.pulse_feedback(device)
""")
	host._ios_lan_debug.observer = lobby
	host.add_child(host._ios_lan_debug)
	host.add_child(lobby)
	await process_frame
	host._ios_lan_debug._in_game = true
	host._ios_lan_debug._handoff_input()
	host._ios_lan_debug._card.hide()
	lobby._in_game = true
	lobby._handoff_input()
	lobby._card.hide()
	assert(lobby._controller_feedback.button_pressed and not lobby._device_feedback.button_pressed)
	poll(host, 0, 0, 0)
	assert(lobby.effects.is_empty())
	poll(host, 1, 65535, 16384)
	assert(lobby.effects == [[7, 16384.0/65535.0, 1.0, 0.6]])
	poll(host, 1, 65535, 16384)
	assert(lobby.effects.size() == 1)
	poll(host, 2, 65535, 16384)
	assert(lobby.effects.size() == 2)
	poll(host, 3, 0, 0)
	assert(lobby.effects.back() == ["stop", 7])
	assert(host._feed._native.reads == 5)
	print("PASS main-thread polling, right weak/left strong, duplicate suppression and refresh")
	lobby.connected = [7, 8]
	poll(host, 4, 1, 65535)
	assert(lobby.effects.size() == 3)
	var button := InputEventJoypadButton.new()
	button.device = 8
	button.button_index = JOY_BUTTON_A
	button.pressed = true
	root.push_input(button)
	assert(lobby.effects.size() == 3 and lobby._active_pad == 8)
	poll(host, 5, 0, 65535)
	assert(lobby.effects.back() == [8, 1.0, 0.0, 0.6])
	lobby._controller_feedback.button_pressed = false
	assert(lobby.effects.back() == ["stop", 8])
	poll(host, 6, 65535, 0)
	assert(lobby.effects.size() == 5)
	lobby._device_feedback.button_pressed = true
	lobby._feedback_tick = -100
	host._set_touch_pad(0x2000, Vector2.ZERO, 0, 0)
	assert(lobby.effects.back() == ["phone", 42])
	lobby._device_feedback.button_pressed = false
	lobby._controller_feedback.button_pressed = true
	poll(host, 6, 65535, 0)
	assert(lobby.effects.size() == 6)
	poll(host, 7, 65535, 0)
	assert(lobby.effects.back() == [8, 0.0, 1.0, 0.6])
	print("PASS independent preferences, active pad arbitration and optional handheld pulses")
	lobby.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert(lobby.effects.back() == ["stop", 8])
	poll(host, 8, 65535, 65535)
	assert(lobby.effects.size() == 8)
	lobby.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	poll(host, 8, 65535, 65535)
	assert(lobby.effects.size() == 8)
	poll(host, 9, 65535, 65535)
	assert(lobby.effects.back() == [8, 1.0, 1.0, 0.6])
	host._assistant_pause_action = "pause"
	poll(host, 10, 65535, 0)
	assert(lobby.effects.back() == ["stop", 8])
	host._assistant_pause_action = ""
	poll(host, 10, 65535, 0)
	assert(lobby.effects.size() == 10)
	poll(host, 11, 65535, 0)
	lobby.connected = [7]
	lobby._menu_connection_changed(8, false)
	assert(lobby._active_pad == -1 and lobby._rumbling_pad == -1)
	poll(host, 12, 65535, 0)
	assert(lobby.effects.back() == [7, 0.0, 1.0, 0.6])
	host._feed._native.sample = {}
	host._process(0.016)
	assert(lobby.effects.back() == ["stop", 7])
	print("PASS focus loss, stale suppression, assistant, hot unplug, missing sample")
	host.free()
	quit(0)
