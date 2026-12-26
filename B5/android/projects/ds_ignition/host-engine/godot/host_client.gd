extends Node

const StateFeed = preload("res://act13_state_feed.gd")
const CampaignResume = preload("res://campaign_resume.gd")
const BoardPreparation = preload("res://act13_render_preparation.gd")
const IntroComposition = preload("res://act13_intro_composition.gd")
const RayLayer = preload("res://act13_world_rays.gd")
const BoardShafts = preload("res://act13_board_shafts.gd")
const BoardLightField = preload("res://act13_board_light_field.gd")
const ReceiverNormals = preload("res://act13_receiver_normals.gd")
const DeviceGlints = preload("res://act13_device_glints.gd")
const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const MirrorLayer = preload("res://act13_mirrors.gd")
const BeamFlares = preload("res://act13_beam_flares.gd")
const Particles = preload("res://act13_particles.gd")
const ReceiverLayer = preload("res://act13_receivers.gd")
const HudTools = preload("res://act13_hud_tools.gd")
const LiveBloom = preload("res://act13_live_bloom.gd")
const Cabinet = preload("res://act13_cabinet_calibration.gd")
const BoardBacking = preload("res://act13_board_backing.gd")
const Components = preload("res://hardware_crack_components.gd")
const ComponentDetails = preload("res://hardware_crack_component_details.gd")
const CampaignView = preload("res://hardware_crack_campaign_view.gd")
const Mp1RoomView = preload("res://mp1_room_view.gd")
const Mp1PauseOverlay = preload("res://mp1_pause_overlay.gd")
const MP1_BACKING := "res://hardware_crack_mp1"
const MP1_ROOM_TICKET := "mp1-room-ticket.json"
const WINDOWS_ROOM_ARG := "--mp1-room"
const MP1_PAUSING := 1
const MP1_PAUSED := 2
const MP1_RESUMING := 3
const MP1_SYNCHRONIZING := 4
const MP1_PAUSE_FAILED := 5
const MP1_LEAVE_TIMEOUT := 4.0
const MP1_RECOVERING_MENU_MS := 1800
const MP1_LEAVE_EXIT_MS := 650
const MP1_MENU_START := 0x10
const PointerInput = preload("res://act13_pointer_input.gd")
const TraceRouteLive = preload("res://trace_route_live.gd")
const ACT13_CAMERA := "res://act13_camera.json"
const CAPTURE_ROOT := "res://act13_capture/"
const ACT13_LEAD_IN := "Comic1_3.mp4"
const CLIENT_CONFIG := "user://client.cfg"
const WINDOWS_LIVE_ARG := "--windows-live"
const WINDOWS_CAMPAIGN_ARG := "--windows-campaign"
const WINDOWS_INDEPENDENT_ARG := "--windows-campaign-independent"
const PORTABLE_CAMPAIGN_ARG := "--portable-campaign"
const WindowsFrontendCanvas = preload("res://windows_frontend_canvas.gd")
const SYSTEM_OVERRIDE_SCENE := "res://system_override_campaign.tscn"
const WINDOWS_TRACE_ARG := "--windows-trace-route"
const WINDOWS_TITLE_STATUS := ["starting", "starting", "running", "stopped", "failed"]
const CAPTURE_PAD_Y := 620.0
const BOARD_PIXEL_CENTER := Vector2(0.5, 0.5)
const HALF_PIXEL := Projection(Vector4(1, 0, 0, 0), Vector4(0, 1, 0, 0),
	Vector4(0, 0, 1, 0), Vector4(2.0 * BOARD_PIXEL_CENTER.x / LiveBloom.SIZE.x,
		-2.0 * BOARD_PIXEL_CENTER.y / LiveBloom.SIZE.y, 0, 1))
const PAD_BUTTONS := {"Start": 0x10, "A": 0x1000, "B": 0x2000, "X": 0x4000, "Y": 0x8000,
	"Up": 0x01, "Down": 0x02, "Left": 0x04, "Right": 0x08}
const KEY_BUTTONS := {KEY_UP: 0x01, KEY_DOWN: 0x02, KEY_LEFT: 0x04, KEY_RIGHT: 0x08,
	KEY_ENTER: 0x10, KEY_ESCAPE: 0x20, KEY_A: 0x1000, KEY_B: 0x2000, KEY_X: 0x4000, KEY_Y: 0x8000}
const JOYPAD_BUTTONS := {JOY_BUTTON_DPAD_UP: 0x01, JOY_BUTTON_DPAD_DOWN: 0x02,
	JOY_BUTTON_DPAD_LEFT: 0x04, JOY_BUTTON_DPAD_RIGHT: 0x08, JOY_BUTTON_START: 0x10, JOY_BUTTON_BACK: 0x20,
	JOY_BUTTON_A: 0x1000, JOY_BUTTON_B: 0x2000, JOY_BUTTON_X: 0x4000, JOY_BUTTON_Y: 0x8000}

var _feed := StateFeed.new()
var _story_resume: CampaignResume
var _story_resume_receipt := ""
var _story_settled_receipt := ""
var _story_finish_pending := false
var _story_entered_campaign := false
var _story_render_suspended := false
var _story_old_max_fps := 0
var _story_warm_reloading := false
var _windows_story_request := ""
var _android_assistant_enabled := false
var _assistant_pause_state := ""
var _assistant_pause_action := ""
var _assistant_pause_queued_at := 0
var _assistant_pause_since := 0
var _windows_story_next_poll := 0
var _windows_story_history := ""
var _windows_choice_context := ""
var _windows_choice_event := ""
var _windows_choice_draw_after := 0
var _windows_choice_frame_queued := false
var _windows_history_seen := {}
var _original: Object
var _windows_hosted := false
var _windows_campaign := false
var _android_campaign := false
var _portable_campaign := false
var _portable_started := false
var _portable_draws_ready := false
var _portable_room_environment: Dictionary = {}
const XInputTouchOverlay = preload("res://xinput_touch_overlay.gd")
var _android_pad: XInputTouchOverlay
var _touch_pad_buttons := 0
var _touch_pad_stick := Vector2.ZERO
var _touch_trigger := 0
var _touch_left_trigger := 0
var _campaign_independent := false
var _frontend_canvas: WindowsFrontendCanvas
var _campaign_screen: TextureRect
var _campaign_texture: ImageTexture
var _campaign_wait := 0.0
var _windows_campaign_view := "frontend"
var _windows_campaign_draw := false
var _windows_campaign_opening := false
var _windows_campaign_course := ""
var _windows_act13_cursor: Node2D
var _windows_act13 := {}
var _windows_act13_silence := 0.0
var _windows_pause_requested := -1
var _windows_pause_held := false
var _windows_last_live_update := -1
var _windows_last_live_update_at := 0
var _campaign_pad := Vector4i.ZERO
var _campaign_left_trigger := 0
var _left_triggers: Dictionary[int, int] = {}
var _right_triggers: Dictionary[int, int] = {}
var _keyboard_trigger := false
var windows_launch_arguments := PackedStringArray()
var system_override_manual_input := true
var system_override_handoff_complete := false
var _system_override: Control
var _system_override_visible := false
var _system_override_observer: Object
var _system_override_root := ""
var _system_override_course := ""
var _trace_route: TraceRouteLive
var _left_sticks: Dictionary[int, Vector2] = {}
var _sent_left_stick := Vector2i.ZERO
var _original_status := ""
var _status_elapsed := 0.0
var _buttons := 0
var _keyboard_buttons := 0
var _controller_buttons: Dictionary = {}
var _android_pad_focused := true
var _android_pad_resumed := true
var _android_last_feedback := {}
var _android_last_pulse := -1000
var _android_assistant_owns_pad := false
var _android_resetting_assistant := false
var _sent_buttons := 0
var _pointer := PointerInput.new()
var _feed_silence := 0.0
var _selected_tool := -1
var _pressed_tool := -1
var _pointer_down := false
var _touch_index := -1
var _board_keyboard_active := false
var _visible_generation := 0
var _printed_cursor := Vector2i(-1, -1)
var _rays: RayLayer
var _ray_reference: Projection
var _camera_reference: Dictionary
var _camera_packet := PackedByteArray()
var _camera_delta := Projection.IDENTITY
var _camera_draw: Dictionary
var _ray_draw: Dictionary
var _capture: Dictionary
var _capture_layer: TextureRect
var _capture_rendered := false
var _capture_dirty := false
var _components: Components
var _component_details: ComponentDetails
var _component_revision := 0
var _component_generation := 0
var _component_details_drawn_generation := 0
var _component_layout := ""
var _component_draw := ""
var _component_baseline_visible := true
var _mirrors: MirrorLayer
var _beam_flares: BeamFlares
var _particles: Particles
var _receivers: ReceiverLayer
var _hud_tools: HudTools
var _cabinet: Cabinet
var _cabinet_animated := false
var _mirror_scan_animated := false
var _beam_flares_live := false
var _bloom: LiveBloom
var _board_shafts: BoardShafts
var _board_light_field: BoardLightField
var _receiver_normals: ReceiverNormals
var _rail_normals: ReceiverNormals
var _device_glints: DeviceGlints
var _mirror_draw: Dictionary
var _receiver_draw: Dictionary
var _hud_draw: Dictionary
var _completion_draw: Dictionary
var _diagnostic_cells := PackedByteArray()
var _board_preparation_started := false
var _cover_wait_until := 0
var _show_act13_diagnostics := false
var _cover_graphics_revision := 0
var _intro_composition: IntroComposition
var _intro_exchange_revision := 0
var _intro_component_revision := 0
var _intro_drawn_frames := 0
var _intro_last_stage := -1
var _campaign: CampaignView
var _campaign_event := {}
var _campaign_owned := false
var _mp1: Mp1RoomView
var _mp1_preview: TextureRect
var _mp1_seat := 0
var _mp1_presented := 0
var _android_mp1 := false
var _mp1_pause_label := ""
var _mp1_pause_overlay: Mp1PauseOverlay
var _mp1_ticket := {}
var _mp1_leave_http: HTTPRequest
var _mp1_pause_started_at := 0
var _mp1_leave_exit_at := 0
var _mp1_leave_busy := false
var _mp1_menu_buttons := 0
var _mp1_menu_buttons_until := 0
var _mp1_menu_owns_touch := false
var _mp1_quitting := false
@onready var _pad_home_y: float = $Pad.position.y

func _ready() -> void:
	var config := ConfigFile.new()
	if config.load(CLIENT_CONFIG) == OK:
		_show_act13_diagnostics = config.get_value("rendering", "act13_diagnostics", false) == true
	if not ClassDB.class_exists("HleigAct13Feed") and FileAccess.file_exists("res://hleig_act13.gdextension"):
		GDExtensionManager.load_extension("res://hleig_act13.gdextension")
	if not _feed.attach():
		$State.text = "Native state interface unavailable"
		set_process(false)
		return
	print("HLEIG_ACT13_FEED_ATTACHED")
	if OS.get_name() == "iOS":
		var documents := OS.get_user_data_dir()
		var profile := documents.path_join("Saves")
		var launch := PackedStringArray([PORTABLE_CAMPAIGN_ARG, "", documents.path_join("Game"),
			profile, OS.get_cache_dir().path_join("HLEIG")])
		if FileAccess.file_exists(profile.path_join(MP1_ROOM_TICKET)):
			launch.append(WINDOWS_ROOM_ARG)
		_start_portable_campaign(launch)
		return
	var args := OS.get_cmdline_user_args()
	if OS.get_name() in ["macOS", "Linux"] and not args.is_empty() and args[0] == PORTABLE_CAMPAIGN_ARG:
		_start_portable_campaign(args)
		return
	if OS.get_name() == "Windows" and not args.is_empty() and args[0] in [WINDOWS_CAMPAIGN_ARG, WINDOWS_INDEPENDENT_ARG]:
		_start_windows_campaign(args)
		return
	if OS.get_name() == "Windows" and not args.is_empty() and args[0] == WINDOWS_TRACE_ARG:
		_start_windows_title()
		if _windows_hosted:
			_setup_controls()
		return
	var host_schedules_movie := Engine.has_singleton("HleigHostedTitle")
	if host_schedules_movie:
		_original = Engine.get_singleton("HleigHostedTitle")
		if _start_android_mp1():
			if _mp1 != null:
				Input.joy_connection_changed.connect(_controller_connection_changed)
				_mount_touch_pad()
				_android_pad.set_layout(XInputTouchOverlay.Layout.LASER, 0, false, true)
			return
		if FileAccess.file_exists("res://android-campaign.cfg"):
			_start_android_campaign()
			return
	_prepare_campaign_board_views(host_schedules_movie)
	if not host_schedules_movie and OS.get_name() == "Windows":
		_start_windows_title()
	if _original != null or _windows_hosted:
		_setup_controls()
		if _original != null:
			_configure_system_override_observer(String(_original.originalGameRoot()))
			var material := "res://trace-route-material"
			_try_attach_trace_route(ProjectSettings.globalize_path("user://trace-runtime"), material)
			_show_original_status(_original.startOriginal())

func _start_portable_campaign(args: PackedStringArray) -> void:
	_portable_campaign = true
	_campaign_independent = true
	var ios := OS.get_name() == "iOS"
	var room_requested := args.size() == 6 and args[5] == WINDOWS_ROOM_ARG
	if ((args.size() != 5 and not room_requested)
			or (not ios and (not args[1].is_absolute_path() or not FileAccess.file_exists(args[1])))
			or not args[2].is_absolute_path()
			or not FileAccess.file_exists(args[2].path_join("default.xex"))):
		_show_original_status("data_missing")
		if ios:
			$State.text = "Copy the original game files into Documents/Game, then reopen the app"
		else:
			printerr("Usage: -- --portable-campaign <backend library> <game directory> <profile directory> <cache directory> [--mp1-room]")
		return
	for directory: String in args.slice(3, 5):
		if not directory.is_absolute_path() or DirAccess.make_dir_recursive_absolute(directory) != OK:
			_show_original_status("data_missing")
			return
	if room_requested:
		if not _prepare_portable_room(args[3]):
			return
	else:
		if not ios and not ClassDB.class_exists("HleigSystemOverrideDrawFeed"):
			GDExtensionManager.load_extension("res://system_override_draw_feed.gdextension")
		if not ClassDB.class_exists("HleigSystemOverrideDrawFeed") or not FileAccess.file_exists(CampaignView.INDEX):
			_show_original_status("failed")
			$State.text = "Godot campaign renderer files are unavailable"
			return
		_configure_system_override_observer(args[2])
		var material := String(ProjectSettings.get_setting("hleig/trace_route/material_root", "res://trace-route-material"))
		if not _attach_trace_route(args[4], material, true):
			return
		_prepare_campaign_board_views(false)
		if _campaign == null:
			_show_original_status("failed")
			return
	OS.set_environment("HLEIG_PORTABLE_CAMPAIGN", "1")
	var error := _feed.start_portable_title(args[1], args[2], args[3], args[4])
	if not error.is_empty():
		_stop_portable_campaign("failed")
		$State.text = error
		printerr(error)
		return
	RenderingServer.set_default_clear_color(Color.BLACK)
	if not room_requested:
		_frontend_canvas = WindowsFrontendCanvas.new()
		_frontend_canvas.configure(_feed, args[2])
		add_child(_frontend_canvas)
	Input.joy_connection_changed.connect(_controller_connection_changed)
	if ios:
		_mount_touch_pad()
	_portable_started = true
	_show_original_status("starting")

func _prepare_portable_room(profile: String) -> bool:
	var path := profile.path_join(MP1_ROOM_TICKET)
	if not FileAccess.file_exists(path):
		_show_original_status("invalid_room_ticket")
		return false
	var ticket := _read_mp1_ticket(path)
	if ticket.is_empty():
		_show_original_status("invalid_room_ticket")
		return false
	_mp1_ticket = ticket
	var seat := int(ticket.seat)
	var platform := String(ticket.get("device_platform", ""))
	if seat == 1 and platform not in ["windows", "android"]:
		_show_original_status("invalid_room_ticket")
		$State.text = "The room host ticket must identify its enrolled device platform"
		return false
	if not _mount_mp1_view(seat):
		return false
	_mount_room_pause_overlay()
	var values := {
		"HLEIG_ROOM_MODE": "hardware-crack",
		"HLEIG_ROOM_LEVEL": "1",
		"HLEIG_ROOM_ORIGIN": String(ticket.origin),
		"HLEIG_ROOM_TOKEN": String(ticket.token),
		"HLEIG_ROOM_ID": String(ticket.room),
		"HLEIG_ROOM_KEY": String(ticket.key),
		"HLEIG_ROOM_ROUND": str(int(ticket.round)),
		"HLEIG_ROOM_SEAT": str(seat),
		"HLEIG_ROOM_DEVICE_PLATFORM": platform,
	}
	for name: String in values:
		_portable_room_environment[name] = OS.get_environment(name) if OS.has_environment(name) else null
		OS.set_environment(name, values[name])
	return true

func _restore_portable_room_environment() -> void:
	for name: String in _portable_room_environment:
		var previous = _portable_room_environment[name]
		if previous == null:
			OS.unset_environment(name)
		else:
			OS.set_environment(name, String(previous))
	_portable_room_environment.clear()

