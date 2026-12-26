extends Control

signal snapshot_committed(event: Dictionary)

const Reader := preload("res://system_override_state_reader.gd")
const BoardView := preload("res://system_override_board_view.gd")
const Display := preload("res://system_override_campaign_display.gd")
const DRAW_EXTENSION := "res://system_override_draw_feed.gdextension"
const FEED_CLASS := "HleigSystemOverrideFeed"
const HOSTED_CLASS := "HleigAct13Feed"
const KEYS := [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_ENTER, KEY_R, KEY_A, KEY_B, KEY_X, KEY_Y]
const PAD := [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT,
	JOY_BUTTON_START, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y]
const MASKS := [0x0001, 0x0002, 0x0004, 0x0008, 0x0010, 0x0200, 0x1000, 0x2000, 0x4000, 0x8000]

@export var boot_from_arguments := true
@export var enable_local_input := true
var require_campaign_display := false
@onready var board_view: BoardView = $BoardView
@onready var status: Label = $Status

var error := ""
var layout := {}
var native_display: Control
var _feed: Object
var _runtime: Object
var _android_title: Object
var hosted_android_pad: Object
var _session := 0
var _trace: Array[Vector2i] = []
var _trace_epoch := -1
var _trace_index := 0
var _sent_pad := Vector4i.ZERO
var _last_phase := 0
var _board_seen := false
var _campaign_history: Dictionary[int, Dictionary] = {}
var _campaign_generation := 0
var _focus := true

func _ready() -> void:
	set_process(false)
	if not boot_from_arguments:
		return
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or args.size() > 5:
		_fail("Supply game directory, staged profile, cache and optional input trace and TUR path.")
		return
	var trace := args[3] if args.size() >= 4 else ""
	var path := args[4] if args.size() == 5 else Reader.DEFAULT_LEVEL
	start_windows(args[0], args[1], args[2], trace, path)

func start_windows(game_root: String, user_root: String, cache_root: String,
		input_trace := "", relative_path := Reader.DEFAULT_LEVEL) -> bool:
	if _runtime != null:
		return false
	error = ""
	_trace.clear()
	_trace_epoch = -1
	_trace_index = 0
	_board_seen = false
	_last_phase = 0
	if OS.get_name() != "Windows":
		return _fail("This scene's standalone title launcher requires Windows.")
	if not input_trace.is_empty():
		_trace = _read_trace(input_trace)
		if _trace.is_empty():
			return _fail("Original input trace could not be read.")
	if not _attach_campaign(game_root, relative_path):
		return false
	var library := ProjectSettings.globalize_path("res://bin/ds_ignition.dll")
	if not _runtime.start_hosted_title(library, game_root, user_root, cache_root, true):
		return _fail("Could not start the original title with the staged profile.")
	set_process(true)
	return true

func start_android(relative_path := Reader.DEFAULT_LEVEL) -> bool:
	if _runtime != null:
		return false
	error = ""
	if not Engine.has_singleton("HleigHostedTitle"):
		return _fail("Android hosted title is unavailable.")
	var hosted := Engine.get_singleton("HleigHostedTitle")
	var game_root := String(ProjectSettings.get_setting("hleig/system_override/game_root", ""))
	if hosted.has_method("originalGameRoot"):
		game_root = String(hosted.originalGameRoot())
	if game_root.is_empty():
		return _fail("Original game data is missing for this Android package.")
	if not _attach_campaign(game_root, relative_path):
		return false
	if native_display != null:
		await native_display.warm_up()
		if _runtime == null or not is_inside_tree():
			return false
	_android_title = hosted
	var phase := String(hosted.startOriginal())
	if phase not in ["starting", "running"]:
		return _fail("Could not start the original title (%s)." % phase)
	set_process(true)
	return true

func _attach_campaign(game_root: String, relative_path: String) -> bool:
	if not attach_board_feed(game_root, relative_path):
		return false
	_runtime = ClassDB.instantiate(HOSTED_CLASS)
	if int(_runtime.attach()) <= 0:
		return _fail("Could not attach the original title.")
	return true

