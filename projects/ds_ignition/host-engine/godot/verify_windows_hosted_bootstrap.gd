extends SceneTree

const DLL := "res://bin/ds_ignition.dll"
const PHASE_RUNNING := 2
const PHASE_STOPPED := 3

func _initialize() -> void:
	call_deferred("_verify")

func _verify() -> void:
	var args := OS.get_cmdline_user_args()
	if OS.get_name() != "Windows" or args.size() != 4:
		printerr("Usage: -- <game directory> <staged user directory> <cache directory> <report file>")
		quit(2)
		return
	if not ClassDB.class_exists("HleigAct13Feed"):
		GDExtensionManager.load_extension("res://hleig_act13.gdextension")
	if not ClassDB.class_exists("HleigAct13Feed"):
		printerr("Native extension unavailable")
		quit(2)
		return
	var feed: Object = ClassDB.instantiate("HleigAct13Feed")
	var library := ProjectSettings.globalize_path(DLL)
	var refused_unattached := not bool(feed.start_hosted_title(library, args[0], args[1], args[2], true))
	var session := int(feed.attach())
	var started := bool(feed.start_hosted_title(library, args[0], args[1], args[2], true))
	var phases: Array[int] = []
	var sent: Array[int] = []
	if started:
		var deadline := Time.get_ticks_msec() + 12000
		while Time.get_ticks_msec() < deadline:
			var phase := int(feed.hosted_title_phase())
			if phases.is_empty() or phases.back() != phase:
				phases.append(phase)
			if phase >= PHASE_RUNNING:
				break
			await create_timer(0.02).timeout
		if int(feed.hosted_title_phase()) == PHASE_RUNNING:
			await create_timer(2.0).timeout
			for buttons: int in [0x0010, 0, 0x1000, 0, 0x0008, 0]:
				if int(feed.hosted_title_phase()) != PHASE_RUNNING:
					break
				feed.set_hosted_title_buttons(buttons)
				sent.append(buttons)
				await create_timer(0.7).timeout
	var status := int(feed.stop_hosted_title())
	var final_phase := int(feed.hosted_title_phase())
	feed.detach()
	var report := FileAccess.open(args[3], FileAccess.WRITE)
	if report == null:
		printerr("Could not create bootstrap report")
		quit(2)
		return
	report.store_string(JSON.stringify({
		"godot_pid": OS.get_process_id(), "session": session, "refused_unattached": refused_unattached,
		"started": started, "phases": phases, "buttons_sent": sent, "exit_status": status,
		"final_phase": final_phase,
	}, "\t") + "\n")
	report.close()
	quit(0 if refused_unattached and session > 0 and phases.has(PHASE_RUNNING) and sent.size() == 6
		and status == 0 and final_phase == PHASE_STOPPED else 1)