func _poll_portable_campaign(delta: float) -> void:
	if not _portable_started:
		return
	var phase := _feed.portable_title_phase()
	if phase > 2:
		_stop_portable_campaign(WINDOWS_TITLE_STATUS[phase])
		return
	if phase == 2 and not _portable_draws_ready:
		_portable_draws_ready = _feed.portable_campaign_draws_available()
	if _portable_draws_ready:
		_show_original_status("running")
		_send_campaign_pad()
		if _mp1 != null:
			if _mp1.pull(_feed):
				RenderingServer.frame_post_draw.connect(_mp1_frame_drawn.bind(_mp1.last_swap), CONNECT_ONE_SHOT)
			_show_room_hud(_feed.portable_room_hud())
			return
		_poll_campaign_views(delta)
	elif phase == 2:
		_campaign_wait += delta
		if _campaign_wait >= 5.0:
			_stop_portable_campaign("failed")
			$State.text = "This ReXGlue SDK is missing the portable campaign draw feed"

func _stop_portable_campaign(status: String) -> void:
	_portable_started = false
	_portable_draws_ready = false
	_feed.stop_portable_title()
	_restore_portable_room_environment()
	if _frontend_canvas != null:
		_frontend_canvas.hide()
	if _trace_route != null:
		_trace_route.yield_screen()
	if _mp1_preview != null:
		_mp1_preview.hide()
	if _mp1_pause_overlay != null:
		_mp1_pause_overlay.hide()
	if _capture_layer != null:
		_capture_layer.hide()
	_show_original_status(status)

func _connect_android_story_history(history: String) -> void:
	# Keep history in the regular app profile, even when jumping via a temporary save.
	# Watching before enabling the assistant must count too.
	if history.is_absolute_path() and DirAccess.make_dir_recursive_absolute(history) == OK:
		_windows_story_history = history
		if not _frontend_canvas.movie_watched.is_connected(_write_windows_story_seen):
			_frontend_canvas.movie_watched.connect(_write_windows_story_seen)

func _start_android_campaign() -> void:
	_android_campaign = true
	_campaign_independent = true
	_original = Engine.get_singleton("HleigHostedTitle")
	_android_assistant_enabled = _original.isCampaignAssistantEnabled()
	_start_story_resume(String(_original.directStoryCheckpoint()), String(_original.directStoryEvent()),
		true, _android_story_budget())
	var root := String(_original.originalGameRoot())
	if root.is_empty():
		_show_original_status("data_missing")
		return
	if not ClassDB.class_exists("HleigSystemOverrideDrawFeed"):
		if GDExtensionManager.load_extension("res://system_override_draw_feed.gdextension") != GDExtensionManager.LOAD_STATUS_OK:
			_show_original_status("failed")
			return
	var resume_on_boot := _story_resume != null
	OS.set_environment("HLEIG_ANDROID_CPU_CAMPAIGN", "1")
	_configure_system_override_observer(root)
	if not _attach_trace_route(ProjectSettings.globalize_path("user://trace-runtime"),
			"res://trace-route-material", true):
		return
	if resume_on_boot:
		_show_original_status(_original.startOriginal())
	_prepare_campaign_board_views(false)
	RenderingServer.set_default_clear_color(Color.BLACK)
	_frontend_canvas = WindowsFrontendCanvas.new()
	# Android plugin methods are dispatched dynamically. Keep a GDScript callable
	# whose validity does not depend on the plugin's method introspection.
	var resolve_movie := func(movie: String) -> String:
		return str(_original.originalCampaignMoviePath(movie))
	_connect_android_story_history(String(_original.campaignStoryHistoryDirectory()))
	_frontend_canvas.configure(_feed, root, resolve_movie)
	add_child(_frontend_canvas)
	Input.joy_connection_changed.connect(_controller_connection_changed)
	_mount_touch_pad()
	if not resume_on_boot:
		_show_original_status(_original.startOriginal())
	print("HLEIG_ANDROID_CAMPAIGN_RENDERER host=godot guest_gpu=null")

func _mount_touch_pad() -> void:
	var touch_layer := CanvasLayer.new()
	touch_layer.layer = 9
	add_child(touch_layer)
	_android_pad = XInputTouchOverlay.new()
	touch_layer.add_child(_android_pad)
	_android_pad.changed.connect(_set_touch_pad)
	_android_pad.skip_requested.connect(_request_android_puzzle_skip)
	_android_pad.leave_requested.connect(_on_mp1_touch_leave_requested)

func _request_android_puzzle_skip() -> void:
	if not _android_assistant_enabled or _story_resume != null or not _windows_campaign_draw \
			or _windows_campaign_opening or _windows_campaign_view == "frontend":
		return
	var accepted: bool = _original.requestCampaignPuzzleSkip(_windows_campaign_course)
	print("HLEIG_ANDROID_TOUCH_SKIP course=%s accepted=%s" % [_windows_campaign_course, accepted])

func _set_touch_pad(buttons: int, stick: Vector2, right_trigger: int, left_trigger: int) -> void:
	_touch_pad_buttons = buttons
	_touch_pad_stick = stick
	_touch_trigger = right_trigger
	_touch_left_trigger = left_trigger
	_send_campaign_pad()

func _prepare_campaign_board_views(retain_completed_board: bool) -> void:
	if FileAccess.file_exists(ACT13_CAMERA):
		var calibration = JSON.parse_string(FileAccess.get_file_as_string(ACT13_CAMERA))
		var layer := RayLayer.new()
		if (calibration is Dictionary and calibration.get("source") == "retired_draw_constants"
				and layer.configure_projection(calibration)):
			_rays = layer
			_ray_reference = layer.camera
			add_child(_rays)
			move_child(_rays, 0)
			RenderingServer.frame_post_draw.connect(_ray_frame_drawn)
		else:
			layer.free()
			printerr("Invalid Act 13 camera calibration")
	if _rays != null and FileAccess.file_exists(CAPTURE_ROOT + "geometry-manifest.json"):
		_load_captured_geometry()
	if FileAccess.file_exists(CampaignView.INDEX):
		var campaign := CampaignView.new()
		if campaign.configure(CAPTURE_ROOT, _board_msaa(), retain_completed_board,
				_windows_campaign or _android_campaign or _portable_campaign):
			_campaign = campaign
			add_child(_campaign)
			move_child(_campaign, 0)
		else:
			campaign.free()
			printerr("Invalid Hardware Crack campaign index")
func _read_mp1_ticket(path: String) -> Dictionary:
	var ticket = JSON.parse_string(FileAccess.get_file_as_string(path))
	var consumed := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if consumed != OK:
		$State.text = "Invalid local room ticket"
		print("HLEIG_MP1_BOOT ticket_not_consumed")
		return {}
	return _validate_mp1_ticket(ticket)

func _validate_mp1_ticket(ticket: Variant) -> Dictionary:
	if (not ticket is Dictionary
			or not ticket.get("origin") is String or not ticket.get("token") is String
			or not ticket.get("room") is String or not ticket.get("key") is String
			or int(ticket.get("round", 0)) < 1 or int(ticket.get("seat", 0)) not in [1, 2]):
		$State.text = "Invalid local room ticket"
		print("HLEIG_MP1_BOOT ticket_rejected")
		return {}
	print("HLEIG_MP1_BOOT ticket_accepted seat=%d round=%d" % [int(ticket.seat), int(ticket.round)])
	return ticket

func _mount_mp1_view(seat: int) -> bool:
	var room := Mp1RoomView.new()
	add_child(room)
	if not room.configure(MP1_BACKING, CAPTURE_ROOT):
		room.queue_free()
		$State.text = "Hardware Crack room resources unavailable"
		print("HLEIG_MP1_BOOT view_unavailable")
		return false
	print("HLEIG_MP1_BOOT view_ready")
	var source := Callable()
	if OS.has_feature("android") and _original != null:
		var plugin := _original
		# Android plugin methods are registered on JNISingleton, outside Object.has_method().
		if plugin.has_method("readHardwareRoomVisualState") or (plugin.has_method("has_java_method")
				and plugin.has_java_method("readHardwareRoomVisualState")):
			source = func() -> Variant: return _android_room_feedback(plugin.readHardwareRoomVisualState())
		elif plugin.has_method("readHardwareRoomState") or (plugin.has_method("has_java_method")
				and plugin.has_java_method("readHardwareRoomState")):
			source = func() -> Variant: return _android_room_feedback(plugin.readHardwareRoomState())
	room.bind_room_state(seat, source)
	_mp1_seat = seat
	_mp1 = room
	var preview := TextureRect.new()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	room.configure_preview(preview)
	_mp1_preview = preview
	preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(preview)
	move_child(preview, 0)
	return true

func _start_android_mp1() -> bool:
	var path := "user://".path_join(MP1_ROOM_TICKET)
	var incoming: String = _original.takeLocalRoomTicket()
	if incoming.is_empty() and not FileAccess.file_exists(path):
		return false
	if not FileAccess.file_exists(MP1_BACKING.path_join("board-export-proof.json")):
		$State.text = "Hardware Crack room resources unavailable"
		return true
	var ticket := _read_mp1_ticket(path) if incoming.is_empty() else _validate_mp1_ticket(JSON.parse_string(incoming))
	if ticket.is_empty() or not _mount_mp1_view(int(ticket.seat)):
		return true
	_android_mp1 = true
	_mp1_ticket = ticket
	_mount_room_pause_overlay()
	var status: String = _original.startHardwareRoom(ticket.origin, ticket.token, ticket.room, ticket.key,
		int(ticket.round), _mp1_seat)
	_show_original_status(status)
	print("HLEIG_MP1_BOOT original_status=%s" % status)
	return true

func _mp1_frame_drawn(swap: int) -> void:
	_mp1_presented += 1
	if _android_mp1 and _mp1_presented == 1:
		_refresh_host_controls()
	if _mp1_presented == 1 or _mp1_presented % 120 == 0:
		print("HLEIG_MP1_POSTDRAW pid=%d seat=%d swap=%d samples=%d tick_ms=%d" %
			[OS.get_process_id(), _mp1_seat, swap, _mp1_presented, Time.get_ticks_msec()])

func _setup_controls() -> void:
	Input.joy_connection_changed.connect(_controller_connection_changed)
	for name: String in PAD_BUTTONS:
		_add_pad_button($Pad, name, PAD_BUTTONS[name])

func _add_pad_button(container: HBoxContainer, name: String, mask: int) -> void:
	var button := Button.new()
	button.text = name
	button.custom_minimum_size = Vector2(80, 58)
	button.focus_mode = Control.FOCUS_NONE
	button.button_down.connect(_set_button.bind(mask, true))
	button.button_up.connect(_set_button.bind(mask, false))
	container.add_child(button)

func _start_windows_campaign(args: PackedStringArray) -> void:
	_windows_campaign = true
	_campaign_independent = args[0] == WINDOWS_INDEPENDENT_ARG
	if _campaign_independent and OS.has_environment("HLEIG_WINDOWS_STORY_CONTROL"):
		_windows_story_request = OS.get_environment("HLEIG_WINDOWS_STORY_CONTROL").path_join("jump.json")
	if args.size() != 4 and (not _campaign_independent or args.size() not in [6, 7]):
		printerr("Usage: -- --windows-campaign <game directory> <user directory> <cache directory> [<checkpoint> <event>]")
		_show_original_status("failed")
		return
	if _campaign_independent:
		var directory := OS.get_environment("HLEIG_WINDOWS_STORY_HISTORY")
		if directory.is_absolute_path() and DirAccess.make_dir_recursive_absolute(directory) == OK:
			_windows_story_history = directory
	if args.size() >= 6:
		_story_resume_receipt = args[3].path_join("story-jump.ready")
		_start_story_resume(args[4], args[5], args.size() == 7 and args[6] == "native-loading")
	for directory in args.slice(1, 4):
		if not directory.is_absolute_path() or not DirAccess.dir_exists_absolute(directory):
			_show_original_status("data_missing")
			return
	if not _campaign_independent:
		_campaign_screen = TextureRect.new()
		_campaign_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_campaign_screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_campaign_screen.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		add_child(_campaign_screen)
		_campaign_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		move_child(_campaign_screen, 0)
	if not ClassDB.class_exists("HleigSystemOverrideDrawFeed"):
		GDExtensionManager.load_extension("res://system_override_draw_feed.gdextension")
	var resume_on_boot := _story_resume != null
	_configure_system_override_observer(args[1])
	var material := String(ProjectSettings.get_setting("hleig/trace_route/material_root", "res://trace-route-material"))
	if not _attach_trace_route(args[3], material, true):
		return
	if resume_on_boot:
		OS.set_environment("HLEIG_WINDOWS_CPU_CAMPAIGN", "1")
		_windows_hosted = _feed.start_windows_title(args[1], args[2], args[3])
	_prepare_campaign_board_views(false)
	RenderingServer.set_default_clear_color(Color.BLACK)
	if _campaign_independent:
		OS.set_environment("HLEIG_WINDOWS_CPU_CAMPAIGN", "1")
		_frontend_canvas = WindowsFrontendCanvas.new()
		_frontend_canvas.movie_watched.connect(_write_windows_story_seen)
		_frontend_canvas.configure(_feed, args[1])
		add_child(_frontend_canvas)
		if not resume_on_boot:
			_windows_hosted = _feed.start_windows_title(args[1], args[2], args[3])
		print("HLEIG_WINDOWS_CAMPAIGN_RENDERER host=godot guest_gpu=null")
	else:
		var window := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
		_windows_hosted = _feed.start_windows_campaign(args[1], args[2], args[3], window)
	_show_original_status("starting" if _windows_hosted else "failed")
	if _windows_hosted:
		Input.joy_connection_changed.connect(_controller_connection_changed)

func _poll_windows_campaign(delta: float) -> void:
	if not _windows_hosted:
		return
	if not _windows_story_request.is_empty() and _pump_warm_story_reload():
		return
	var phase := _feed.windows_title_phase()
	_show_original_status(WINDOWS_TITLE_STATUS[phase])
	if phase > 2:
		if _campaign_screen != null:
			_campaign_screen.hide()
		if _frontend_canvas != null:
			_frontend_canvas.hide()
		_trace_route.yield_screen()
		if _capture_layer != null:
			_capture_layer.hide()
		return
	if phase == 2:
		_poll_campaign_views(delta)
	_send_campaign_pad()
	if _campaign_independent or not _campaign_screen.visible:
		return
	var frame := _feed.windows_campaign_frame()
	if frame.is_empty():
		if _campaign_texture == null:
			_campaign_wait += delta
			if _campaign_wait >= 30.0:
				printerr("HLEIG_CAMPAIGN_SURFACE_TIMEOUT")
				_feed.stop_windows_title()
				_windows_hosted = false
				_show_original_status("failed")
		return
	var image := Image.create_from_data(frame.width, frame.height, false, Image.FORMAT_RGBA8, frame.rgba)
	if _campaign_texture == null:
		_campaign_texture = ImageTexture.create_from_image(image)
		_campaign_screen.texture = _campaign_texture
		_refresh_host_controls()
		RenderingServer.frame_post_draw.connect(_log_campaign_frame.bind(image.get_size()), CONNECT_ONE_SHOT)
	else:
		_campaign_texture.update(image)

func _log_campaign_frame(size: Vector2i) -> void:
	print("HLEIG_CAMPAIGN_SURFACE_PRESENTED size=%dx%d" % [size.x, size.y])

