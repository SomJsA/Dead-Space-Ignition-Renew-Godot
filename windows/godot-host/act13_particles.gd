extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const BoardPreparation = preload("res://act13_render_preparation.gd")
const StateFeed = preload("res://act13_state_feed.gd")
const BeamFlares = preload("res://act13_beam_flares.gd")
const LIVE_HEADER_BYTES := 16
const SOURCED_HEADER_BYTES := 32
const COHERENT_HEADER_BYTES := 504
const CARRIER_HEADER_BYTES := 520
const RECEIVER_HEADER_BYTES := 528
const RECEIVER_GLYPH_HEADER_BYTES := 532
const CAMERA_BYTES := 128
const DRAW_HEADER_BYTES := 20
const FLOATS_PER_INSTANCE := 20
const MAX_DRAWS := 64
const NO_FLARE := 255
# Allow all particle batches and both flares between the receiver and mirror overlays.
const MIRROR_PRIORITY := BeamFlares.DEFAULT_PRIORITY + MAX_DRAWS + 2
const MAX_INSTANCES := 16384
const MAX_PRESENTATION_LAG := 4
const SHADER_SOURCE := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled, depth_draw_never, BLEND_MODE;

#include "res://act13_render_space.gdshaderinc"

uniform mat4 guest_view;
uniform mat4 guest_projection;
uniform vec2 uv_offset;
uniform sampler2D source_texture : repeat_enable, filter_linear_mipmap;

void vertex() {
	vec4 view_center = guest_view * MODEL_MATRIX[3];
	vec2 corner = VERTEX.xy * INSTANCE_CUSTOM.xy;
	float s = INSTANCE_CUSTOM.z;
	float c = INSTANCE_CUSTOM.w;
	view_center.xy += vec2(corner.x * c - corner.y * s, corner.x * s + corner.y * c);
	vec4 clip = guest_projection * view_center;
	clip.xy += vec2(1.0 / 1280.0, -1.0 / 720.0) * clip.w;
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	UV += uv_offset;
}

