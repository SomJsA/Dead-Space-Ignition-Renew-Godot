extends SceneTree

const Campaign := preload("res://system_override_campaign.tscn")
const View := preload("res://system_override_campaign_view.gd")
const Reader := preload("res://system_override_state_reader.gd")
const COURSE := "PacketAttack/Hack_2B_1.tur"
const SCANNER := Vector2i(5, 10)
const PULSE_A := 0x1000
const SIZE := Vector2i(1280, 720)
const OPEN_BOARD_MS := 280000
const COMBAT_MS := 275000
const ADVANCE_MS := 95000
const DEFEAT_MS := 36000
const READBACK_STEPS := [3605, 8009]

var _view: View
var _viewport: SubViewport
var _host: Node
var _client_profile := ""
var _folder := ""
var _action_count := 0
var _pad := Vector4i.ZERO
var _notice := ""
var _initial_scanner := 0
var _last_step := 0
var _camera_updates := 0
var _first := {}
var _first_at := -1
var _result := {}
var _result_at := -1
var _frames := {}
var _proof_viewports := {}
var _cadence_windows: Array = []
var _draw_state := Vector4i.ZERO
var _draw_samples := PackedInt64Array()
var _client_timing := PackedInt64Array()
var _process_begin := 0
var _draw_begin := 0
var _readbacks: Array[Dictionary] = []
var _readback_images: Array[Image] = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 6 or DisplayServer.get_name() == "headless":
		printerr("Usage with a GPU display driver: -- <game> <profile copy> <cache> <navigation> <combat plan> <evidence directory>")
		quit(2)
		return
	_folder = args[5]
	var input_plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[4]))
	if not input_plan is Dictionary or not input_plan.get("inputs") is Array or not DirAccess.dir_exists_absolute(_folder):
		quit(2)
		return
	var native_plan := _pack_plan(input_plan.inputs)
	if native_plan.is_empty():
		quit(2)
		return
	_cadence_windows = input_plan.get("cadence_windows", [])
	if not _cadence_windows.is_empty():
		RenderingServer.frame_post_draw.connect(_record_draw)
	_client_profile = String(input_plan.get("client_profile", ""))
	if not _client_profile.is_empty():
		process_frame.connect(_begin_process)
		RenderingServer.frame_pre_draw.connect(_begin_draw)
	_viewport = SubViewport.new()
	_viewport.size = SIZE
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_viewport)
	if _client_profile.is_empty():
		_view = Campaign.instantiate()
		_view.boot_from_arguments = false
		_view.enable_local_input = false
		_viewport.add_child(_view)
		_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	elif not _launch_main_client(args):
		printerr("Could not start the main client for System Override.")
		_stop_original()
		quit(2)
		return
	var navigation := _view._read_trace(args[3])
	if navigation.size() < 30:
		_stop_original()
		quit(2)
		return
	var visible_view := TextureRect.new()
	visible_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	root.add_child(visible_view)
	visible_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible_view.texture = _viewport.get_texture()
	_view.snapshot_committed.connect(_observe)
	if _host == null and not _view.start_windows(args[0], args[1], args[2], "", COURSE):
		printerr(_view.error)
		quit(2)
		return
	if not _view.schedule_original_pad(native_plan):
		printerr("The original Windows title could not stage the gameplay input plan.")
		_stop_original()
		quit(2)
		return
	var launch := -1
	var navigation_index := 0
	var deadline := Time.get_ticks_msec() + OPEN_BOARD_MS
	while _notice.is_empty() and _view.error.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
		var now := Time.get_ticks_msec()
		if _original_phase() != 2:
			continue
		if _first.is_empty():
			if launch < 0:
				launch = now
			var navigation_tick := int((now - launch) * 0.06)
			while navigation_index < 30 and navigation[navigation_index].x <= navigation_tick:
				_send(Vector4i(navigation[navigation_index].y, 0, 0, 0))
				navigation_index += 1
			if navigation_index == 30 and now - launch >= 47500:
				_send(Vector4i(_late_navigation(now - launch - 47500), 0, 0, 0))
		elif _result_at >= 0:
			if _host != null and _host.system_override_handoff_complete:
				break
			deadline = _result_at + (ADVANCE_MS if _result.outcome == 2 else DEFEAT_MS)
			var age := now - _result_at
			var acknowledge := age >= 1450 and (age - 1450) % 1800 < 130
			_send(Vector4i(PULSE_A if acknowledge else 0, 0, 0, 0))
		else:
			deadline = _first_at + COMBAT_MS
			if _last_step >= int(input_plan.get("end_step", 13500)):
				break
	_send(Vector4i.ZERO)
	var stopped := _stop_original()
	_store_gpu_frames()
	if not _cadence_windows.is_empty():
		_store_cadence()
	var report := {"pid": OS.get_process_id(), "layout": _view.layout, "first": _first,
		"result": _result, "frames": _frames, "camera_updates": _camera_updates,
		"navigation_pad_changes": _action_count, "scheduled_pulses": int(native_plan.size() / 6.0),
		"input_sha256": FileAccess.get_sha256(args[4]),
		"adapter": RenderingServer.get_video_adapter_name(), "runtime_exit": stopped,
		"error": _notice if not _notice.is_empty() else _view.error}
	var complete: bool = stopped == 0 and report.error.is_empty() and _camera_updates > 0
	for milestone in ["initial", "aim", "charge", "strike", "deployment", "result"]:
		complete = complete and _frames.has(milestone)
	report["passed"] = complete and _result.get("outcome", 0) in [2, 3]
	var receipt := FileAccess.open(_folder.path_join("live-view.json"), FileAccess.WRITE)
	if receipt == null:
		quit(2)
		return
	receipt.store_string(JSON.stringify(report, "\t") + "\n")
	receipt.close()
	print(JSON.stringify({"pid": report.pid, "passed": report.passed, "result": _result, "error": report.error}))
	quit(0 if report.passed else 1)

