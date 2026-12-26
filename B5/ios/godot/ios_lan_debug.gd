extends CanvasLayer

signal campaign_selected
signal room_selected(ticket: Dictionary)

const Invite = preload("res://ios_lan_invite.gd")
const CONTROL_PATH := "/v1/rooms/"
const PROFILE_TITLE := "B13EBABEBABEBABE/58410A7B"
const PROFILE_FILES := {
	"00000001/SaveGame/vt3_save.bin": 2048,
	"Headers/00000001/SaveGame.header": 328,
}
const PROFILE_INCOMPLETE := "The LAN starter save is incomplete. Copy the starter save into Documents/LAN/Saves"
const ROOM_ERRORS := {
	"incompatible_build": "Game data differs from the host. Import the same version on both devices.",
	"invite_unavailable": "Invitation has expired or is already in use.",
	"lan_approval_required": "Waiting for the host to approve this device.",
	"room_changed": "Room changed. Check the new state and try again.",
	"room_unavailable": "The host no longer has this room.",
}

var _game := ""
var _resolve_game_root: Callable
var _profile := ""
var _profile_needs_copy := false
var _endpoint: Dictionary = {}
var _key := ""
var _compatibility := ""
var _room: Dictionary = {}
var _busy := false
var _in_game := false
var _cold_relaunch_required := false
var _terminal_runtime_details := ""
var _next_poll := 0
var _request: HTTPRequest
var _card: CenterContainer
var _invitation: LineEdit
var _title: Label
var _status: Label
var _campaign: Button
var _paste: Button
var _join: Button
var _ready_button: Button
var _leave: Button
var _debug_button: Button
var _debug: PanelContainer
var _details: Label
var _status_text := ""
var _transport_status := ""

func configure(game: String, profile: String) -> void:
	_game = game
	_profile = profile

func set_game_root_resolver(resolve_game_root: Callable) -> void:
	_resolve_game_root = resolve_game_root

func get_game_root() -> String:
	return _game

func _ready() -> void:
	layer = 32
	_request = HTTPRequest.new()
	_request.timeout = 4.0
	_request.max_redirects = 0
	_request.body_size_limit = 16384
	add_child(_request)

	_card = CenterContainer.new()
	add_child(_card)
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	_card.add_child(panel)
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 600
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	_title = Label.new()
	_title.text = "Local Network"
	_title.add_theme_font_size_override("font_size", 30)
	box.add_child(_title)
	_invitation = LineEdit.new()
	_invitation.placeholder_text = "Host IPv4[:port] and room code"
	_invitation.max_length = 96
	_invitation.custom_minimum_size.y = 50
	box.add_child(_invitation)
	_invitation.text_submitted.connect(func(_value: String) -> void:
		if not _join.disabled:
			_join_room())
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	var actions := HBoxContainer.new()
	box.add_child(actions)
	_paste = _button(actions, "Paste Invitation", func() -> void:
		_invitation.text = DisplayServer.clipboard_get().left(_invitation.max_length))
	_join = _button(actions, "Join Room", _join_room)
	_ready_button = _button(actions, "Ready", _set_ready)
	_leave = _button(actions, "Leave", _leave_room)
	_campaign = _button(box, "Play Campaign", _select_campaign)

	_debug_button = _button(self, "Diagnostics", func() -> void:
		_debug.visible = not _debug.visible)
	_debug_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_debug_button.offset_left = -188
	_debug_button.offset_top = 18
	_debug_button.offset_right = -26
	_debug_button.offset_bottom = 66
	_debug = PanelContainer.new()
	add_child(_debug)
	_debug.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_debug.offset_left = -344
	_debug.offset_right = -26
	_debug.offset_top = 74
	var debug_box := VBoxContainer.new()
	_debug.add_child(debug_box)
	_details = Label.new()
	_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	debug_box.add_child(_details)
	_button(debug_box, "Copy Diagnostics", func() -> void:
		DisplayServer.clipboard_set(_details.text))
	_debug.hide()
	_status_message("Paste an invitation from the LAN host.")
	_update_controls()
	_setup_import_font()
	_prepare_import(box)
	_configure_feedback(box)