func attach_board_feed(game_root: String, relative_path: String, resolved_layout := "") -> bool:
	if _feed != null:
		return false
	layout = Reader.read_layout(game_root, relative_path, resolved_layout)
	if layout.is_empty():
		return _fail("System Override campaign TUR could not be read.")
	if not ClassDB.class_exists(FEED_CLASS):
		GDExtensionManager.load_extension("res://hleig_act13.gdextension")
	if not ClassDB.class_exists(FEED_CLASS) and FileAccess.file_exists(DRAW_EXTENSION):
		GDExtensionManager.load_extension(DRAW_EXTENSION)
	if not ClassDB.class_exists(FEED_CLASS) or not ClassDB.class_exists(HOSTED_CLASS):
		return _fail("Original title bridge is unavailable.")
	_feed = ClassDB.instantiate(FEED_CLASS)
	_session = int(_feed.attach(layout.path, layout.rows, layout.even_width))
	if _session <= 0:
		return _fail("Could not attach the System Override feed.")
	board_view.configure(layout)
	var display_root := OS.get_environment("HLEIG_SYSTEM_OVERRIDE_DISPLAY_ROOT")
	if display_root.is_empty():
		var campaign_default := "res://system-override-display" if require_campaign_display else ""
		display_root = String(ProjectSettings.get_setting("hleig/system_override/display_root", campaign_default))
	var course_root := display_root.path_join(layout.path.get_file().get_basename())
	if not display_root.is_empty() and FileAccess.file_exists(course_root.path_join("display.json")):
		display_root = course_root
	native_display = Display.create(display_root, layout)
	if require_campaign_display and native_display == null:
		printerr("HLEIG_SO_CAMPAIGN_RESOURCE_UNAVAILABLE course=", layout.path, " root=", display_root)
	if native_display != null:
		add_child(native_display)
		move_child(native_display, 0)
	if require_campaign_display:
		board_view.hide()
		$Heading.hide()
		$Controls.hide()
		status.hide()
	status.text = "Waiting for %s" % relative_path
	return true

func set_original_buttons(buttons: int) -> void:
	var neutral_analog := Vector4i(buttons, 0, 0, 0)
	if _runtime != null and neutral_analog != _sent_pad:
		if _android_title != null:
			_android_title.setOriginalButtons(buttons)
		else:
			_runtime.set_hosted_title_buttons(buttons)
		_sent_pad = neutral_analog

func set_original_pad(buttons: int, left_x: int, left_y: int, right_trigger: int,
		force_refresh := false) -> bool:
	var pad := Vector4i(buttons, left_x, left_y, right_trigger)
	if _feed == null:
		return false
	if pad == _sent_pad and not force_refresh:
		return true
	if hosted_android_pad != null:
		if not hosted_android_pad.setOriginalPadState(buttons, left_x, left_y, right_trigger):
			return false
	elif _android_title != null:
		if _android_title.has_method("setOriginalPadState"):
			if not _android_title.setOriginalPadState(buttons, left_x, left_y, right_trigger):
				return false
		else:
			if left_x != 0 or left_y != 0 or right_trigger != 0:
				return false
			_android_title.setOriginalButtons(buttons)
	elif not _feed.has_method("set_windows_pad") or not _feed.set_windows_pad(buttons, left_x, left_y, right_trigger):
		return false
	_sent_pad = pad
	return true

func original_phase() -> int:
	if _android_title != null:
		match String(_android_title.originalStatus()):
			"idle":
				return 0
			"starting":
				return 1
			"running":
				return 2
			"stopped":
				return 3
			_:
				return 4
	return int(_runtime.hosted_title_phase()) if _runtime != null else 0

func schedule_original_pad(pulses: PackedInt32Array) -> bool:
	return _feed != null and _feed.has_method("schedule_windows_pad") and _feed.schedule_windows_pad(pulses)

func original_scheduled_pad() -> PackedInt32Array:
	if _feed != null and _feed.has_method("scheduled_pad"):
		return _feed.scheduled_pad()
	return PackedInt32Array()

func stop() -> int:
	set_process(false)
	if native_display != null:
		native_display.queue_free()
		native_display = null
		board_view.show()
	var result := 0
	if _runtime != null:
		set_original_buttons(0)
		if _android_title != null:
			_android_title.stopOriginal()
			_android_title = null
		elif OS.get_name() == "Windows":
			result = int(_runtime.stop_hosted_title())
		_runtime.detach()
		_runtime = null
	if _feed != null:
		_feed.detach()
		_feed = null
	return result

func _exit_tree() -> void:
	stop()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_focus = false
		if enable_local_input and (_board_seen or _trace.is_empty()):
			set_original_buttons(0)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_focus = true

func _process(_delta: float) -> void:
	var phase := original_phase()
	if phase > 2:
		_fail("Original title stopped.")
		return
	if phase == 2:
		if _last_phase != 2:
			_sent_pad = Vector4i.ZERO
		if not _board_seen and _trace_index < _trace.size():
			_play_trace()
		elif enable_local_input and DisplayServer.get_name() != "headless":
			_send_local_pad()
	_last_phase = phase
	poll_original()

