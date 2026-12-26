extends RefCounted

const Feed := preload("res://act13_state_feed.gd")
const HMD2 := 0x32444D48
const HMD1 := 0x31444D48
const HEADER := 80
const COMPONENT_BYTES := 412
const OPTICAL_HEADER := 368
const MAX_BYTES := 256 * 1024

static func decode(packed: PackedByteArray) -> Dictionary:
	if (packed.size() < HEADER + 36 or packed.size() > MAX_BYTES or
			packed.decode_u32(0) != HMD2 or packed.decode_u32(4) != packed.size() or
			packed.decode_u32(8) != HEADER or packed.decode_u32(HEADER) != HMD1):
		return {}
	var swap := packed.decode_u32(12)
	var size := packed.decode_u32(HEADER + 8)
	var upper := packed.decode_u32(HEADER + 12)
	var lower := packed.decode_u32(HEADER + 16)
	var at := HEADER + 20
	if (swap == 0 or packed.decode_u32(HEADER + 4) != swap or
			size < 16 or at + size > packed.size() or upper > 64 or lower > 64):
		return {}
	var camera := Feed.composite_camera_clip(packed, 16)
	for column in range(4):
		if not camera[column].is_finite():
			return {}
	var determinant := camera.determinant()
	if not is_finite(determinant) or determinant == 0.0:
		return {}
	var count := packed.decode_u32(at + 4)
	if (packed.decode_u32(at) != 1 or packed.decode_u64(at + 8) <= 0 or
			count < 1 or count > 256 or size != 16 + count * COMPONENT_BYTES):
		return {}
	var components := packed.slice(at, at + size)
	at += size
	var strips: Array = [[], []]
	var draws := [upper, lower]
	for strip in range(2):
		for _draw in range(draws[strip]):
			if at + OPTICAL_HEADER > packed.size():
				return {}
			var vertices := packed.decode_u32(at + 12)
			var indices := packed.decode_u32(at + 16)
			var vertex_at := at + OPTICAL_HEADER
			var draw_end := vertex_at + vertices + indices
			if not vertices or draw_end > packed.size():
				return {}
			if _is_optical_volume(packed, at):
				var optical := _read_volume(packed, at, vertex_at)
				if optical.is_empty():
					return {}
				strips[strip].append(optical)
			at = draw_end
	if at != packed.size() or strips[0] != strips[1] or strips[0].size() > 48:
		return {}
	return {"swap": swap, "components": components, "camera": camera, "paths": strips[0]}


static func _is_optical_volume(packet: PackedByteArray, at: int) -> bool:
	return (packet.decode_u32(at + 32) == 0x8951ADF8 and
		packet.decode_u32(at + 36) == 0x41C29B72 and
		packet.decode_u32(at + 40) == 0x65E6AE0B and
		packet.decode_u32(at + 44) == 0xD338CADF)


static func _read_volume(packet: PackedByteArray, at: int, vertex_at: int) -> Dictionary:
	if (packet.decode_u32(at) != 4 or packet.decode_u32(at + 4) != 36 or
			packet.decode_u32(at + 8) != 36 or packet.decode_u32(at + 12) != 1296 or
			packet.decode_u32(at + 16) != 0 or packet.decode_u32(at + 20) != 2 or
			packet.decode_u32(at + 28) != 0):
		return {}
	var world: Array = []
	for offset in [304, 308, 312, 320, 324, 328]:
		var axis := packet.decode_float(at + offset)
		if not is_finite(axis) or absf(axis) >= 1000.0:
			return {}
		world.append(axis)
	if world.slice(0, 3) == world.slice(3, 6):
		return {}
	var votes := {}
	for vertex in range(36):
		var offset := vertex_at + vertex * 36 + 13
		var rgb := (int(packet[offset]) << 16) | (int(packet[offset + 1]) << 8) | int(packet[offset + 2])
		votes[rgb] = int(votes.get(rgb, 0)) + 1
	var selected := 0
	var selected_votes := -1
	for rgb: int in votes:
		if votes[rgb] > selected_votes:
			selected = rgb
			selected_votes = votes[rgb]
	return {"world": world, "rgb": [selected >> 16, (selected >> 8) & 255, selected & 255]}