func _button(parent: Node, caption: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size.y = 46
	parent.add_child(button)
	button.pressed.connect(handler)
	return button

func _game_available() -> bool:
	if _resolve_game_root.is_valid():
		_game = _resolve_game_root.call()
	if not _game.is_empty() and FileAccess.file_exists(_game.path_join("default.xex")):
		return true
	if _import_button != null:
		_status_message(_import_text("请先导入 Franco.marker，或检查已有的 Franco 目录。", "Import Franco.marker or check the existing Franco folder."))
	else:
		_status_message("Game data missing. Copy Game or the extracted Franco folder into this app's Documents, then try again.")
	return false

func _select_campaign() -> void:
	if _cold_relaunch_required or _busy or _in_game or not _room.is_empty():
		return
	if not _game_available():
		return
	_in_game = true
	_handoff_input()
	_card.hide()
	campaign_selected.emit()

func show_campaign_start_blocker(message: String) -> void:
	if _cold_relaunch_required or not _in_game or not _room.is_empty():
		return
	_in_game = false
	_debug_button.show()
	_card.show()
	_update_controls()
	_status_message(message)

func _join_room() -> void:
	if _cold_relaunch_required or _busy or _in_game or not _room.is_empty():
		return
	var endpoint := Invite.parse(_invitation.text)
	if endpoint.is_empty():
		_status_message("Enter a local IPv4 address and a valid room code.")
		return
	if not _game_available():
		return
	var files := Invite.compatibility(_game)
	if files.has("missing"):
		_status_message("Game data missing: %s" % files.missing)
		return
	if endpoint != _endpoint or _key.is_empty():
		_key = Crypto.new().generate_random_bytes(32).hex_encode()
		if _key.length() != 64:
			_status_message("Couldn't create a room session. Try again.")
			return
	_endpoint = endpoint
	_compatibility = files.hash
	_status_message("Contacting the LAN host…")
	var reply := await _post("join", {
		"invite": _endpoint.code, "compatibility": _compatibility, "lan_frontend": "godot",
	})
	if not _apply_reply(reply):
		return
	_endpoint.erase("code")
	_invitation.clear()
	if not _supports_room():
		await _leave_room()
		_status_message("This build can join Hardware Crack, level 1.")
		return
	_update_room_status()

func _set_ready() -> void:
	if _busy or not _supports_room() or _room.phase != "waiting" or not _room.lan_admitted:
		return
	var ready: bool = _player(1).get("ready", false) == true
	if not ready:
		_profile_needs_copy = not _lan_starter_complete()
		if _profile_needs_copy:
			_update_room_status()
			return
	var reply := await _post("ready", {"ready": not ready})
	if _apply_reply(reply):
		_update_room_status()

func _lan_starter_complete() -> bool:
	var title := _profile.path_join(PROFILE_TITLE)
	for relative: String in PROFILE_FILES:
		var file := FileAccess.open(title.path_join(relative), FileAccess.READ)
		if file == null or file.get_length() != PROFILE_FILES[relative]:
			return false
	return true

func _leave_room() -> void:
	if _busy or _room.is_empty():
		return
	var reply := await _post("leave")
	_clear_room()
	if reply.has("state") or reply.error in ["room_unavailable", "room_closed"]:
		_status_message("Left the room.")
	else:
		_status_message("Left locally. The host did not acknowledge the request.")

func _process(_delta: float) -> void:
	if _import_thread != null:
		_poll_import()
		return
	if _in_game or _busy or _room.is_empty() or Time.get_ticks_msec() < _next_poll:
		return
	var reply := await _post("state")
	if not _apply_reply(reply):
		return
	match String(_room.phase):
		"closed", "ended":
			_clear_room()
			_status_message("The host closed the round.")
		"loading":
			if not _supports_room() or int(_room.round) < 1:
				await _leave_room()
				_status_message("This build can join Hardware Crack, level 1.")
				return
			var host := _player(0)
			if host.get("lan_frontend", "") == "xbox" and host.get("loaded", false) != true:
				_status_message("Waiting for the Xbox frontend to load…")
				return
			if not _lan_starter_complete():
				await _leave_room()
				_status_message(PROFILE_INCOMPLETE + ", then join again.")
				return
			_in_game = true
			_handoff_input()
			_card.hide()
			room_selected.emit({
				"origin": _endpoint.origin, "token": "", "key": _key, "room": _room.room_id,
				"round": int(_room.round), "seat": 2, "device_platform": "ios",
			})
		_:
			_update_room_status()

func abandon_handoff() -> void:
	if _cold_relaunch_required:
		return
	_in_game = false
	_debug_button.show()
	_card.show()
	await _leave_room()
	_status_message("The game runtime could not start. See Diagnostics.")

func _post(action: String, fields: Dictionary = {}) -> Dictionary:
	var payload := fields.duplicate()
	payload["guest_key"] = _key
	if not _room.is_empty():
		payload.merge({
			"room_id": _room.room_id, "revision": int(_room.revision), "round": int(_room.round),
		})
	_busy = true
	_update_controls()
	var started := _request.request(_endpoint.origin + CONTROL_PATH + action,
		PackedStringArray(["Content-Type: application/json", "Accept: application/json"]),
		HTTPClient.METHOD_POST, JSON.stringify(payload))
	var result := {"error": "request_failed"}
	if started == OK:
		var response: Array = await _request.request_completed
		_transport_status = "%s · HTTP %d · request result %d" % [action, int(response[1]), int(response[0])]
		if int(response[0]) == HTTPRequest.RESULT_SUCCESS:
			var body: PackedByteArray = response[3]
			var decoded: Variant = JSON.parse_string(body.get_string_from_utf8())
			if decoded is Dictionary:
				if int(response[1]) == 200:
					result = {"state": decoded}
				elif decoded.get("error") is Dictionary:
					result = {"error": String(decoded.error.get("code", ""))}
		else:
			result = {"error": "connection_failed"}
	else:
		_transport_status = "%s · request could not start (%d)" % [action, started]
	_busy = false
	_next_poll = Time.get_ticks_msec() + (600 if result.has("state") else 1400)
	_update_controls()
	return result

func _apply_reply(reply: Dictionary) -> bool:
	if not reply.has("state"):
		var code: String = reply.error
		if code == "room_unavailable" or code == "room_closed":
			_clear_room()
		_status_message(ROOM_ERRORS.get(code, "Host did not respond. Check Wi-Fi, the port, and Local Network permission."))
		return false
	var state: Dictionary = reply.state
	if (not state.get("room_id") is String or not Invite.is_room_id(state.room_id)
			or (not _room.is_empty() and _room.room_id != state.room_id)
			or not state.get("players") is Array or state.players.size() != 2
			or not state.players[0] is Dictionary or not state.players[1] is Dictionary
			or state.get("slot") != 2 or not state.get("phase") is String
			or not state.get("lan_admitted") is bool or not state.get("mode") is String
			or not _valid_number(state.get("level"), 1) or not _valid_number(state.get("round"), 0)
			or not _valid_number(state.get("revision"), 0) or state.get("compatibility") != _compatibility):
		_status_message("Host returned an invalid room response.")
		return false
	_room = state
	_update_controls()
	return true

func _valid_number(value: Variant, minimum: int) -> bool:
	return (value is float or value is int) and value >= minimum and value <= 2147483647 and floor(value) == value

func _player(index: int) -> Dictionary:
	if _room.is_empty():
		return {}
	var value: Variant = _room.players[index]
	return value if value is Dictionary else {}

func _supports_room() -> bool:
	return not _room.is_empty() and _room.mode == "hardware-crack" and _room.level == 1

func _clear_room() -> void:
	_room = {}
	_profile_needs_copy = false
	_key = ""
	_endpoint = {}
	_update_controls()

func _update_room_status() -> void:
	if not _room.lan_admitted:
		_status_message("Waiting for the host to approve this device.")
	elif not _supports_room():
		_status_message("Ask the host to select Hardware Crack, level 1.")
	elif _player(1).get("ready", false) == true:
		_status_message("Ready. Waiting for the host to start…")
	elif _profile_needs_copy:
		_status_message(PROFILE_INCOMPLETE + ", then tap Ready again.")
	else:
		_status_message("Accepted. Tap Ready when you want to play.")

func _update_controls() -> void:
	var joined := not _room.is_empty()
	if _import_button != null:
		_import_button.disabled = joined or _busy
	_invitation.editable = not joined and not _busy
	_join.disabled = joined or _busy
	_paste.disabled = _join.disabled
	_campaign.disabled = joined or _busy
	_leave.visible = joined
	_leave.disabled = _busy
	_ready_button.visible = _supports_room() and _room.phase == "waiting" and _room.lan_admitted
	_ready_button.disabled = _busy
	_ready_button.text = "Cancel Ready" if _player(1).get("ready", false) == true else "Ready"

func _status_message(message: String) -> void:
	_status.text = message
	if _status_text != message:
		_status_text = message
		# Messages are fixed strings or relative data filenames. No room codes or keys.
		print("HLEIG_IOS_LAN ", message)
	_refresh_details()

func require_cold_relaunch(status: String, phase: int, exit_status: Variant) -> bool:
	if _cold_relaunch_required:
		return true
	if not _in_game:
		return false
	var was_in_room := not _room.is_empty()
	_cold_relaunch_required = true
	stop_feedback()
	_in_game = false
	# The stopped native runtime owns its room teardown. Only clear local lobby state here.
	_clear_room()
	_compatibility = ""
	_invitation.clear()
	_transport_status = ""
	if _import_button != null:
		_import_button.hide()
	_title.text = "Session Ended"
	for control: Control in [_controller_feedback, _device_feedback, _invitation, _paste, _join, _ready_button, _leave, _campaign]:
		control.hide()
	_invitation.editable = false
	_join.disabled = true
	_campaign.disabled = true
	_debug_button.show()
	_card.show()
	var message := "The game could not continue." if status == "failed" else "The game session ended."
	message += " Fully close this app, then open it again to continue."
	if was_in_room:
		message += " Use a fresh invitation to join another room."
	if exit_status == null:
		_terminal_runtime_details = "Campaign preparation failed"
	elif phase >= 0:
		_terminal_runtime_details = "Runtime phase %d | Exit %d" % [phase, exit_status]
	else:
		_terminal_runtime_details = "Runtime exit %d" % exit_status
	_status_message(message)
	return true


func runtime_status(phase: int, presented: int, hud: Dictionary, status: String) -> void:
	if _details == null or _cold_relaunch_required:
		return
	var lines := PackedStringArray([
		"iOS AOT · %s" % status,
		"Runtime phase %d · %.0f FPS" % [phase, Engine.get_frames_per_second()],
	])
	if not _room.is_empty():
		lines.append("Room frames drawn %d" % presented)
	if not hud.is_empty():
		lines.append("Connection %d · RTT %.1f ms" % [
			int(hud.get("connection", 0)), float(hud.get("rtt_us", 0)) / 1000.0,
		])
	_details.text = "\n".join(lines)

func _refresh_details() -> void:
	if _cold_relaunch_required:
		_details.text = "iOS AOT\n" + _status_text + "\n" + _terminal_runtime_details
	elif not _in_game:
		_details.text = "iOS AOT · LAN guest\n" + _status_text
		if not _transport_status.is_empty():
			_details.text += "\n" + _transport_status

# Compiled into ios_lan_debug.gd to retain the original signed PCK layout.
class FrancoImporter extends RefCounted:
	const MARKER := "Franco.marker"
	const MANIFEST := "Franco.SHA256"
	const MAX_ENTRY := 160 * 1024 * 1024
	const MAX_TOTAL := 5 * 1024 * 1024 * 1024
	const RESERVE := 64 * 1024 * 1024

	var _mutex := Mutex.new()
	var _cancelled := false
	var _progress := 0
	var _scratch := ""

	func cancel() -> void:
		_mutex.lock()
		_cancelled = true
		_mutex.unlock()

	func progress() -> int:
		_mutex.lock()
		var amount := _progress
		_mutex.unlock()
		return amount

	func _advance(value: int) -> bool:
		_mutex.lock()
		_progress = value
		var running := not _cancelled
		_mutex.unlock()
		return running

	# ZIPReader materializes one entry in memory. Bound all allocations before
	# handing the archive to the reader, including the two metadata entries.
	func _index(path: String) -> Dictionary:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null or file.get_length() < 22:
			return {}
		var length := file.get_length()
		file.seek(length - 22)
		var footer := file.get_buffer(22)
		if footer.size() != 22 or footer.decode_u32(0) != 0x06054b50:
			return {}
		var count := footer.decode_u16(10)
		var start := footer.decode_u32(16)
		if footer.decode_u32(4) != 0 or footer.decode_u16(8) != count or footer.decode_u16(20) != 0:
			return {}
		var end := start + footer.decode_u32(12)
		if count < 2 or count > 512:
			return {}
		# Python's writer emits a ZIP64 end record past 2 GiB, even when
		# all directory lengths and offsets fit in the ordinary footer.
		if end == length - 98:
			file.seek(end)
			var wide := file.get_buffer(76)
			if wide.size() != 76 or wide.decode_u32(0) != 0x06064b50 or wide.decode_u64(4) != 44:
				return {}
			if wide.decode_u64(16) != 0 or wide.decode_u64(24) != count or wide.decode_u64(32) != count:
				return {}
			if wide.decode_u64(40) != footer.decode_u32(12) or wide.decode_u64(48) != start:
				return {}
			if wide.decode_u32(56) != 0x07064b50 or wide.decode_u32(60) != 0 or wide.decode_u64(64) != end or wide.decode_u32(72) != 1:
				return {}
		elif end != length - 22:
			return {}
		file.seek(start)
		var entries := {}
		var seen := {}
		var total := 0
		var safe := RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9._ /-]*$")
		for i in count:
			var header := file.get_buffer(46)
			if header.size() != 46 or header.decode_u32(0) != 0x02014b50:
				return {}
			var flags := header.decode_u16(8)
			var method := header.decode_u16(10)
			var packed := header.decode_u32(20)
			var size := header.decode_u32(24)
			var name_length := header.decode_u16(28)
			var extra := header.decode_u16(30)
			var comment := header.decode_u16(32)
			var kind := (header.decode_u32(38) >> 28) & 15
			var local := header.decode_u32(42)
			if local == 0xffffffff:
				if extra != 12:
					return {}
				file.seek(file.get_position() + name_length)
				var offset := file.get_buffer(12)
				if offset.size() != 12 or offset.decode_u32(0) != 0x00080001:
					return {}
				local = offset.decode_u64(4)
				file.seek(file.get_position() - name_length - 12)
			if flags not in [0, 0x800] or method not in [0, 8] or header.decode_u16(34) != 0:
				return {}
			if name_length < 1 or name_length > 240 or size > MAX_ENTRY or local + 30 + packed > start:
				return {}
			var raw := file.get_buffer(name_length)
			var name := raw.get_string_from_ascii()
			if raw.size() != name_length or name.to_ascii_buffer() != raw or safe.search(name) == null:
				return {}
			var key := name.trim_suffix("/").to_lower()
			if seen.has(key):
				return {}
			seen[key] = true
			for component in key.split("/"):
				if component.is_empty() or component == "." or component == ".." or component != component.strip_edges():
					return {}
			var next := file.get_position() + extra + comment
			if next > end:
				return {}
			file.seek(local)
			var local_header := file.get_buffer(30)
			if local_header.size() != 30 or local_header.decode_u32(0) != 0x04034b50:
				return {}
			if local_header.decode_u16(6) != flags or local_header.decode_u16(8) != method:
				return {}
			if local_header.decode_u16(26) != name_length or file.get_buffer(name_length) != raw:
				return {}
			if file.get_position() + local_header.decode_u16(28) + packed > start:
				return {}
			file.seek(next)
			if name.ends_with("/"):
				if size != 0 or kind not in [0, 4]:
					return {}
				continue
			if kind not in [0, 8] or size == 0 or packed == 0 or (method == 0 and size != packed):
				return {}
			if (name == MARKER and size > 128) or (name == MANIFEST and size > 256 * 1024):
				return {}
			total += size
			if total > MAX_TOTAL:
				return {}
			entries[name] = size
		if file.get_position() != end or not entries.has(MARKER) or not entries.has(MANIFEST):
			return {}
		return {"files": entries, "total": total}

	func _manifest(archive: ZIPReader, files: Dictionary) -> Dictionary:
		var marker := archive.read_file(MARKER)
		if marker.size() != files[MARKER] or marker.get_string_from_utf8().strip_edges() != "HLEIG-FRANCO-DATA-1":
			return {}
		var content := archive.read_file(MANIFEST)
		if content.size() != files[MANIFEST]:
			return {}
		var expected := {}
		var expression := RegEx.create_from_string("^([0-9a-fA-F]{64}) \\*(.+)$")
		for line in content.get_string_from_utf8().trim_prefix("\ufeff").trim_suffix("\n").split("\n"):
			var match_line := expression.search(line.trim_suffix("\r"))
			if match_line == null:
				return {}
			var name := match_line.get_string(2)
			if not files.has(name) or expected.has(name) or name in [MARKER, MANIFEST]:
				return {}
			expected[name] = match_line.get_string(1).to_lower()
		if expected.size() + 2 != files.size():
			return {}
		return expected

	func _write_one(archive: ZIPReader, name: String, size: int, expected: String) -> String:
		var data := archive.read_file(name)
		if data.size() != size:
			return "bad"
		var path := _scratch.path_join(name)
		if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
			return "space"
		var output := FileAccess.open(path, FileAccess.WRITE)
		if output == null:
			return "space"
		var stored := output.store_buffer(data)
		output.flush()
		output.close()
		if not stored or FileAccess.get_size(path) != size:
			return "space"
		if not expected.is_empty() and FileAccess.get_sha256(path) != expected:
			return "bad"
		return "ok"

	func extract(documents: String) -> String:
		var path := documents.path_join(MARKER)
		if not FileAccess.file_exists(path):
			return "missing"
		var index := _index(path)
		if index.is_empty():
			return "bad"
		var directory := DirAccess.open(documents)
		if directory == null or directory.get_space_left() < int(index.total) + RESERVE:
			return "space"
		var archive := ZIPReader.new()
		if archive.open(path) != OK:
			return "bad"
		var expected := _manifest(archive, index.files)
		if expected.is_empty():
			archive.close()
			return "bad"
		_scratch = documents.path_join(".franco-import-" + Crypto.new().generate_random_bytes(16).hex_encode())
		if DirAccess.make_dir_absolute(_scratch) != OK:
			_scratch = ""
			archive.close()
			return "space"
		var written := 0
		for name in index.files:
			if not _advance(int(99.0 * written / int(index.total))):
				archive.close()
				return "cancelled"
			var result := _write_one(archive, name, index.files[name], expected.get(name, ""))
			if result != "ok":
				archive.close()
				return result
			written += int(index.files[name])
		archive.close()
		return "ok"

	# Commit on the main thread only after the host validates its own catalog.
	func publish(documents: String, validate: Callable) -> String:
		var target := documents.path_join("Franco")
		if _scratch.is_empty() or not validate.call(_scratch):
			return "bad"
		if DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
			return "conflict"
		if DirAccess.rename_absolute(_scratch, target) != OK:
			return "conflict"
		_scratch = ""
		return "ready"

	func discard() -> void:
		if not _scratch.is_empty():
			_remove_scratch(_scratch)
			_scratch = ""

	func _remove_scratch(path: String) -> void:
		var directory := DirAccess.open(path)
		if directory == null:
			return
		for file in directory.get_files():
			directory.remove(file)
		for child in directory.get_directories():
			if not directory.is_link(child):
				_remove_scratch(path.path_join(child))
		DirAccess.remove_absolute(path)

