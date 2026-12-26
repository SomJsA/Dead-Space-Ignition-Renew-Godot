extends SceneTree

const Reader := preload("res://system_override_state_reader.gd")
const NATIVE := "HleigSystemOverrideFeed"
const HOSTED := "HleigAct13Feed"

func _initialize() -> void:
	call_deferred("_verify")

func _verify() -> void:
	var args := OS.get_cmdline_user_args()
	if OS.get_name() != "Windows" or (args.size() != 5 and args.size() != 6):
		printerr("Usage: -- <game directory> <staged user directory> <cache directory> <input trace> <report file> [TUR path]")
		quit(2)
		return
	var path := args[5] if args.size() == 6 else Reader.DEFAULT_LEVEL
	var layout := Reader.read_layout(args[0], path)
	var trace := _read_input_trace(args[3])
	if layout.is_empty() or trace.is_empty():
		printerr("Invalid campaign TUR or input trace")
		quit(2)
		return
	if not ClassDB.class_exists(NATIVE):
		GDExtensionManager.load_extension("res://hleig_act13.gdextension")
	if not ClassDB.class_exists(NATIVE) or not ClassDB.class_exists(HOSTED):
		printerr("Native System Override extension unavailable")
		quit(2)
		return
	var feed: Object = ClassDB.instantiate(NATIVE)
	var runtime: Object = ClassDB.instantiate(HOSTED)
	var session := int(feed.attach(layout.path, layout.rows, layout.even_width))
	var hosted_session := int(runtime.attach())
	var library := ProjectSettings.globalize_path("res://bin/ds_ignition.dll")
	var started := session > 0 and hosted_session > 0 and bool(runtime.start_hosted_title(library, args[0], args[1], args[2], true))
	var first := {}
	var last := {}
	var count := 0
	var actor_frames := 0
	var invalid := false
	if started:
		var deadline := Time.get_ticks_msec() + 160000
		var input_start := -1
		var group := 0
		while Time.get_ticks_msec() < deadline:
			var now := Time.get_ticks_msec()
			var runtime_phase := int(runtime.hosted_title_phase())
			if runtime_phase > 2:
				break
			if runtime_phase == 2:
				if input_start < 0:
					input_start = now
				var tick := int((now - input_start) * 0.06)
				while group < trace.size() and trace[group].x <= tick:
					runtime.set_hosted_title_buttons(trace[group].y)
					group += 1
			var packet: PackedByteArray = feed.poll()
			if not packet.is_empty():
				var event := Reader.decode(packet, layout)
				if event.is_empty() or event.session != session or \
						(not last.is_empty() and event.revision <= last.revision):
					invalid = true
					break
				last = _summary(event)
				if first.is_empty():
					first = last
				count += 1
				if event.get("actors_available", false):
					actor_frames += 1
				if count >= 5:
					break
			await create_timer(0.015).timeout
	runtime.set_hosted_title_buttons(0)
	var stopped := int(runtime.stop_hosted_title())
	var final_phase := int(runtime.hosted_title_phase())
	runtime.detach()
	feed.detach()
	var report := FileAccess.open(args[4], FileAccess.WRITE)
	if report == null:
		printerr("Could not create System Override evidence report")
		quit(2)
		return
	report.store_string(JSON.stringify({"layout": layout, "started": started, "session": session,
		"frames": count, "actor_frames": actor_frames, "first": first, "last": last,
		"invalid": invalid, "exit_status": stopped, "final_phase": final_phase}, "\t") + "\n")
	report.close()
	quit(0 if started and count >= 5 and not invalid and stopped == 0 and final_phase == 3 else 1)

func _read_input_trace(path: String) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var tick := 0
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var fields := line.strip_edges().split(" ", false)
		if fields.size() != 2 or not fields[0].is_valid_int():
			return []
		result.append(Vector2i(tick, fields[1].hex_to_int()))
		tick += fields[0].to_int()
	return result

func _summary(event: Dictionary) -> Dictionary:
	return {"revision": event.revision, "generation": event.generation, "step": event.step,
		"phase": event.phase, "elapsed_time": event.get("elapsed_time", 0.0),
		"outcome": event.get("outcome", 0), "actors": event.get("actors", []).size()}
