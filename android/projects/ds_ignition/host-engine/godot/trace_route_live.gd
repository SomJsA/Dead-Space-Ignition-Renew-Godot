extends Node

const Chase := preload("res://trace_route_chase_view.tscn")
const Composition := preload("res://trace_route_composition_view.gd")
const Rail := preload("res://trace_route_live_rail.gd")
const SceneSurfaces := preload("res://trace_route_scene_surfaces.gd")

var _native: Object
var _camera_session := 0
var _chase: Node3D
var _composition: Composition
var _rail: Rail
var _scene: SceneSurfaces
class CameraReadJob extends RefCounted:
	var requested_stamp := 0
	var payload_bytes := 0
	var read_us := 0
	var parse_us := 0
	var parsed := false
	var checked_stamp_us := 0
	var ignored_stamp := false
	var ignored_phase := false
	var opened_payload := false
	var packet: Dictionary

	func read_latest(path: String, stamp_path: String, generation: int, used_swap: int, used_stamp: int, retry: bool) -> void:
		var started := Time.get_ticks_usec()
		var stamp_io := FileAccess.open(stamp_path, FileAccess.READ)
		var phase := PackedStringArray()
		if stamp_io != null:
			var token := stamp_io.get_line()
			if token.is_valid_int():
				requested_stamp = int(token)
				phase = stamp_io.get_line().split(" ", false)
			stamp_io.close()
		checked_stamp_us = Time.get_ticks_usec() - started
		if not retry and requested_stamp > 0:
			if requested_stamp <= used_stamp:
				ignored_stamp = true
				return
			if phase.size() == 3 and phase[0].is_valid_int() and phase[2].is_valid_int():
				if int(phase[0]) != generation or int(phase[2]) <= used_swap:
					ignored_phase = true
					return
		opened_payload = true
		read(path)

	func read(path: String) -> void:
		var read_started := Time.get_ticks_usec()
		var stream := FileAccess.open(path, FileAccess.READ)
		if stream == null:
			return
		payload_bytes = stream.get_length()
		var text := stream.get_as_text()
		stream.close()
		read_us = Time.get_ticks_usec() - read_started
		if text.is_empty():
			return
		var parsed_at := Time.get_ticks_usec()
		var payload: Variant = JSON.parse_string(text)
		parse_us = Time.get_ticks_usec() - parsed_at
		parsed = true
		if payload is Dictionary and payload.has_all(["swap", "revision", "generation"]):
			packet = payload

var _camera_worker_enabled := false
var _camera_task := -1
var _camera_job: CameraReadJob
var _camera_file := ""
var _camera_stamp_file := ""
var _camera_json := JSON.new()
var _cached_camera: Dictionary
var _cached_stamp := 0
var _last_full_read_us := 0
var _events: Dictionary[int, Dictionary] = {}
var _native_campaign_history := false
var _recent_camera_event: Dictionary
var _last_camera_swap := -1
var _last_paired_step := -1
var _generation := 0
var _owns_screen := false
var _screen_visible := false
const CAMPAIGN_RUNNING := 1
const CAMPAIGN_FINISHED := 2
const CAMPAIGN_RETIRED := 3

var _campaign_running := false
var _terminal_at := -1
var _restart_prompt_seen := false
var _has_campaign_surface := false
var require_campaign_composition := false
var _last_campaign_frame_ms := -1
var _last_opening_frame_ms := -1
var campaign_course := ""
var campaign_step := -1
var last_event: Dictionary = {}
var _profile_enabled := false
var _profile_started := 0
var _profile: Dictionary