var _documents := ""
var _validate_franco: Callable
var _import_button: Button
var _import_thread: Thread
var _importer: FrancoImporter
var _last_progress := -1

func configure_franco_import(documents: String, validate: Callable) -> void:
	_documents = documents
	_validate_franco = validate

var _import_font: FontFile

func _setup_import_font() -> void:
	if OS.get_locale_language() != "zh":
		return
	const FONT_PATH := "res://fonts/HLEIG-Lobby-Han.ttf"
	if not FileAccess.file_exists(FONT_PATH):
		return
	var font := FontFile.new()
	if font.load_dynamic_font(FONT_PATH) != OK:
		return
	if not font.has_char("导".unicode_at(0)) or not font.has_char("入".unicode_at(0)):
		return
	_import_font = font
	_status.add_theme_font_override("font", font)
	_details.add_theme_font_override("font", font)

func _import_text(zh: String, en: String) -> String:
	return zh if _import_font != null else en

func _prepare_import(box: VBoxContainer) -> void:
	if _documents.is_empty():
		return
	_import_button = _button(box, _import_text("导入 Franco.marker", "Import Franco.marker"), _begin_import)
	if _import_font != null:
		_import_button.add_theme_font_override("font", _import_font)
	var target := _documents.path_join("Franco")
	_import_button.visible = not DirAccess.dir_exists_absolute(target)
	if not _import_button.visible:
		# An incomplete transfer must remain recoverable from the lobby.
		_import_button.visible = not _validate_franco.call(target)
		if _import_button.visible:
			_status_message(_import_text("已有 Franco 目录未通过检查，请备份并移走后再导入。", "Back up and move the incomplete Franco folder before importing."))
		return
	if _import_button.visible and FileAccess.file_exists(_documents.path_join("Franco.marker")):
		_status_message(_import_text("已找到数据包，点下方按钮导入一次。", "Package found. Tap Import Franco.marker once."))

