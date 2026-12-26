const FEEDBACK_CONFIG := "user://controller_feedback.cfg"
var _controller_feedback: CheckBox
var _device_feedback: CheckBox
var _menu_axis := {}
var _menu_locked := {}
var _feedback_tick := -100
var _rumbling_pad := -1

func _configure_feedback(box: VBoxContainer) -> void:
	var choices := HBoxContainer.new()
	box.add_child(choices)
	var config := ConfigFile.new()
	config.load(FEEDBACK_CONFIG)
	_controller_feedback = _feedback_option(choices, "手柄振动", "Controller vibration",
			config.get_value("feedback", "controller", true) != false)
	_device_feedback = _feedback_option(choices, "本机振动", "Device vibration",
			config.get_value("feedback", "device", false) == true)
	Input.joy_connection_changed.connect(_menu_connection_changed)

func _feedback_option(choices: HBoxContainer, zh: String, en: String, enabled: bool) -> CheckBox:
	var option := CheckBox.new()
	option.text = _import_text(zh, en)
	if _import_font != null:
		option.add_theme_font_override("font", _import_font)
	option.button_pressed = enabled
	option.custom_minimum_size.y = 46
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices.add_child(option)
	option.toggled.connect(_save_feedback)
	return option

func _save_feedback(_enabled: bool) -> void:
	var config := ConfigFile.new()
	config.set_value("feedback", "controller", _controller_feedback.button_pressed)
	config.set_value("feedback", "device", _device_feedback.button_pressed)
	if config.save(FEEDBACK_CONFIG) != OK:
		push_warning("Could not save vibration preferences")
	if not _controller_feedback.button_pressed:
		stop_feedback()

func pulse_feedback(device: int) -> void:
	if not _in_game or _cold_relaunch_required:
		return
	var now := Time.get_ticks_msec()
	if now - _feedback_tick < 100:
		return
	_feedback_tick = now
	if device >= 0 and _controller_feedback.button_pressed and Input.get_connected_joypads().has(device):
		if _rumbling_pad != device:
			stop_feedback()
		_rumbling_pad = device
		Input.start_joy_vibration(device, 0.35, 0.25, 0.042)
	if _device_feedback.button_pressed:
		Input.vibrate_handheld(42)

func stop_feedback() -> void:
	if _rumbling_pad >= 0 and Input.get_connected_joypads().has(_rumbling_pad):
		Input.stop_joy_vibration(_rumbling_pad)
	_rumbling_pad = -1

func _menu_connection_changed(device: int, connected: bool) -> void:
	if not connected:
		_menu_axis.erase(device)
		_menu_locked.erase(device)
		if device == _rumbling_pad:
			_rumbling_pad = -1

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_menu_locked.clear()
		_menu_axis.clear()
		stop_feedback()

func _handoff_input() -> void:
	_menu_locked.clear()
	_menu_axis.clear()
	_debug.hide()
	_debug_button.hide()
	get_viewport().gui_release_focus()

func _input(event: InputEvent) -> void:
	if _in_game or _cold_relaunch_required or _card == null or not _card.visible:
		return
	if not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		return
	get_viewport().set_input_as_handled()
	var step := 0
	var activate := false
	if event is InputEventJoypadButton:
		if not event.pressed:
			return
		match event.button_index:
			JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_LEFT:
				step = -1
			JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT:
				step = 1
			JOY_BUTTON_A, JOY_BUTTON_START:
				activate = true
			JOY_BUTTON_B:
				_debug.hide()
				get_viewport().gui_release_focus()
				return
			_:
				return
	elif event is InputEventJoypadMotion:
		if event.axis not in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
			return
		var stick: Vector2 = _menu_axis.get(event.device, Vector2.ZERO)
		stick[event.axis] = event.axis_value
		_menu_axis[event.device] = stick
		if stick.length() < 0.3:
			_menu_locked.erase(event.device)
		if absf(stick[event.axis]) < 0.6:
			return
		# One action per deflection. Hold until the stick returns to center.
		if _menu_locked.has(event.device):
			return
		_menu_locked[event.device] = true
		step = int(signf(stick[event.axis]))
	var controls: Array = []
	for button: Button in [_paste, _join, _ready_button, _leave, _campaign, _import_button,
			_controller_feedback, _device_feedback, _debug_button]:
		if button != null and button.is_visible_in_tree() and not button.disabled:
			controls.append(button)
	if controls.is_empty():
		return
	var index := controls.find(get_viewport().gui_get_focus_owner())
	if index < 0:
		var initial := controls.find(_campaign)
		controls[initial if initial >= 0 else 0].grab_focus()
	elif activate:
		var button: Button = controls[index]
		if button.toggle_mode:
			button.button_pressed = not button.button_pressed
		button.pressed.emit()
	else:
		controls[posmod(index + step, controls.size())].grab_focus()
