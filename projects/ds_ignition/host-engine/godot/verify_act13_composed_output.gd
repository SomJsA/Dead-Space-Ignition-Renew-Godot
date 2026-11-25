extends "res://host_client.gd"

const READBACKS := [1, 64, 250, 560, 850, 1150]
const CAPTURE_MANIFESTS := [
	"geometry-manifest.json",
	"bloom-manifest.json",
	"particles/particle-textures.json",
]

class RecordedFeed extends StateFeed:
	var components := PackedByteArray()

	func attach() -> bool:
		return true

	func component_draws_at(revision: int) -> PackedByteArray:
		if components.size() >= 16 and components.decode_u64(8) == revision:
			return components
		return PackedByteArray()

var _recorded := RecordedFeed.new()

func _ready() -> void:
	_feed = _recorded
	super._ready()
	set_process(false)
	_verify.call_deferred()

func _verify() -> void:
	var args := OS.get_cmdline_user_args()
	if OS.has_feature("android") and args.is_empty():
		args = PackedStringArray(["user://composition-states.bin", "user://composition-readback"])
	if args.size() != 2:
		_fail("Expected a recorded state stream and output directory")
		return
	var input := FileAccess.open(args[0], FileAccess.READ)
	var output := args[1]
	if input == null or _capture_layer == null or _bloom == null or _particles == null or _rays == null:
		_fail("Could not initialize the recorded-state compositor")
		return
	if DirAccess.make_dir_recursive_absolute(output) != OK:
		_fail("Could not create the composition readback directory")
		return
	var references := {}
	for name: String in CAPTURE_MANIFESTS:
		var digest := FileAccess.get_sha256(CAPTURE_ROOT.path_join(name))
		if digest.is_empty():
			_fail("Missing composition input " + name)
			return
		references[name] = digest
	references["camera"] = FileAccess.get_sha256(ACT13_CAMERA)
	var history := PackedByteArray()
	var receipts: Array[Dictionary] = []
	var sample_count := 0
	var last_swap := 0
	var last_update := 0
	var identity: Array = []
	var terminal := {}
	var tag := {}
	while input.get_position() < input.get_length():
		var sample: Variant = input.get_var()
		if not sample is Dictionary or not sample.get("event") is Dictionary:
			_fail("Invalid record in the state stream")
			return
		var event: Dictionary = sample.event
		if sample.get("terminal", false):
			if identity.is_empty() or event.session != identity[0] or event.generation != identity[1] 					or event.epoch < last_update or input.get_position() != input.get_length():
				_fail("Invalid original completion boundary")
				return
			terminal = {"update": event.epoch, "phase": event.phase, "reason": event.reason}
			break
		var swap: Dictionary = event.get("draw_swap", {})
		if (event.phase != StateFeed.FRAME or swap.is_empty() or swap.revision <= last_swap
				or event.epoch < last_update or not sample.get("particles") is PackedByteArray
				or not sample.get("components") is PackedByteArray):
			_fail("State or exchange order is invalid")
			return
		var current := [event.session, event.generation, event.scene, event.owner]
		if identity.is_empty():
			identity = current
		elif current != identity:
			_fail("A record crossed the original scene boundary")
			return
		if not sample.components.is_empty():
			_recorded.components = sample.components
		if swap.component_revision and _recorded.component_draws_at(swap.component_revision).is_empty():
			_fail("The recorded component revision is missing")
			return
		if not _particles.present(sample.particles, true):
			_fail("The recorded particle batch could not be presented")
			return
		_present_camera(event)
		_present_rays(event)
		_present_captured_geometry(event, true)
		_visible_generation = event.generation
		if swap.component_revision and (swap.component_revision != _component_revision or _component_layout.is_empty()):
			_fail("The host did not apply the recorded component revision")
			return
		await RenderingServer.frame_post_draw
		sample_count += 1
		last_swap = swap.revision
		last_update = event.epoch
		history = _digest(history + _digest(var_to_bytes(sample)))
		tag = {"sample": sample_count, "update": last_update, "swap": last_swap,
			"component_revision": swap.component_revision, "history_sha256": history.hex_encode()}
		if sample_count in READBACKS:
			var receipt := _save_readback(output, "sample-%04d.png" % sample_count, tag)
			if receipt.is_empty():
				_fail("Could not save the composed frame")
				return
			receipts.append(receipt)
	if receipts.size() != READBACKS.size() or terminal.is_empty():
		_fail("The recorded solve did not reach all readbacks and original completion")
		return
	var final := _save_readback(output, "final.png", tag)
	if final.is_empty():
		_fail("Could not save the final board frame")
		return
	receipts.append(final)
	var report := FileAccess.open(output.path_join("composition-readback.json"), FileAccess.WRITE)
	if report == null:
		_fail("Could not open the composition receipt")
		return
	var rendered := {
		"schema": 1, "state_stream_sha256": FileAccess.get_sha256(args[0]),
		"samples_replayed": sample_count, "identity": identity, "terminal": terminal,
		"size": [1280, 720], "scene_manifests": references,
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"particle_blend": "blend_mix_rgba" if _particles._shaders[0].code.contains("blend_mix_rgba") else "blend_mix",
		"readbacks": receipts,
	}
	if not report.store_string(JSON.stringify(rendered, "	") + "
"):
		_fail("Could not write the composition receipt")
		return
	report.close()
	print("HLEIG_COMPOSED_READBACK_OK states=%d samples=%d" % [sample_count, receipts.size()])
	get_tree().quit()

func _save_readback(output: String, name: String, tag: Dictionary) -> Dictionary:
	var rendered := _bloom.output.get_texture().get_image()
	if rendered == null or rendered.get_size() != Vector2i(1280, 720):
		return {}
	rendered.convert(Image.FORMAT_RGBA8)
	var path := output.path_join(name)
	if rendered.save_png(path) != OK:
		return {}
	var result := tag.duplicate()
	result["file"] = name
	result["png_sha256"] = FileAccess.get_sha256(path)
	return result

static func _digest(bytes: PackedByteArray) -> PackedByteArray:
	var hasher := HashingContext.new()
	hasher.start(HashingContext.HASH_SHA256)
	hasher.update(bytes)
	return hasher.finish()

func _fail(message: String) -> void:
	printerr("HLEIG_COMPOSED_READBACK_ERROR " + message)
	get_tree().quit(1)