func _poll_campaign_views(delta: float) -> void:
	if _pump_story_boot():
		return
	_trace_route.poll()
	_sync_system_override_course()
	if _system_override != null:
		_system_override.poll_original()
	var paused := false
	var frontend_scripts := []
	if _campaign_independent:
		frontend_scripts = _feed.windows_campaign_frontend()
		if (_windows_campaign or _android_campaign) and _story_resume == null:
			_trace_route.sync_native_result_prompt(frontend_scripts)
		var at_main_menu := false
		var campaign_script_active := false
		for script: Dictionary in frontend_scripts:
			match script.script:
				"pausemenu.smos":
					paused = true
				"mainmenu.smos":
					at_main_menu = int(script.get("instruction", -1)) == 0x073e
				"intogame.smos", "restartpopuphandler.smos":
					campaign_script_active = true
		# Leaving through the guest menu can stop the board's update hook before it sends a retirement.
		if (at_main_menu and not paused and not campaign_script_active and _story_resume == null
				and (_trace_route.campaign_playing() or _trace_route.holding_campaign_surface())):
			_trace_route.reset_for_title_reload()
			print("HLEIG_TRACE_ROUTE_RETURN_TO_MENU")
	var hardware := _feed.poll_hardware_crack()
	if not hardware.is_empty():
		_campaign_event = hardware
	var act13 := _feed.poll()
	if not act13.is_empty():
		_windows_act13 = act13
		_windows_act13_silence = 0.0
	else:
		_windows_act13_silence += delta
	var campaign_board := _campaign != null and _campaign.update(_feed, hardware, delta)
	var view := "frontend"
	var course := ""
	var update := -1
	var ready := true
	var act13_intro := false
	var hardware_intro := false
	var hardware_fallback_opening := false
	if _trace_route.campaign_playing():
		view = "trace_route"
		course = _trace_route.campaign_course
		update = _trace_route.campaign_step
		ready = _trace_route.campaign_frame_ready()
	elif _system_override != null and _system_override.is_original_playing():
		view = "system_override"
		course = _system_override.layout.path
		update = roundi(float(_system_override.board_view.latest.get("elapsed_time", 0.0)) * 60.0)
		ready = _system_override.campaign_frame_ready()
	elif (_windows_act13.get("phase") == StateFeed.FRAME and _windows_act13_silence < 0.25
			and _windows_act13.get("reason") != StateFeed.COMPLETION_REASON):
		view = "hardware_crack"
		course = "hardwarecrack/hack_1_3.crack"
		update = _windows_act13.get("epoch", -1)
		ready = _paint_windows_act13(act13)
	elif (_windows_act13_silence >= 0.25 or _windows_act13.get("phase") != StateFeed.FRAME) \
			and _feed.board_preparation_requested() and _present_intro():
		view = "hardware_crack"
		course = "hardwarecrack/hack_1_3.crack"
		update = _intro_exchange_revision
		act13_intro = true
		hardware_intro = true
		ready = false
	elif _campaign != null and _campaign.present_intro(_feed, _campaign_event):
		view = "hardware_crack"
		course = _campaign_event.path.to_lower()
		update = _campaign_event.revision
		hardware_intro = true
		ready = false
	elif (_campaign_event.get("phase") == StateFeed.WAITING
			and not str(_campaign_event.get("path", "")).is_empty()):
		# A committed board can use the guest draw stream before Godot owns its presentation.
		view = "hardware_crack"
		course = _campaign_event.path.to_lower()
		update = _campaign_event.revision
		hardware_fallback_opening = true
		ready = false
	elif (_campaign_event.get("phase") == StateFeed.FRAME
			and _campaign_event.get("reason") != StateFeed.COMPLETION_REASON):
		view = "hardware_crack"
		course = _campaign_event.path.to_lower()
		update = _campaign_event.get("epoch", -1)
		hardware_intro = _campaign != null and _campaign.intro_active()
		ready = campaign_board and not hardware_intro and _campaign.has_composed_frame()
	if not _campaign_independent and _windows_frontend_pause(update):
		paused = true
		view = "frontend"
		ready = true
	if (view == "hardware_crack" and not ready and not hardware_intro
			and _windows_campaign_opening and _windows_campaign_course == course):
		hardware_fallback_opening = true
	var trace_opening: bool = view == "trace_route" and _trace_route.opening_frame_ready()
	var opening := trace_opening or (view == "hardware_crack" and (hardware_intro or hardware_fallback_opening))
	var trace_hold := _trace_route.holding_campaign_surface()
	if trace_hold and view != "trace_route":
		var replacement_ready := view != "frontend" and (ready or hardware_intro or hardware_fallback_opening)
		if view == "frontend" and not paused:
			replacement_ready = not _feed.windows_campaign_movie().is_empty() or _trace_route.terminal_surface_expired()
			for script: Dictionary in frontend_scripts:
				if script.script in ["titlescreen.smos", "mainmenu.smos", "credits.smos"]:
					replacement_ready = true
					break
		if replacement_ready:
			_trace_route.release_campaign_surface()
			trace_hold = false
	_pump_assistant_pause(paused, view != "frontend" and ready and not opening or trace_hold)
	_trace_route.set_screen_visible(trace_hold or (view == "trace_route" and (ready or trace_opening)))
	if _system_override != null:
		_system_override.visible = view == "system_override" and ready
	var act13_visible := view == "hardware_crack" and (act13_intro
			or (course == "hardwarecrack/hack_1_3.crack" and ready))
	if _capture_layer != null:
		_capture_layer.visible = act13_visible
	if _campaign != null:
		_campaign.set_presentation_enabled(view == "hardware_crack" and not act13_visible
			and (ready or hardware_intro))
	if _frontend_canvas != null:
		var trace_warning := (view == "trace_route" and ready or trace_hold) and not paused
		var interface_visible := view == "frontend" or paused or (not ready and not hardware_intro) or trace_warning
		var movie_filter := ""
		var direct_movie := {}
		var scripts := []
		var choice_event := ""
		if _story_resume != null:
			interface_visible = false
			movie_filter = _story_resume.target_event
			direct_movie = _feed.windows_campaign_movie()
			scripts = _feed.windows_campaign_frontend()
			if _story_resume.is_choice_target(scripts, direct_movie):
				choice_event = _story_resume.target_event
				_send_campaign_pad()
				_restore_story_clock()
				_restore_story_rendering()
				interface_visible = true
				movie_filter = "blood"
			elif _story_resume.is_target(direct_movie, course):
				_restore_story_clock()
				interface_visible = trace_opening or (view != "frontend" and ready)
		elif not _windows_story_history.is_empty():
			direct_movie = _feed.windows_campaign_movie()
			_windows_choice_context = CampaignResume.choice_context(_windows_choice_context, direct_movie)
			if not _windows_choice_context.is_empty() and view == "frontend" and \
					CampaignResume.choice_prompt(_feed.windows_campaign_frontend()):
				choice_event = _windows_choice_context
		if _windows_choice_event != choice_event:
			_windows_choice_event = choice_event
			_windows_choice_draw_after = _frontend_canvas.frontend_draw_watermark() if not choice_event.is_empty() else 0
			_windows_choice_frame_queued = false
		_frontend_canvas.poll(interface_visible, trace_opening,
			_trace_route.campaign_field_viewport() if trace_warning else null,
			_trace_route.campaign_field_bounds() if trace_warning else Rect2(), movie_filter)
		var choice_drawn := not choice_event.is_empty() and \
			_frontend_canvas.frontend_draw_sequence() > _windows_choice_draw_after
		if _story_resume != null:
			var result := _story_resume.poll(scripts, direct_movie,
				_frontend_canvas.story_frame_visible(), course, ready or trace_opening, choice_drawn)
			_handle_story_result(result)
		elif choice_drawn and not _windows_choice_frame_queued:
			_windows_choice_frame_queued = true
			RenderingServer.frame_post_draw.connect(_write_windows_choice_seen.bind(choice_event), CONNECT_ONE_SHOT)
	if _campaign_screen != null:
		_campaign_screen.visible = (view == "frontend" or hardware_fallback_opening) and not trace_hold
	if (view != _windows_campaign_view or ready != _windows_campaign_draw
			or opening != _windows_campaign_opening or course != _windows_campaign_course):
		_windows_campaign_view = view
		_windows_campaign_draw = ready
		_windows_campaign_opening = opening
		_windows_campaign_course = course
		if _android_campaign:
			print("HLEIG_ANDROID_CAMPAIGN_VIEW view=%s course=%s ready=%s opening=%s hold=%s step=%d" %
				[view, course, ready, opening, trace_hold, update])
		if view != "frontend" and ready:
			RenderingServer.frame_post_draw.connect(_log_windows_minigame.bind(view, course, update), CONNECT_ONE_SHOT)
		_refresh_host_controls()
	if _android_pad != null:
		_sync_touch_layout(view, ready, opening, paused)
	if _android_campaign:
		_android_campaign_feedback(view, course, ready and not opening and not paused)
	if not _campaign_independent and view != "frontend" and not ready and not opening:
		$State.text = "Preparing minigame"

func _sync_touch_layout(view: String, ready: bool, opening: bool, paused: bool) -> void:
	var mode := XInputTouchOverlay.Layout.PAD
	var story := _frontend_canvas.story_sequence
	if paused:
		mode = XInputTouchOverlay.Layout.PAUSED
	elif ready and not opening:
		match view:
			"trace_route": mode = XInputTouchOverlay.Layout.CHASE
			"system_override": mode = XInputTouchOverlay.Layout.VIRUS
			"hardware_crack": mode = XInputTouchOverlay.Layout.LASER
	if mode == XInputTouchOverlay.Layout.PAD and (story != 0 or opening):
		mode = XInputTouchOverlay.Layout.STORY
		if opening and story == 0:
			story = -1
	var puzzle := mode in [XInputTouchOverlay.Layout.CHASE, XInputTouchOverlay.Layout.VIRUS,
		XInputTouchOverlay.Layout.LASER]
	var can_skip := puzzle and _android_assistant_enabled and _story_resume == null
	_android_pad.set_layout(mode, story if mode == XInputTouchOverlay.Layout.STORY else 0, can_skip)

func _windows_frontend_pause(update: int) -> bool:
	var now := Time.get_ticks_msec()
	if update != _windows_last_live_update:
		_windows_last_live_update = update
		_windows_last_live_update_at = now
		if _windows_pause_held:
			_windows_pause_held = false
			_windows_pause_requested = -1
	if update < 0:
		_windows_pause_requested = -1
	elif (_windows_pause_requested >= 0 and now - _windows_pause_requested < 1000
			and now - _windows_last_live_update_at > 120):
		_windows_pause_held = true
		_windows_pause_requested = -1
		print("HLEIG_WINDOWS_CAMPAIGN_PAUSE")
	return _windows_pause_held

func _paint_windows_act13(event: Dictionary) -> bool:
	if _capture_layer == null:
		return false
	if event.is_empty():
		return _capture_layer.visible
	var particles_changed := _particles != null and _particles.update_live(_feed, event)
	var render_event := _particles.render_frame if _particles != null and not _particles.render_frame.is_empty() else event
	_present_camera(render_event)
	_present_rays(render_event)
	_present_captured_geometry(render_event, particles_changed)
	if _windows_act13_cursor == null:
		_windows_act13_cursor = preload("res://hardware_crack_cursor.gd").new()
		_windows_act13_cursor.load_atlas(CAPTURE_ROOT.path_join("board-focus.dds"))
		_capture_layer.add_child(_windows_act13_cursor)
	if _capture_layer.visible:
		_windows_act13_cursor.show()
		_windows_act13_cursor.present(render_event.cursor, Vector2i(10, 8), _rays.camera, Vector2(1280, 720),
			render_event.get("draw_swap", {}).get("board_focus", Vector2i.ZERO))
	return _capture_rendered and _capture_layer.visible

func _log_windows_minigame(view: String, course: String, update: int) -> void:
	if (_windows_campaign_view == view and _windows_campaign_draw
			and (_campaign_screen == null or not _campaign_screen.visible)):
		var platform := OS.get_name().to_upper()
		print("HLEIG_%s_MINIGAME_DRAWN renderer=godot view=%s course=%s update=%d" %
			[platform, view, course, update])
		if not _android_campaign or course == _windows_campaign_course:
			_write_windows_story_seen(course.get_file().get_basename().to_lower())

func _write_windows_choice_seen(event: String) -> void:
	if event == _windows_choice_event:
		_write_windows_story_seen(event)

func _write_windows_story_seen(event: String) -> void:
	if _windows_story_history.is_empty() or _story_resume != null or event.is_empty() or \
			_windows_history_seen.has(event):
		return
	for index in event.length():
		var character := event.unicode_at(index)
		if not (character >= 97 and character <= 122 or character >= 48 and character <= 57 or \
				character == 45 or character == 95):
			return
	var path := _windows_story_history.path_join(event + ".seen")
	if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path) == event:
		_windows_history_seen[event] = true
		return
	var staged := path + ".next"
	var record := FileAccess.open(staged, FileAccess.WRITE)
	if record == null:
		return
	record.store_string(event)
	record.close()
	if DirAccess.rename_absolute(staged, path) != OK:
		return
	_windows_history_seen[event] = true
	print("HLEIG_ANDROID_STORY_SEEN event=" if _android_campaign else "HLEIG_WINDOWS_STORY_SEEN event=", event)

func _start_windows_title() -> void:
	var args := OS.get_cmdline_user_args() if windows_launch_arguments.is_empty() else windows_launch_arguments
	if args.is_empty() or args[0] not in [WINDOWS_LIVE_ARG, WINDOWS_TRACE_ARG]:
		return
	var room_requested := args[0] == WINDOWS_LIVE_ARG and args.size() == 5 and args[4] == WINDOWS_ROOM_ARG
	if args.size() not in [4, 5]:
		printerr("Usage: -- --windows-live <game directory> <user directory> <cache directory> [--mp1-room | System Override course] or --windows-trace-route with optional material directory")
		_show_original_status("failed")
		return
	for directory in args.slice(1, 4):
		if not directory.is_absolute_path() or not DirAccess.dir_exists_absolute(directory):
			_show_original_status("data_missing")
			return
	if room_requested:
		var path := args[2].path_join(MP1_ROOM_TICKET)
		if not FileAccess.file_exists(path):
			$State.text = "Local room ticket unavailable"
			return
		var ticket := _read_mp1_ticket(path)
		if ticket.is_empty() or not _mount_mp1_view(int(ticket.seat)):
			return
		_mp1_ticket = ticket
		_mount_room_pause_overlay()
		_windows_hosted = _feed.start_windows_room(args[1], args[2], args[3], ticket)
	else:
		if args[0] == WINDOWS_TRACE_ARG:
			if not _attach_trace_route(args[3], args[4] if args.size() == 5 else ""):
				return
		else:
			_configure_system_override_observer(args[1])
			if args.size() == 5 and not _attach_system_override(args[1], args[4]):
				_show_original_status("failed")
				return
			var material := String(ProjectSettings.get_setting("hleig/trace_route/material_root", "res://trace-route-material"))
			_try_attach_trace_route(args[3], material)
		_windows_hosted = _feed.start_windows_title(args[1], args[2], args[3])
	_show_original_status("starting" if _windows_hosted else "failed")

func _mount_room_pause_overlay() -> void:
	if _mp1_pause_overlay != null:
		return
	_mp1_pause_overlay = Mp1PauseOverlay.new()
	_mp1_pause_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mp1_pause_overlay)
	_mp1_pause_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_connect_mp1_leave_controls()

func _show_room_hud(hud: Dictionary) -> void:
	if hud.is_empty():
		_mp1_pause_overlay.show_mark(0)
		return
	var phase := int(hud.pause_phase)
	var mark := 0
	var text := "Hardware Crack · Seat %d" % _mp1_seat if _mp1_presented > 0 else "Waiting for the Hardware Crack room"
	match phase:
		MP1_PAUSING:
			text = "Pausing…"
			mark = Mp1PauseOverlay.PAUSE
		MP1_PAUSED:
			text = "Paused"
			mark = Mp1PauseOverlay.PAUSE
		MP1_RESUMING:
			var remaining := int(hud.remaining_ms)
			mark = clampi(ceili(remaining / 1000.0), 1, 3) if remaining > 0 else Mp1PauseOverlay.PAUSE
			text = "Resuming in %d" % mark if remaining > 0 else "Waiting for both players…"
		MP1_SYNCHRONIZING:
			text = "Synchronizing…"
			mark = Mp1PauseOverlay.PAUSE
		MP1_PAUSE_FAILED:
			text = "Room synchronization interrupted"
	_mp1_pause_overlay.show_mark(mark)
	_sync_mp1_pause_menu(phase)
	if text != _mp1_pause_label:
		_mp1_pause_label = text
		print("HLEIG_MP1_HUD seat=%d phase=%d frame=%d remaining_ms=%d label=%s" %
			[_mp1_seat, phase, int(hud.pause_frame), int(hud.remaining_ms), text])
	$State.text = text

func _configure_system_override_observer(root: String) -> void:
	if not root.is_empty() and ClassDB.class_exists("HleigSystemOverrideFeed"):
		_system_override_root = root
		var observer: Object = ClassDB.instantiate("HleigSystemOverrideFeed")
		if observer.has_method("observed_course"):
			_system_override_observer = observer

func _sync_system_override_course() -> void:
	if _system_override_observer == null or _original_status != "running":
		return
	var course := String(_system_override_observer.observed_course())
	if course.is_empty() or course == _system_override_course:
		return
	if _system_override != null:
		_show_system_override(false)
		_system_override.stop()
		_system_override.queue_free()
		_system_override = null
	_attach_system_override(_system_override_root, course)

func _attach_system_override(game_root: String, course: String) -> bool:
	_system_override_course = course.to_lower()
	var scene := load(SYSTEM_OVERRIDE_SCENE) as PackedScene
	if scene == null:
		printerr("System Override view is unavailable.")
		return false
	_system_override = scene.instantiate()
	_system_override.boot_from_arguments = false
	_system_override.enable_local_input = false
	_system_override.require_campaign_display = _windows_campaign or _android_campaign or _portable_campaign
	_system_override.hosted_android_pad = _original
	_system_override.hide()
	add_child(_system_override)
	move_child(_system_override, 0)
	_system_override.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var resolved_layout := ""
	if _android_campaign and _original != null:
		resolved_layout = str(_original.originalCampaignOverridePath(_system_override_course))
	if not _system_override.attach_board_feed(game_root, course, resolved_layout):
		printerr(_system_override.error)
		_system_override.queue_free()
		_system_override = null
		return false
	return true

func system_override_view() -> Control:
	return _system_override

func windows_original_phase() -> int:
	return _feed.windows_title_phase() if _windows_hosted else 0

func stop_windows_original() -> int:
	if _system_override != null:
		_system_override.stop()
	return _feed.stop_windows_title() if _windows_hosted else 0