func _launch_main_client(args: PackedStringArray) -> bool:
	var main := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	if main != "res://host_client.tscn":
		return false
	var scene := load(main) as PackedScene
	if scene == null:
		return false
	_host = scene.instantiate()
	_host.windows_launch_arguments = PackedStringArray(["--windows-live", args[0], args[1], args[2], COURSE])
	_host.system_override_manual_input = false
	_viewport.add_child(_host)
	_view = _host.system_override_view() as View
	return _view != null and _host.windows_original_phase() in [1, 2]

func _original_phase() -> int:
	return int(_host.windows_original_phase()) if _host != null else _view.original_phase()

func _stop_original() -> int:
	if _host != null:
		return int(_host.stop_windows_original())
	return _view.stop() if _view != null else 0

func _pack_plan(plan: Array) -> PackedInt32Array:
	var last_end := -1
	var packed := PackedInt32Array()
	for entry: Variant in plan:
		if not entry is Array or entry.size() != 6 or int(entry[0]) < last_end or int(entry[1]) <= 0:
			return PackedInt32Array()
		if int(entry[2]) < 0 or int(entry[2]) > 65535 or absi(int(entry[3])) > 63 or absi(int(entry[4])) > 63:
			return PackedInt32Array()
		packed.append_array(PackedInt32Array([int(entry[0]), int(entry[1]), int(entry[2]),
				520 * int(entry[3]), 520 * int(entry[4]), 255 if bool(entry[5]) else 0]))
		last_end = int(entry[0]) + int(entry[1])
	return packed

func _late_navigation(age: int) -> int:
	var offset := age % 2200
	if offset < 180:
		return 0x0004
	if offset >= 280 and offset < 460:
		return 0x0001
	return PULSE_A if offset >= 650 and offset < 830 else 0

func _send(value: Vector4i) -> void:
	if value == _pad:
		return
	if not _view.set_original_pad(value.x, value.y, value.z, value.w):
		_notice = "The staged original title rejected the Windows pad state."
		return
	_pad = value
	_action_count += 1

func _observe(event: Dictionary) -> void:
	_last_step = event.step
	if event.has("original_camera"):
		_camera_updates += 1
	if not _cadence_windows.is_empty():
		_draw_state = Vector4i(event.generation, event.revision, event.step, event.actors.size()) \
			if event.phase == Reader.PLAYING else Vector4i.ZERO
	if _result_at >= 0 or event.phase == Reader.RETIRED:
		return
	var pad := _view.original_scheduled_pad()
	if event.phase == Reader.RESULT:
		_result = _summary(event)
		print("System Override original result pid=%d generation=%d revision=%d step=%d outcome=%d" %
				[OS.get_process_id(), event.generation, event.revision, event.step, event.outcome])
		_queue("result", event, pad)
		_result_at = Time.get_ticks_msec()
		_send(Vector4i.ZERO)
		return
	var targets: Array = event.actors.filter(func(actor: Dictionary): return actor.group == 2 and actor.tile == SCANNER)
	if _first.is_empty():
		_first = _summary(event)
		_first_at = Time.get_ticks_msec()
		if targets.size() != 1:
			_notice = "The original scanner is absent from the opened B board."
			return
		_initial_scanner = int(targets[0].id)
		_queue("initial", event, pad)
	var spike: PackedFloat32Array = event.get("original_spike", PackedFloat32Array())
	if spike.size() == 3 and pad.size() == 4 and not targets.is_empty() and absf(spike[0] - 5.5) <= 0.25:
		if pad[3] == 0 and spike[2] <= 1.0 and not _frames.has("charge"):
			_queue("aim", event, pad)
		elif pad[3] > 0 and spike[2] > 1.05:
			_queue("charge", event, pad)
	var deployed: bool = event.actors.any(func(actor: Dictionary): return actor.group == 3)
	if _frames.has("charge") and targets.is_empty() and not deployed:
		_queue("strike", event, pad)
	if deployed:
		_queue("deployment", event, pad)
	if pad.size() == 4 and pad[0] == 0 and (pad[1] != 0 or pad[2] != 0):
		for window: Dictionary in _cadence_windows:
			if event.step >= int(window.frame_at) and event.step < int(window.end):
				_queue(window.label, event, pad)

