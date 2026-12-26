extends CanvasLayer

signal movie_watched(event: String)

const FRAME_MAGIC := 0x31494546
const SIZE := Vector2(1280, 720)
const HEADER_BYTES := 16
const MOVIE_TAIL_SECONDS := 0.25
const DRAW_BYTES := 20
const VERTEX_BYTES := 36
const BANDED_TEXT := 3
const FULL_SCREEN := Vector4(0, 0, 1280, 720)
const CHASE_MONITOR_UPPER := Vector4(0, 0, 1280, 368)
const CHASE_MONITOR_LOWER := Vector4(0, 368, 1280, 720)
const ATLAS_CACHE_TARGET := 16
const TEXTURE_FORMATS := {18: Image.FORMAT_DXT1, 19: Image.FORMAT_DXT3, 20: Image.FORMAT_DXT5}
const CanvasShader := """
shader_type canvas_item;
render_mode unshaded, %s;
uniform sampler2D atlas : repeat_disable, filter_linear;
uniform bool textured = false;
uniform vec4 clamp_uv;
uniform vec4 clip_rect;
void fragment() {
	vec2 pos = SCREEN_UV * vec2(1280.0, 720.0);
	if (any(lessThan(pos, clip_rect.xy)) || any(greaterThanEqual(pos, clip_rect.zw))) discard;
	if (textured) COLOR *= texture(atlas, clamp(UV, clamp_uv.xz, clamp_uv.yw));
}
"""

var _feed: RefCounted
var _movies: String
var _resolve_movie: Callable
var _player: VideoStreamPlayer
var _draw_root: Node2D
var _opening_underlay: Node2D
var _field_overlay: Node2D
var _opening_split := false
var _trace_overlay_only := false
var _draw_nodes: Array[MeshInstance2D] = []
var _last_vertex_data: Array[PackedByteArray] = []
var _last_style: Array[Vector2i] = []
var _atlases: Dictionary[int, ImageTexture] = {}
var _shaders: Array[Shader] = []
var _draw_sequence := 0
var _visible_draw_sequence := 0
var _movie_sequence := 0
var _movie_event := ""
var _movie_drawn := false
var _movie_watched := false
var _movie_host_seconds := 0.0
var _movie_guest_seconds := 0.0
var story_sequence := 0
var _movie_presented := false
var _presented := false

func story_frame_visible() -> bool:
	return story_sequence != 0 and _movie_presented

func frontend_draw_sequence() -> int:
	return _visible_draw_sequence

func frontend_draw_watermark() -> int:
	var packet: PackedByteArray = _feed.windows_frontend_draws(_draw_sequence)
	if packet.size() < HEADER_BYTES or packet.decode_u32(0) != FRAME_MAGIC or packet.decode_u32(4) != packet.size():
		return _draw_sequence
	return maxi(_draw_sequence, packet.decode_u32(8))

func reset_for_title_reload() -> void:
	_poll_movie({})
	_draw_sequence = 0
	_visible_draw_sequence = 0
	_draw_root.hide()
	_opening_underlay.hide()

func configure(feed: RefCounted, game_root: String, resolve_movie := Callable()) -> void:
	_feed = feed
	_resolve_movie = resolve_movie
	_movies = game_root.get_base_dir().get_base_dir().path_join("host_movies_theora")
	layer = 6
	_player = VideoStreamPlayer.new()
	_player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player.expand = true
	_player.finished.connect(_on_movie_finished)
	_player.size = SIZE
	_player.hide()
	add_child(_player)
	_draw_root = Node2D.new()
	add_child(_draw_root)
	var underlay := CanvasLayer.new()
	underlay.layer = -1
	add_child(underlay)
	_opening_underlay = Node2D.new()
	_opening_underlay.hide()
	underlay.add_child(_opening_underlay)
	for blend in ["blend_mix", "blend_add", "blend_disabled", "blend_mix"]:
		var shader := Shader.new()
		shader.code = CanvasShader % blend
		_shaders.append(shader)