func _show_system_override(active: bool) -> void:
	if _system_override_visible == active:
		return
	_system_override_visible = active
	_system_override.visible = active
	$State.visible = not active
	$Pad.visible = _original_status == "running" and (not active or _original != null)
	if active:
		_reset_buttons()
		if _capture_layer != null:
			_capture_layer.hide()
		if _rays != null:
			_rays.hide()
	elif system_override_manual_input and _original_status == "running":
		_system_override.set_original_pad(0, 0, 0, 0, true)

func _update_system_override() -> bool:
	if _system_override == null or (_original == null and not _windows_hosted):
		return false
	var won: bool = _system_override_visible and _system_override.is_original_win()
	var event: Dictionary = _system_override.poll_original()
	if not event.is_empty():
		_show_system_override(_system_override.shows_original_board())
		if won and not _system_override_visible:
			system_override_handoff_complete = true
			$State.text = "Hardware Crack · Original board active"
			print("HLEIG_SYSTEM_OVERRIDE_CLIENT_HANDOFF generation=%d revision=%d step=%d" %
				[event.generation, event.revision, event.step])
	elif not _system_override.error.is_empty():
		_show_system_override(false)
	if _system_override_visible and system_override_manual_input and _original_status == "running":
		_system_override._send_local_pad(_buttons)
	return _system_override_visible and _system_override.is_original_playing()

func _try_attach_trace_route(cache: String, material: String) -> void:
	if not ClassDB.class_exists("HleigTraceRouteFeed"):
		return
	if not FileAccess.file_exists(material.path_join("scene-bindings.json")):
		material = ""
	_attach_trace_route(cache, material)

func _attach_trace_route(cache: String, material: String, require_composition := false) -> bool:
	_trace_route = TraceRouteLive.new()
	_trace_route.require_campaign_composition = require_composition
	add_child(_trace_route)
	move_child(_trace_route, 0)
	if _trace_route.attach(cache, material):
		_trace_route.set_screen_visible(false)
		return true
	_trace_route.queue_free()
	_trace_route = null
	_show_original_status("failed")
	return false

func _process(delta: float) -> void:
	if _android_campaign:
		_android_assistant_consumes_pad()
	if _mp1_pause_overlay != null:
		_poll_mp1_pause_menu()
	if _story_resume != null and _story_time_up():
		_finish_story_resume("timeout")
	if _portable_campaign:
		_poll_portable_campaign(delta)
		return
	if _android_campaign:
		if _original == null or _trace_route == null:
			return
		if _pump_warm_story_reload():
			return
		_status_elapsed += delta
		if _status_elapsed >= 0.25:
			_status_elapsed = 0.0
			_show_original_status(_original.originalStatus())
		if _original_status == "running":
			_send_campaign_pad()
			_poll_campaign_views(delta)
		elif _original_status in ["failed", "stopped"]:
			_frontend_canvas.hide()
		return
	if _windows_campaign:
		_poll_windows_campaign(delta)
		return
	var movie_dispatched := false
	var prepare_during_movie := false
	if _original != null:
		var movie_token := int(_original.pendingMovieToken())
		if movie_token != 0:
			var movie_name := String(_original.dispatchPendingMovie(movie_token))
			movie_dispatched = not movie_name.is_empty()
			if movie_dispatched:
				prepare_during_movie = OS.has_feature("android") and _mp1 == null and movie_name == ACT13_LEAD_IN
				print("HLEIG_MOVIE_DISPATCHED token=%d" % movie_token)
		_status_elapsed += delta
		if _status_elapsed >= 0.25:
			_status_elapsed = 0.0
			_show_original_status(_original.originalStatus())
	elif _windows_hosted:
		_status_elapsed += delta
		if _status_elapsed >= 0.25:
			_status_elapsed = 0.0
			_show_original_status(WINDOWS_TITLE_STATUS[_feed.windows_title_phase()])
	if _mp1 != null:
		if _mp1.pull(_feed):
			$State.text = "Hardware Crack · Seat %d" % _mp1_seat
			RenderingServer.frame_post_draw.connect(_mp1_frame_drawn.bind(_mp1.last_swap), CONNECT_ONE_SHOT)
		if _android_mp1 and _mp1_presented > 0 and _original_status == "running":
			_send_campaign_pad()
		if _windows_hosted:
			_show_room_hud(_feed.windows_room_hud())
		if _android_mp1 and not _mp1_quitting and _original_status in ["stopped", "failed"]:
			_finish_mp1_after_title_exit(0 if _original_status == "stopped" else 1)
		return
	if _show_act13_diagnostics:
		_trace_cover_graphics()
	_sync_system_override_course()
	if _trace_route != null and _original_status == "running":
		_trace_route.poll()
	if _update_system_override():
		if _trace_route != null:
			_trace_route.yield_screen()
		return
	if _trace_route != null and movie_dispatched:
		_trace_route.yield_screen()
	if not _completion_draw.is_empty():
		return
	if _update_campaign(delta):
		if _system_override_visible:
			_show_system_override(false)
		if _trace_route != null:
			_trace_route.yield_screen()
		if _intro_composition != null and _intro_composition.active:
			_retire_intro()
		if movie_dispatched:
			_campaign.release_completed_board()
		if prepare_during_movie:
			_prepare_loaded_board(true)
		return
	var event := _feed.poll()
	if _trace_route != null:
		if not event.is_empty() and event.phase == StateFeed.FRAME:
			_trace_route.yield_screen()
		elif _trace_route.owns_screen():
			if _system_override_visible:
				_show_system_override(false)
			if not _trace_route.screen_visible():
				if _capture_layer != null:
					_capture_layer.hide()
				if _rays != null:
					_rays.hide()
				_trace_route.set_screen_visible(true)
			return
		else:
			_trace_route.set_screen_visible(false)
	if prepare_during_movie and (event.is_empty() or event.phase != StateFeed.FRAME):
		_prepare_loaded_board(true)
	if (_visible_generation == 0 and _intro_composition != null
			and (event.is_empty() or event.phase == StateFeed.WAITING) and _present_intro()):
		return
	if event.is_empty():
		_prepare_loaded_board()
		_feed_silence += delta
		if _feed_silence >= 0.25:
			if _pointer.buttons != 0 or _pointer.cursor != PointerInput.INVALID:
				_pointer.update({"phase": StateFeed.WAITING})
				_clear_pointer_gesture()
				_sync_board_keyboard()
				_send_buttons()
			if _particles != null and _particles.suspend_live():
				_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
				if _bloom != null:
					_bloom.output.render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	_feed_silence = 0.0
	if _system_override_visible and event.phase == StateFeed.FRAME and event.has("board_cells"):
		_show_system_override(false)
		system_override_handoff_complete = true
		print("HLEIG_SYSTEM_OVERRIDE_CLIENT_HANDOFF generation=%d revision=%d scene=%s" %
			[event.generation, event.revision, event.scene])
	var particles_changed := _particles != null and _particles.update_live(_feed, event)
	var render_event := event
	if _particles != null and not _particles.render_frame.is_empty():
		render_event = _particles.render_frame
	if _rays != null:
		_present_camera(render_event)
		_present_rays(render_event)
	if _capture_layer != null:
		_present_captured_geometry(render_event, particles_changed)
		_trace_original_board(event)
	_pointer.update(event)
	if event.phase != StateFeed.FRAME or event.reason == StateFeed.COMPLETION_REASON:
		_clear_pointer_gesture()
	_sync_board_keyboard()
	if _manual_buttons() != 0 or (_original != null and OS.has_feature("android")
			and _original.controllerConfirmPressed()):
		_pointer.cancel()
	_send_buttons()
	match event.phase:
		StateFeed.WAITING:
			if _original == null and _original_status.is_empty():
				$State.text = "Waiting for the original runtime"
		StateFeed.FRAME:
			if _visible_generation != event.generation:
				_visible_generation = event.generation
				_printed_cursor = Vector2i(-1, -1)
				print("HLEIG_ACT13_LIVE_FRAME scene=%s generation=%d update=%d" %
					[event.scene, event.generation, event.epoch])
			if _printed_cursor != event.cursor:
				_printed_cursor = event.cursor
				print("HLEIG_ACT13_CURSOR update=%d column=%d row=%d" %
					[event.epoch, _printed_cursor.x, _printed_cursor.y])
			if _show_act13_diagnostics:
				$State.text = "Act 13 · Scene %d · Logic step %d" % [render_event.generation, render_event.epoch]
			if event.reason == StateFeed.COMPLETION_REASON:
				_completion_draw = event
				RenderingServer.frame_post_draw.connect(_completion_frame_drawn, CONNECT_ONE_SHOT)
		StateFeed.HIDDEN:
			$State.text = "Act 13 paused"
		StateFeed.RETIRED:
			if event.reason == StateFeed.COMPLETION_REASON:
				$State.text = "Act 13 complete"
				print("HLEIG_ACT13_COMPLETED scene=%s generation=%d last_update=%d" %
					[event.scene, event.generation, event.epoch])
			else:
				$State.text = "Original scene ended"
		StateFeed.CLOSED:
			$State.text = "Original scene ended"

func _update_campaign(delta: float) -> bool:
	if _campaign == null:
		return false
	var event := _feed.poll_hardware_crack()
	if not event.is_empty():
		_campaign_event = event
	var owned := _campaign.update(_feed, event, delta)
	if owned != _campaign_owned:
		_campaign_owned = owned
		if _rays != null:
			_rays.visible = not owned
		if owned:
			if _capture_layer != null:
				_capture_layer.hide()
			_refresh_host_controls()
			_pointer.update({"phase": StateFeed.WAITING})
			_clear_pointer_gesture()
			_sync_board_keyboard()
			_send_buttons()
		else:
			_camera_packet.clear()
			_capture_dirty = true
		$Pad.position.y = CAPTURE_PAD_Y if owned else _pad_home_y
	if owned:
		var chapter: String = _campaign_event.path.get_file().get_basename()
		var epoch := _campaign.displayed_epoch()
		var phase: int = _campaign_event.phase
		if _campaign.completion_pending():
			$State.text = "%s complete" % chapter
		elif epoch > 0:
			$State.text = "%s · Logic step %d" % [chapter, epoch]
		elif phase == StateFeed.HIDDEN:
			$State.text = "%s paused" % chapter
		elif phase == StateFeed.RETIRED or phase == StateFeed.CLOSED:
			$State.text = "%s complete" % chapter if _campaign_event.reason == StateFeed.COMPLETION_REASON \
				else "Original scene ended"
		else:
			$State.text = "Preparing %s" % chapter
	return owned

func _trace_original_board(event: Dictionary) -> void:
	if event.phase != StateFeed.FRAME or not event.has("board_cells"):
		_diagnostic_cells.clear()
		return
	var cells: PackedByteArray = event.board_cells
	if cells == _diagnostic_cells:
		return
	var mirrors := []
	var receivers := []
	for index in range(StateFeed.BOARD_COLUMNS * StateFeed.BOARD_ROWS):
		var type := cells[index * StateFeed.CELL_SIZE]
		if type == 2:
			var mirror := StateFeed.board_cell(cells, index)
			mirrors.append([index, mirror.owner, mirror.angle, mirror.target_angle, mirror.animating])
		elif type in [4, 5, 6, 13, 14]:
			receivers.append([index, type, cells[index * StateFeed.CELL_SIZE + 2] != 0])
	_diagnostic_cells = cells
	var trace := {
		"generation": event.generation, "update": event.epoch, "mirrors": mirrors, "receivers": receivers,
	}
	if event.has("camera"):
		trace["camera"] = event.camera.hex_encode()
	print("HLEIG_ACT13_BOARD " + JSON.stringify(trace))

func _present_camera(event: Dictionary) -> void:
	if _camera_reference.is_empty():
		return
	var packet: PackedByteArray = event.get("camera", PackedByteArray()) if event.phase == StateFeed.FRAME \
		else PackedByteArray()
	if _camera_packet == packet and (_intro_composition == null or not _intro_composition.active):
		return
	var delta := Projection.IDENTITY
	var live := _ray_reference
	if not packet.is_empty():
		live = HALF_PIXEL * StateFeed.camera_clip(packet)
		delta = live * _camera_reference.inverse
	_camera_packet = packet
	_rays.camera = live
	_camera_delta = delta
	RenderingServer.global_shader_parameter_set("act13_camera_delta", delta)
	BoardBacking.update_cover_eye(_capture, live if not packet.is_empty() else Projection.IDENTITY)
	_capture_dirty = true
	if not packet.is_empty():
		_camera_draw = {"generation": event.generation, "update": event.epoch, "pose": live.w}
		if not RenderingServer.frame_post_draw.is_connected(_camera_frame_drawn):
			RenderingServer.frame_post_draw.connect(_camera_frame_drawn, CONNECT_ONE_SHOT)

func _camera_frame_drawn() -> void:
	var translation: Vector4 = _camera_draw.pose
	print("HLEIG_ACT13_CAMERA_DRAWN generation=%d update=%d clip_translation=%s" %
		[_camera_draw.generation, _camera_draw.update, translation])
	_camera_draw.clear()

func _present_rays(event: Dictionary) -> void:
	var previous := _rays.projected
	if not _rays.update_from_native(event):
		return
	if event.phase != StateFeed.FRAME:
		_ray_draw.clear()
		return
	if previous == _rays.projected and _visible_generation == event.generation:
		return
	var projected_pixels := []
	for beam: PackedVector2Array in _rays.projected:
		var pixels := []
		for point: Vector2 in beam:
			pixels.append([point.x, point.y])
		projected_pixels.append(pixels)
	_ray_draw = {"generation": event.generation, "update": event.epoch,
		"scene": event.scene, "owner": event.owner, "pixels": projected_pixels}

func _ray_frame_drawn() -> void:
	if not _ray_draw.is_empty():
		if _bloom != null:
			_ray_draw["composited_levels"] = 3
		print("HLEIG_ACT13_RAYS_DRAWN " + JSON.stringify(_ray_draw))
		_ray_draw.clear()

func _load_captured_geometry() -> void:
	var camera_path := CAPTURE_ROOT.path_join("camera-reference.json")
	_camera_reference = CapturedGeometry.load_camera_reference(CAPTURE_ROOT)
	if _camera_reference.is_empty() and FileAccess.file_exists(camera_path):
		printerr("Invalid Act 13 live camera reference")
	_capture = CapturedGeometry.build(CAPTURE_ROOT + "act13-original-geometry.glb",
		CAPTURE_ROOT + "geometry-manifest.json", CAPTURE_ROOT + "texture-manifest.json",
		_camera_reference.get("wide_draws", {}))
	if _capture.is_empty():
		_camera_reference.clear()
		printerr("Invalid Act 13 draw capture")
		return
	var viewport: SubViewport = _capture.viewport
	if _capture.region.size == CapturedGeometry.SIZE and FileAccess.file_exists(CAPTURE_ROOT + "board-backing.json"):
		if not BoardBacking.attach(CAPTURE_ROOT, _capture):
			printerr("Invalid Act 13 backing capture")
	# Compatibility MSAA can blend the translucent PCB over the opaque devices on Android.
	viewport.msaa_3d = _board_msaa(0 if _capture.get("premultiplied", false) else 2)
	print("HLEIG_ACT13_BOARD_MSAA samples=%d" % ([0, 2, 4][viewport.msaa_3d]))
	var mirror_path := CAPTURE_ROOT.path_join("mirror")
	if FileAccess.file_exists(mirror_path.path_join("mirror-manifest.json")):
		var mirror_layer := MirrorLayer.new()
		if _capture.region.size == CapturedGeometry.SIZE \
				and mirror_layer.configure(mirror_path, viewport, _capture.get("authored_cube"), _capture):
			_mirrors = mirror_layer
		else:
			printerr("Invalid Act 13 mirror calibration")
	for material: ShaderMaterial in _capture.materials:
		material.set_shader_parameter("sample_base", true)
	var receiver_path := CAPTURE_ROOT.path_join("receivers")
	if FileAccess.file_exists(receiver_path.path_join("receiver-optics.json")):
		var receiver_layer := ReceiverLayer.new()
		if _capture.region.size == CapturedGeometry.SIZE and receiver_layer.configure(receiver_path, _capture):
			_receivers = receiver_layer
		else:
			printerr("Invalid Act 13 receiver optic calibration")
	var atlas := AtlasTexture.new()
	atlas.atlas = viewport.get_texture()
	atlas.region = Rect2(_capture.region)
	atlas.filter_clip = true
	_capture_layer = TextureRect.new()
	_capture_layer.texture = atlas
	_capture_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_capture_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_capture_layer.hide()
	add_child(_capture_layer)
	move_child(_capture_layer, 0)
	if _capture.region.size == CapturedGeometry.SIZE and FileAccess.file_exists(CAPTURE_ROOT + "backdrop-manifest.json"):
		var backdrop := CapturedGeometry.load_backdrop(CAPTURE_ROOT)
		if backdrop.is_empty():
			printerr("Invalid Act 13 original backdrop")
		else:
			_capture["backdrop_frame"] = backdrop.frame
			var backdrop_node: TextureRect = backdrop.node
			if _configure_live_bloom(viewport, backdrop_node.texture):
				backdrop_node.free()
				var intro_path := CAPTURE_ROOT.path_join("intro-atlas")
				if FileAccess.file_exists(intro_path.path_join("atlas.json")):
					var intro := IntroComposition.new()
					if intro.configure(self, _capture_layer, _bloom, intro_path):
						_intro_composition = intro
					else:
						push_warning("Invalid Act 13 intro atlas")
			else:
				_capture_layer.add_child(backdrop_node)
	if _bloom == null:
		add_child(viewport)
		if _capture.get("premultiplied", false):
			var material := CanvasItemMaterial.new()
			material.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
			_capture_layer.material = material
	if _mirrors == null or _receivers == null or _hud_tools == null:
		_camera_reference.clear()
	var component_path := CAPTURE_ROOT.path_join("components")
	if not _camera_reference.is_empty() and FileAccess.file_exists(component_path.path_join("component-draws.json")):
		var components := Components.new()
		if components.configure(component_path, viewport, _capture.component_reflection, _capture.component_reflection_fetch):
			_components = components
			print("HLEIG_HARDWARE_CRACK_COMPONENT_CATALOGUE_READY")
		else:
			printerr("Invalid Hardware Crack component catalogue")
	var detail_path := CAPTURE_ROOT.path_join("component_details")
	if _components != null and FileAccess.file_exists(detail_path.path_join("wire-catalogue.json")):
		var details := ComponentDetails.new()
		if details.configure(detail_path, viewport, _capture.pack_sha256,
				_capture.component_reflection_fetch, _capture.component_reflection):
			_component_details = details
			print("HLEIG_ACT13_COMPONENT_DETAILS_READY")
		else:
			printerr("Invalid Hardware Crack component detail catalogue")
	if not _camera_reference.is_empty() and FileAccess.file_exists(CAPTURE_ROOT.path_join("beam-flares.json")):
		var layer := BeamFlares.new()
		var inverse: Projection = _camera_reference.inverse
		if layer.configure(CAPTURE_ROOT, _capture.capture_sha256, inverse.inverse(), viewport):
			_beam_flares = layer
		else:
			printerr("Invalid Act 13 beam flare capture")
	var particle_path := CAPTURE_ROOT.path_join("particles")
	if not _camera_reference.is_empty() and FileAccess.file_exists(particle_path.path_join("particle-textures.json")):
		var layer := Particles.new()
		if layer.configure(particle_path, viewport, _capture.pack_sha256):
			_particles = layer
		else:
			printerr("Invalid Act 13 particle assets")

