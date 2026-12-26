extends RefCounted

const Feed = preload("res://act13_state_feed.gd")
const RayLayer = preload("res://act13_world_rays.gd")

func verify(root: Window, path: String, present: bool) -> Dictionary:
	if not ClassDB.class_exists("HleigAct13Feed"):
		if GDExtensionManager.load_extension("res://hleig_act13.gdextension") != GDExtensionManager.LOAD_STATUS_OK:
			printerr("Cannot load the staged GDExtension")
			return {}
	var writer: Object = ClassDB.instantiate("HleigAct13Feed")
	if writer == null or not writer.has_method("publish_calibration_frame"):
		printerr("Build and stage the test-support extension for this verifier")
		return {}
	var fixture = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not fixture is Dictionary or fixture.source != "paired_binary32" or fixture.frames.is_empty():
		printerr("Expected a complete paired binary32 capture")
		return {}
	var feed := Feed.new()
	if not feed.attach() or writer.attach() != 0:
		printerr("The active stream accepted a second attachment")
		return {}
	var waiting := feed.poll()
	if waiting.get("phase") != Feed.WAITING or not feed.poll().is_empty():
		printerr("Initial stream lifecycle is incorrect")
		return {}
	var session: int = waiting.session
	var source: Object = feed._native
	var layer := RayLayer.new()
	if not layer.configure_projection(fixture):
		layer.free()
		return {}
	root.add_child(layer)
	var label: Label
	if present:
		label = Label.new()
		label.position = Vector2(24, 24)
		label.add_theme_font_size_override("font_size", 24)
		root.add_child(label)
		print("HLEIG_ACT13_PRESENT_START")
	var error := 0.0
	var legs := 0
	var draws_at_start := Engine.get_frames_drawn()
	var presented_updates := 0
	for frame: Dictionary in fixture.frames:
		var encoded := packet(frame, session)
		if not source.publish_calibration_frame(encoded):
			printerr("Native publisher rejected original update ", frame.epoch)
			return {}
		var received: PackedByteArray = source.poll()
		var actual := Feed.decode(received)
		# The JSON reader can round a decimal between binary64 values. Compare the
		# packed binary32 payload after accounting for the publisher's revision.
		encoded.encode_u64(8, actual.get("revision", 0))
		if (actual.get("phase") != Feed.FRAME or actual.session != session
				or actual.epoch != int(frame.epoch) or actual.generation != int(frame.generation)
				or actual.owner != frame.owner or actual.scene != frame.scene or received != encoded
				or actual.scene_timer != 42.125 or actual.latch_timer != 0.75
				or actual.cursor != Vector2i(5, 4) or actual.tools[5] != Vector3i(5, 8, 1)
				or not layer.update_from_native(actual) or not feed.poll().is_empty()):
			printerr("Readback differs or repeated at original update ", frame.epoch)
			return {}
		for beam in range(2):
			for index in range(frame.projected[beam].size()):
				var expected: Array = frame.projected[beam][index]
				var points: PackedVector2Array = layer.projected[beam]
				error = maxf(error, points[index * 2].distance_to(Vector2(expected[0], expected[1])))
				error = maxf(error, points[index * 2 + 1].distance_to(Vector2(expected[2], expected[3])))
				legs += 1
		if present:
			label.text = "Act 13 native feed calibration · Logic step %d" % actual.epoch
			await RenderingServer.frame_post_draw
			presented_updates += 1
	if present:
		# The engine advances its frame counter after the post-draw signal.
		await root.get_tree().process_frame
	if error > 0.001 or not verify_lifecycle(feed, layer, fixture.frames.back(), session):
		return {}
	return {"engine": Engine.get_version_info().string, "native_bridge": true,
		"source": fixture.source, "original_paired_updates": fixture.frames.size(), "legs": legs,
		"maximum_endpoint_error_px": error, "frame_fields_roundtrip": true,
		"duplicate_and_incomplete_rejected": true, "hide_and_restore": true,
		"retirement_and_reopen_verified": true,
		"board_pose_and_completion_roundtrip": true,
		"presented_updates": presented_updates,
		"drawn_frames": Engine.get_frames_drawn() - draws_at_start if present else 0,
		"display_server": DisplayServer.get_name(),
		"render_driver": RenderingServer.get_current_rendering_driver_name(),
		"gpu": RenderingServer.get_video_adapter_name()}

func verify_lifecycle(feed, layer, last: Dictionary, session: int) -> bool:
	var source: Object = feed._native
	var incomplete := packet(last, session)
	incomplete.encode_u32(36, int(last.epoch) + 1)
	incomplete.encode_u32(68, 0)
	if (source.publish_calibration_frame(packet(last, session))
			or source.publish_calibration_frame(incomplete) or not feed.poll().is_empty()):
		printerr("A duplicate or incomplete native packet was accepted")
		return false
	source.invalidate_calibration_frame(8, false)
	var hidden: Dictionary = feed.poll()
	if hidden.get("phase") != Feed.HIDDEN or not layer.update_from_native(hidden) or not layer.projected[0].is_empty():
		printerr("Focus loss did not clear the rays")
		return false
	var next := last.duplicate()
	next.epoch = int(last.epoch) + 1
	if not source.publish_calibration_frame(packet(next, session)) or not layer.update_from_native(feed.poll()):
		printerr("A newer update could not resume the stream")
		return false
	source.invalidate_calibration_frame(6, true)
	var retired: Dictionary = feed.poll()
	next.epoch += 1
	if (retired.get("phase") != Feed.RETIRED or not layer.update_from_native(retired)
			or not layer.projected[1].is_empty() or source.publish_calibration_frame(packet(next, session))):
		printerr("A retired generation remained drawable")
		return false
	next.generation = int(last.generation) + 1
	next.epoch = 1
	if not source.publish_calibration_frame(packet(next, session)) or not layer.update_from_native(feed.poll()):
		printerr("A new generation could not take ownership")
		return false
	feed.detach()
	if not feed.attach():
		return false
	var waiting: Dictionary = feed.poll()
	if waiting.get("phase") != Feed.WAITING or waiting.session == session or not layer.update_from_native(waiting):
		printerr("The second session reused a retired stream")
		return false
	if not feed._native.publish_calibration_frame(packet(last, waiting.session)):
		return false
	return layer.update_from_native(feed.poll()) and verify_board_packet(feed, last, waiting.session)

