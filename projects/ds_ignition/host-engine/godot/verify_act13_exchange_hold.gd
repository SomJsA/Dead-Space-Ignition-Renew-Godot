extends SceneTree

const StateFeed = preload("res://act13_state_feed.gd")
const Particles = preload("res://act13_particles.gd")

class MockFeed extends StateFeed:
	var pending := PackedByteArray()
	func particle_draws(_after: int) -> PackedByteArray:
		var result := pending
		pending = PackedByteArray()
		return result

class MockParticles extends Particles:
	func present(packet: PackedByteArray, native_texture_keys := false) -> bool:
		return packet.size() == 132 and native_texture_keys

func scene(update: int) -> Dictionary:
	var camera := PackedByteArray()
	camera.resize(128)
	return {"phase": StateFeed.FRAME, "session": 1, "generation": 2, "epoch": update, "camera": camera}

func draw_packet(version: int, revision: int, update: int) -> PackedByteArray:
	var header := 504 if version == 3 else 16
	var packet := PackedByteArray()
	packet.resize(header + 132)
	packet.encode_u32(0, version)
	packet.encode_u32(4, 132)
	packet.encode_u64(8, revision)
	if version == 3:
		packet.encode_u64(16, 1)
		packet.encode_u32(24, 2)
		packet.encode_u32(28, update)
	return packet

func _initialize() -> void:
	var feed := MockFeed.new()
	var particles := MockParticles.new()
	particles.update_live(feed, scene(10))
	feed.pending = draw_packet(3, 1, 11)
	if not particles.update_live(feed, scene(11)) or particles.render_frame.get("draw_swap", {}).get("revision") != 1:
		quit(1)
		return
	feed.pending = draw_packet(1, 2, 0)
	if particles.update_live(feed, scene(12)) or particles.render_frame.epoch != 11:
		quit(2)
		return
	if particles.render_frame.get("draw_swap", {}).get("revision") != 1:
		quit(3)
		return
	feed.pending = draw_packet(1, 3, 0)
	particles.update_live(feed, scene(16))
	if particles.render_frame.epoch != 16 or particles.render_frame.has("draw_swap"):
		quit(4)
		return
	feed.pending = draw_packet(1, 4, 0)
	if not particles.update_live(feed, scene(17)) or particles.render_frame.epoch != 17 			or particles.render_frame.has("draw_swap"):
		quit(5)
		return
	print("Verified coherent hold during missing provenance, bounded fallback and old packet recovery")
	quit()