func _board_msaa(android_default := 2) -> Viewport.MSAA:
	var samples := android_default if OS.has_feature("android") else 4
	var config := ConfigFile.new()
	if config.load(CLIENT_CONFIG) == OK:
		var configured = config.get_value("rendering", "act13_msaa", samples)
		if configured is int and configured in [0, 2, 4]:
			samples = configured
	return {0: Viewport.MSAA_DISABLED, 2: Viewport.MSAA_2X, 4: Viewport.MSAA_4X}[samples]

func _configure_live_bloom(board: SubViewport, backdrop: Texture2D) -> bool:
	var path := CAPTURE_ROOT + "bloom-manifest.json"
	if not FileAccess.file_exists(path):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	var layer := LiveBloom.new()
	var board_premultiplied: bool = _capture.get("premultiplied", false)
	if not data is Dictionary or not layer.configure(data, board, backdrop, board_premultiplied):
		printerr("Invalid Act 13 bloom calibration")
		return false
	if data.has("present_gamma_sha256"):
		var gamma_digest := String(data.present_gamma_sha256)
		if layer.load_present_gamma(CAPTURE_ROOT.path_join("present-gamma.bin"), gamma_digest):
			print("HLEIG_ACT13_PRESENT_GAMMA_ACTIVE sha256=" + gamma_digest)
		else:
			printerr("Invalid Act 13 presentation gamma table")
	_bloom = layer
	_rays.core_radius = layer.core_radius
	if layer.core_radius > 0.0:
		_board_shafts = BoardShafts.new()
		_board_shafts.configure(layer.core_radius)
		board.add_child(_board_shafts)
		# Sampling depth on a multisampled mobile PCB can disturb the following transparency pass.
		var mobile_multisampled_pcb := OS.has_feature("android") and board_premultiplied \
			and board.msaa_3d != Viewport.MSAA_DISABLED
		if not mobile_multisampled_pcb:
			_board_light_field = BoardLightField.new()
			_board_light_field.configure(layer.core_radius, _capture.get("light_pcb", {}))
			board.add_child(_board_light_field)
			_receiver_normals = ReceiverNormals.new()
			_receiver_normals.configure()
			board.add_child(_receiver_normals)
			if _capture.has("rail_light_surface"):
				_rail_normals = ReceiverNormals.new()
				_rail_normals.configure()
				board.add_child(_rail_normals)
		_device_glints = DeviceGlints.new()
		var use_receiver_glints := _receivers == null or not _receivers.has_projectors()
		_device_glints.configure(not _capture.get("emitter_indicators_ready", false), use_receiver_glints)
		board.add_child(_device_glints)
		print("HLEIG_ACT13_SHAFT_CORE_READY radius=%.7f" % layer.core_radius)
	var hud_path := CAPTURE_ROOT.path_join("hud")
	if FileAccess.file_exists(hud_path.path_join("hud-tools.json")):
		var tools_layer := HudTools.new()
		var live_region: Rect2i = _camera_reference.get("hud_rect", Rect2i())
		var cabinet_path := CAPTURE_ROOT.path_join("cabinet")
		var cabinet_calibrated := (_camera_reference.has("cabinet_rect")
			and FileAccess.file_exists(cabinet_path.path_join("cabinet.json")))
		if cabinet_calibrated:
			live_region = live_region.merge(_camera_reference.cabinet_rect)
		var live_board: SubViewport = board if live_region.has_area() else null
		if tools_layer.configure(hud_path, _capture.capture_sha256, backdrop,
				live_board.get_texture() if live_board != null else null, live_region, 6 if cabinet_calibrated else 0,
				board_premultiplied):
			_hud_tools = tools_layer
			if cabinet_calibrated:
				var cabinet := Cabinet.new()
				# The opaque rail needs to contribute depth before the board lights.
				var rail_target := board if _board_light_field != null else null
				if cabinet.attach(cabinet_path, _hud_tools.viewport, _hud_tools.region, "", rail_target):
					_cabinet = cabinet
					print("HLEIG_ACT13_TOOL_SCANLINES_READY")
				else:
					printerr("Invalid Act 13 cabinet scanline capture")
			_bloom.attach_hud(_hud_tools.viewport, _hud_tools.region, live_board)
		else:
			printerr("Invalid Act 13 tool HUD capture")
	add_child(_bloom.output)
	_capture_layer.texture = _bloom.output.get_texture()
	_rays.hide()
	return true

func _prepare_loaded_board(during_movie := false) -> void:
	if (_board_preparation_started or _capture_rendered or _capture_layer == null
			or _capture_layer.visible
			or (not during_movie and not _feed.board_preparation_requested())):
		return
	_board_preparation_started = true
	var started := Time.get_ticks_usec()
	var preparation: BoardPreparation
	if during_movie:
		var viewport: SubViewport = _capture.viewport
		preparation = BoardPreparation.new()
		preparation.add_hidden_draws(viewport)
		if _components != null:
			_components.prepare_draws(preparation)
		if _component_details != null:
			_component_details.prepare_draws(preparation)
		if _particles != null:
			_particles.prepare_draws(preparation)
		viewport.add_child(preparation)
	_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _hud_tools != null:
		_hud_tools.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _bloom != null:
		var paths: Array[PackedVector2Array] = []
		_bloom.update(paths, true)
	print("HLEIG_ACT13_BOARD_PREPARATION_STARTED")
	if preparation != null:
		print("HLEIG_ACT13_RESOURCE_PREPARATION movie=%s draws=%d" %
			[ACT13_LEAD_IN, preparation.get_child_count()])
	RenderingServer.frame_post_draw.connect(_board_preparation_drawn.bind(started, preparation), CONNECT_ONE_SHOT)

func _trace_cover_graphics() -> void:
	var snapshot := _feed.board_cover_graphics_after(_cover_graphics_revision)
	if snapshot.is_empty():
		return
	_cover_graphics_revision = snapshot.revision
	var row := {"revision": snapshot.revision, "present": snapshot.present, "logical_generation": _visible_generation}
	if snapshot.present:
		var pose: PackedByteArray = snapshot.pose
		var camera: Projection = snapshot.camera
		row["cover_y"] = pose.decode_float(52)
		row["camera_y"] = camera.w.y
		row["view_w"] = camera.w.w
		row["component_revision"] = snapshot.component_revision
		if not snapshot.backdrop_shade.is_empty():
			row["backdrop_alpha"] = Array(snapshot.backdrop_shade.alpha)
	print("HLEIG_ACT13_COVER_GRAPHICS " + JSON.stringify(row))

func _present_intro() -> bool:
	if _intro_composition == null or _components == null or _camera_reference.is_empty() or not _capture.has("cover_pose"):
		return false
	var snapshot := _feed.board_cover_graphics_after(_intro_exchange_revision)
	if snapshot.is_empty():
		return _intro_composition.active
	_intro_exchange_revision = snapshot.revision
	if not snapshot.present:
		if _intro_composition.active:
			_intro_composition.finish()
			_capture_layer.hide()
			_refresh_host_controls()
		return false
	if snapshot.component_revision == 0 or snapshot.backdrop_shade.is_empty():
		return _intro_composition.active
	var packet := _feed.board_intro_draws_at(snapshot.revision)
	var draws := _intro_composition.validate(packet, snapshot.revision)
	if draws.is_empty():
		return _intro_composition.active
	var reference: Projection = _camera_reference.projection
	var revision: int = snapshot.component_revision
	if revision != _intro_component_revision:
		var bundle := _feed.component_bundle_at(revision)
		var draws_for_revision: PackedByteArray = _feed.component_draws_at(revision) if bundle.is_empty() else bundle[0]
		if not _components.apply_live(draws_for_revision, reference):
			return _intro_composition.active
		if not bundle.is_empty() and _component_details != null:
			_component_details.present(bundle[1], revision, reference)
		_set_component_baseline_visible(false)
		_intro_component_revision = revision
	_rays.camera = HALF_PIXEL * snapshot.camera
	_camera_delta = _rays.camera * _camera_reference.inverse
	RenderingServer.global_shader_parameter_set("act13_camera_delta", _camera_delta)
	BoardBacking.update_cover(_capture, snapshot.pose, reference)
	BoardBacking.update_cover_eye(_capture, _rays.camera)
	_intro_composition.apply(packet, draws, snapshot.backdrop_shade)
	if _windows_act13_cursor != null:
		_windows_act13_cursor.hide()
	if _cabinet != null:
		_cabinet.set_board_rail_visible(false)
	_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var paths: Array[PackedVector2Array] = []
	_bloom.show_hud(false)
	_bloom.update(paths, true)
	_capture_layer.show()
	_refresh_host_controls()
	var backgrounds := packet.decode_u32(20)
	var overlay := draws.size() - backgrounds
	RenderingServer.frame_post_draw.connect(_intro_frame_drawn.bind(snapshot.revision, backgrounds, overlay),
		CONNECT_ONE_SHOT)
	return true

func _intro_frame_drawn(revision: int, backgrounds: int, overlay: int) -> void:
	if _intro_composition == null or not _intro_composition.active or not _capture_layer.visible:
		return
	_intro_drawn_frames += 1
	var stage := backgrounds if overlay > 0 else backgrounds + 2
	if stage != _intro_last_stage:
		_intro_last_stage = stage
		print("HLEIG_ACT13_INTRO_PRESENT revision=%d backgrounds=%d overlay=%d frame=%d" % [
			revision, backgrounds, overlay, _intro_drawn_frames])

func _retire_intro() -> void:
	if _intro_composition == null or ((_windows_campaign or _android_campaign) and not _intro_composition.active):
		return
	if _intro_drawn_frames > 0:
		print("HLEIG_ACT13_INTRO_RETIRED frames=%d" % _intro_drawn_frames)
	var retired := _intro_composition
	retired.finish()
	if _windows_campaign or _android_campaign:
		_intro_drawn_frames = 0
		_intro_last_stage = -1
		_capture_dirty = true
		return
	_intro_composition = null
	# Destruction can make the renderer synchronize with the retiring targets.
	# Let the first gameplay exchanges present before freeing the intro viewports.
	get_tree().create_timer(1.25).timeout.connect(func() -> void: retired.dispose())
	_capture_dirty = true
	if _capture_layer.visible:
		$Pad.position.y = CAPTURE_PAD_Y
		_refresh_host_controls()

func _board_preparation_drawn(started: int, preparation: BoardPreparation) -> void:
	if is_instance_valid(preparation):
		preparation.get_parent().remove_child(preparation)
		preparation.queue_free()
		if _bloom != null:
			_bloom.invalidate()
	print("HLEIG_ACT13_BOARD_PREPARATION_DRAWN ms=%.2f" % ((Time.get_ticks_usec() - started) / 1000.0))

func _update_live_components(event: Dictionary) -> bool:
	if _components == null:
		return false
	var changed := false
	if event.generation != _component_generation or event.phase in [StateFeed.RETIRED, StateFeed.CLOSED]:
		_component_generation = event.generation
		_component_revision = 0
		if _component_details != null:
			_component_details.clear()
		if not _component_layout.is_empty():
			_components.clear()
			_component_layout = ""
			_component_draw = ""
			changed = true
		changed = _set_component_baseline_visible(true) or changed
	if event.phase != StateFeed.FRAME or not event.has("camera"):
		return changed
	var swap: Dictionary = event.get("draw_swap", {})
	var paired := not swap.is_empty()
	var revision: int = swap.get("component_revision", 0)
	if paired:
		# A captured fallback can belong to a different randomized board.
		changed = _set_component_baseline_visible(false) or changed
		if revision == 0 or revision == _component_revision:
			return changed
	var bundle: Array[PackedByteArray] = []
	if paired and _component_details != null:
		bundle = _feed.component_bundle_at(revision)
	var packet: PackedByteArray
	if paired:
		packet = _feed.component_draws_at(revision) if bundle.is_empty() else bundle[0]
	else:
		packet = _feed.component_draws(_component_revision)
	if packet.size() < Components.PACKET_HEADER or (paired and packet.decode_u64(8) != revision):
		return changed
	var received := packet.decode_u64(8)
	var inverse: Projection = _camera_reference.inverse
	var camera := inverse.inverse()
	if not _components.apply_live(packet, camera):
		if packet.decode_u32(4) != 0:
			printerr("HLEIG_ACT13_COMPONENTS_REJECTED revision=%d draws=%d" %
				[received, packet.decode_u32(4)])
		return changed
	_component_revision = received
	if _component_details != null:
		if bundle.is_empty():
			_component_details.clear()
		elif not _component_details.present(bundle[1], received, camera):
			printerr("HLEIG_ACT13_COMPONENT_DETAILS_REJECTED revision=%d" % received)
		elif _component_details.draw_count > 0 and _component_details_drawn_generation != event.generation \
				and not RenderingServer.frame_post_draw.is_connected(_component_detail_frame_drawn):
			RenderingServer.frame_post_draw.connect(_component_detail_frame_drawn, CONNECT_ONE_SHOT)
	_set_component_baseline_visible(false)
	if _component_layout != _components.layout_sha256:
		_component_layout = _components.layout_sha256
		_component_draw = "generation=%d update=%d swap_revision=%d draws=%d layout=%s" % [
			event.generation, event.epoch, _component_revision, packet.decode_u32(4), _component_layout]
		if not RenderingServer.frame_post_draw.is_connected(_component_frame_drawn):
			RenderingServer.frame_post_draw.connect(_component_frame_drawn, CONNECT_ONE_SHOT)
	return true

func _component_detail_frame_drawn() -> void:
	if (_capture_layer.visible and _component_details.draw_count > 0
			and _component_details.revision == _component_revision):
		_component_details_drawn_generation = _component_generation
		print("HLEIG_ACT13_COMPONENT_DETAILS_DRAWN generation=%d revision=%d draws=%d" % [
			_component_generation, _component_revision, _component_details.draw_count])

func _component_frame_drawn() -> void:
	if not _component_draw.is_empty() and _capture_layer.visible:
		print("HLEIG_ACT13_COMPONENTS_DRAWN " + _component_draw)
	_component_draw = ""

func _set_component_baseline_visible(visible: bool) -> bool:
	if visible == _component_baseline_visible:
		return false
	_component_baseline_visible = visible
	for instance: MeshInstance3D in _capture.component_nodes:
		instance.visible = visible
	return true