func poll(show_interface: bool, split_opening := false, trace_field: SubViewport = null,
		field_bounds := Rect2(), movie_filter := "") -> void:
	var trace_overlay_only := trace_field != null and field_bounds.has_area()
	if trace_overlay_only and _field_overlay == null:
		_field_overlay = Node2D.new()
		trace_field.add_child(_field_overlay)
	if is_instance_valid(_field_overlay):
		_field_overlay.visible = show_interface and trace_overlay_only
		if trace_overlay_only:
			_field_overlay.position = field_bounds.position * SIZE
			_field_overlay.scale = field_bounds.size
	var movie: Dictionary = _feed.windows_campaign_movie()
	if not movie_filter.is_empty() and str(movie.get("name", "")).get_file().get_basename().to_lower() != movie_filter:
		movie = {}
	_poll_movie(movie)
	var layout_changed := _opening_split != split_opening or _trace_overlay_only != trace_overlay_only
	_opening_split = split_opening
	_trace_overlay_only = trace_overlay_only
	_draw_root.visible = show_interface
	_opening_underlay.visible = show_interface and split_opening
	if not show_interface:
		return
	var packet: PackedByteArray = _feed.windows_frontend_draws(0 if layout_changed else _draw_sequence)
	if packet.size() < HEADER_BYTES or packet.decode_u32(0) != FRAME_MAGIC or packet.decode_u32(4) != packet.size():
		return
	_draw_sequence = packet.decode_u32(8)
	var batch_count := packet.decode_u32(12)
	var offset := HEADER_BYTES
	var used := 0
	var active_atlases: Dictionary[int, bool] = {}
	var overlay_index := 0
	var underlay_index := 0
	var field_index := 0
	for batch in batch_count:
		if offset + DRAW_BYTES > packet.size():
			break
		var atlas := packet.decode_u32(offset)
		var mode := packet.decode_u32(offset + 4)
		var count := packet.decode_u32(offset + 8)
		var clip := Vector4(packet.decode_s16(offset + 12), packet.decode_s16(offset + 14),
			packet.decode_s16(offset + 16), packet.decode_s16(offset + 18))
		offset += DRAW_BYTES
		if count % 4 != 0 or count == 0 or mode >= _shaders.size() or offset + count * VERTEX_BYTES > packet.size():
			break
		if trace_overlay_only and clip != FULL_SCREEN and mode != BANDED_TEXT:
			offset += count * VERTEX_BYTES
			continue
		var in_field := mode == BANDED_TEXT and trace_overlay_only
		if mode == BANDED_TEXT and not in_field:
			offset += count * VERTEX_BYTES
			continue
		if in_field:
			var first := _field_overlay.transform * Vector2(clip.x, clip.y)
			var last := _field_overlay.transform * Vector2(clip.z, clip.w)
			clip = Vector4(first.x, first.y, last.x, last.y)
		var texture := _texture(atlas)
		if texture != null:
			active_atlases[atlas] = true
		if atlas == 0 or texture != null:
			# The monitor uses the gameplay scissors. The initializing overlay uses the full screen.
			var under_opening := split_opening and mode != BANDED_TEXT and (clip == CHASE_MONITOR_UPPER or clip == CHASE_MONITOR_LOWER)
			var parent := _field_overlay if in_field else (_opening_underlay if under_opening else _draw_root)
			for vertex in range(0, count, 4):
				var cursor := offset + vertex * VERTEX_BYTES
				var node := _quad_node(used)
				if node.get_parent() != parent:
					node.reparent(parent, false)
				var rank := field_index if in_field else (underlay_index if under_opening else overlay_index)
				if node.get_index() != rank:
					parent.move_child(node, rank)
				if in_field:
					field_index += 1
				elif under_opening:
					underlay_index += 1
				else:
					overlay_index += 1
				var data := packet.slice(cursor, cursor + 4 * VERTEX_BYTES)
				var style := Vector2i(atlas, mode)
				if data != _last_vertex_data[used] or style != _last_style[used]:
					_apply_quad(node, data, texture, mode)
					_last_vertex_data[used] = data
					_last_style[used] = style
				(node.material as ShaderMaterial).set_shader_parameter("clip_rect", clip)
				node.show()
				used += 1
		offset += count * VERTEX_BYTES
	for index in range(used, _draw_nodes.size()):
		var node := _draw_nodes[index]
		if node.visible:
			node.hide()
			(node.material as ShaderMaterial).set_shader_parameter("atlas", null)
			_last_style[index] = Vector2i(-1, -1)
	if _atlases.size() > ATLAS_CACHE_TARGET:
		for id: int in _atlases.keys():
			if not active_atlases.has(id):
				_atlases.erase(id)
			if _atlases.size() <= ATLAS_CACHE_TARGET:
				break
	if trace_field != null:
		trace_field.render_target_update_mode = SubViewport.UPDATE_ONCE
	if used > 0:
		_visible_draw_sequence = _draw_sequence
		if not _presented:
			_presented = true
			print("HLEIG_GODOT_FRONTEND_DRAWN frontend_quads=", used, " source=title_draw_data")

func _texture(id: int) -> ImageTexture:
	if id == 0:
		return null
	if _atlases.has(id):
		return _atlases[id]
	var atlas: Dictionary = _feed.windows_frontend_atlas(id)
	if not TEXTURE_FORMATS.has(atlas.get("format")):
		return null
	var format: Image.Format = TEXTURE_FORMATS[atlas.format]
	var image := Image.create_from_data(atlas.width, atlas.height, false, format, atlas.blocks)
	if image.is_empty():
		return null
	if OS.has_feature("android") and image.decompress() != OK:
		return null
	var texture := ImageTexture.create_from_image(image)
	_atlases[id] = texture
	return texture

func _quad_node(index: int) -> MeshInstance2D:
	if index == _draw_nodes.size():
		var node := MeshInstance2D.new()
		node.material = ShaderMaterial.new()
		_draw_root.add_child(node)
		_draw_nodes.append(node)
		_last_style.append(Vector2i(-1, -1))
		_last_vertex_data.append(PackedByteArray())
	return _draw_nodes[index]

