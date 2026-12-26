extends "res://system_override_campaign_view.gd"

const BUTTON_NAMES := ["↑", "↓", "←", "→", "Start", "A", "B", "X", "Y"]
const DIGITAL_BUTTONS := [0x0001, 0x0002, 0x0004, 0x0008, 0x0010, 0x1000, 0x2000, 0x4000, 0x8000]
const GAMEPAD_BUTTONS := [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT,
	JOY_BUTTON_START, JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y]

var _touch_buttons := 0
var _observed_generation := 0
var _refresh_pad := false
var _last_draw_swap := 0
var _last_draw_footer := -1
var _last_action_draws := 0
var _last_core_draws := 0
var _atomic_swaps := 0
var _room_capture_gaps := 0
var _room_binding_rejections := 0
var _room_visible_gaps := 0
var _hud_empty_swaps := 0
var _draw_receipts := 0

func _ready() -> void:
	boot_from_arguments = false
	enable_local_input = false
	super._ready()
	$Controls.hide()
	board_view.offset_bottom = -78.0
	_create_pad()
	snapshot_committed.connect(_record_original_stage)
	RenderingServer.frame_post_draw.connect(_record_display_draw)
	var course := String(ProjectSettings.get_setting("system_override/course", Reader.DEFAULT_LEVEL))
	if await start_android(course):
		print("HLEIG_SYSTEM_OVERRIDE_ANDROID_ATTACHED pid=%d session=%d course=%s" %
			[OS.get_process_id(), _session, layout.path])

func _process(delta: float) -> void:
	super._process(delta)
	if _android_title == null:
		return
	var movie_token := int(_android_title.pendingMovieToken())
	if movie_token != 0:
		_android_title.playPendingMovie(movie_token)
	if _last_phase == 2:
		var pad := _sample_pad() if _focus else Vector4i.ZERO
		if set_original_pad(pad.x, pad.y, pad.z, pad.w, _refresh_pad):
			_refresh_pad = false

func _notification(what: int) -> void:
	super._notification(what)
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_touch_buttons = 0
		set_original_pad(0, 0, 0, 0)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_APPLICATION_RESUMED:
		_refresh_pad = true

func _create_pad() -> void:
	var pad := HBoxContainer.new()
	pad.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(pad)
	pad.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	pad.offset_top = -70.0
	pad.offset_bottom = -8.0
	for index in BUTTON_NAMES.size():
		var button := Button.new()
		button.text = BUTTON_NAMES[index]
		button.custom_minimum_size = Vector2(86, 54)
		button.focus_mode = Control.FOCUS_NONE
		button.button_down.connect(_set_touch.bind(DIGITAL_BUTTONS[index], true))
		button.button_up.connect(_set_touch.bind(DIGITAL_BUTTONS[index], false))
		pad.add_child(button)

func _set_touch(mask: int, pressed: bool) -> void:
	if pressed:
		_touch_buttons |= mask
	else:
		_touch_buttons &= ~mask

func _sample_pad() -> Vector4i:
	var devices := Input.get_connected_joypads()
	var buttons := _touch_buttons
	if devices.is_empty():
		return Vector4i(buttons, 0, 0, 0)
	var device := devices[0]
	for index in GAMEPAD_BUTTONS.size():
		if Input.is_joy_button_pressed(device, GAMEPAD_BUTTONS[index]):
			buttons |= DIGITAL_BUTTONS[index]
	return encode_original_pad(buttons, Input.get_joy_axis(device, JOY_AXIS_LEFT_X),
		Input.get_joy_axis(device, JOY_AXIS_LEFT_Y), Input.get_joy_axis(device, JOY_AXIS_TRIGGER_RIGHT))

static func encode_original_pad(buttons: int, left_x: float, left_y: float, trigger: float) -> Vector4i:
	var right_trigger := roundi(clampf(trigger, 0.0, 1.0) * 255.0) if is_finite(trigger) else 0
	# Godot reports downward as positive. Xbox thumbstick Y uses the opposite sign.
	return Vector4i(buttons, _encode_thumb(left_x), _encode_thumb(-left_y), right_trigger)