func _present_captured_geometry(event: Dictionary, particles_changed: bool) -> void:
	var visible_frame: bool = event.phase == StateFeed.FRAME
	var swap: Dictionary = event.get("draw_swap", {})
	if not _camera_reference.is_empty():
		var cover: PackedByteArray = swap.get("cover_pose", PackedByteArray()) if visible_frame else PackedByteArray()
		if visible_frame and not _capture_rendered and cover.is_empty() and _capture.has("cover_pose") \
				and _feed.board_cover_supported():
			# The first logic event can arrive ahead of its retired draw exchange.
			# Keep the preparation screen briefly to avoid exposing the settled cover before opening.
			var now := Time.get_ticks_msec()
			if _cover_wait_until == 0:
				_cover_wait_until = now + 100
			if now < _cover_wait_until:
				return
		_capture_dirty = BoardBacking.update_cover(_capture, cover, _camera_reference.projection) or _capture_dirty
	if visible_frame or (_intro_composition != null and _intro_composition.active
			and event.phase != StateFeed.WAITING):
		_retire_intro()
	var components_changed := _update_live_components(event)
	var changed := _mirrors != null and _mirrors.update(event)
	var flare_snapshot := PackedFloat32Array()
	var scan_phases := PackedFloat32Array()
	var cabinet_phases := Vector2.INF
	if visible_frame:
		if not swap.is_empty():
			flare_snapshot = swap.flares
			scan_phases = swap.mirrors
			cabinet_phases = swap.cabinet
		else:
			if _beam_flares != null:
				flare_snapshot = _feed.beam_flares()
			scan_phases = _feed.mirror_scan_phases()
			if _cabinet != null:
				cabinet_phases = _feed.cabinet_scan_phases()
	var carrier_cells: PackedByteArray = swap.get("mirror_carriers", PackedByteArray()) if visible_frame \
		else PackedByteArray()
	var carriers_changed := _mirrors != null and _mirrors.update_carrier_cells(carrier_cells)
	var flares_changed := _beam_flares != null and _beam_flares.update(flare_snapshot)
	if flares_changed and not flare_snapshot.is_empty() and not _beam_flares_live:
		_beam_flares_live = true
		print("HLEIG_ACT13_BEAM_FLARES_LIVE generation=%d update=%d" % [event.generation, event.epoch])
	# An exchange with no scan phase has no original scan draw for that cell.
	var live_scan := not swap.is_empty() or _windows_hosted or _original != null
	var mirror_scan_changed := _mirrors != null and _mirrors.update_scan_phases(scan_phases, live_scan)
	if mirror_scan_changed and not scan_phases.is_empty() and not _mirror_scan_animated:
		_mirror_scan_animated = true
		print("HLEIG_ACT13_MIRROR_SCAN_LIVE generation=%d update=%d" % [event.generation, event.epoch])
	var order_changed := _particles != null and _beam_flares != null \
		and _particles.apply_flare_order(_beam_flares, swap.get("flare_order", PackedByteArray()))
	var receivers_changed := _receivers != null and _receivers.update(event)
	var shaft_changed := _board_shafts != null and _board_shafts.update(_rays.core_world(), _rays.camera)
	var receiver_mask := _receivers.active_mask() if visible_frame and _receivers != null else 0
	var light_changed := _board_light_field != null and _board_light_field.update(
		_rays.core_world(), _rays.camera, receiver_mask)
	if _receiver_normals != null and _components != null and _receiver_normals.update_surfaces(
			_rays.camera, receiver_mask, _components.surface_revision, _components.receiver_surfaces()):
		_board_light_field.set_receiver_normals(_receiver_normals.get_texture(), _receiver_normals.texture_region)
		light_changed = true
	if visible_frame and _rail_normals != null and _rail_normals.update_rail_surface(
			_rays.camera, _capture.rail_light_surface):
		_board_light_field.set_rail_normals(_rail_normals.get_texture(), _rail_normals.texture_region)
		light_changed = true
	var receiver_scan_changed := _receivers != null and _receivers.update_scan_phases(scan_phases)
	var terminal_origins := _beam_flares.terminal_origins() if _beam_flares != null and not swap.is_empty() \
		else PackedVector3Array()
	var glints_changed := _device_glints != null and _device_glints.update(
		_rays.core_world() if visible_frame else [], _rays.camera,
		event.get("board_cells", PackedByteArray()) if visible_frame else PackedByteArray(), terminal_origins)
	var hud_changed := _hud_tools != null and _hud_tools.update(event)
	var scan_changed := visible_frame and _cabinet != null and _cabinet.set_scan_phases(cabinet_phases)
	if scan_changed and not _cabinet_animated:
		_cabinet_animated = true
		print("HLEIG_ACT13_TOOL_SCANLINES_LIVE generation=%d update=%d" % [event.generation, event.epoch])
	if hud_changed:
		var hud_visible := not _hud_tools.counts.is_empty()
		_bloom.show_hud(hud_visible)
		if _cabinet != null:
			_capture_dirty = _cabinet.set_board_rail_visible(hud_visible) or _capture_dirty
	_capture_dirty = (_capture_dirty or components_changed or changed or flares_changed or particles_changed
		or mirror_scan_changed or carriers_changed or receivers_changed or receiver_scan_changed or shaft_changed or light_changed
		or glints_changed or order_changed)
	if _capture_layer.visible != visible_frame:
		_capture_layer.visible = visible_frame
		$Pad.position.y = CAPTURE_PAD_Y if visible_frame else _pad_home_y
		_refresh_host_controls()
	if not visible_frame:
		_mirror_draw.clear()
		_receiver_draw.clear()
		_hud_draw.clear()
		if _bloom != null:
			_bloom.invalidate()
		return
	var redraw := not _capture_rendered or _capture_dirty
	if redraw:
		_capture.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		if not _camera_reference.is_empty() and _hud_tools != null and not _hud_tools.counts.is_empty():
			_hud_tools.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		_capture_dirty = false
	if _bloom != null:
		if _visible_generation != event.generation:
			_bloom.invalidate()
		# The original fine glow samples the unshifted ray projection.
		var emission_offset := Vector2.ZERO if _camera_packet.is_empty() else -BOARD_PIXEL_CENTER
		_bloom.update(_rays.projected, redraw or hud_changed or scan_changed,
			emission_offset, _rays.core_polygons)
	if not _capture_rendered:
		_capture_rendered = true
		RenderingServer.frame_post_draw.connect(_captured_geometry_drawn, CONNECT_ONE_SHOT)
	if changed:
		_mirror_draw = {"session": event.session, "generation": event.generation, "update": event.epoch,
			"poses": _mirrors.poses}
		if not RenderingServer.frame_post_draw.is_connected(_mirror_frame_drawn):
			RenderingServer.frame_post_draw.connect(_mirror_frame_drawn, CONNECT_ONE_SHOT)
	if receivers_changed:
		_receiver_draw = {"generation": event.generation, "update": event.epoch,
			"receivers": _receivers.visible_states()}
		if not RenderingServer.frame_post_draw.is_connected(_receiver_frame_drawn):
			RenderingServer.frame_post_draw.connect(_receiver_frame_drawn, CONNECT_ONE_SHOT)
	if hud_changed and not _hud_tools.counts.is_empty():
		_hud_draw = {"generation": event.generation, "update": event.epoch, "counts": _hud_tools.counts}
		if not RenderingServer.frame_post_draw.is_connected(_hud_frame_drawn):
			RenderingServer.frame_post_draw.connect(_hud_frame_drawn, CONNECT_ONE_SHOT)

func _hud_frame_drawn() -> void:
	if not _hud_draw.is_empty():
		print("HLEIG_ACT13_HUD_TOOLS_DRAWN " + JSON.stringify(_hud_draw))

func _receiver_frame_drawn() -> void:
	if not _receiver_draw.is_empty():
		print("HLEIG_ACT13_RECEIVERS_DRAWN " + JSON.stringify(_receiver_draw))

func _completion_frame_drawn() -> void:
	print("HLEIG_ACT13_FINAL_DRAWN scene=%s generation=%d update=%d" %
		[_completion_draw.scene, _completion_draw.generation, _completion_draw.epoch])
	_completion_draw.clear()

func _mirror_frame_drawn() -> void:
	if not _mirror_draw.is_empty():
		print("HLEIG_ACT13_MIRRORS_DRAWN " + JSON.stringify(_mirror_draw))
		_mirror_draw.clear()

func _captured_geometry_drawn() -> void:
	_capture.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	print("HLEIG_ACT13_GEOMETRY_DRAWN " + JSON.stringify({
		"source_frame": _capture.source_frame, "scissored_draws": _capture.materials.size(),
		"strips_drawn": _capture.strips_drawn, "shared_meshes": _capture.shared_meshes,
		"textures": _capture.texture_count, "viewport_updates": 1,
		"live_camera": not _camera_reference.is_empty(),
	}))
	if _capture.has("backdrop_frame"):
		print("HLEIG_ACT13_BACKDROP_DRAWN frame=%d generation=%d" %
			[_capture.backdrop_frame, _visible_generation])

func _refresh_host_controls() -> void:
	if _android_mp1:
		var playing := _original_status == "running" and _mp1_presented > 0
		$State.visible = not playing
		$Stop.hide()
		$Pad.hide()
		if _android_pad != null:
			_android_pad.set_enabled(playing and not _mp1_menu_owns_touch)
		return
	if _android_campaign or (_portable_campaign and _android_pad != null):
		$State.visible = _original_status in ["stopped", "failed", "data_missing"]
		$Stop.hide()
		if _android_pad != null:
			_android_pad.set_enabled(_original_status == "running")
		return
	if _windows_campaign or _portable_campaign:
		$State.visible = _original_status in ["stopped", "failed", "data_missing", "invalid_room_ticket"] or (
			not _campaign_independent and (
				_campaign_texture == null if _windows_campaign_view == "frontend"
				else not (_windows_campaign_draw or _windows_campaign_opening)))
		if _campaign_independent and $State.visible:
			$State.z_index = 20
		$Stop.hide()
		$Pad.hide()
		return
	if _mp1 != null and OS.get_name() == "Windows" and not _show_act13_diagnostics:
		$State.show()
		$Stop.hide()
		$Pad.hide()
		return
	var focused_board := _original_status == "running" and not _show_act13_diagnostics \
		and _capture_layer != null and _capture_layer.visible
	$State.visible = not focused_board
	$Stop.visible = _original_status in ["starting", "running"] and not focused_board
	if _system_override_visible:
		$State.hide()
	var intro_owns_screen := _intro_composition != null and _intro_composition.active
	var show_pad := _original_status == "running" and not intro_owns_screen \
		and (not focused_board or OS.has_feature("android"))
	if not show_pad and _buttons != 0:
		_buttons = 0
		_send_buttons()
	$Pad.visible = show_pad

func _show_original_status(status: String) -> void:
	if _original_status == status:
		return
	_original_status = status
	if status in ["failed", "stopped", "data_missing"]:
		_finish_story_resume(status)
	if _system_override_visible and status in ["stopped", "failed"]:
		_show_system_override(false)
	if status in ["stopped", "failed"] and _campaign != null:
		_campaign.reset()
	_refresh_host_controls()
	match status:
		"starting":
			$State.text = "Starting the original runtime"
		"running":
			$State.text = "Loading campaign" if _windows_campaign else (
				"Waiting for the Hardware Crack room" if _mp1 != null else (
				"Original runtime active · Trace Route" if _trace_route != null else
				"Original runtime active · Waiting for original board"))
			if _uses_left_stick():
				_send_left_stick()
		"stopped":
			$State.text = "Original runtime stopped"
		"data_missing":
			$State.text = "Original game data is unavailable"
		"failed":
			$State.text = "Original runtime could not start"
		"invalid_room_ticket":
			$State.text = "Invalid local room ticket"
	print("HLEIG_HOSTED_STATE " + status)

func _stop_original() -> void:
	if _original == null and not _windows_hosted:
		return
	_reset_buttons()
	if _campaign != null:
		_campaign.reset()
	if _original != null:
		_original.stopOriginal()
	else:
		_feed.stop_windows_title()
	$Stop.hide()
	$Pad.hide()
	$State.text = "Stopping the original runtime"

func _set_button(mask: int, down: bool) -> void:
	_buttons = _buttons | mask if down else _buttons & ~mask
	_pointer.cancel()
	_send_buttons()

func _reset_buttons() -> void:
	_stop_android_feedback()
	if _android_pad != null:
		_android_pad.clear()
	_touch_pad_buttons = 0
	_touch_pad_stick = Vector2.ZERO
	_touch_trigger = 0
	_touch_left_trigger = 0
	_buttons = 0
	_mp1_menu_buttons = 0
	_keyboard_buttons = 0
	_controller_buttons.clear()
	_left_sticks.clear()
	_right_triggers.clear()
	_left_triggers.clear()
	_keyboard_trigger = false
	_send_left_stick()
	_pointer.update({"phase": StateFeed.WAITING})
	_clear_pointer_gesture()
	_sync_board_keyboard()
	_send_buttons()

func _manual_buttons() -> int:
	var buttons := _buttons | _keyboard_buttons
	for controller: int in _controller_buttons.values():
		buttons |= controller
	return buttons

func _send_buttons() -> void:
	if _windows_campaign or _android_campaign or _portable_campaign or _android_mp1:
		_send_campaign_pad()
		return
	if _system_override_visible:
		return
	var next := _manual_buttons() | _pointer.buttons | _mp1_menu_buttons
	if next == _sent_buttons or (_original == null and not _windows_hosted):
		return
	_sent_buttons = next
	if _original != null:
		_original.setOriginalButtons(next)
	elif _windows_hosted:
		_feed.set_windows_title_buttons(next)

func _controller_connection_changed(device: int, connected: bool) -> void:
	if not connected:
		_right_triggers.erase(device)
		_left_triggers.erase(device)
		_controller_buttons.erase(device)
		_left_sticks.erase(device)
		_send_buttons()

func _start_story_resume(node: String, event: String, external_loading := false,
		budget_ms := CampaignResume.TIME_LIMIT_MS) -> void:
	if node.is_empty() or event.is_empty():
		return
	_windows_choice_context = ""
	_windows_choice_event = ""
	OS.set_environment("HLEIG_STORY_JUMP_BOOT", "1")
	OS.set_environment("HLEIG_STORY_JUMP_CLOCK", "1")
	OS.set_environment("HLEIG_STORY_SKIP_DRAW_FEED", "1")
	_story_entered_campaign = false
	_story_resume = CampaignResume.new()
	add_child(_story_resume)
	_story_resume.stage_changed.connect(_publish_story_stage)
	_story_resume.configure(node, event, not external_loading, budget_ms)
	if external_loading:
		_story_render_suspended = true
		_story_old_max_fps = Engine.max_fps
		Engine.max_fps = 60
		RenderingServer.set_render_loop_enabled(false)

func _pump_warm_story_reload() -> bool:
	if _story_warm_reloading:
		var status: String = WINDOWS_TITLE_STATUS[_feed.windows_title_phase()] if _windows_campaign else String(_original.originalStatus())
		if status == "running":
			_story_warm_reloading = false
			var attached := false
			if _windows_campaign:
				attached = _feed.renew_campaign_feed()
			else:
				_feed.detach()
				attached = _feed.attach()
			if not attached:
				_show_original_status("failed")
				_fail_warm_story_reload("reload-failed")
				return true
			_trace_route.reset_for_title_reload()
			_campaign_event.clear()
			_windows_act13.clear()
			if _campaign != null:
				_campaign.reset()
			if _system_override != null:
				_system_override.queue_free()
				_system_override = null
			_system_override_course = ""
			_windows_campaign_course = ""
			_frontend_canvas.reset_for_title_reload()
			_campaign_pad = Vector4i(-1, 0, 0, 0)
			if _story_resume != null:
				_story_resume.advance(CampaignResume.Stage.OPEN)
			_settle_warm_story_reload()
			_show_original_status(status)
			return false
		if status == "failed" or status == "stopped":
			_story_warm_reloading = false
			_fail_warm_story_reload(status)
			_show_original_status(status)
		return true
	if _story_resume != null:
		return false
	if _windows_campaign:
		return _pump_windows_story_request()
	var request := String(_original.pendingWarmStoryJump()).split("|", false, 1)
	if request.size() != 2:
		return false
	_start_story_resume(request[0], request[1], true, _android_story_budget())
	_frontend_canvas.reset_for_title_reload()
	_story_resume.advance(CampaignResume.Stage.RELOAD)
	_story_warm_reloading = _original.beginWarmStoryJump()
	if not _story_warm_reloading:
		_fail_warm_story_reload("timeout" if _story_time_up() else "reload-rejected")
	return true

func _pump_windows_story_request() -> bool:
	if _feed.windows_title_phase() != 2:
		return false
	var now := Time.get_ticks_msec()
	if now < _windows_story_next_poll:
		return false
	_windows_story_next_poll = now + 30
	if not FileAccess.file_exists(_windows_story_request):
		return false
	var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(_windows_story_request))
	if DirAccess.remove_absolute(_windows_story_request) != OK:
		return false
	if not request is Dictionary or not request.has_all(["node", "event", "receipt"]):
		return false
	_story_resume_receipt = String(request.receipt)
	var budget_ms := int(request.get("budget_ms", CampaignResume.TIME_LIMIT_MS))
	if budget_ms <= 0 or _story_cancel_requested(_story_resume_receipt):
		_write_story_marker(_story_resume_receipt + ".failed", "timeout")
		_write_story_marker(_story_resume_receipt + ".settled", "settled")
		_story_resume_receipt = ""
		return false
	if String(request.node).is_empty() or String(request.event).is_empty():
		_write_story_marker(_story_resume_receipt + ".failed", "invalid-request")
		_write_story_marker(_story_resume_receipt + ".settled", "settled")
		_story_resume_receipt = ""
		return false
	_assistant_pause_action = ""
	_pump_assistant_pause(false, false)
	_reset_buttons()
	_start_story_resume(String(request.node), String(request.event), true, budget_ms)
	_frontend_canvas.reset_for_title_reload()
	_story_resume.advance(CampaignResume.Stage.RELOAD)
	_story_warm_reloading = _feed.queue_windows_story_reload(request.node == "42")
	if not _story_warm_reloading:
		_fail_warm_story_reload("reload-rejected")
	return true