func _begin_import() -> void:
	if _busy or _in_game or _cold_relaunch_required or not _room.is_empty():
		return
	var target := _documents.path_join("Franco")
	if DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
		_finish_import("ready" if _validate_franco.call(target) else "conflict")
		return
	if not FileAccess.file_exists(_documents.path_join("Franco.marker")):
		_finish_import("missing")
		return
	_busy = true
	_update_controls()
	_import_button.disabled = true
	_last_progress = -1
	_importer = FrancoImporter.new()
	_import_thread = Thread.new()
	if _import_thread.start(_importer.extract.bind(_documents)) != OK:
		_finish_import("failed")

func _poll_import() -> void:
	if _import_thread.is_alive():
		var progress := _importer.progress()
		if progress != _last_progress:
			_last_progress = progress
			_status_message(_import_text("正在导入并校验 %d%%，请保持应用打开。", "Importing and checking %d%%. Keep the app open.") % progress)
		return
	var result: String = _import_thread.wait_to_finish()
	if result == "ok":
		result = _importer.publish(_documents, _validate_franco)
	_finish_import(result)

func _finish_import(result: String) -> void:
	if _importer != null:
		_importer.discard()
	_import_thread = null
	_importer = null
	_busy = false
	_update_controls()
	_import_button.disabled = false
	match result:
		"ready":
			_import_button.hide()
			_game = _resolve_game_root.call()
			_status_message(_import_text("游戏数据已就绪。可以在「文件」中移走原始包。", "Game data ready. You can move the original archive out of the app folder."))
		"missing":
			_status_message(_import_text("在「文件」中把 Franco.marker 放到「我的 iPhone」下的游戏目录，再点导入。", "In Files, copy Franco.marker to this app under On My iPhone, then tap Import."))
		"space":
			_status_message(_import_text("可用空间不足或无法写入。请腾出空间后重试。", "Not enough space or cannot write. Free up space and try again."))
		"conflict":
			_status_message(_import_text("已有 Franco 目录，已保留。请备份并移走旧目录后重试。", "Existing Franco folder preserved. Back it up and move it aside before retrying."))
		"bad":
			_status_message(_import_text("数据包未通过校验。请等文件复制完成，或换用完整的 Franco.marker。", "Package check failed. Finish copying or replace it with a complete Franco.marker."))
		_:
			_status_message(_import_text("导入中断，请重试。", "Import interrupted. Try again."))

