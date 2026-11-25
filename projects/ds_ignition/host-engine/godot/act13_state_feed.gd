extends RefCounted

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

func start_windows_title(game: String, user: String, cache: String) -> bool:
	return (_native != null and _native.has_method("start_hosted_title")
		and _native.start_hosted_title(ProjectSettings.globalize_path("res://bin/ds_ignition.dll"),
			game, user, cache, true))

func windows_title_phase() -> int:
	return int(_native.hosted_title_phase())

func set_windows_title_buttons(buttons: int) -> void:
	_native.set_hosted_title_buttons(buttons)

func stop_windows_title() -> void:
	_native.stop_hosted_title()

func poll() -> Dictionary:
	if _native == null:
		return {}
	return decode(_native.poll())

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