func _fail_warm_story_reload(reason: String) -> void:
	_finish_story_resume(reason)
	_settle_warm_story_reload()

func _settle_warm_story_reload() -> void:
	if not _story_settled_receipt.is_empty():
		_write_story_marker(_story_settled_receipt + ".settled", "settled")
		_story_settled_receipt = ""

func _pump_story_boot() -> bool:
	if _story_resume == null or _story_entered_campaign:
		return false
	var scripts := _feed.windows_campaign_frontend()
	var movie := _feed.windows_campaign_movie()
	if not scripts.is_empty() or not movie.is_empty():
		_story_resume.advance(CampaignResume.Stage.OPEN)
	if _story_resume.is_choice_target(scripts, movie):
		_story_entered_campaign = true
		_send_campaign_pad()
		_story_resume.advance(CampaignResume.Stage.FIRST_FRAME)
		_restore_story_clock()
		_restore_story_rendering()
		return false
	if _story_resume.is_target(movie, ""):
		_story_entered_campaign = true
		_story_resume.advance(CampaignResume.Stage.FIRST_FRAME)
		_restore_story_clock()
		_restore_story_rendering()
		return false
	# Film jumps can skip assembling the intermediate puzzle and its effects.
	if not _story_resume.target_event.begins_with("comic") and not _story_resume.is_choice_jump():
		for script: Dictionary in scripts:
			if str(script.script).to_lower() == "intogame.smos":
				_story_entered_campaign = true
				_restore_story_clock()
				_restore_story_rendering()
				return false
	_handle_story_result(_story_resume.poll(scripts, movie, false, "", false))
	return true

func _handle_story_result(result: String) -> void:
	if result == "timeout":
		_finish_story_resume(result)
	elif result == "arrived" and not _story_finish_pending:
		_story_finish_pending = true
		RenderingServer.frame_post_draw.connect(
			_release_story_loading.bind(_story_resume.get_instance_id()), CONNECT_ONE_SHOT)

func _finish_story_resume(outcome: String) -> void:
	if _story_resume == null:
		return
	_story_resume.finish(outcome)
	_story_resume = null
	_story_finish_pending = false
	_restore_story_rendering()
	_restore_story_clock()
	if _android_campaign:
		_original.finishDirectStoryJump()
		if outcome != "ready" and _original.has_method("reportStoryJumpFailure"):
			_original.reportStoryJumpFailure(outcome)
	elif not _story_resume_receipt.is_empty():
		var receipt := _story_resume_receipt
		_story_resume_receipt = ""
		_write_story_marker(receipt if outcome == "ready" else receipt + ".failed", outcome)
		if _story_warm_reloading:
			_story_settled_receipt = receipt
		else:
			_write_story_marker(receipt + ".settled", "settled")

func _story_cancel_requested(receipt: String) -> bool:
	return not receipt.is_empty() and FileAccess.file_exists(receipt + ".cancel")

func _android_story_budget() -> int:
	if _original.has_method("storyJumpRemainingMs"):
		return int(_original.storyJumpRemainingMs())
	return CampaignResume.TIME_LIMIT_MS

func _story_time_up() -> bool:
	return (_story_resume.expired() or _story_cancel_requested(_story_resume_receipt) or
		(_android_campaign and _android_story_budget() <= 0))

func _publish_story_stage(stage: int) -> void:
	if _android_campaign and _original.has_method("updateStoryJumpStage"):
		_original.updateStoryJumpStage(stage)
	elif not _story_resume_receipt.is_empty():
		_write_story_marker(_story_resume_receipt + ".stage-" + str(stage), "stage")

func _write_story_marker(path: String, value: String) -> void:
	var staged := path + ".next"
	var marker := FileAccess.open(staged, FileAccess.WRITE)
	if marker == null:
		return
	marker.store_string(value)
	marker.close()
	DirAccess.rename_absolute(staged, path)

func _restore_story_clock() -> void:
	if OS.has_environment("HLEIG_STORY_JUMP_BOOT"):
		OS.unset_environment("HLEIG_STORY_JUMP_BOOT")
	if OS.has_environment("HLEIG_STORY_JUMP_CLOCK"):
		OS.unset_environment("HLEIG_STORY_JUMP_CLOCK")
		_feed.windows_campaign_frontend()

func _restore_story_rendering() -> void:
	OS.unset_environment("HLEIG_STORY_SKIP_DRAW_FEED")
	if _story_render_suspended:
		_story_render_suspended = false
		RenderingServer.set_render_loop_enabled(true)
		Engine.max_fps = _story_old_max_fps

func _release_story_loading(resume_id: int) -> void:
	if _story_resume == null or _story_resume.get_instance_id() != resume_id:
		return
	_finish_story_resume("timeout" if _story_time_up() else "ready")

func _pump_assistant_pause(paused: bool, can_pause: bool) -> void:
	if not _windows_hosted or _windows_story_request.is_empty():
		return
	var directory := _windows_story_request.get_base_dir()
	var current := "unavailable"
	if _story_resume == null and not _story_warm_reloading:
		if paused:
			current = "paused"
		elif can_pause:
			current = "playing"
	if current != _assistant_pause_state:
		_assistant_pause_state = current
		if paused:
			_assistant_pause_since = Time.get_ticks_msec()
		_write_story_marker(directory.path_join("assistant-pause.state"), current)
		print("HLEIG_ASSISTANT_NATIVE_PAUSE state=" + current)
	if not _assistant_pause_action.is_empty():
		var arrived := ((_assistant_pause_action == "pause" and current == "paused")
			or (_assistant_pause_action == "resume" and not paused))
		var expired := Time.get_ticks_msec() - _assistant_pause_queued_at >= 250
		if arrived or expired or current == "unavailable":
			print("HLEIG_ASSISTANT_NATIVE_PAUSE action=%s result=%s" %
				[_assistant_pause_action, "acknowledged" if arrived else "released"])
			_assistant_pause_action = ""
	var request := directory.path_join("assistant-pause.request")
	if not FileAccess.file_exists(request):
		return
	var action := FileAccess.get_file_as_string(request).strip_edges()
	if DirAccess.remove_absolute(request) != OK:
		return
	if (action == "pause" and current == "playing") or (action == "resume" and current == "paused"):
		_assistant_pause_action = action
		_assistant_pause_queued_at = Time.get_ticks_msec()
		if action == "resume":
			_assistant_pause_queued_at = maxi(_assistant_pause_queued_at, _assistant_pause_since + 500)


func _send_campaign_pad() -> void:
	if not _windows_hosted and not _android_campaign and not _portable_started and not _android_mp1:
		return
	if _android_campaign and _android_assistant_consumes_pad():
		return
	var trigger := 255 if _keyboard_trigger else _touch_trigger
	for pressure: int in _right_triggers.values():
		trigger = maxi(trigger, pressure)
	var left_trigger := _touch_left_trigger
	if _android_campaign or _android_mp1 or _portable_campaign:
		for pressure: int in _left_triggers.values():
			left_trigger = maxi(left_trigger, pressure)
	var stick := _strongest_left_stick()
	var buttons := _manual_buttons() | _pointer.buttons | _touch_pad_buttons | _mp1_menu_buttons
	if _story_resume != null:
		buttons = _story_resume.buttons
		stick = Vector2i.ZERO
		trigger = 0
		left_trigger = 0
	elif not _assistant_pause_action.is_empty():
		# B dismisses the original pause menu regardless of its current selection.
		buttons = 0
		if Time.get_ticks_msec() >= _assistant_pause_queued_at:
			buttons = 0x10 if _assistant_pause_action == "pause" else 0x2000
		stick = Vector2i.ZERO
		trigger = 0
		left_trigger = 0
	if _android_campaign and _windows_campaign_view == "trace_route" and stick == Vector2i.ZERO:
		stick.x = (int((buttons & 8) != 0) - int((buttons & 4) != 0)) * 32767
		stick.y = (int((buttons & 1) != 0) - int((buttons & 2) != 0)) * 32767
	var next := Vector4i(buttons, stick.x, stick.y, trigger)
	if next == _campaign_pad and left_trigger == _campaign_left_trigger:
		return
	var sent := false
	if _portable_started:
		sent = _feed.set_portable_campaign_pad(next.x, stick, trigger, left_trigger)
	elif _android_campaign or _android_mp1:
		sent = _original.setOriginalCampaignPad(next.x, stick.x, stick.y, trigger, left_trigger)
	else:
		sent = _feed.set_windows_campaign_pad(next.x, stick, trigger)
	if sent:
		if ((next.x & 0x10) != 0 and (_campaign_pad.x & 0x10) == 0
				and _windows_campaign_view != "frontend"):
			_windows_pause_requested = Time.get_ticks_msec()
		_campaign_pad = next
		_campaign_left_trigger = left_trigger

func _uses_left_stick() -> bool:
	# The Android plugin exposes callable methods through its bridge without listing them in has_method().
	return _windows_campaign or _portable_started or _android_campaign or _android_mp1 or (_trace_route != null and (_windows_hosted or _original != null)) or (
		_original != null and _original.has_method("setOriginalLeftStick"))

func _strongest_left_stick() -> Vector2i:
	var stick := _touch_pad_stick
	for candidate: Vector2 in _left_sticks.values():
		if candidate.length_squared() > stick.length_squared():
			stick = candidate
	return Vector2i(roundi(stick.x * 32767.0), roundi(-stick.y * 32767.0))

func _send_left_stick() -> void:
	if _windows_campaign or _android_campaign or _portable_campaign or _android_mp1:
		_send_campaign_pad()
		return
	var axes := _strongest_left_stick()
	if axes == _sent_left_stick:
		return
	if _original != null and _uses_left_stick():
		if _original.setOriginalLeftStick(axes.x, axes.y):
			_sent_left_stick = axes
	elif _trace_route != null and _windows_hosted and _feed.set_windows_title_left_stick(axes):
		_sent_left_stick = axes

func _clear_pointer_gesture() -> void:
	_selected_tool = -1
	_pressed_tool = -1
	_pointer_down = false
	_touch_index = -1

func _sync_board_keyboard() -> void:
	if _original == null or not OS.has_feature("android"):
		return
	var active := _pointer.cursor != PointerInput.INVALID and _capture_layer != null and _capture_layer.visible
	if active != _board_keyboard_active:
		_board_keyboard_active = active
		_original.setBoardKeyboardEnabled(active)
	if active:
		match _original.takeBoardShortcut():
			1:
				_queue_board_shortcut(false)
			2:
				_queue_board_shortcut(true)

func _queue_board_shortcut(remove: bool) -> void:
	var action := PointerInput.REMOVE if remove else PointerInput.PLACE
	if not remove and _selected_tool >= 0:
		action = PointerInput.TOOL_BUTTONS[_selected_tool]
	if _pointer.request(_pointer.cursor, action):
		print("HLEIG_ACT13_BOARD_SHORTCUT remove=%s column=%d row=%d" %
			[remove, _pointer.cursor.x, _pointer.cursor.y])
	_selected_tool = -1

func _clear_android_gamepad() -> void:
	_stop_android_feedback()
	_controller_buttons.clear()
	_left_sticks.clear()
	_left_triggers.clear()
	_right_triggers.clear()
	_send_campaign_pad()

func _android_assistant_consumes_pad() -> bool:
	if not _android_campaign or _original == null:
		return false
	if _android_resetting_assistant:
		return true
	if not _original.has_method("assistantConsumesPad") and (not _original.has_method("has_java_method")
			or not _original.has_java_method("assistantConsumesPad")):
		return false
	var held: bool = _original.assistantConsumesPad()
	if held and not _android_assistant_owns_pad:
		_android_assistant_owns_pad = true
		_android_resetting_assistant = true
		# The activity has already sent a neutral pad. Do not replay stale state
		# through the touch overlay's synchronous changed signal during reset.
		_campaign_pad = Vector4i.ZERO
		_campaign_left_trigger = 0
		_reset_buttons()
		_android_resetting_assistant = false
	_android_assistant_owns_pad = held
	return held

func _stop_android_feedback() -> void:
	_android_last_feedback.clear()

func _android_campaign_feedback(view: String, course: String, active: bool) -> void:
	if not active or _story_resume != null or _story_warm_reloading:
		_android_last_feedback.clear()
		return
	var event: Dictionary
	var signature := []
	match view:
		"trace_route":
			event = _trace_route.last_event
			var actors: Array = event.get("actors", [])
			if actors.is_empty():
				return
			var player: Dictionary = actors[0]
			if player.has("tool_b_count"):
				signature.append(int(player.tool_b_count))
		"system_override":
			event = _system_override.board_view.latest
			for actor: Dictionary in event.get("actors", []):
				if actor.group == 3:
					signature.append(actor.id)
			signature.sort()
		"hardware_crack":
			event = _windows_act13 if course == "hardwarecrack/hack_1_3.crack" else _campaign_event
			for tool: Vector3i in event.get("tools", []):
				signature.append(tool.x)
		_:
			_android_last_feedback.clear()
			return
	_android_feedback_sample(course, int(event.get("generation", -1)), int(event.get("revision", -1)), signature)

func _android_room_feedback(raw: Variant) -> Variant:
	if raw is PackedInt32Array and raw.size() >= 13 and _mp1_seat in [1, 2] and raw[1] == _mp1_seat:
		var first := 3 + 3 * (_mp1_seat - 1)
		_android_feedback_sample("mp1", _mp1_seat, raw[0], Array(raw.slice(first, first + 3)))
	return raw

func _android_feedback_sample(course: String, generation: int, revision: int, signature: Array) -> void:
	if (_original == null or _original_status != "running" or not _android_pad_focused or not _android_pad_resumed
			or _android_assistant_owns_pad
			or (_mp1_pause_overlay != null and _mp1_pause_overlay.is_menu_visible())
			or generation < 0 or revision < 0):
		_android_last_feedback.clear()
		return
	var previous := _android_last_feedback
	_android_last_feedback = {"course": course, "generation": generation, "revision": revision, "signature": signature}
	if (previous.is_empty() or previous.course != course or previous.generation != generation
			or previous.revision >= revision or previous.signature == signature):
		return
	var now := Time.get_ticks_msec()
	if now - _android_last_pulse < 160:
		return
	_android_last_pulse = now
	# Android's physical InputDevice ID belongs to the plugin, not the Godot joy index.
	if _original.controllerVibrationEnabled() or _original.deviceVibrationEnabled():
		_original.pulseFeedback(-1)

func _input(event: InputEvent) -> void:
	# Android UI focus can consume joypad presses before _unhandled_input.
	# Route physical input once, through the existing XInput publisher.
	if not (_android_campaign or _android_mp1) or not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		return
	get_viewport().set_input_as_handled()
	if not _android_pad_focused or not _android_pad_resumed or _original_status != "running":
		return
	if _android_assistant_consumes_pad():
		return
	if _mp1_pause_overlay != null and _mp1_pause_overlay.is_menu_visible():
		_clear_android_gamepad()
		_handle_mp1_menu_input(event)
		return
	if _story_resume != null or _story_warm_reloading:
		return
	_handle_game_input(event)

func _unhandled_input(event: InputEvent) -> void:
	if (_android_campaign or _android_mp1) and (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		return
	_handle_game_input(event)

func _handle_game_input(event: InputEvent) -> void:
	if _mp1_pause_overlay != null and _mp1_pause_overlay.is_menu_visible() and _handle_mp1_menu_input(event):
		get_viewport().set_input_as_handled()
		return
	if (event is InputEventKey and event.pressed and not event.echo
			and (event.physical_keycode == KEY_F8 or event.keycode == KEY_F8)
			and (_windows_campaign or _portable_started) and OS.has_environment("HLEIG_CAMPAIGN_ASSISTANT")
			and _windows_campaign_draw and not _windows_campaign_opening
			and not _windows_campaign_course.is_empty()):
		var skipped := (_feed.portable_campaign_skip(_windows_campaign_course) if _portable_started
				else _feed.windows_campaign_skip(_windows_campaign_course, true))
		if skipped:
			get_viewport().set_input_as_handled()
			return
	if (_system_override_visible and not (_windows_campaign or _portable_campaign)) \
			or (_original == null and not _windows_hosted and not _portable_started):
		return
	var handled := false
	if (_android_campaign or _android_mp1 or _portable_campaign) and event is InputEventJoypadMotion and event.axis == JOY_AXIS_TRIGGER_LEFT:
		_left_triggers[event.device] = roundi(clampf(event.axis_value, 0.0, 1.0) * 255)
		_send_campaign_pad()
		handled = true
	elif (_windows_campaign or _android_campaign or _android_mp1 or _portable_campaign) and event is InputEventJoypadMotion and event.axis == JOY_AXIS_TRIGGER_RIGHT:
		_right_triggers[event.device] = roundi(clampf(event.axis_value, 0.0, 1.0) * 255)
		_send_campaign_pad()
		handled = true
	elif (event is InputEventJoypadMotion and _uses_left_stick()
			and event.axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]):
		var stick: Vector2 = _left_sticks.get(event.device, Vector2.ZERO)
		stick[event.axis] = clampf(event.axis_value, -1.0, 1.0)
		_left_sticks[event.device] = stick
		_send_left_stick()
		handled = true
	elif event is InputEventJoypadButton:
		var mask := int(JOYPAD_BUTTONS.get(event.button_index, 0))
		if (_windows_campaign or _android_campaign or _android_mp1 or _portable_campaign) and event.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			mask = 0x0200
		elif (_android_campaign or _android_mp1 or _portable_campaign) and event.button_index == JOY_BUTTON_LEFT_SHOULDER:
			mask = 0x0100
		if mask:
			var previous := int(_controller_buttons.get(event.device, 0))
			_controller_buttons[event.device] = previous | mask if event.pressed else previous & ~mask
			_pointer.cancel()
			_send_buttons()
			handled = true
	elif event is InputEventKey and not event.echo:
		handled = _handle_keyboard(event)
	elif event is InputEventScreenTouch:
		if event.pressed and _touch_index == -1 and _handle_pointer(event.position, true, false):
			_touch_index = event.index
			handled = true
		elif not event.pressed and _touch_index == event.index:
			_touch_index = -1
			if event.canceled:
				_pointer_down = false
				_pressed_tool = -1
			else:
				_handle_pointer(event.position, false, false)
			handled = true
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			handled = _handle_pointer(event.position, event.pressed, event.button_index == MOUSE_BUTTON_RIGHT)
	if handled:
		get_viewport().set_input_as_handled()