static func _encode_thumb(value: float) -> int:
	if not is_finite(value):
		return 0
	var normalized := clampf(value, -1.0, 1.0)
	return roundi(normalized * (32768.0 if normalized < 0.0 else 32767.0))

func _record_original_stage(event: Dictionary) -> void:
	if event.phase == Reader.PLAYING and event.generation != _observed_generation:
		_observed_generation = event.generation
		print("HLEIG_SYSTEM_OVERRIDE_ANDROID_PLAYING pid=%d session=%d generation=%d revision=%d step=%d actors=%d" %
			[OS.get_process_id(), event.session, event.generation, event.revision, event.step, event.actors.size()])
	elif event.phase == Reader.RESULT:
		print("HLEIG_SYSTEM_OVERRIDE_ANDROID_RESULT pid=%d session=%d generation=%d revision=%d step=%d outcome=%d" %
			[OS.get_process_id(), event.session, event.generation, event.revision, event.step, event.outcome])

func _record_display_draw() -> void:
	if native_display == null or not native_display.visible:
		return
	var swap: int = native_display.source_swap
	if swap <= 0 or swap == _last_draw_swap:
		return
	_last_draw_swap = swap
	_draw_receipts += 1
	if native_display.source_room_capture_status >= 0:
		_atomic_swaps += 1
		_room_capture_gaps += int(native_display.source_room_capture_status != 0)
		_room_binding_rejections += int(native_display.source_room_binding_rejected)
		_room_visible_gaps += int(not native_display.source_room_visible)
		_hud_empty_swaps += int(native_display.hud_binding_count == 0)
	var footer: int = native_display.source_footer_segments
	var footer_changed := footer != _last_draw_footer
	_last_draw_footer = footer
	var action_draws: int = native_display.source_action_draws
	var core_draws: int = native_display.source_action_core_draws
	if action_draws != _last_action_draws or core_draws != _last_core_draws:
		_last_action_draws = action_draws
		_last_core_draws = core_draws
		print("HLEIG_SYSTEM_OVERRIDE_ANDROID_ACTION pid=%d swap=%d revision=%d step=%d draws=%d core_draws=%d" %
			[OS.get_process_id(), swap, native_display.source_revision, native_display.source_step, action_draws, core_draws])
	if footer_changed or _draw_receipts == 1 or _draw_receipts % 15 == 0:
		var room: RefCounted = native_display.get("_room")
		var hud: RefCounted = native_display.get("_hud")
		var gamma: bool = room != null and room.get("_present_gamma") != null and \
			native_display.source_room_visible and native_display.texture == room.presentation.get_texture()
		print("HLEIG_SYSTEM_OVERRIDE_ANDROID_DISPLAY pid=%d swap=%d revision=%d step=%d quads=%d camera_error=%.8f room=%d hud=%d footer=%d gamma=%d opaque=%d trim=%d coverage=%d" %
			[OS.get_process_id(), swap, native_display.source_revision, native_display.source_step,
			native_display.quad_count, native_display.camera_error, int(native_display.source_room_visible),
			native_display.hud_binding_count, footer, int(gamma), 0 if hud == null else hud.opaque_binding_count,
			0 if hud == null else hud.visible_footer_trim_draws(), native_display.grid_coverage_draw_count()])
		if native_display.source_room_capture_status >= 0:
			print("HLEIG_SYSTEM_OVERRIDE_ANDROID_FRAME_CAPTURE pid=%d swap=%d room_capture=%d room_counts=%08x hud_capture=%d rejected=%d atomic_swaps=%d source_gaps=%d client_rejects=%d visible_gaps=%d hud_empty=%d" %
				[OS.get_process_id(), swap, native_display.source_room_capture_status, native_display.source_room_capture_counts,
				native_display.source_hud_capture_status, int(native_display.source_room_binding_rejected),
				_atomic_swaps, _room_capture_gaps, _room_binding_rejections, _room_visible_gaps, _hud_empty_swaps])
