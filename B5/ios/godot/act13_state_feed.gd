extends RefCounted

const HardwareCrackSceneState = preload("res://hardware_crack_scene_state.gd")

const WAITING := 0
const FRAME := 1
const HIDDEN := 2
const RETIRED := 3
const CLOSED := 4
const COMPLETION_REASON := 6
const PACKET_SIZE := 1296
const BOARD_PACKET_SIZE := 2592
const CAMERA_PACKET_SIZE := 2720
const BOARD_COLUMNS := 10
const BOARD_ROWS := 8
const CELL_SIZE := 16
const CELLS_OFFSET := PACKET_SIZE + 16
const TOOLS_OFFSET := 72
const RAYS_OFFSET := 144
const MAX_LEGS := 24
const LEG_SIZE := 24

var _native: Object

func attach() -> bool:
	if _native == null:
		if not ClassDB.class_exists("HleigAct13Feed"):
			return false
		_native = ClassDB.instantiate("HleigAct13Feed")
	return _native.attach() > 0

func detach() -> void:
	if _native != null:
		_native.detach()
		_native = null

func start_portable_title(backend: String, game: String, user: String, cache: String) -> String:
	if _native == null or not _native.has_method("portable_start_hosted_title"):
		return "The portable state interface is unavailable"
	return String(_native.portable_start_hosted_title(backend, game, user, cache))

func portable_title_phase() -> int:
	return int(_native.portable_hosted_title_phase())

func stop_portable_title() -> int:
	return (int(_native.portable_stop_hosted_title())
			if _native != null and _native.has_method("portable_stop_hosted_title") else -1)

func portable_campaign_draws_available() -> bool:
	return bool(_native.portable_campaign_draws_available())

func set_portable_campaign_pad(buttons: int, stick: Vector2i, rt: int, lt: int) -> bool:
	return bool(_native.portable_set_campaign_pad(buttons, stick.x, stick.y, rt, lt))

func portable_pad_vibration() -> Dictionary:
	if _native == null or not _native.has_method("portable_pad_vibration"):
		return {}
	return _native.portable_pad_vibration()

func portable_campaign_skip(course: String) -> bool:
	return bool(_native.portable_campaign_skip(course))

func portable_room_hud() -> Dictionary:
	return _native.portable_room_hud()

func _windows_title_library() -> String:
	var library := ProjectSettings.globalize_path("res://bin/ds_ignition.dll")
	if not library.is_absolute_path():
		# Exported packs can return a relative resource path. The title DLL is beside the executable.
		library = OS.get_executable_path().get_base_dir().path_join(library)
	return library

func start_windows_title(game: String, user: String, cache: String) -> bool:
	return (_native != null and _native.has_method("start_hosted_title")
		and _native.start_hosted_title(_windows_title_library(), game, user, cache, true))

func start_windows_campaign(game: String, user: String, cache: String, window: int) -> bool:
	return (_native != null and _native.has_method("start_hosted_campaign")
		and _native.start_hosted_campaign(_windows_title_library(), game, user, cache, window))

func windows_campaign_frontend() -> Array:
	if _native == null or not _native.has_method("hosted_campaign_frontend"):
		return []
	return _native.hosted_campaign_frontend()

func queue_windows_story_reload(ending: bool) -> bool:
	return _native != null and _native.has_method("queue_story_reload") and _native.queue_story_reload(ending)

func renew_campaign_feed() -> bool:
	return _native != null and _native.renew_campaign_feed()

func windows_campaign_skip(course: String, request: bool) -> bool:
	return (_native != null and _native.has_method("hosted_campaign_skip")
		and _native.hosted_campaign_skip(course, request))

func windows_campaign_movie() -> Dictionary:
	return _native.hosted_campaign_movie()

func windows_frontend_draws(after: int) -> PackedByteArray:
	return _native.hosted_frontend_draws(after)

func windows_frontend_atlas(id: int) -> Dictionary:
	return _native.hosted_frontend_atlas(id)

func windows_campaign_frame() -> Dictionary:
	return _native.hosted_campaign_frame()

func set_windows_campaign_pad(buttons: int, stick: Vector2i, trigger: int) -> bool:
	return _native.set_hosted_campaign_pad(buttons, stick.x, stick.y, trigger)

