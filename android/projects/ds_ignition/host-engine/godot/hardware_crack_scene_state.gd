extends RefCounted

const LEGACY_SCHEMA := 1
const VARIABLE_SCHEMA := 2
const SCHEMA := 3
const LEGACY_PACKET_SIZE := 11880
const PATH_OFFSET := 96
const TOOLS_OFFSET := 288
const CAMERA_OFFSET := 360
const CELLS_OFFSET := 488
const EMITTERS_OFFSET := 2408
const CELL_SIZE := 16
const EMITTER_SIZE := 592
const EMITTER_KIND_MASK := 0xff
const EMITTER_MATERIAL_SHIFT := 8
const MAX_MATERIAL_TAG := 3
const PROJECTOR_RAY_KIND := 8
const LEGACY_MAX_EMITTERS := 16
const MAX_EMITTERS := 48
const MAX_LEGS := 24
const LEG_SIZE := 24

static func decode(packet: PackedByteArray) -> Dictionary:
	if packet.size() < EMITTERS_OFFSET or packet.decode_u32(4) != packet.size():
		return {}
	var schema := packet.decode_u32(0)
	var count := packet.decode_u32(88)
	if schema == LEGACY_SCHEMA:
		if packet.size() != LEGACY_PACKET_SIZE or count > LEGACY_MAX_EMITTERS:
			return {}
	elif (schema not in [VARIABLE_SCHEMA, SCHEMA] or count > MAX_EMITTERS
			or packet.size() != EMITTERS_OFFSET + count * EMITTER_SIZE):
		return {}
	var path_end := packet.find(0, PATH_OFFSET)
	if path_end < PATH_OFFSET or path_end >= TOOLS_OFFSET:
		return {}
	var phase := packet.decode_u32(24)
	var event := {
		"revision": packet.decode_u64(8), "session": packet.decode_u64(16),
		"phase": phase, "reason": packet.decode_u32(28), "generation": packet.decode_u32(32),
		"epoch": packet.decode_u32(36), "owner": "%08X" % packet.decode_u32(40),
		"scene": "%08X" % packet.decode_u32(44), "path_hash": packet.decode_u64(48),
		"path": packet.slice(PATH_OFFSET, path_end).get_string_from_ascii().replace("\\", "/"),
	}
	if phase != 1:
		return event
	var grid := Vector2i(packet.decode_u32(56), packet.decode_u32(60))
	if grid not in [Vector2i(10, 8), Vector2i(12, 10)] or count == 0:
		return {}
	var emitters: Array[Dictionary] = []
	for index in count:
		var offset := EMITTERS_OFFSET + index * EMITTER_SIZE
		var cell := Vector2i(packet.decode_u32(offset), packet.decode_u32(offset + 4))
		var kind_word := packet.decode_u32(offset + 8)
		var kind := kind_word & EMITTER_KIND_MASK
		var material_tag := kind_word >> EMITTER_MATERIAL_SHIFT
		var leg_count := packet.decode_u32(offset + 12)
		if (not Rect2i(Vector2i.ZERO, grid).has_point(cell) or kind > 15 or leg_count > MAX_LEGS
				or material_tag > MAX_MATERIAL_TAG
				or (material_tag > 0 and (schema != SCHEMA or kind != PROJECTOR_RAY_KIND))):
			return {}
		var legs: Array[PackedVector3Array] = []
		for leg in leg_count:
			var start := offset + 16 + leg * LEG_SIZE
			legs.append(PackedVector3Array([_point(packet, start), _point(packet, start + 12)]))
		emitters.append({"cell": cell, "kind": kind, "projector_material_slot": material_tag - 1, "legs": legs})
	var tools: Array[Vector3i] = []
	for index in 6:
		var offset := TOOLS_OFFSET + index * 12
		tools.append(Vector3i(packet.decode_s32(offset), packet.decode_s32(offset + 4), packet.decode_u32(offset + 8)))
	event["grid"] = grid
	event["player"] = packet.decode_u32(64)
	event["latch"] = packet.decode_u32(68)
	event["cursor"] = Vector2i(packet.decode_s32(72), packet.decode_s32(76))
	event["scene_timer"] = packet.decode_float(80)
	event["latch_timer"] = packet.decode_float(84)
	event["tools"] = tools
	event["emitters"] = emitters
	event["camera"] = packet.slice(CAMERA_OFFSET, CELLS_OFFSET)
	event["board_cells"] = packet.slice(CELLS_OFFSET, CELLS_OFFSET + grid.x * grid.y * CELL_SIZE)
	return event

static func _point(packet: PackedByteArray, offset: int) -> Vector3:
	return Vector3(packet.decode_float(offset), packet.decode_float(offset + 4), packet.decode_float(offset + 8))
