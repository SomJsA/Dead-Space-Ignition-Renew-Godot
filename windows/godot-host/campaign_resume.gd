extends CanvasLayer

const CONTINUE := 0x1000
const START := 0x0010
const BUTTON_HOLD_MS := 100
const BUTTON_RELEASE_MS := 38
const RETRY_MS := 240
const DARK := Color("#121c2b")
const INK := Color("#ebf1fa")
const MUTED := Color("#a6bed0")
const TIME_LIMIT_MS := 20000
const CHOICE_INSTRUCTION := 0x0979
const CHOICE_MOVIES := {
	"choice-15": "comic1_5",
	"choice-2a5": "comic2a_5",
	"choice-2b4": "comic2b_4",
}
const STAGE_TITLES := ["Preparing checkpoint", "Switching game session", "Opening checkpoint",
	"Waiting for the first frame", "Checkpoint ready"]

enum Stage { PREPARE, RELOAD, OPEN, FIRST_FRAME, DRAWN }
signal stage_changed(stage: int)

var buttons := 0
var target_event: String
var stage := Stage.PREPARE
var _node: String
var _expires: int
var _message: VBoxContainer
var _heading: Label
var _status: Label
var _progress: ProgressBar
var _release: int
var _allow_next: int
var _last_action := ""
var _attempts: Dictionary[String, int] = {}
var _choice_context := ""