func poll_original() -> Dictionary:
	if native_display != null:
		var active: bool = native_display.poll(board_view.latest, _campaign_history)
		board_view.visible = not require_campaign_display and not active
		$Heading.text = "System Override" if active else "System Override · Diagnostic board"
	if _feed == null:
		return {}
	var packet: PackedByteArray = _feed.poll()
	if packet.is_empty():
		return {}
	var event := Reader.decode(packet, layout)
	if event.is_empty() or event.session != _session:
		_fail("Original board update could not be verified.")
		return {}
	if _feed.has_method("camera"):
		var camera: PackedFloat32Array = _feed.camera()
		if camera.size() == 32:
			event.original_camera = camera
	if _feed.has_method("spike"):
		var spike: PackedFloat32Array = _feed.spike()
		if spike.size() == 3:
			event.original_spike = spike
	if not board_view.commit(event):
		_fail("Original board update could not be verified.")
		return {}
	if require_campaign_display:
		if int(event.step) % 120 == 0 and native_display != null and event.phase == Reader.PLAYING and not campaign_frame_ready():
			print("HLEIG_SO_CAMPAIGN_PENDING course=%s step=%d revision=%d display_step=%d room=%d hud=%d reason=%s" % [
				layout.path, event.step, event.revision, native_display.source_step,
				native_display.source_room_capture_status, native_display.hud_binding_count,
				native_display.campaign_pending_reason])
		if _campaign_generation != int(event.generation):
			_campaign_generation = int(event.generation)
			_campaign_history.clear()
		_campaign_history[int(event.revision)] = event
		if _campaign_history.size() > 32:
			_campaign_history.erase(_campaign_history.keys()[0])
	if not _board_seen:
		_board_seen = true
		if not _trace.is_empty():
			set_original_buttons(0)
	var state := "Playing"
	if event.phase == Reader.RESULT:
		state = "Result %d" % event.outcome
	elif event.phase == Reader.RETIRED:
		state = "Board closed"
	var remaining := ""
	if event.has("time_limit"):
		remaining = " · %.1fs remaining" % maxf(0.0, event.time_limit - event.elapsed_time)
	status.text = "%s · %d cells · step %d%s" % [state, layout.tile_count, event.step, remaining]
	snapshot_committed.emit(event)
	return event

func shows_original_board() -> bool:
	return board_view.latest.get("phase") in [Reader.PLAYING, Reader.RESULT]

func is_original_playing() -> bool:
	return board_view.latest.get("phase") == Reader.PLAYING

func campaign_frame_ready() -> bool:
	return (native_display != null and native_display.visible and native_display.source_room_visible
		and native_display.hud_binding_count > 0)

func is_original_win() -> bool:
	return board_view.latest.get("phase") == Reader.RESULT and board_view.latest.get("outcome") == 2

func _fail(message: String) -> bool:
	error = message
	status.text = message
	stop()
	return false

func _send_local_pad(extra_buttons := 0) -> void:
	if not _focus:
		if not set_original_pad(0, 0, 0, 0):
			set_original_buttons(0)
		return
	var pads := Input.get_connected_joypads()
	var pad := -1 if pads.is_empty() else pads[0]
	var buttons := extra_buttons
	for index in range(MASKS.size()):
		if Input.is_physical_key_pressed(KEYS[index]) or (pad >= 0 and Input.is_joy_button_pressed(pad, PAD[index])):
			buttons |= MASKS[index]
	var left_x := 0
	var left_y := 0
	var trigger := 255 if Input.is_physical_key_pressed(KEY_SPACE) else 0
	if pad >= 0:
		left_x = roundi(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X) * 32767.0)
		left_y = -roundi(Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y) * 32767.0)
		trigger = maxi(trigger, roundi(clampf(Input.get_joy_axis(pad, JOY_AXIS_TRIGGER_RIGHT), 0.0, 1.0) * 255.0))
	if not set_original_pad(buttons, left_x, left_y, trigger):
		set_original_buttons(buttons)

func _play_trace() -> void:
	var now := Time.get_ticks_msec()
	if _trace_epoch < 0:
		_trace_epoch = now
	var tick := int((now - _trace_epoch) * 0.06)
	while _trace_index < _trace.size() and _trace[_trace_index].x <= tick:
		set_original_buttons(_trace[_trace_index].y)
		_trace_index += 1
	if _trace_index == _trace.size():
		set_original_buttons(0)

func _read_trace(path: String) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var tick := 0
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var columns := line.strip_edges().split(" ", false)
		if columns.size() != 2 or not columns[0].is_valid_int():
			return []
		var mask := columns[1].to_lower().trim_prefix("0x")
		if not mask.is_valid_hex_number():
			return []
		var ticks := columns[0].to_int()
		var buttons := mask.hex_to_int()
		if ticks < 0 or buttons < 0 or buttons > 0xffff:
			return []
		result.append(Vector2i(tick, buttons))
		tick += ticks
	return result