func attach(cache: String, material: String) -> bool:
	if require_campaign_composition and not FileAccess.file_exists(material.path_join("scene-bindings.json")):
		printerr("HLEIG_TRACE_CAMPAIGN_MATERIAL_MISSING root=", material)
		return false
	var android := OS.has_feature("android")
	var worker_mode := OS.get_environment("HLEIG_TRACE_CAMERA_WORKER")
	_camera_worker_enabled = worker_mode == "1" or (worker_mode.is_empty() and android)
	_profile_enabled = OS.get_environment("HLEIG_TRACE_PROFILE") == "1"
	if not ClassDB.class_exists("HleigTraceRouteFeed"):
		return false
	_native = ClassDB.instantiate("HleigTraceRouteFeed")
	_native_campaign_history = _native.has_method("campaign_revision") and (
		not android or OS.get_environment("HLEIG_TRACE_RECOVER_CAMERA_HISTORY") != "0")
	_camera_session = int(_native.attach())
	if _camera_session == 0:
		return false
	var camera_directory := cache.path_join("trace-camera-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var story_directory := OS.get_environment("HLEIG_ANDROID_STORY_TRACE_DIR")
	if android and not story_directory.is_empty():
		camera_directory = story_directory
	if not cache.is_empty() and DirAccess.make_dir_recursive_absolute(camera_directory) == OK:
		_camera_file = camera_directory.path_join("camera-latest.json")
		_camera_stamp_file = camera_directory.path_join("camera-latest.stamp")
		OS.set_environment("HLEIG_TRACE_COMPOSE_PROBE", camera_directory)
		OS.set_environment("HLEIG_TRACE_COMPOSE_LATEST", "1")
	_chase = Chase.instantiate()
	add_child(_chase)
	_composition = Composition.new()
	_composition.show_logic_step = not require_campaign_composition
	_composition.hide()
	add_child(_composition)
	if not material.is_empty():
		_rail = Rail.new()
		add_child(_rail)
		if not _rail.bind_assets(material):
			return false
		OS.set_environment("HLEIG_TRACE_COMPOSE_RAIL", "1")
		if _composition.bind_background(material):
			OS.set_environment("HLEIG_TRACE_COMPOSE_BACKGROUND", "1")
		if FileAccess.file_exists(material.path_join("scene-bindings.json")):
			_scene = SceneSurfaces.new()
			if not _scene.configure(self, material):
				return false
			OS.set_environment("HLEIG_TRACE_COMPOSE_SCENE", "1")
			if _scene.uses_cabinet_strips():
				OS.set_environment("HLEIG_TRACE_COMPOSE_CABINET_STRIPS", "1")
			if _scene.uses_left_rail_glow():
				OS.set_environment("HLEIG_TRACE_COMPOSE_LEFT_RAIL_GLOW", "1")
			if _scene.uses_field_lines():
				OS.set_environment("HLEIG_TRACE_COMPOSE_FIELD_LINES", "1")
			if _scene.uses_field_digits():
				OS.set_environment("HLEIG_TRACE_COMPOSE_FIELD_DIGITS", "1")
	return true

func owns_screen() -> bool:
	return _owns_screen

func screen_visible() -> bool:
	return _screen_visible

func campaign_field_bounds() -> Rect2:
	var rect: Array = _cached_camera.get("field_rect", [])
	if rect.size() != 4:
		return Rect2()
	var origin := Vector2(rect[0], rect[1])
	return Rect2(origin, Vector2(rect[2], rect[3]) - origin)

func campaign_field_viewport() -> SubViewport:
	return _scene.field_world_viewport() if _scene != null else null

func campaign_playing() -> bool:
	return _campaign_running

func holding_campaign_surface() -> bool:
	return _has_campaign_surface and not campaign_frame_ready()


func release_campaign_surface() -> void:
	_has_campaign_surface = false


func terminal_surface_expired() -> bool:
	return _terminal_at >= 0 and Time.get_ticks_msec() - _terminal_at >= 1500


func sync_native_result_prompt(scripts: Array) -> void:
	if int(last_event.get("result", 0)) == 0:
		_restart_prompt_seen = false
		return
	for script: Dictionary in scripts:
		if str(script.get("script", "")).get_file().to_lower() == "restartpopuphandler.smos":
			if not _restart_prompt_seen:
				print("HLEIG_TRACE_ROUTE_RESTART_PROMPT_OPEN session=%d" % _camera_session)
			_restart_prompt_seen = true
			return
	if _restart_prompt_seen:
		# The guest can reuse the same world when the native failure prompt closes.
		# Reattach before it publishes the restarted attempt.
		reset_for_title_reload()
		print("HLEIG_TRACE_ROUTE_RESTART_PROMPT_CLOSED session=%d" % _camera_session)


func reset_for_title_reload() -> void:
	_restart_prompt_seen = false
	if _native != null:
		_native.detach()
		_camera_session = int(_native.attach())
	_composition.reset_for_title_reload()
	_events.clear()
	_recent_camera_event.clear()
	_cached_camera = {}
	_last_full_read_us = 0
	_owns_screen = false
	campaign_step = -1
	_generation = -1
	_last_camera_swap = 0
	_last_paired_step = -1
	_last_campaign_frame_ms = -1
	_last_opening_frame_ms = -1
	_campaign_running = false
	_terminal_at = -1
	release_campaign_surface()
	campaign_course = ""
	last_event = {}
	set_screen_visible(false)

func campaign_frame_ready() -> bool:
	return _campaign_running and _last_campaign_frame_ms >= 0

func opening_frame_ready() -> bool:
	return (_campaign_running and _last_campaign_frame_ms < 0 and _last_opening_frame_ms >= 0
		and Time.get_ticks_msec() - _last_opening_frame_ms < 300)

func set_screen_visible(active: bool) -> void:
	_screen_visible = active
	var camera: Camera3D = _chase.get_node("Camera3D")
	var readout: CanvasLayer = _chase.get_node("Readout")
	if require_campaign_composition:
		readout.hide()
		_chase.hide()
		_composition.visible = active
		if _rail != null and not active:
			_rail.hide()
		return
	readout.visible = active
	if active:
		if not _composition.visible:
			_chase.show()
		if not camera.is_current():
			camera.make_current()
	else:
		_chase.hide()
		_composition.hide()
		if _rail != null:
			_rail.hide()
		if camera.is_current():
			camera.clear_current(false)

func yield_screen() -> void:
	_owns_screen = false
	set_screen_visible(false)

func poll() -> void:
	if _profile_enabled:
		_profile_interval()
	var event: Dictionary = _native.poll()
	if not event.is_empty():
		last_event = event
		if _generation != int(event.generation):
			_generation = int(event.generation)
			_events.clear()
			_last_paired_step = -1
			_last_campaign_frame_ms = -1
			_last_opening_frame_ms = -1
		if not require_campaign_composition:
			_chase.apply_event(event)
		var phase := int(event.get("phase", 0))
		_owns_screen = phase in [CAMPAIGN_RUNNING, CAMPAIGN_FINISHED]
		_campaign_running = event.get("mode") == "campaign" and phase == CAMPAIGN_RUNNING
		campaign_course = event.get("course", "")
		campaign_step = event.get("step", -1)
		if not _campaign_running and event.get("mode") == "campaign":
			if phase == CAMPAIGN_FINISHED and _has_campaign_surface:
				_terminal_at = Time.get_ticks_msec()
				# Keep the last fully composed gameplay frame until the next view is ready.
				print("HLEIG_TRACE_ROUTE_RESULT generation=%d step=%d result=%d surface=held" %
					[event.generation, event.step, event.get("result", 0)])
				return
			if phase == CAMPAIGN_RETIRED and _has_campaign_surface:
				_terminal_at = Time.get_ticks_msec()
				return
		if not _campaign_running:
			release_campaign_surface()
			_events.clear()
			_last_campaign_frame_ms = -1
			_last_opening_frame_ms = -1
			_chase.visible = not require_campaign_composition
			_composition.hide()
			if _rail != null:
				_rail.hide()
			return
		_terminal_at = -1
		_events[int(event.revision)] = event
		if _events.size() > 64:
			_events.erase(_events.keys()[0])
		if not require_campaign_composition and _last_paired_step < int(event.step) - 8:
			_chase.show()
			_composition.hide()
			if _rail != null:
				_rail.hide()
		# Identifies which original logic the normal scene has consumed.
		if int(event.step) < 2 or int(event.step) % 60 == 0:
			print("HLEIG_TRACE_ROUTE_LIVE generation=%d revision=%d step=%d course=%s" %
				[event.generation, event.revision, event.step, event.course])
	_pair_camera()

func _camera_event(revision: int) -> Dictionary:
	var event: Dictionary = _events.get(revision, {})
	if not event.is_empty() or not _native_campaign_history:
		return event
	if _recent_camera_event.get("generation", -1) != _generation or _recent_camera_event.get("revision", -1) != revision:
		_recent_camera_event = _native.campaign_revision(_generation, revision)
		if _profile_enabled and not _recent_camera_event.is_empty():
			_profile.history_events += 1
	return _recent_camera_event

func _pair_camera() -> void:
	if not _campaign_running or _camera_file.is_empty() or _events.is_empty():
		return
	var packet := _latest_camera_packet()
	if packet.is_empty() or int(packet.get("session", _camera_session)) != _camera_session:
		return
	var parse_done := Time.get_ticks_usec() if _profile_enabled else 0
	if int(packet.generation) != _generation or int(packet.swap) <= _last_camera_swap:
		return
	var event := _camera_event(int(packet.revision))
	if event.is_empty():
		return
	var opening: bool = packet.get("opening", false) == true
	var prerace := opening and _last_campaign_frame_ms < 0
	if opening:
		if not require_campaign_composition or not _composition.apply_opening_frame(event, packet):
			return
	elif not _composition.apply_frame(event, packet):
		return
	_last_camera_swap = int(packet.swap)
	_last_paired_step = int(event.step)
	_chase.hide()
	_composition.visible = not require_campaign_composition or _screen_visible
	var complete_scene := not require_campaign_composition
	if _scene != null:
		var scene_ready := _scene.apply_exchange(packet, _scene.has_left_backing(packet), event)
		complete_scene = scene_ready
		_composition.set_scene_surfaces(_scene.texture() if scene_ready else null)
		_composition.set_terrain_surfaces(_scene.terrain_texture(), packet.get("field_rect", []))
		_composition.set_field_player_surface(_scene.field_player_texture(), _scene.field_player_origin(), packet.get("field_rect", []))
		_composition.set_right_glow_surface(_scene.right_glow_texture())
		var panel := _scene.field_panel_texture()
		_composition.set_field_panel_surface(panel, _scene.field_panel_origin(), _scene.field_world_texture())
		_composition.set_field_intro_scan(_scene.field_intro_scan_texture(), _scene.field_panel_origin())
		var rival_slots: Array[int] = []
		if panel != null:
			rival_slots = _scene.field_rival_slots()
		_composition.set_field_rival_slots(rival_slots)
		_composition.set_field_matte_surface(_scene.field_matte_texture() if panel != null else null, _scene.field_matte_origin())
		_composition.set_left_backing(_scene.left_backing_texture())
		_composition.set_hud_shade(_scene.hud_shade_texture())
		_composition.set_hud_surfaces(_scene.hud_texture())
		_composition.set_icon_surfaces(_scene.icon_texture())
		_composition.set_button_glyph_surfaces(_scene.button_glyph_texture())
		_composition.set_cabinet_bloom(_scene.cabinet_bloom_levels(), _scene.cabinet_bloom_regions())
	if _rail != null:
		if prerace:
			_rail.hide()
		else:
			_rail.apply_exchange(packet, _composition)
			if require_campaign_composition and not _screen_visible:
				_rail.hide()
	if complete_scene:
		if prerace:
			if _last_opening_frame_ms < 0:
				print("HLEIG_TRACE_ROUTE_OPENING_DRAW generation=%d step=%d" % [event.generation, event.step])
			_last_opening_frame_ms = Time.get_ticks_msec()
		else:
			_last_campaign_frame_ms = Time.get_ticks_msec()
			_has_campaign_surface = true
	if _profile_enabled:
		_profile.paired += 1
		if not _events.has(int(event.revision)):
			_profile.history_pairs += 1
		_profile.scene_update_us += Time.get_ticks_usec() - parse_done

func _latest_camera_packet() -> Dictionary:
	if _camera_worker_enabled:
		return _latest_worker_camera()
	var started := Time.get_ticks_usec()
	var stamp_file := FileAccess.open(_camera_stamp_file, FileAccess.READ)
	var stamp := 0
	var phase := PackedStringArray()
	if stamp_file != null:
		var token := stamp_file.get_line()
		if token.is_valid_int():
			stamp = int(token)
			phase = stamp_file.get_line().split(" ", false)
		stamp_file.close()
	var read_started := Time.get_ticks_usec() if _profile_enabled else 0
	if _profile_enabled:
		_profile.stamp_reads += 1
		_profile.stamp_us += read_started - started
	# A skipped or delayed hint may postpone loading one exchange. Probe the
	# full snapshot periodically so a failed hint write cannot stall playback.
	if stamp > 0 and started - _last_full_read_us < 250000:
		if stamp <= _cached_stamp:
			if _profile_enabled:
				_profile.stamp_skips += 1
			return _cached_camera
		if phase.size() == 3 and phase[0].is_valid_int() and phase[1].is_valid_int() and phase[2].is_valid_int():
			# Wait for the matching original event before parsing. Revisiting the
			# hint each poll lets a previously unmatched revision become eligible.
			if (int(phase[0]) != _generation or int(phase[2]) <= _last_camera_swap
					or _camera_event(int(phase[1])).is_empty()):
				if _profile_enabled:
					_profile.stamp_phase_skips += 1
				return {}
	_last_full_read_us = started
	var camera_file := FileAccess.open(_camera_file, FileAccess.READ)
	if camera_file == null:
		return _cached_camera
	if _profile_enabled:
		_profile.bytes += camera_file.get_length()
	var payload := camera_file.get_as_text()
	camera_file.close()
	if payload.is_empty():
		return _cached_camera
	var read_done := Time.get_ticks_usec() if _profile_enabled else 0
	var status := _camera_json.parse(payload)
	if _profile_enabled:
		_profile.reads += 1
		_profile.read_us += read_done - read_started
		_profile.parse_us += Time.get_ticks_usec() - read_done
	if status != OK:
		return _cached_camera
	var packet: Variant = _camera_json.data
	if not packet is Dictionary or not packet.has_all(["swap", "revision", "generation"]):
		return _cached_camera
	if _profile_enabled:
		_profile_packet(packet)
	var published_stamp := int(packet.get("camera_publish_monotonic_us", 0))
	if stamp > 0 and published_stamp >= stamp:
		_cached_stamp = published_stamp
		_cached_camera = packet
	return packet

func _latest_worker_camera() -> Dictionary:
	var complete := _read_camera_result()
	if _camera_task == -1:
		_camera_job = CameraReadJob.new()
		var retry := Time.get_ticks_usec() - _last_full_read_us >= 250000
		var work := _camera_job.read_latest.bind(_camera_file, _camera_stamp_file, _generation,
			_last_camera_swap, _cached_stamp, retry)
		_camera_task = WorkerThreadPool.add_task(work, false, "Trace Route camera")
	return complete if not complete.is_empty() else _cached_camera

func _read_camera_result() -> Dictionary:
	if _camera_task == -1 or not WorkerThreadPool.is_task_completed(_camera_task):
		return {}
	WorkerThreadPool.wait_for_task_completion(_camera_task)
	_camera_task = -1
	var job := _camera_job
	_camera_job = null
	if job.opened_payload:
		_last_full_read_us = Time.get_ticks_usec()
	if _profile_enabled:
		_profile.stamp_reads += 1
		_profile.stamp_us += job.checked_stamp_us
		_profile.stamp_skips += int(job.ignored_stamp)
		_profile.stamp_phase_skips += int(job.ignored_phase)
		if job.parsed:
			_profile.worker_reads += 1
			_profile.reads += 1
			_profile.bytes += job.payload_bytes
			_profile.read_us += job.read_us
			_profile.parse_us += job.parse_us
	var packet := job.packet
	if packet.is_empty():
		return {}
	if _profile_enabled:
		_profile_packet(packet)
	var written := int(packet.get("camera_publish_monotonic_us", 0))
	if job.requested_stamp > 0 and written >= job.requested_stamp:
		_cached_stamp = written
		_cached_camera = packet
	return packet

func _profile_interval() -> void:
	var now := Time.get_ticks_usec()
	if _profile_started and now - _profile_started < 2000000:
		return
	if _profile_started and _profile.reads > 0:
		_profile.interval_us = now - _profile_started
		_profile.rail_surfaces = _rail.surface_builds if _rail != null else 0
		_profile.rail_mesh_replacements = _rail.mesh_replacements if _rail != null else 0
		_profile.rail_mix_updates = _rail.mix_updates if _rail != null else 0
		print("HLEIG_TRACE_RENDER_PROFILE " + JSON.stringify(_profile))
	_profile_started = now
	_profile = {"reads":0, "bytes":0, "read_us":0, "parse_us":0, "paired":0,
		"stamp_reads":0, "stamp_skips":0, "stamp_phase_skips":0, "stamp_us":0,
		"worker_reads":0, "history_events":0, "history_pairs":0, "seen_swaps":0, "first_swap":0, "last_swap":0, "duplicates":0, "scene_update_us":0,
		"first_native_write":0, "last_native_write":0, "first_native_us":0, "last_native_us":0}

func _profile_packet(packet: Dictionary) -> void:
	var swap := int(packet.swap)
	if swap == int(_profile.last_swap) or swap <= _last_camera_swap:
		_profile.duplicates += 1
		return
	_profile.seen_swaps += 1
	var write := int(packet.get("camera_publish_sequence", 0))
	var stamped := int(packet.get("camera_publish_monotonic_us", 0))
	if not _profile.first_swap:
		_profile.first_swap = swap
		_profile.first_native_write = write
		_profile.first_native_us = stamped
	_profile.last_swap = swap
	_profile.last_native_write = write
	_profile.last_native_us = stamped

func _exit_tree() -> void:
	if _camera_task != -1:
		WorkerThreadPool.wait_for_task_completion(_camera_task)
	if _native != null:
		_native.detach()