func verify_board_packet(feed, last: Dictionary, session: int) -> bool:
	var next := last.duplicate()
	next.epoch = int(last.epoch) + 1
	var payload := packet(next, session)
	payload.resize(Feed.BOARD_PACKET_SIZE)
	payload.encode_u32(0, 2)
	payload.encode_u32(4, Feed.BOARD_PACKET_SIZE)
	payload.encode_u32(Feed.PACKET_SIZE, Feed.BOARD_COLUMNS - 1)
	payload.encode_u32(Feed.PACKET_SIZE + 4, Feed.BOARD_ROWS)
	var native: Object = feed._native
	if native.publish_calibration_frame(payload) or not feed.poll().is_empty():
		printerr("An invalid board geometry was accepted")
		return false
	payload.encode_u32(Feed.PACKET_SIZE, Feed.BOARD_COLUMNS)
	payload.encode_u32(Feed.PACKET_SIZE + 8, 1)
	payload.encode_u32(Feed.PACKET_SIZE + 12, 9)
	# Cell (7,4) contains a mirror in flight. The adjacent cell holds a receiver.
	var offset := Feed.CELLS_OFFSET + 47 * Feed.CELL_SIZE
	payload[offset] = 2
	payload[offset + 3] = 1
	payload.encode_float(offset + 4, 1.5)
	payload.encode_float(offset + 8, 2.375)
	payload.encode_u32(offset + 12, 0xA49B1234)
	payload[offset + Feed.CELL_SIZE] = 4
	payload[offset + Feed.CELL_SIZE + 1] = 255
	payload[offset + Feed.CELL_SIZE + 2] = 1
	if not native.publish_calibration_frame(payload):
		printerr("A valid board packet was rejected")
		return false
	var actual: Dictionary = feed.poll()
	if actual.get("epoch") != next.epoch or not actual.has("board_cells") \
			or actual.player != 1 or actual.latch != 9:
		return false
	var mirror := Feed.board_cell(actual.board_cells, 47)
	var receiver := Feed.board_cell(actual.board_cells, 48)
	if mirror.type != 2 or mirror.angle != 1.5 or mirror.target_angle != 2.375 or not mirror.animating \
			or mirror.flags != 0xA49B1234 or receiver.type != 4 or receiver.owner != -1 or not receiver.active:
		printerr("Decoded cell coordinates, pose or active state differ")
		return false
	native.invalidate_calibration_frame(8, false)
	var hidden: Dictionary = feed.poll()
	var resumed_epoch: int = int(next.epoch) + 1
	payload.encode_u32(36, resumed_epoch)
	if hidden.get("phase") != Feed.HIDDEN or hidden.has("board_cells") \
			or not native.publish_calibration_frame(payload) or not feed.poll().has("board_cells"):
		printerr("A hidden board was retained or could not resume")
		return false
	native.invalidate_calibration_frame(Feed.COMPLETION_REASON, true)
	var result: Dictionary = feed.poll()
	return result.get("phase") == Feed.RETIRED and result.get("reason") == Feed.COMPLETION_REASON \
		and result.get("epoch") == resumed_epoch and not result.has("board_cells") \
		and not native.publish_calibration_frame(payload)

func packet(frame: Dictionary, session: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(Feed.PACKET_SIZE)
	bytes.encode_u32(0, 1)
	bytes.encode_u32(4, Feed.PACKET_SIZE)
	bytes.encode_u64(16, session)
	bytes.encode_u32(24, Feed.FRAME)
	bytes.encode_u32(32, int(frame.generation))
	bytes.encode_u32(36, int(frame.epoch))
	bytes.encode_u32(40, String(frame.owner).hex_to_int())
	bytes.encode_u32(44, String(frame.scene).hex_to_int())
	# Distinct sentinels exercise ABI offsets. The ray log contains world coordinates only.
	bytes.encode_float(48, 42.125)
	bytes.encode_float(52, 0.75)
	bytes.encode_s32(56, 5)
	bytes.encode_s32(60, 4)
	for tool in range(6):
		var record := Feed.TOOLS_OFFSET + tool * 12
		bytes.encode_s32(record, tool)
		bytes.encode_s32(record + 4, 8)
		bytes.encode_u32(record + 8, tool % 2)
	for beam in range(2):
		var ray: Array = frame.world[beam]
		bytes.encode_u32(64 + beam * 4, ray.size())
		for leg in range(ray.size()):
			var offset := Feed.RAYS_OFFSET + (beam * Feed.MAX_LEGS + leg) * Feed.LEG_SIZE
			for component in range(6):
				bytes.encode_float(offset + component * 4, ray[leg][component])
	return bytes