func _handle_keyboard(event: InputEventKey) -> bool:
	var key := event.physical_keycode if event.physical_keycode else event.keycode
	if (_windows_campaign or _android_campaign or _portable_campaign) and key == KEY_SPACE:
		_keyboard_trigger = event.pressed
		_send_campaign_pad()
		return true
	if key in [KEY_SPACE, KEY_DELETE, KEY_BACKSPACE] and _pointer.cursor != PointerInput.INVALID:
		if event.pressed:
			_queue_board_shortcut(key != KEY_SPACE)
		return true
	var mask := int(KEY_BUTTONS.get(key, 0))
	if (_windows_campaign or _android_campaign or _portable_campaign) and key == KEY_R:
		mask = 0x0200
	if not mask:
		return false
	_keyboard_buttons = _keyboard_buttons | mask if event.pressed else _keyboard_buttons & ~mask
	_pointer.cancel()
	_send_buttons()
	return true

func _handle_pointer(position: Vector2, pressed: bool, remove: bool) -> bool:
	if _capture_layer == null or not _capture_layer.visible or _mirrors == null \
			or _pointer.cursor == PointerInput.INVALID:
		return false
	var pixel := _capture_layer.get_global_transform_with_canvas().affine_inverse() * position
	var cell := _mirrors.pick_cell(pixel, _rays.camera)
	if remove:
		return cell != PointerInput.INVALID and (not pressed or _pointer.request(cell, PointerInput.REMOVE))
	var tool := _hud_tools.tool_at(pixel, _camera_delta) if _hud_tools != null else -1
	if pressed:
		_pointer_down = tool >= 0 or cell != PointerInput.INVALID
		_pressed_tool = tool
		return _pointer_down
	if not _pointer_down:
		return false
	_pointer_down = false
	var picked := _pressed_tool if _pressed_tool >= 0 else _selected_tool
	_pressed_tool = -1
	if cell != PointerInput.INVALID:
		var action: int = PointerInput.TOOL_BUTTONS[picked] if picked >= 0 else 0
		_pointer.request(cell, action)
		_selected_tool = -1
	elif tool >= 0:
		_selected_tool = tool
	return true

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_android_pad_focused = false
		_reset_buttons()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_android_pad_focused = true
	elif what == NOTIFICATION_APPLICATION_PAUSED and (_android_campaign or _android_mp1):
		_android_pad_resumed = false
		_reset_buttons()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_android_pad_resumed = true
	elif what == NOTIFICATION_APPLICATION_PAUSED and OS.get_name() == "iOS" and _portable_started:
		_stop_portable_campaign("stopped")
		$State.text = "Session stopped in the background. Reopen to continue."

func _exit_tree() -> void:
	_stop_android_feedback()
	if not _camera_packet.is_empty():
		RenderingServer.global_shader_parameter_set("act13_camera_delta", Projection.IDENTITY)
	if _original != null:
		_original.stopOriginal()
	_feed.detach()
	_restore_portable_room_environment()

# --- Explicit Leave Room / pause menu support (Round 4, lan-client) ---------
# The room ticket stays in _mp1_ticket.  Leave is a normal POST to the existing
# /v1/rooms/leave endpoint using the same headers/body shape as the native
# frame link's RoundBody(); after a successful leave the hosted title is
# stopped and Godot quits so the launcher resurfaces its lobby and refreshes
# the room state.

func _connect_mp1_leave_controls() -> void:
	if _mp1_pause_overlay == null:
		return
	if not _mp1_pause_overlay.resume_requested.is_connected(_on_mp1_resume_requested):
		_mp1_pause_overlay.resume_requested.connect(_on_mp1_resume_requested)
	if not _mp1_pause_overlay.leave_requested.is_connected(_on_mp1_leave_requested):
		_mp1_pause_overlay.leave_requested.connect(_on_mp1_leave_requested)
	if not _mp1_pause_overlay.menu_closed.is_connected(_on_mp1_menu_closed):
		_mp1_pause_overlay.menu_closed.connect(_on_mp1_menu_closed)
	if _mp1_leave_http == null:
		_mp1_leave_http = HTTPRequest.new()
		_mp1_leave_http.name = "Mp1LeaveRequest"
		_mp1_leave_http.timeout = MP1_LEAVE_TIMEOUT
		_mp1_leave_http.use_threads = true
		add_child(_mp1_leave_http)
		_mp1_leave_http.request_completed.connect(_on_mp1_leave_completed)

func _poll_mp1_pause_menu() -> void:
	var now := Time.get_ticks_msec()
	if _mp1_menu_buttons != 0 and now >= _mp1_menu_buttons_until:
		_mp1_menu_buttons = 0
		_send_mp1_buttons()
	if _mp1_leave_exit_at > 0 and now >= _mp1_leave_exit_at:
		_mp1_leave_exit_at = 0
		_finish_mp1_leave()

## HUD pause phase -> menu.  MP1_RECOVERING_MENU: a pause stuck in Pausing for
## MP1_RECOVERING_MENU_MS (e.g. the other player vanished mid-match) opens the
## same menu with Resume disabled so the remaining player can leave.
func _sync_mp1_pause_menu(phase: int) -> void:
	if _mp1_pause_overlay == null or _mp1_leave_exit_at > 0:
		return
	if _mp1_pause_overlay.is_leaving_or_left() or _mp1_pause_overlay.is_error():
		return
	if _mp1_pause_overlay.origin() == "touch":
		return
	var now := Time.get_ticks_msec()
	match phase:
		MP1_PAUSED:
			_mp1_pause_started_at = 0
			if _mp1_pause_overlay.is_hidden() or (_mp1_pause_overlay.current_state() == Mp1PauseOverlay.State.MENU and _mp1_pause_overlay.pause_mode() != Mp1PauseOverlay.PauseMode.RUNNING):
				var was_hidden := _mp1_pause_overlay.is_hidden()
				_mp1_pause_overlay.open_paused()
				if was_hidden:
					print("HLEIG_MP1_MENU open reason=paused seat=%d" % _mp1_seat)
		MP1_PAUSING:
			if _mp1_pause_started_at == 0:
				_mp1_pause_started_at = now
			elif now - _mp1_pause_started_at >= MP1_RECOVERING_MENU_MS and _mp1_pause_overlay.is_hidden():
				_mp1_pause_overlay.open_waiting()
				print("HLEIG_MP1_MENU open reason=recovering seat=%d waited_ms=%d" % [_mp1_seat, now - _mp1_pause_started_at])
		MP1_PAUSE_FAILED:
			_mp1_pause_started_at = 0
			if _mp1_pause_overlay.is_hidden() or (_mp1_pause_overlay.current_state() == Mp1PauseOverlay.State.MENU and _mp1_pause_overlay.pause_mode() != Mp1PauseOverlay.PauseMode.FAILED):
				_mp1_pause_overlay.open_failed()
				print("HLEIG_MP1_MENU open reason=failed seat=%d" % _mp1_seat)
		_:
			_mp1_pause_started_at = 0
			if _mp1_pause_overlay.origin() == "hud" and _mp1_pause_overlay.current_state() in [Mp1PauseOverlay.State.MENU, Mp1PauseOverlay.State.CONFIRM]:
				var previous: String = _mp1_pause_overlay.state_name()
				_mp1_pause_overlay.close_menu()
				print("HLEIG_MP1_MENU close reason=phase_%d from=%s seat=%d" % [phase, previous, _mp1_seat])

func _mp1_menu_key_action(key: int) -> String:
	match key:
		KEY_LEFT, KEY_UP:
			return "left"
		KEY_RIGHT, KEY_DOWN:
			return "right"
		KEY_ENTER, KEY_KP_ENTER, KEY_A:
			return "accept"
		KEY_ESCAPE, KEY_B:
			return "back"
	return ""

func _mp1_menu_joy_action(button: int) -> String:
	match button:
		JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_UP:
			return "left"
		JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_DOWN:
			return "right"
		JOY_BUTTON_A, JOY_BUTTON_START:
			return "accept"
		JOY_BUTTON_B, JOY_BUTTON_BACK:
			return "back"
	return ""

## Returns true when the visible pause menu consumed the event.  Presses are
## consumed here and never forwarded as gamepad bits; only an explicit Resume
## emits a short synthetic Start pulse through _pulse_mp1_menu_button().
func _handle_mp1_menu_input(event: InputEvent) -> bool:
	if event is InputEventKey and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		var action := _mp1_menu_key_action(key)
		if action.is_empty():
			return false
		if event.pressed:
			_apply_mp1_menu_action(action)
		return true
	if event is InputEventJoypadButton:
		if not event.pressed:
			return false
		var action := _mp1_menu_joy_action(event.button_index)
		if action.is_empty():
			return false
		_apply_mp1_menu_action(action)
		return true
	return false

func _apply_mp1_menu_action(action: String) -> void:
	match action:
		"left":
			_mp1_pause_overlay.handle_nav(-1)
		"right":
			_mp1_pause_overlay.handle_nav(1)
		"accept":
			_mp1_pause_overlay.handle_accept()
		"back":
			_mp1_pause_overlay.handle_back()
	var state: Dictionary = _mp1_pause_overlay.debug_state()
	print("HLEIG_MP1_MENU input=%s state=%s focus=%d seat=%d" % [action, state.state, int(state.focus), _mp1_seat])

func _on_mp1_resume_requested() -> void:
	if _mp1_pause_overlay == null or not _mp1_pause_overlay.is_paused_menu():
		return
	print("HLEIG_MP1_MENU action=resume seat=%d" % _mp1_seat)
	_pulse_mp1_menu_button(MP1_MENU_START)

## Native PollPause() resumes only on a fresh Start press after it has entered
## Paused, so Resume is a short synthetic Start pulse on the existing pad path.
func _pulse_mp1_menu_button(mask: int) -> void:
	_mp1_menu_buttons |= mask
	_mp1_menu_buttons_until = Time.get_ticks_msec() + 160
	_send_mp1_buttons()

func _on_mp1_leave_requested() -> void:
	print("HLEIG_MP1_MENU action=leave seat=%d" % _mp1_seat)
	_start_mp1_leave()

func _on_mp1_leave_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not _mp1_leave_busy or _mp1_leave_exit_at > 0 or _mp1_pause_overlay == null:
		return
	var text_body := body.get_string_from_utf8()
	var parsed = JSON.parse_string(text_body) if not text_body.is_empty() else null
	var phase := ""
	var code := ""
	if parsed is Dictionary:
		phase = str(parsed.get("phase", ""))
		var error_info = parsed.get("error")
		if error_info is Dictionary:
			code = str(error_info.get("code", ""))
	print("HLEIG_MP1_LEAVE response result=%d status=%d phase=%s code=%s bytes=%d" % [result, response_code, phase, code, body.size()])
	if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
		_mp1_leave_succeeded(phase)
		return
	# The room already ended/closed or the ticket round is stale: membership is
	# gone either way, so returning to the lobby is still the correct outcome.
	if response_code in [404, 409] and code in ["room_unavailable", "room_closed", "room_changed"]:
		_mp1_leave_succeeded(phase if not phase.is_empty() else "already_left")
		return
	var detail := "HTTP %d" % response_code if response_code > 0 else "network error %d" % result
	if result == HTTPRequest.RESULT_TIMEOUT:
		detail = "request timed out"
	elif not code.is_empty():
		detail = code
	_mp1_leave_busy = false
	_mp1_leave_failed(detail)

func _start_mp1_leave() -> void:
	if _mp1_leave_busy or _mp1_leave_exit_at > 0:
		return
	if _mp1_pause_overlay == null or _mp1_leave_http == null:
		return
	var ticket := _mp1_ticket
	if ticket.is_empty():
		_mp1_leave_failed("room ticket unavailable")
		return
	_mp1_leave_busy = true
	var origin := String(ticket.get("origin", "")).trim_suffix("/")
	var seat := int(ticket.get("seat", 0))
	var payload := {"room_id": String(ticket.get("room", "")), "round": int(ticket.get("round", 0)), "closing_game": false}
	if seat == 2:
		payload["guest_key"] = String(ticket.get("key", ""))
	var headers := PackedStringArray(["Content-Type: application/json", "Accept: application/vnd.hleig.room-frame-v2"])
	var token := String(ticket.get("token", ""))
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	if seat == 1:
		headers.append("X-HLEIG-Platform: " + ("android" if OS.has_feature("android") else "windows"))
		headers.append("X-HLEIG-Device: " + String(ticket.get("key", "")))
	print("HLEIG_MP1_LEAVE request seat=%d room=%s round=%d" % [seat, String(ticket.get("room", "")), int(ticket.get("round", 0))])
	var error := _mp1_leave_http.request(origin + "/v1/rooms/leave", headers, HTTPClient.METHOD_POST, JSON.stringify(payload))
	if error != OK:
		_mp1_leave_busy = false
		_mp1_leave_failed("request_start_%d" % error)

func _mp1_leave_succeeded(phase: String) -> void:
	_mp1_leave_busy = false
	if _mp1_pause_overlay != null:
		_mp1_pause_overlay.show_left("Returning to the room lobby...")
	_mp1_leave_exit_at = Time.get_ticks_msec() + MP1_LEAVE_EXIT_MS
	print("HLEIG_MP1_LEAVE result=ok phase=%s seat=%d exit_in_ms=%d" % [phase, _mp1_seat, MP1_LEAVE_EXIT_MS])

func _mp1_leave_failed(detail: String) -> void:
	_mp1_leave_busy = false
	if _mp1_pause_overlay != null:
		_mp1_pause_overlay.show_error(detail)
	print("HLEIG_MP1_LEAVE result=error seat=%d detail=%s" % [_mp1_seat, detail])
## Natural finish / native title termination: the hosted title has already
## ended on its worker thread, but the Godot wrapper has no code that exits, so
## it stays on a blank dark window and the launcher never sees GameExited /
## gameReturned.  Quitting Godot here returns to the launcher lobby without
## touching the room protocol (the native link already confirmed finish).
func _finish_mp1_after_title_exit(reason: int) -> void:
	if _mp1_quitting:
		return
	_mp1_quitting = true
	print("HLEIG_MP1_TITLE_EXIT seat=%d reason=%d quitting_wrapper=1" % [_mp1_seat, reason])
	get_tree().quit()



func _send_mp1_buttons() -> void:
	if _windows_campaign or _android_campaign or _portable_campaign or _android_mp1:
		_send_campaign_pad()
	else:
		_send_buttons()

## Android MP1 has no GDScript-readable room HUD (portable_room_hud is not
## bound on Android), so the virtual pad's Leave Room button opens the same
## confirmation dialog directly.  The pad is hidden while the dialog owns touch.
func _on_mp1_touch_leave_requested() -> void:
	if not _android_mp1 or _mp1 == null or _mp1_pause_overlay == null:
		return
	if not _mp1_pause_overlay.is_hidden():
		return
	_mp1_pause_overlay.open_leave_confirm()
	_clear_android_gamepad()
	_mp1_menu_owns_touch = true
	_refresh_host_controls()
	print("HLEIG_MP1_MENU open reason=touch seat=%d" % _mp1_seat)

func _on_mp1_menu_closed() -> void:
	if _mp1_menu_owns_touch:
		_mp1_menu_owns_touch = false
		_refresh_host_controls()
	print("HLEIG_MP1_MENU close source=touch seat=%d" % _mp1_seat)

func _finish_mp1_leave() -> void:
	_mp1_quitting = true
	print("HLEIG_MP1_LEAVE teardown seat=%d" % _mp1_seat)
	if _windows_hosted:
		_feed.stop_windows_title()
	elif _portable_started:
		_feed.stop_portable_title()
	elif _original != null:
		_original.stopOriginal()
	get_tree().quit()