func start_windows_room(game: String, user: String, cache: String, ticket: Dictionary) -> bool:
	return (_native != null and _native.has_method("start_hosted_room")
		and _native.start_hosted_room(_windows_title_library(), game, user, cache, ticket))

func windows_room_hud() -> Dictionary:
	if _native == null or not _native.has_method("hosted_room_hud"):
		return {}
	return _native.hosted_room_hud()

func windows_title_phase() -> int:
	return int(_native.hosted_title_phase())

func set_windows_title_buttons(buttons: int) -> void:
	_native.set_hosted_title_buttons(buttons)

func set_windows_title_left_stick(stick: Vector2i) -> bool:
	return (_native != null and _native.has_method("set_hosted_title_left_stick")
		and _native.set_hosted_title_left_stick(stick.x, stick.y))

func stop_windows_title() -> int:
	return int(_native.stop_hosted_title())

func poll() -> Dictionary:
	if _native == null:
		return {}
	return decode(_native.poll())

func poll_hardware_crack() -> Dictionary:
	if _native == null or not _native.has_method("poll_hardware_crack"):
		return {}
	return HardwareCrackSceneState.decode(_native.poll_hardware_crack())

func read_hardware_crack_update(generation: int, update: int) -> Dictionary:
	if _native == null or not _native.has_method("read_hardware_crack_update"):
		return {}
	return HardwareCrackSceneState.decode(_native.read_hardware_crack_update(generation, update))

static func decode_receiver_scan(packet: PackedByteArray, offset: int) -> float:
	var bits := packet.decode_u32(offset)
	var phase := -packet.decode_float(offset)
	return phase if bits & 0x80000000 and phase >= 0.0 and phase <= 1.0 else NAN

func cabinet_scan_phases() -> Vector2:
	if _native != null and _native.has_method("cabinet_scan_phases"):
		return _native.cabinet_scan_phases()
	return Vector2.INF

func mirror_scan_phases() -> PackedFloat32Array:
	if _native != null and _native.has_method("mirror_scan_phases"):
		return _native.mirror_scan_phases()
	return PackedFloat32Array()

func beam_flares() -> PackedFloat32Array:
	if _native != null and _native.has_method("beam_flares"):
		return _native.beam_flares()
	return PackedFloat32Array()

func component_draws(after: int) -> PackedByteArray:
	if _native != null and _native.has_method("component_draws"):
		return _native.component_draws(after)
	return PackedByteArray()

func component_draws_at(revision: int) -> PackedByteArray:
	if _native != null and _native.has_method("component_draws_at"):
		return _native.component_draws_at(revision)
	return PackedByteArray()

func component_bundle_at(revision: int) -> Array[PackedByteArray]:
	if _native == null or not _native.has_method("component_bundle_at"):
		return []
	var packet: PackedByteArray = _native.component_bundle_at(revision)
	return split_component_bundle(packet, revision)

static func split_component_bundle(packet: PackedByteArray, revision: int) -> Array[PackedByteArray]:
	const header := 16
	if revision <= 0 or packet.size() < 3 * header or packet.decode_u64(8) != revision:
		return []
	var core_size := packet.decode_u32(0)
	var detail_size := packet.decode_u32(4)
	if core_size < header or detail_size < header or packet.size() != header + core_size + detail_size:
		return []
	var detail_at := header + core_size
	var detail_version := packet.decode_u32(detail_at)
	var detail_stride := 348 if detail_version == 1 else 408
	var core_count := packet.decode_u32(header + 4)
	var detail_count := packet.decode_u32(detail_at + 4)
	if (packet.decode_u32(header) != 1 or detail_version not in [1, 2]
			or packet.decode_u64(header + 8) != revision or packet.decode_u64(detail_at + 8) != revision
			or core_count == 0 or core_count > 256 or core_size != header + core_count * 412
			or detail_count > 128 or detail_size != header + detail_count * detail_stride):
		return []
	return [packet.slice(header, detail_at), packet.slice(detail_at)]

func mp1_hmd(after: int) -> PackedByteArray:
	if _native != null and _native.has_method("mp1_hmd"):
		return _native.mp1_hmd(after)
	return PackedByteArray()

