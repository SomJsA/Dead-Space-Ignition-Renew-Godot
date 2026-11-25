extends SceneTree

const Particles = preload("res://act13_particles.gd")
const REPLAY_MAGIC := 0x31525048 # HPR1

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3 or (args.size() == 3 and args[2] != "--raw-rgba"):
		_fail("Expected the absolute particle bundle and report directories, optionally followed by --raw-rgba")
		return
	var bundle := args[0]
	var output := args[1]
	var raw_rgba := args.size() == 3
	var extension := "rgba" if raw_rgba else "png"
	var manifest_path := bundle.path_join("particle-textures.json")
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or not manifest.get("replay") is Dictionary:
		_fail("Missing particle replay manifest")
		return
	var replay: Dictionary = manifest.replay
	var path := bundle.path_join("particle-replay.bin")
	var stream := FileAccess.get_file_as_bytes(path)
	var replay_sha256 := FileAccess.get_sha256(path)
	if (replay_sha256 != replay.get("sha256") or stream.size() < 8
			or stream.decode_u32(0) != REPLAY_MAGIC or stream.decode_u32(4) != int(replay.frames)):
		_fail("Invalid particle replay stream")
		return
	var target := SubViewport.new()
	target.size = Vector2i(1280, 720)
	target.transparent_bg = true
	target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	target.add_child(Camera3D.new())
	root.add_child(target)
	var particles := Particles.new()
	if not particles.configure(bundle, target, manifest.pack_sha256):
		_fail("Could not load the original particle textures")
		return
	if DirAccess.make_dir_recursive_absolute(output) != OK:
		_fail("Could not create the report directory")
		return

	var count := stream.decode_u32(4)
	var sample_indices := [0, 1, count >> 1, count - 2, count - 1]
	var offset := 8
	var frame := 0
	var samples := []
	var last_packet := PackedByteArray()
	for index in range(count):
		if offset + 8 > stream.size() or stream.decode_u32(offset) <= frame:
			_fail("Invalid particle frame order")
			return
		frame = stream.decode_u32(offset)
		var end := offset + 8 + stream.decode_u32(offset + 4)
		if end > stream.size():
			_fail("Truncated particle frame")
			return
		last_packet = stream.slice(offset + 8, end)
		offset = end
		if not particles.present(last_packet):
			_fail("Could not apply particle frame %d" % frame)
			return
		target.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if index in sample_indices:
			var image := target.get_texture().get_image()
			var bounds := image.get_used_rect()
			var sample_path := output.path_join("frame-%d.%s" % [frame, extension])
			if not bounds.has_area() or not _save_sample(image, sample_path, raw_rgba):
				_fail("No particles rendered for frame %d" % frame)
				return
			samples.append({"frame": frame, "native_draws": last_packet.decode_u32(0),
				"bounds": [bounds.position.x, bounds.position.y, bounds.size.x, bounds.size.y],
				"pixel_sha256": FileAccess.get_sha256(sample_path)})
	if offset != stream.size() or samples.size() < 2 or samples[0].pixel_sha256 == samples[1].pixel_sha256:
		_fail("Expected separate particle images from adjacent retained frames")
		return
	if particles.present(last_packet.slice(0, last_packet.size() - 1)):
		_fail("The renderer accepted an incomplete particle packet")
		return
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if target.get_texture().get_image().get_used_rect().has_area():
		_fail("The rejected particle packet left visible instances")
		return
	if not particles.present(last_packet):
		_fail("Particle rendering did not recover after a rejected packet")
		return
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not target.get_texture().get_image().get_used_rect().has_area():
		_fail("The valid particle packet did not restore visible instances")
		return
	var cover := _depth_cover(target)
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var occluded := target.get_texture().get_image()
	particles.clear()
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if occluded.get_pixel(640, 360).a < 1.0 or target.get_texture().get_image().get_data() != occluded.get_data():
		_fail("A nearer opaque surface did not occlude the particles")
		return
	cover.hide()
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if target.get_texture().get_image().get_used_rect().has_area():
		_fail("Particle clear left visible instances")
		return
	var report := FileAccess.open(output.path_join("particle-replay-proof.json"), FileAccess.WRITE)
	if report == null:
		_fail("Could not write the particle replay report")
		return
	if not report.store_string(JSON.stringify({"frames": count, "samples": samples, "sample_format": extension,
		"manifest_sha256": FileAccess.get_sha256(manifest_path), "replay_sha256": replay_sha256,
		"cleared": true, "occluded_by_nearer_depth": true, "rejected_and_recovered": true}, "\t") + "\n"):
		_fail("Could not finish the particle replay report")
		return
	report.close()
	print("Rendered %d native particle frames and verified occlusion, clear and recovery" % count)
	quit()

func _save_sample(image: Image, path: String, raw_rgba: bool) -> bool:
	if not raw_rgba:
		return image.save_png(path) == OK
	image.convert(Image.FORMAT_RGBA8)
	var file := FileAccess.open(path, FileAccess.WRITE)
	return file != null and file.store_buffer(image.get_data())

func _depth_cover(target: SubViewport) -> MeshInstance3D:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
void vertex() {
	POSITION = vec4(VERTEX.xy, 0.99, 1.0);
}
void fragment() {
	ALBEDO = vec3(0.0);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	var mesh := QuadMesh.new()
	mesh.size = Vector2(2, 2)
	var cover := MeshInstance3D.new()
	cover.mesh = mesh
	cover.extra_cull_margin = 100.0
	cover.material_override = material
	target.add_child(cover)
	return cover

func _fail(message: String) -> void:
	printerr(message)
	quit(1)
