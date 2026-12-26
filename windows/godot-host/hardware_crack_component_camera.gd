extends RefCounted

const StateFeed := preload("res://act13_state_feed.gd")
const LEGACY_MAGIC := 0x31424348
const LEGACY_PACKET_BYTES := 576
const MAGIC := 0x32424348
const PACKET_BYTES := 592

static func _composite(packet: PackedByteArray, offset: int) -> Projection:
	var rows: Array[Vector4] = []
	for row in range(4):
		var at := offset + row * 16
		rows.append(Vector4(packet.decode_float(at), packet.decode_float(at + 4),
			packet.decode_float(at + 8), packet.decode_float(at + 12)))
	return Projection(rows[0], rows[1], rows[2], rows[3])

static func match_board(feed: StateFeed, packet: PackedByteArray) -> Dictionary:
	var has_carrier_field := packet.size() == PACKET_BYTES and packet.decode_u32(0) == MAGIC
	var legacy := packet.size() == LEGACY_PACKET_BYTES and packet.decode_u32(0) == LEGACY_MAGIC
	if (not has_carrier_field and not legacy) or packet.decode_u32(4) != packet.size():
		return {}
	var revision := packet.decode_u64(8)
	var session := packet.decode_u64(16)
	var generation := packet.decode_u32(24)
	var epoch := packet.decode_u32(28)
	var status := packet.decode_u32(32)
	var component := packet.decode_u64(40)
	var flags := packet.decode_u32(48)
	var receiver_scan := StateFeed.decode_receiver_scan(packet, 52)
	var tool_icons := packet[524] if has_carrier_field else 0
	var focus := Vector2i(packet[525], packet[526]) if has_carrier_field else Vector2i.ZERO
	if (revision <= 0 or session <= 0 or generation <= 0 or epoch <= 0 or status == 0 or
			status > 31 or packet.decode_u32(36) != 0 or component <= 0
			or (packet.decode_u32(52) != 0 and (not has_carrier_field or not is_finite(receiver_scan)))
			or flags > (15 if has_carrier_field else 7)
			or (tool_icons != 0 and (tool_icons < 0x80 or tool_icons > 0x87))
			or focus.x > 2 or (focus.x == 0 and focus.y != 0)
			or (has_carrier_field and (packet.decode_u16(522) != 0 or packet[527] != 0))):
		return {}
	var event := feed.read_hardware_crack_update(generation, epoch)
	if (event.is_empty() or event.phase != StateFeed.FRAME or event.session != session or
			event.generation != generation or event.epoch != epoch):
		return {}
	var camera := _composite(packet, 528 if has_carrier_field else 512)
	for column in range(4):
		if not camera[column].is_finite():
			return {}
	var determinant := camera.determinant()
	if not is_finite(determinant) or determinant == 0.0:
		return {}
	var components := feed.component_draws_at(component)
	if components.size() < 16 or components.decode_u64(8) != component:
		return {}
	event["draw_swap"] = {
		"component_revision": component,
		"cabinet": Vector2(packet.decode_float(56), packet.decode_float(60)) if flags & 1 else Vector2.INF,
		"mirrors": packet.slice(64, 384).to_float32_array() if flags & 2 else PackedFloat32Array(),
		"flares": packet.slice(384, 512).to_float32_array() if flags & 4 else PackedFloat32Array(),
		"mirror_carriers": packet.slice(512, 522) if flags & 8 else PackedByteArray(),
		"receiver_scan_phase": receiver_scan,
		"tool_icons": tool_icons & 7 if tool_icons != 0 else -1,
		"board_focus": focus,
	}
	return {"state": event, "components": components, "composite_camera": camera, "revision": revision,
		"particle_status": status}