func mp1_fixed_reflector_pose(after: int) -> PackedByteArray:
	if _native != null and _native.has_method("mp1_fixed_reflector_pose"):
		return _native.mp1_fixed_reflector_pose(after)
	return PackedByteArray()

func mp1_room_state() -> Dictionary:
	if _native != null and _native.has_method("mp1_room_state"):
		return _native.mp1_room_state()
	return {}


func board_component_camera(after: int) -> PackedByteArray:
	if _native != null and _native.has_method("board_component_camera"):
		return _native.board_component_camera(after)
	return PackedByteArray()

func board_cover_supported() -> bool:
	return (_native != null and _native.has_method("board_cover_supported") and _native.board_cover_supported())

func board_cover_at(revision: int, component: int, event: Dictionary, fallback := false) -> PackedByteArray:
	if _native == null or not _native.has_method("board_cover_at"):
		return PackedByteArray()
	var packet: PackedByteArray = _native.board_cover_at(revision, fallback)
	if (packet.size() != 144 or packet.decode_u32(0) != 0x31504341 or packet.decode_u32(4) != packet.size()
			or packet.decode_u64(8) != revision or packet.decode_u64(16) != event.session
			or packet.decode_u32(24) != event.generation or packet.decode_u32(28) != event.epoch
			or packet.decode_u64(32) != component or packet.decode_u32(140) != 0):
		return PackedByteArray()
	return packet.slice(40, 140)

func board_cover_graphics_after(after: int) -> Dictionary:
	if _native == null or not _native.has_method("board_cover_graphics_after"):
		return {}
	var packet: PackedByteArray = _native.board_cover_graphics_after(after)
	var shade_version := packet.size() == 224 and packet.decode_u32(0) == 0x34504341
	var paired_components := packet.size() == 200 and packet.decode_u32(0) == 0x33504341
	var legacy := packet.size() == 192 and packet.decode_u32(0) == 0x32504341
	if not (shade_version or paired_components or legacy) or packet.decode_u32(4) != packet.size():
		return {}
	var revision := packet.decode_u64(8)
	var present := packet.decode_u32(16)
	var components := packet.decode_u64(192) if shade_version or paired_components else 0
	var shade := {}
	if shade_version:
		var has_shade := packet.decode_u32(220)
		if has_shade > 1 or (present == 0 and has_shade == 1):
			return {}
		if has_shade == 1:
			var rectangle := Vector4(packet.decode_float(200), packet.decode_float(204),
				packet.decode_float(208), packet.decode_float(212))
			if not rectangle.is_finite() or rectangle.z <= rectangle.x or rectangle.w <= rectangle.y:
				return {}
			shade = {"rectangle": rectangle, "alpha": packet.slice(216, 220)}
	if (revision <= after or present > 1 or packet.decode_u32(20) != 0 or packet.decode_u32(188) != 0
			or components < 0 or (present == 0 and components != 0)):
		return {}
	if present == 0:
		return {"revision": revision, "present": false}
	var camera := _camera_matrix(packet, 124)
	if not (camera.x.is_finite() and camera.y.is_finite() and camera.z.is_finite() and camera.w.is_finite()):
		return {}
	return {"revision": revision, "present": true, "pose": packet.slice(24, 124), "camera": camera,
		"component_revision": components, "backdrop_shade": shade}

func board_intro_draws_at(revision: int) -> PackedByteArray:
	if _native != null and _native.has_method("board_intro_draws_at"):
		return _native.board_intro_draws_at(revision)
	return PackedByteArray()

func board_ordered_effects(revision: int) -> PackedByteArray:
	if _native == null:
		return PackedByteArray()
	if _native.has_method("board_mixed_at"):
		var packet: PackedByteArray = _native.board_mixed_at(revision)
		if not packet.is_empty():
			return packet
	if _native.has_method("board_opaque_at"):
		return _native.board_opaque_at(revision)
	return PackedByteArray()

func particle_draws(after: int) -> PackedByteArray:
	if _native != null:
		if _native.has_method("particle_exchange"):
			return _native.particle_exchange(after)
		if _native.has_method("particle_draws"):
			return _native.particle_draws(after)
	return PackedByteArray()

