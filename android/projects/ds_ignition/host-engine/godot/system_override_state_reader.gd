extends RefCounted

const HEADER_SIZE := 48
const BOARD_HEADER_SIZE := 40
const PLAYER_SIZE := 28
const ACTOR_HEADER_SIZE := 8
const ACTOR_SIZE := 20
const MAX_TILES := 8192
const MAX_ACTORS := 1024
const PLAYING := 1
const RESULT := 2
const RETIRED := 3
const DEFAULT_LEVEL := "PacketAttack/Hack_1_2.tur"

static func read_layout(root: String, relative_path := DEFAULT_LEVEL, resolved_layout := "") -> Dictionary:
	var canonical := relative_path.to_lower()
	if not canonical.begins_with("packetattack/hack_") or not canonical.ends_with(".tur"):
		return {}
	var leaf := canonical.trim_prefix("packetattack/hack_").trim_suffix(".tur")
	if leaf.is_empty():
		return {}
	for character in leaf:
		if not (character in "abcdefghijklmnopqrstuvwxyz0123456789_"):
			return {}
	var path := root.path_join(relative_path) if resolved_layout.is_empty() else resolved_layout
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		var directory := root.path_join("PacketAttack")
		for name in DirAccess.get_files_at(directory):
			if name.to_lower() == canonical.get_file():
				file = FileAccess.open(directory.path_join(name), FileAccess.READ)
				break
	if file == null or file.get_length() < 20:
		return {}
	var prefix := file.get_buffer(19)
	if prefix.slice(0, 4).get_string_from_ascii() != "TurD" or prefix.decode_u32(4) != file.get_length() - 12:
		return {}
	var rows := prefix.decode_u32(11)
	var even_width := prefix.decode_u32(15)
	if rows < 1 or rows > 255 or even_width < 2 or even_width > 255:
		return {}
	var tile_count := rows * even_width - (rows >> 1)
	if tile_count > MAX_TILES:
		return {}
	return {"path": canonical, "rows": rows, "even_width": even_width, "tile_count": tile_count}

static func decode(packet: PackedByteArray, layout: Dictionary) -> Dictionary:
	if packet.size() < HEADER_SIZE or packet.decode_u32(16) != 1 or packet.decode_u32(20) != packet.size():
		return {}
	var generation := packet.decode_u32(24)
	var step := packet.decode_u32(28)
	var phase := packet.decode_u32(32)
	var rows := packet.decode_u32(36)
	var width := packet.decode_u32(40)
	var count := packet.decode_u32(44)
	if not generation or not step or rows != layout.rows or width != layout.even_width or count != layout.tile_count:
		return {}
	var event := {"revision": packet.decode_u64(0), "session": packet.decode_u64(8),
		"generation": generation, "step": step, "phase": phase}
	if not event.revision or not event.session:
		return {}
	if phase == RETIRED:
		return event if packet.size() == HEADER_SIZE else {}
	var planes_start := HEADER_SIZE + BOARD_HEADER_SIZE
	var player_start := planes_start + count * 3
	var actor_start := player_start + PLAYER_SIZE
	if (phase != PLAYING and phase != RESULT) or packet.size() < actor_start or \
			packet.slice(HEADER_SIZE, HEADER_SIZE + 4).get_string_from_ascii() != "OVR1" or \
			packet[HEADER_SIZE + 4] != 0 or packet[HEADER_SIZE + 5] != 0:
		return {}
	if (packet[HEADER_SIZE + 6] * 256 + packet[HEADER_SIZE + 7]) != count:
		return {}
	var stream := StreamPeerBuffer.new()
	stream.big_endian = true
	stream.data_array = packet
	stream.seek(HEADER_SIZE + 8)
	event.time_limit = stream.get_float()
	event.elapsed_time = stream.get_float()
	event.outcome = stream.get_u32()
	if not is_finite(event.time_limit) or not is_finite(event.elapsed_time):
		return {}
	event.occupancy_a = packet.slice(planes_start, planes_start + count)
	event.occupancy_b = packet.slice(planes_start + count, planes_start + 2 * count)
	event.flags = packet.slice(planes_start + 2 * count, player_start)
	stream.seek(player_start)
	event.player_fields = []
	for index in range(PLAYER_SIZE / 4):
		event.player_fields.append(stream.get_u32())
	event.actors = []
	event.actors_available = false
	if packet.size() == actor_start:
		return event
	if packet.size() < actor_start + ACTOR_HEADER_SIZE or \
			packet.slice(actor_start, actor_start + 4).get_string_from_ascii() != "ACT2":
		return {}
	stream.seek(actor_start + 4)
	var actor_count := stream.get_u16()
	var unplaced := stream.get_u16()
	if actor_count > MAX_ACTORS or unplaced > actor_count or \
			packet.size() != actor_start + ACTOR_HEADER_SIZE + actor_count * ACTOR_SIZE:
		return {}
	var unplaced_count := 0
	for index in range(actor_count):
		var group := stream.get_u8()
		var off_grid := stream.get_u8()
		var row := stream.get_u8()
		var column := stream.get_u8()
		var actor_id := stream.get_u32()
		var pose := Vector2(stream.get_float(), stream.get_float())
		var heading := stream.get_float()
		if group >= 8 or not actor_id or not pose.is_finite() or not is_finite(heading) or off_grid > 1:
			return {}
		if off_grid != 0:
			if row != 255 or column != 255:
				return {}
			unplaced_count += 1
		elif row >= rows or column >= width - (row & 1):
			return {}
		var tile := Vector2i(column, row) if off_grid == 0 else Vector2i(-1, -1)
		event.actors.append({"group": group, "tile": tile, "id": actor_id, "pose": pose, "heading": heading})
	if unplaced_count != unplaced:
		return {}
	event.actors_available = true
	return event