func _apply_quad(node: MeshInstance2D, data: PackedByteArray, texture: ImageTexture, mode: int) -> void:
	var positions := PackedVector2Array()
	var uv := PackedVector2Array()
	var colors := PackedColorArray()
	for vertex in 4:
		var offset := vertex * VERTEX_BYTES
		positions.append(Vector2(data.decode_float(offset), data.decode_float(offset + 4)) + Vector2(0.5, 0.5))
		uv.append(Vector2(data.decode_float(offset + 8), data.decode_float(offset + 12)))
		var argb := data.decode_u32(offset + 16)
		colors.append(Color8((argb >> 16) & 255, (argb >> 8) & 255, argb & 255, (argb >> 24) & 255))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 3, 1, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	node.mesh = mesh
	var material := node.material as ShaderMaterial
	material.shader = _shaders[mode]
	material.set_shader_parameter("textured", texture != null)
	material.set_shader_parameter("atlas", texture)
	if texture != null:
		material.set_shader_parameter("clamp_uv", Vector4(data.decode_float(20), data.decode_float(24),
			data.decode_float(28), data.decode_float(32)))

static func movie_tail_reached(length: float, host_seconds: float, guest_seconds: float) -> bool:
	return length > 0.0 and minf(host_seconds, guest_seconds) >= length - minf(MOVIE_TAIL_SECONDS, length * 0.05)

func _on_movie_drawn(sequence: int) -> void:
	if sequence == _movie_sequence and _player.is_visible_in_tree():
		_movie_drawn = true

func _on_movie_finished() -> void:
	_report_movie_completion(true)

func _report_movie_completion(player_finished := false) -> void:
	if _movie_sequence == 0 or not _movie_drawn or _movie_watched or not _movie_event.begins_with("comic"):
		return
	var length := _player.get_stream_length()
	var host_seconds := length if player_finished else maxf(_movie_host_seconds, _player.stream_position)
	if not movie_tail_reached(length, host_seconds, _movie_guest_seconds):
		return
	_movie_watched = true
	print("HLEIG_GODOT_MOVIE_COMPLETED event=%s sequence=%d host_ms=%d guest_ms=%d length_ms=%d source=%s" % [
		_movie_event, _movie_sequence, roundi(host_seconds * 1000.0), roundi(_movie_guest_seconds * 1000.0),
		roundi(length * 1000.0), "player" if player_finished else "handoff"])
	movie_watched.emit(_movie_event)

func _poll_movie(movie: Dictionary) -> void:
	var sequence := int(movie.get("sequence", 0))
	if sequence != _movie_sequence:
		if OS.get_name() == "Android":
			print("HLEIG_ANDROID_MOVIE_SEQUENCE from=%d:%s to=%d:%s guest_ms=%d" %
				[_movie_sequence, _movie_event, sequence,
				str(movie.get("name", "")).get_file().get_basename(), int(movie.get("milliseconds", 0))])
		# The native movie can close before VideoStreamPlayer dispatches finished.
		# Validate the retiring sequence while its decoded playback and clocks still exist.
		_report_movie_completion()
		_player.stop()
		_player.hide()
		_movie_sequence = sequence
		_movie_event = str(movie.get("name", "")).get_file().get_basename().to_lower()
		_movie_drawn = false
		_movie_watched = false
		_movie_host_seconds = 0.0
		_movie_guest_seconds = 0.0
		_movie_presented = false
		story_sequence = 0
		if sequence == 0:
			return
		var name := _movie_event
		var path := _movies.path_join(name + ".ogv")
		if not FileAccess.file_exists(path) and _resolve_movie.is_valid():
			var resolved := str(_resolve_movie.call(name))
			if not resolved.is_empty():
				path = resolved
		if not FileAccess.file_exists(path):
			printerr("HLEIG_GODOT_MOVIE_MISSING ", name, " path=", path)
			return
		story_sequence = 0 if name == "blood" else _movie_sequence
		var stream := VideoStreamTheora.new()
		stream.file = path
		_player.stream = stream
		_player.loop = name == "blood"
		_player.paused = false
		_player.play()
	if sequence == 0:
		return
	var position := _player.stream_position
	_movie_host_seconds = maxf(_movie_host_seconds, position)
	_movie_guest_seconds = maxf(_movie_guest_seconds, float(movie.get("milliseconds", 0)) / 1000.0)
	if not _movie_presented and position > 0.0:
		_movie_presented = true
		_player.show()
		RenderingServer.frame_post_draw.connect(_on_movie_drawn.bind(sequence), CONNECT_ONE_SHOT)
		print("HLEIG_GODOT_MOVIE_DRAWN name=", _movie_event)
	if _movie_presented and _movie_event != "blood":
		_player.paused = _movie_guest_seconds > 0.0 and position - _movie_guest_seconds > 0.14