func _exit_tree() -> void:
	stop_feedback()
	if _import_thread != null and _import_thread.is_started():
		_importer.cancel()
		_import_thread.wait_to_finish()
		_importer.discard()

const FEEDBACK_CONFIG := "user://controller_feedback.cfg"
var _controller_feedback: CheckBox
var _device_feedback: CheckBox
var _menu_axis := {}
var _menu_locked := {}
var _feedback_tick := -100
var _rumbling_pad := -1
var _active_pad := -1
var _motor_sequence := -1
var _feedback_focused := true
var _discard_next_sample := false

func note_pad_input(device: int) -> void:
	if _active_pad != device:
		stop_feedback()
		_active_pad = device

func poll_feedback(sample: Dictionary, allow_output: bool) -> void:
	if sample.is_empty():
		stop_feedback()
		return
	var seq := int(sample.seq)
	if not _feedback_focused or not allow_output or not _in_game or _cold_relaunch_required \
			or not _controller_feedback.button_pressed or _discard_next_sample:
		stop_feedback()
		_motor_sequence = seq
		_discard_next_sample = false
		return
	if seq == _motor_sequence:
		return
	_motor_sequence = seq
	var left := int(sample.left)
	var right := int(sample.right)
	if left == 0 and right == 0:
		stop_feedback()
		return
	var connected := Input.get_connected_joypads()
	var device := _active_pad
	if not connected.has(device):
		if connected.size() != 1:
			stop_feedback()
			return
		device = connected[0]
	if _rumbling_pad != device:
		stop_feedback()
	# Right is the weak motor. Bound each request if the guest omits its stop.
	Input.start_joy_vibration(device, float(right) / 65535.0, float(left) / 65535.0, 0.6)
	_rumbling_pad = device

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

func pulse_feedback(_device: int) -> void:
	if not _feedback_focused or not _in_game or _cold_relaunch_required:
		return
	var now := Time.get_ticks_msec()
	if now - _feedback_tick < 100:
		return
	_feedback_tick = now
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
		if device == _active_pad:
			_active_pad = -1
		if device == _rumbling_pad:
			_rumbling_pad = -1

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		_menu_locked.clear()
		_menu_axis.clear()
		_feedback_focused = false
		_discard_next_sample = true
		stop_feedback()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_feedback_focused = true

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