func match_camera(generation: int, first_update: int, last_update: int,
		camera: PackedByteArray) -> Dictionary:
	if _native != null and _native.has_method("match_camera"):
		return decode(_native.match_camera(generation, first_update, last_update, camera))
	return {}

func read_update(generation: int, update: int) -> Dictionary:
	if _native != null and _native.has_method("read_update"):
		return decode(_native.read_update(generation, update))
	return {}

func board_preparation_requested() -> bool:
	return (_native != null and _native.has_method("board_preparation_requested")
		and _native.board_preparation_requested())

static func decode(packet: PackedByteArray) -> Dictionary:
	var has_camera := packet.size() == CAMERA_PACKET_SIZE and packet.decode_u32(0) == 3
	var has_board := has_camera or (packet.size() == BOARD_PACKET_SIZE and packet.decode_u32(0) == 2)
	if not has_board and (packet.size() != PACKET_SIZE or packet.decode_u32(0) != 1):
		return {}
	if packet.decode_u32(4) != packet.size():
		return {}
	var event := {
		"revision": packet.decode_u64(8),
		"session": packet.decode_u64(16),
		"phase": packet.decode_u32(24),
		"reason": packet.decode_u32(28),
		"generation": packet.decode_u32(32),
		"epoch": packet.decode_u32(36),
		"owner": "%08X" % packet.decode_u32(40),
		"scene": "%08X" % packet.decode_u32(44),
	}
	if event.phase != FRAME:
		return event
	var beams: Array = []
	for beam in range(2):
		var count := packet.decode_u32(64 + beam * 4)
		if count < 1 or count > MAX_LEGS:
			return {}
		var legs: Array = []
		for leg in range(count):
			var offset := RAYS_OFFSET + (beam * MAX_LEGS + leg) * LEG_SIZE
			var points: Array[float] = []
			for component in range(6):
				points.append(packet.decode_float(offset + component * 4))
			legs.append(points)
		beams.append(legs)
	event["world"] = beams
	event["scene_timer"] = packet.decode_float(48)
	event["latch_timer"] = packet.decode_float(52)
	event["cursor"] = Vector2i(packet.decode_s32(56), packet.decode_s32(60))
	var tools: Array[Vector3i] = []
	for tool in range(6):
		var offset := TOOLS_OFFSET + tool * 12
		tools.append(Vector3i(packet.decode_s32(offset), packet.decode_s32(offset + 4),
			packet.decode_u32(offset + 8)))
	event["tools"] = tools
	if has_board:
		if packet.decode_u32(PACKET_SIZE) != BOARD_COLUMNS or packet.decode_u32(PACKET_SIZE + 4) != BOARD_ROWS:
			return {}
		event["player"] = packet.decode_u32(PACKET_SIZE + 8)
		event["latch"] = packet.decode_u32(PACKET_SIZE + 12)
		event["board_cells"] = packet.slice(CELLS_OFFSET, BOARD_PACKET_SIZE)
	if has_camera:
		event["camera"] = packet.slice(BOARD_PACKET_SIZE)
	return event

static func camera_clip(camera: PackedByteArray) -> Projection:
	# The packet keeps the original row-vector arrays. Treating each row as a
	# Godot column transposes the two matrices and reverses the product order.
	return _camera_matrix(camera, 64) * _camera_matrix(camera, 0)

static func composite_camera_clip(packet: PackedByteArray, start: int) -> Projection:
	return _camera_matrix(packet, start)


static func _camera_matrix(packet: PackedByteArray, start: int) -> Projection:
	var columns: Array[Vector4] = []
	for index in range(4):
		var offset := start + index * 16
		columns.append(Vector4(packet.decode_float(offset), packet.decode_float(offset + 4),
			packet.decode_float(offset + 8), packet.decode_float(offset + 12)))
	return Projection(columns[0], columns[1], columns[2], columns[3])

static func board_cell(cells: PackedByteArray, index: int) -> Dictionary:
	var offset := index * CELL_SIZE
	return {
		"type": cells[offset],
		"owner": cells.decode_s8(offset + 1),
		"active": cells[offset + 2] != 0,
		"animating": cells[offset + 3] != 0,
		"angle": cells.decode_float(offset + 4),
		"target_angle": cells.decode_float(offset + 8),
		"flags": cells.decode_u32(offset + 12),
	}