void fragment() {
	vec4 texel = texture(source_texture, UV) * COLOR;
	ALBEDO = act13_output_color(texel.rgb, OUTPUT_IS_SRGB);
	ALPHA = texel.a;
}
"""

var _viewport: SubViewport
var _quad: ArrayMesh
var _textures := {}
var _texture_offsets := {}
var _shaders: Array[Shader] = []
var _batches: Array[MultiMeshInstance3D] = []
var _active_batches := 0
var _draw_order := Vector3i(-1, -1, -1)
var _live_revision := 0
var _live_identity := []
var _live_visible := false
var _live_sourced := false
var _live_camera := PackedByteArray()
var _presented_epoch := 0
var _max_pairing_lag := 0
var _reported_source := false
var render_frame := {}

func configure(bundle: String, target: SubViewport, original_pack_sha256: String) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(bundle.path_join("particle-textures.json")))
	if (target.size != Geometry.SIZE or not manifest is Dictionary or manifest.get("schema") != 1
			or manifest.get("pixel_shader") != "E4188C6722825320"
			or manifest.get("pack_sha256") != original_pack_sha256 or not manifest.get("textures") is Array
			or manifest.textures.is_empty()):
		return false
	var textures := {}
	var texture_offsets := {}
	for entry: Variant in manifest.textures:
		if (not entry is Dictionary or not entry.get("file") is String or not entry.get("mips") is float
				or not entry.get("fore_offset") is float):
			return false
		var file: String = entry.file
		var offset := int(entry.fore_offset)
		if file.get_file() != file or offset <= 0 or textures.has(offset):
			return false
		var asset := bundle.path_join(file)
		if FileAccess.get_sha256(asset) != entry.get("dds_sha256"):
			return false
		var texture := Geometry.import_base_texture(asset, int(entry.mips))
		if texture == null:
			return false
		textures[offset] = texture
		var key: String = entry.get("guest_texture_key", "")
		if not key.is_empty():
			if key.length() != 16 or texture_offsets.has(key):
				return false
			texture_offsets[key] = offset
	_textures = textures
	_texture_offsets = texture_offsets
	_viewport = target
	_quad = _billboard()
	var mix_mode := "blend_mix_rgba" if OS.has_feature("spatial_blend_mix_rgba") else "blend_mix"
	for blend in [mix_mode, "blend_add"]:
		var shader := Shader.new()
		shader.code = SHADER_SOURCE.replace("BLEND_MODE", blend)
		_shaders.append(shader)
	return true

func prepare_draws(preparation: BoardPreparation) -> void:
	for shader: Shader in _shaders:
		for texture: Texture2D in _textures.values():
			var material := ShaderMaterial.new()
			material.shader = shader
			material.set_shader_parameter("source_texture", texture)
			material.set_shader_parameter("guest_view", Projection.IDENTITY)
			material.set_shader_parameter("guest_projection", Projection.IDENTITY)
			preparation.add_instance(_quad, material, Transform3D(Basis.IDENTITY, Vector3(0, 0, 0.5)),
				true, true, Color(0.012, 0.012, 0, 1))

func update_live(feed: StateFeed, event: Dictionary) -> bool:
	var visible: bool = event.phase == StateFeed.FRAME
	var identity := [event.session, event.generation] if visible else []
	var transition := identity != _live_identity
	_live_identity = identity
	var packet := feed.particle_draws(_live_revision)
	var completed: bool = event.get("reason", 0) == StateFeed.COMPLETION_REASON
	var header_size := LIVE_HEADER_BYTES
	var source_update := 0
	var source_in_scene := false
	if not packet.is_empty():
		if packet.size() < LIVE_HEADER_BYTES:
			return _fallback_live(event)
		var version := packet.decode_u32(0)
		if version >= 2 and version <= 7:
			header_size = _packet_header_size(version)
			if packet.size() < header_size:
				return _fallback_live(event)
			source_update = packet.decode_u32(28)
			source_in_scene = packet.decode_u64(16) == event.session and packet.decode_u32(24) == event.generation
			if visible and not transition and not completed and source_in_scene and source_update > event.epoch:
				return _hold_live(event, false, true)
		elif version != 1:
			return _fallback_live(event)
		_live_revision = packet.decode_u64(8)
	if transition or not visible:
		# Drain the latest GPU snapshot at each board boundary. A resumed board
		# only accepts later swaps from the original graphics worker.
		_max_pairing_lag = 0
		_reported_source = false
		return _fallback_live(event)
	var camera: PackedByteArray = event.get("camera", PackedByteArray())
	if packet.is_empty():
		if _live_visible and not _live_sourced and _camera_matches(camera, _live_camera):
			render_frame = event
			_presented_epoch = event.epoch
			return false
		return _hold_live(event, completed)
	var payload := packet.slice(header_size)
	if payload.size() != packet.decode_u32(4) or payload.size() < 4 + CAMERA_BYTES:
		return _fallback_live(event)
	if header_size < COHERENT_HEADER_BYTES and render_frame.has("draw_swap") and not completed:
		return _hold_live(event, false)
	var draw_camera := payload.slice(4, 4 + CAMERA_BYTES)
	var selected := event
	var earliest := maxi(_presented_epoch, event.epoch - MAX_PRESENTATION_LAG)
	if header_size >= SOURCED_HEADER_BYTES:
		if not source_in_scene or source_update <= 0 or source_update > event.epoch or source_update < earliest:
			return _hold_live(event, completed, source_in_scene and source_update > 0)
		if source_update != event.epoch:
			if completed:
				return _fallback_live(event)
			selected = feed.read_update(event.generation, source_update)
		else:
			selected = event.duplicate()
		if selected.is_empty():
			return _hold_live(event, completed, true)
		# Use the camera submitted with the original draw, which may include a
		# render-time pose not yet reflected in the logic snapshot.
		selected["camera"] = draw_camera
		if header_size >= COHERENT_HEADER_BYTES:
			var swap := _decode_swap(packet)
			if swap.is_empty():
				return _fallback_live(event)
			var cover := feed.board_cover_at(_live_revision, swap.component_revision, selected)
			if not cover.is_empty():
				swap["cover_pose"] = cover
			selected["draw_swap"] = swap
	elif not _camera_matches(camera, draw_camera):
		if completed or camera.is_empty():
			return _fallback_live(event)
		# The draw worker can finish after the logic has published a new camera.
		# Only reuse a matching scene the renderer has yet to pass.
		selected = feed.match_camera(event.generation, earliest, event.epoch - 1, draw_camera)
		if selected.is_empty():
			return _hold_live(event, false)
		var lag: int = event.epoch - selected.epoch
		if lag > _max_pairing_lag:
			_max_pairing_lag = lag
			print("HLEIG_ACT13_PARTICLES_PAIRED generation=%d current=%d draw=%d swap_revision=%d" %
				[event.generation, event.epoch, selected.epoch, _live_revision])
	var was_visible := _live_visible
	_live_visible = present(payload, true)
	_live_sourced = _live_visible and source_update != 0
	_live_camera = draw_camera if _live_visible else PackedByteArray()
	render_frame = selected if _live_visible else event
	_presented_epoch = selected.epoch if _live_visible else event.epoch
	if _live_sourced and not _reported_source:
		_reported_source = true
		print("HLEIG_ACT13_PARTICLES_SOURCE generation=%d update=%d swap_revision=%d" %
			[selected.generation, selected.epoch, _live_revision])
	if _live_visible and not was_visible:
		print("HLEIG_ACT13_PARTICLES_LIVE generation=%d update=%d swap_revision=%d draws=%d" %
			[selected.generation, selected.epoch, _live_revision, payload.decode_u32(0)])
	return _live_visible or was_visible

func suspend_live() -> bool:
	if _live_identity.is_empty():
		return false
	# The original pause menu can stop the board feed without a phase packet.
	# Re-enter through the same swap drain used when the board first appears.
	_live_identity.clear()
	print("HLEIG_ACT13_PARTICLES_SUSPENDED swap_revision=%d" % _live_revision)
	return _fallback_live()

func _hold_live(event: Dictionary, completed: bool, awaiting_source := false) -> bool:
	# Keep the matched board and particles together while a draw is in flight.
	if ((_live_visible or awaiting_source) and not render_frame.is_empty() and not completed
			and event.epoch - _presented_epoch <= MAX_PRESENTATION_LAG):
		return false
	return _fallback_live(event)

func _fallback_live(event := {}) -> bool:
	var had_particles := _live_visible
	_live_visible = false
	_live_sourced = false
	_live_camera = PackedByteArray()
	render_frame = event
	_presented_epoch = event.get("epoch", 0)
	if had_particles:
		clear()
		print("HLEIG_ACT13_PARTICLES_CLEARED swap_revision=%d" % _live_revision)
	return had_particles

static func _packet_header_size(version: int) -> int:
	if version == 2:
		return SOURCED_HEADER_BYTES
	if version == 3:
		return COHERENT_HEADER_BYTES
	if version >= 6:
		return RECEIVER_GLYPH_HEADER_BYTES if version == 7 else RECEIVER_HEADER_BYTES
	return CARRIER_HEADER_BYTES

static func _decode_swap(packet: PackedByteArray) -> Dictionary:
	# See SwapAuxiliary in hleig_act13_particle_packet.h.
	var version := packet.decode_u32(0)
	var flags := packet.decode_u32(40)
	var valid_flags := (1 << version) - 1
	var receiver_scan := StateFeed.decode_receiver_scan(packet, 44)
	var tool_icons := packet[516] if version >= 4 else 0
	var focus := Vector2i(packet[517], packet[518]) if version >= 4 else Vector2i.ZERO
	if (flags > valid_flags or (packet.decode_u32(44) != 0 and (version < 5 or not is_finite(receiver_scan)))
			or (tool_icons != 0 and (tool_icons < 0x80 or tool_icons > 0x87))
			or focus.x > 2 or (focus.x == 0 and focus.y != 0) or (version >= 4 and packet[519] != 0)
			or (version >= 4 and (flags & 16) == 0 and packet.decode_u16(514) != 0)):
		return {}
	var order := packet.slice(514, 516) if flags & 16 else PackedByteArray()
	if not order.is_empty():
		var batches := packet.decode_u32(_packet_header_size(version))
		if not _valid_flare_order(order, batches):
			return {}
		for color in 2:
			var rendered := (flags & 4) != 0 and packet.decode_float(376 + (color * 16 + 15) * 4) == 1.0
			if rendered != (order[color] != NO_FLARE):
				return {}
	var receiver_phases := Vector2.INF
	if version >= 6:
		if (flags & 32) == 0:
			return {}
		receiver_phases = Vector2(packet.decode_float(520), packet.decode_float(524))
		if not receiver_phases.is_finite() or receiver_phases.x < -0.96001 or receiver_phases.x > 1.00001 \
				or receiver_phases.y < -0.96001 or receiver_phases.y > 1.00001:
			return {}
	var receiver_glyphs := Vector2i.ZERO
	if version == 7:
		if (flags & 64) == 0:
			return {}
		var glyphs := packet.decode_u32(528)
		receiver_glyphs = Vector2i(glyphs & 15, glyphs >> 4)
		if not receiver_glyphs.x in [1, 3, 12] or not receiver_glyphs.y in [1, 3, 12]:
			return {}
	return {
		"revision": packet.decode_u64(8),
		"component_revision": packet.decode_u64(32),
		"cabinet": Vector2(packet.decode_float(48), packet.decode_float(52)) if flags & 1 else Vector2.INF,
		"mirrors": packet.slice(56, 376).to_float32_array() if flags & 2 else PackedFloat32Array(),
		"flares": packet.slice(376, COHERENT_HEADER_BYTES).to_float32_array() if flags & 4 else PackedFloat32Array(),
		"mirror_carriers": packet.slice(504, 514) if flags & 8 else PackedByteArray(),
		"flare_order": order,
		"receiver_phases": receiver_phases,
		"receiver_glyphs": receiver_glyphs,
		"receiver_scan_phase": receiver_scan,
		"tool_icons": tool_icons & 7 if tool_icons != 0 else -1,
		"board_focus": focus,
	}

static func match_hardware_crack_exchange(feed: StateFeed, packet: PackedByteArray) -> Dictionary:
	if packet.size() < COHERENT_HEADER_BYTES + 4 + CAMERA_BYTES:
		return {}
	var version := packet.decode_u32(0)
	if version < 3 or version > 7:
		return {}
	var header_size := _packet_header_size(version)
	if packet.size() < header_size + 4 + CAMERA_BYTES:
		return {}
	var payload := packet.slice(header_size)
	if payload.size() != packet.decode_u32(4):
		return {}
	var swap := _decode_swap(packet)
	if swap.is_empty() or swap.component_revision == 0:
		return {}
	var generation := packet.decode_u32(24)
	var update := packet.decode_u32(28)
	var event := feed.read_hardware_crack_update(generation, update)
	if (event.is_empty() or event.phase != StateFeed.FRAME or event.session != packet.decode_u64(16)
			or event.generation != generation or event.epoch != update):
		return {}
	var draw_camera := payload.slice(4, 4 + CAMERA_BYTES)
	var clip := StateFeed.camera_clip(draw_camera)
	var determinant := clip.determinant()
	if not _finite(clip) or not is_finite(determinant) or determinant == 0.0:
		return {}
	var components := feed.component_draws_at(swap.component_revision)
	if components.size() < 16 or components.decode_u64(8) != swap.component_revision:
		return {}
	# The original renderer can advance its camera after the logic snapshot.
	# Use the submitted camera for every layer in this attributed exchange.
	event["logic_camera"] = event.camera
	event["camera"] = draw_camera
	event["draw_swap"] = swap
	return {"state": event, "components": components, "particles": payload}

static func _camera_matches(camera: PackedByteArray, draw_camera: PackedByteArray) -> bool:
	if camera.size() != CAMERA_BYTES or draw_camera.size() != CAMERA_BYTES:
		return false
	for offset in range(0, CAMERA_BYTES, 4):
		if not is_equal_approx(camera.decode_float(offset), draw_camera.decode_float(offset)):
			return false
	return true

func present(packet: PackedByteArray, native_texture_keys := false) -> bool:
	var offset := 4 + CAMERA_BYTES
	if _viewport == null or packet.size() < offset:
		clear()
		return false
	var count := packet.decode_u32(0)
	var view := _projection(packet, 4)
	var projection := _projection(packet, 68)
	if count == 0 or count > MAX_DRAWS or not _finite(view) or not _finite(projection):
		clear()
		return false

	var draws := []
	var texture_bytes := 8 if native_texture_keys else 4
	var header_bytes := DRAW_HEADER_BYTES - 4 + texture_bytes
	for index in range(count):
		if offset + header_bytes > packet.size():
			clear()
			return false
		var texture := packet.decode_u32(offset)
		if native_texture_keys:
			var key := "%08x%08x" % [packet.decode_u32(offset + 4), texture]
			texture = _texture_offsets.get(key, -1)
		offset += texture_bytes
		var blend := packet.decode_u32(offset)
		var instances := packet.decode_u32(offset + 4)
		var uv := Vector2(packet.decode_float(offset + 8), packet.decode_float(offset + 12))
		offset += 16
		var end := offset + instances * FLOATS_PER_INSTANCE * 4
		if (not _textures.has(texture) or blend >= _shaders.size() or instances == 0
				or instances > MAX_INSTANCES or not uv.is_finite() or end > packet.size()):
			clear()
			return false
		draws.append([texture, blend, instances, uv, packet.slice(offset, end).to_float32_array()])
		offset = end
	if offset != packet.size():
		clear()
		return false

	for index in range(count):
		var node := _batch(index)
		var draw: Array = draws[index]
		var instance_count: int = draw[2]
		var mesh := node.multimesh
		if mesh.instance_count < instance_count:
			mesh.instance_count = nearest_po2(instance_count)
		var buffer: PackedFloat32Array = draw[4]
		buffer.resize(mesh.instance_count * FLOATS_PER_INSTANCE)
		mesh.buffer = buffer
		mesh.visible_instance_count = instance_count
		var material := node.material_override as ShaderMaterial
		material.shader = _shaders[draw[1]]
		material.set_shader_parameter("source_texture", _textures[draw[0]])
		material.set_shader_parameter("guest_view", view)
		material.set_shader_parameter("guest_projection", projection)
		material.set_shader_parameter("uv_offset", draw[3])
		node.show()
	for index in range(count, _batches.size()):
		_batches[index].hide()
	_active_batches = count
	return true

static func _valid_flare_order(order: PackedByteArray, batches: int) -> bool:
	if order.size() != 2 or batches < 1 or batches > MAX_DRAWS:
		return false
	var total := batches + int(order[0] != NO_FLARE) + int(order[1] != NO_FLARE)
	return ((order[0] != order[1] or order[0] == NO_FLARE)
		and (order[0] == NO_FLARE or order[0] < total) and (order[1] == NO_FLARE or order[1] < total))

func apply_flare_order(flares: BeamFlares, order: PackedByteArray) -> bool:
	var paired := _valid_flare_order(order, _active_batches)
	var red := int(order[0]) if paired else -1
	var green := int(order[1]) if paired else -1
	var next := Vector3i(_active_batches, red, green)
	if next == _draw_order:
		return false
	_draw_order = next
	var rank := 0
	for index in _active_batches:
		while rank == red or rank == green:
			rank += 1
		_batches[index].material_override.render_priority = BeamFlares.DEFAULT_PRIORITY + rank if paired else index - MAX_DRAWS
		rank += 1
	flares.set_priority(0, BeamFlares.DEFAULT_PRIORITY + red if paired and red != NO_FLARE else BeamFlares.DEFAULT_PRIORITY)
	flares.set_priority(1, BeamFlares.DEFAULT_PRIORITY + green if paired and green != NO_FLARE else BeamFlares.DEFAULT_PRIORITY)
	return true

func clear() -> void:
	_active_batches = 0
	for batch in _batches:
		batch.hide()

func _batch(index: int) -> MultiMeshInstance3D:
	if index == _batches.size():
		var node := MultiMeshInstance3D.new()
		node.custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_colors = true
		mesh.use_custom_data = true
		mesh.mesh = _quad
		node.multimesh = mesh
		var material := ShaderMaterial.new()
		material.render_priority = index - MAX_DRAWS
		node.material_override = material
		_viewport.add_child(node)
		_batches.append(node)
	return _batches[index]

static func _billboard() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0), Vector3(-1, -1, 0)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([
		Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _projection(packet: PackedByteArray, offset: int) -> Projection:
	var columns: Array[Vector4] = []
	for index in range(4):
		var at := offset + index * 16
		columns.append(Vector4(packet.decode_float(at), packet.decode_float(at + 4),
			packet.decode_float(at + 8), packet.decode_float(at + 12)))
	return Projection(columns[0], columns[1], columns[2], columns[3])

static func _finite(matrix: Projection) -> bool:
	return matrix.x.is_finite() and matrix.y.is_finite() and matrix.z.is_finite() and matrix.w.is_finite()