func _record_draw() -> void:
	if _draw_state.x == 0:
		return
	var now := Time.get_ticks_usec()
	_draw_samples.append(now)
	_draw_samples.append(_draw_state.x)
	_draw_samples.append(_draw_state.y)
	_draw_samples.append(_draw_state.z)
	_draw_samples.append(_draw_state.w)
	if not _client_profile.is_empty():
		if _process_begin > 0 and _process_begin <= _draw_begin and _draw_begin <= now:
			_client_timing.append_array(PackedInt64Array([now, _draw_state.z, _draw_begin - _process_begin, now - _draw_begin]))
		_draw_begin = 0
	if _client_profile == "sampled" and _readbacks.size() < READBACK_STEPS.size():
		var target: int = READBACK_STEPS[_readbacks.size()]
		if _draw_state.z >= target:
			var started := Time.get_ticks_usec()
			var image := _viewport.get_texture().get_image()
			_readbacks.append({"target": target, "step": _draw_state.z, "revision": _draw_state.y,
				"draw_usec": now,
				"start_usec": started, "end_usec": Time.get_ticks_usec(),
				"width": image.get_width() if image != null else 0,
				"height": image.get_height() if image != null else 0})
			_readback_images.append(image)

func _begin_process() -> void:
	_process_begin = Time.get_ticks_usec()

func _begin_draw() -> void:
	_draw_begin = Time.get_ticks_usec()

func _store_cadence() -> void:
	RenderingServer.frame_post_draw.disconnect(_record_draw)
	for index in _readback_images.size():
		var image := _readback_images[index]
		var filename := "main-client-step-%d.png" % _readbacks[index].step
		var path := _folder.path_join(filename)
		if image != null and image.save_png(path) == OK:
			_readbacks[index]["image"] = filename
			_readbacks[index]["png_sha256"] = FileAccess.get_sha256(path)
	var output := FileAccess.open(_folder.path_join("draw-timeline.json"), FileAccess.WRITE)
	if output == null:
		_notice = "The live draw timeline could not be saved."
		return
	output.store_string(JSON.stringify({"pid": OS.get_process_id(), "session": _first.get("session", 0),
		"columns": ["usec", "generation", "revision", "step", "actors"], "draws": Array(_draw_samples),
		"client_profile": _client_profile, "main_scene": ProjectSettings.get_setting("application/run/main_scene", ""),
		"timing_columns": ["draw_usec", "step", "process_to_draw_usec", "draw_callbacks_usec"],
		"client_timings": Array(_client_timing), "live_readbacks": _readbacks}))
	output.close()

func _summary(event: Dictionary) -> Dictionary:
	return {"session": event.session, "generation": event.generation, "revision": event.revision,
		"step": event.step, "phase": event.phase, "outcome": event.outcome,
		"elapsed_time": event.elapsed_time, "actor_count": event.actors.size()}

func _queue(name: String, event: Dictionary, pad: PackedInt32Array) -> void:
	if _frames.has(name):
		return
	var observation := _summary(event)
	observation["spike"] = Array(event.get("original_spike", PackedFloat32Array()))
	observation["scheduled_input"] = Array(pad)
	observation["scanner_present"] = event.actors.any(func(actor: Dictionary):
		return actor.id == _initial_scanner and actor.group == 2 and actor.tile == SCANNER)
	observation["virus_present"] = event.actors.any(func(actor: Dictionary): return actor.group == 3)
	observation["pid"] = OS.get_process_id()

	# Render each original update once in its own viewport. A synchronous texture
	# copy here can stall the observing loop while the original title keeps playing.
	var proof := SubViewport.new()
	proof.size = SIZE
	proof.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(proof)
	var witness: View = Campaign.instantiate()
	witness.boot_from_arguments = false
	proof.add_child(witness)
	witness.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	witness.board_view.configure(_view.layout)
	if not witness.board_view.commit(event):
		_notice = "The committed original update could not be rendered."
		proof.queue_free()
		return
	witness.status.text = _view.status.text
	proof.render_target_update_mode = SubViewport.UPDATE_ONCE
	_proof_viewports[name] = proof
	_frames[name] = observation

func _store_gpu_frames() -> void:
	for name: String in _proof_viewports:
		var proof: SubViewport = _proof_viewports[name]
		var image := proof.get_texture().get_image()
		var output := _folder.path_join(name + ".png")
		if image == null or image.get_size() != SIZE or image.save_png(output) != OK:
			_notice = "The live observation viewport could not be read and saved."
			return
		_frames[name]["png_sha256"] = FileAccess.get_sha256(output)