func configure(node: String, event: String, show_page: bool, budget_ms := TIME_LIMIT_MS) -> void:
	_node = node
	target_event = event.to_lower()
	_expires = Time.get_ticks_msec() + clampi(budget_ms, 0, TIME_LIMIT_MS)
	if not show_page:
		set_process(false)
		return
	layer = 40
	var background := ColorRect.new()
	background.color = DARK
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	background.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_message = VBoxContainer.new()
	_message.alignment = BoxContainer.ALIGNMENT_CENTER
	_message.add_theme_constant_override("separation", 9)
	center.add_child(_message)
	_heading = _label("Loading Story", 28, INK)
	_message.add_child(_heading)
	_message.add_child(_label("Checkpoint " + node, 17, MUTED))
	_progress = ProgressBar.new()
	_progress.custom_minimum_size = Vector2(224, 5)
	_progress.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_progress.show_percentage = false
	_progress.max_value = Stage.DRAWN
	var track := StyleBoxFlat.new()
	track.bg_color = Color("#2c3f52")
	_progress.add_theme_stylebox_override("background", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color("#7ae4d3")
	_progress.add_theme_stylebox_override("fill", fill)
	_message.add_child(_progress)
	_status = _label("", 14, MUTED)
	_message.add_child(_status)
	_update_status()

	var signature := _label("@SomJs", 14, Color("#899bb2"))
	signature.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	background.add_child(signature)
	signature.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	signature.offset_right = -26
	signature.offset_bottom = -23
	signature.offset_left = -154
	signature.offset_top = -53

func _process(_delta: float) -> void:
	_update_status()

func _update_status() -> void:
	_status.text = "%s  ·  %ds to time limit" % [
		STAGE_TITLES[stage], ceili(float(maxi(_expires - Time.get_ticks_msec(), 0)) / 1000.0)]

func advance(next: Stage) -> void:
	if next <= stage:
		return
	stage = next
	if _progress != null:
		_progress.value = stage
		_update_status()
	stage_changed.emit(stage)

func expired() -> bool:
	return Time.get_ticks_msec() >= _expires

func finish(outcome: String) -> void:
	buttons = 0
	if outcome == "ready":
		advance(Stage.DRAWN)
		print("HLEIG_STORY_JUMP_ARRIVED checkpoint=", _node, " event=", target_event)
	elif outcome == "timeout":
		printerr("HLEIG_STORY_JUMP_TIMEOUT checkpoint=", _node, " event=", target_event)
	else:
		printerr("HLEIG_STORY_JUMP_FAILED checkpoint=", _node, " event=", target_event, " reason=", outcome)
	if outcome == "ready" or _message == null:
		queue_free()
		return
	set_process(false)
	_heading.text = "Jump timed out" if outcome == "timeout" else "Could not open checkpoint"
	_status.text = "Return to the Story Tree to try again."
	_progress.hide()
	var close := Button.new()
	close.text = "Return to Game"
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close.pressed.connect(queue_free)
	_message.add_child(close)

func _label(text: String, size: int, ink: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	return label

static func movie_event(movie: Dictionary) -> String:
	return str(movie.get("name", "")).get_file().get_basename().to_lower()

static func choice_context(previous: String, movie: Dictionary) -> String:
	var current := movie_event(movie)
	if current.is_empty() or current == "blood":
		return previous
	for event: String in CHOICE_MOVIES:
		if current == CHOICE_MOVIES[event]:
			return event
	return ""

static func choice_prompt(scripts: Array) -> bool:
	for script: Dictionary in scripts:
		if str(script.get("script", "")).to_lower() == "intogame.smos" and \
				int(script.get("instruction", -1)) == CHOICE_INSTRUCTION:
			return true
	return false

func is_choice_jump() -> bool:
	return CHOICE_MOVIES.has(target_event) and target_event == "choice-" + _node.to_lower()

func is_choice_target(scripts: Array, movie: Dictionary) -> bool:
	if not is_choice_jump():
		return false
	_choice_context = choice_context(_choice_context, movie)
	if _choice_context != target_event or not choice_prompt(scripts):
		return false
	buttons = 0
	return true

func is_target(movie: Dictionary, course: String) -> bool:
	var movie_name := str(movie.get("name", "")).get_file().get_basename().to_lower()
	return target_event == movie_name or target_event == course.get_file().get_basename().to_lower()

func poll(scripts: Array, movie: Dictionary, movie_visible: bool, course: String,
		ready: bool, choice_drawn := false) -> String:
	var now := Time.get_ticks_msec()
	var movie_name := str(movie.get("name", "")).get_file().get_basename().to_lower()
	var course_name := course.get_file().get_basename().to_lower()
	if now >= _expires:
		buttons = 0
		return "timeout"
	if is_choice_target(scripts, movie):
		advance(Stage.FIRST_FRAME)
		return "arrived" if choice_drawn else ""
	if is_target(movie, course):
		advance(Stage.FIRST_FRAME)
		if (target_event == movie_name and movie_visible) or (target_event == course_name and ready):
			buttons = 0
			return "arrived"
	if target_event.begins_with("choice-"):
		if not is_choice_jump() or choice_prompt(scripts) or \
				(_choice_context == target_event and movie_name != CHOICE_MOVIES[target_event]):
			buttons = 0
			return ""
	if now < _release:
		return ""
	buttons = 0
	if now < _release + BUTTON_RELEASE_MS:
		return ""
	var pcs := {}
	var local_values := {}
	for script: Dictionary in scripts:
		var key := String(script.script).to_lower()
		pcs[key] = int(script.instruction)
		local_values[key] = int(script.local_selection)

	var title: int = pcs.get("titlescreen.smos", -1)
	var is_campaign := pcs.has("intogame.smos") or not course.is_empty()
	if is_campaign and pcs.has("moviecore.smos"):
		# A minigame card may share its checkpoint with a cutscene or tutorial.
		if movie_name != target_event and (movie_name.begins_with("comic") or movie_name.ends_with("manual1")
				or movie_name.ends_with("manual2") or movie_name.ends_with("manual3")):
			_press("prerequisite:" + movie_name, CONTINUE, now, 4)
	elif title == 0x0af9 and not pcs.has("mainmenu.smos"):
		_press("title", START, now)
	elif title == 0x0b1b:
		_press("sign-in", CONTINUE, now)
	elif (title == 0x0d49 and pcs.get("memcard.smos") == 0x02a7
			and pcs.get("mc_dialogs.smoh") == 0x04ae
			and local_values.get("mc_dialogs.smoh") == 0x502c4c69):
		_press("existing-save", CONTINUE, now)
	elif not is_campaign and pcs.get("mainmenu.smos") == 0x073e and not pcs.has("ignition.smos"):
		_press("ignition", CONTINUE, now)
	elif (not is_campaign and _attempts.has("ignition") and not pcs.has("mainmenu.smos")
			and pcs.get("ignition.smos") == 0x023c and pcs.get("popups.smos") in [0x027c, 0x0624]):
		_press("continue", CONTINUE, now)
	return ""

func _press(action: String, key: int, now: int, max_attempts := 3) -> void:
	if action == _last_action and now < _allow_next:
		return
	var attempt := int(_attempts.get(action, 0))
	if attempt >= max_attempts:
		return
	_attempts[action] = attempt + 1
	_last_action = action
	buttons = key
	_release = now + BUTTON_HOLD_MS
	_allow_next = now + RETRY_MS
	print("HLEIG_STORY_JUMP_ACTION ", action, " attempt=", attempt + 1)
