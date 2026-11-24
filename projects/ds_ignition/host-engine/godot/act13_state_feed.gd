extends RefCounted

const WAITING := 0
const FRAME := 1
const HIDDEN := 2
const RETIRED := 3
const CLOSED := 4
const PACKET_SIZE := 1296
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

func poll() -> Dictionary:
	if _native == null:
		return {}
	return decode(_native.poll())

static func decode(packet: PackedByteArray) -> Dictionary:
	if packet.size() != PACKET_SIZE or packet.decode_u32(0) != 1 or packet.decode_u32(4) != PACKET_SIZE:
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
	return event
