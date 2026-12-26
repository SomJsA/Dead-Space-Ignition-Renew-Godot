extends RefCounted

const SIZE := Vector2i(1280,720)
const LiveBloom = preload("res://act13_live_bloom.gd")
const DRAW_SHADER := """
shader_type canvas_item;
render_mode unshaded, %s;
uniform sampler2D atlas : repeat_disable, filter_linear;
uniform vec4 uv_clamp;
void fragment() { COLOR *= texture(atlas, clamp(UV,uv_clamp.xz,uv_clamp.yw)); }
"""
const COPY_SHADER := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
void fragment() { COLOR = texture(TEXTURE,UV); }
"""
const PRESENT_SHADER := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform bool grade = false;
uniform sampler2D lookup: repeat_disable, filter_nearest;
void fragment() {
	vec4 raw = texture(TEXTURE,UV);
	ivec3 index = ivec3(floor(clamp(raw.rgb,0.,1.)*255.0+0.5));
	vec3 color = vec3(texelFetch(lookup,ivec2(index.r,0),0).r,
		texelFetch(lookup,ivec2(index.g,0),0).r,texelFetch(lookup,ivec2(index.b,0),0).r);
	COLOR = vec4(grade ? color : raw.rgb, raw.a);
}
"""

var output: SubViewport
var backdrop: SubViewport
var _atlas: Dictionary
var _backdrop_draws := PackedByteArray()
var _shaders: Array[Shader] = []
var _nodes: Array[MeshInstance2D] = []
var _node_words: Array[PackedByteArray] = []
var _node_binding: Array[Vector2i] = []
var _material := ShaderMaterial.new()
var _regular_material: Material
var _bloom: LiveBloom
var _capture_layer: TextureRect
var _host: Node
var active := false

func configure(host: Node, capture_layer: TextureRect, bloom: LiveBloom, root: String) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("atlas.json")))
	if (not manifest is Dictionary or manifest.get("schema") != 1
			or not manifest.get("assets") is Array or manifest.assets.size() != 9):
		return false
	var formats := {71: Image.FORMAT_DXT1, 74: Image.FORMAT_DXT3, 77: Image.FORMAT_DXT5}
	for record: Dictionary in manifest.assets:
		var atlas_id := int(record.id)
		var name: String = record.asset
		var path := root.path_join(name)
		if (atlas_id < 1 or atlas_id > 9 or _atlas.has(atlas_id) or name.get_file() != name
				or record.width != 2048 or record.height != 2048 or not formats.has(int(record.dxgi))
				or FileAccess.get_sha256(path) != record.sha256):
			return false
		var blocks := FileAccess.get_file_as_bytes(path)
		var bytes := 2048 * 2048 / 2 if record.dxgi == 71 else 2048 * 2048
		if blocks.size() != bytes:
			return false
		var image := Image.create_from_data(2048,2048,false,formats[int(record.dxgi)],blocks)
		if image.is_empty() or (OS.has_feature("android") and image.decompress() != OK):
			return false
		var texture := ImageTexture.create_from_image(image)
		if texture == null:
			return false
		_atlas[atlas_id] = texture
	for mode: String in ["blend_mix","blend_add"]:
		var shader := Shader.new()
		shader.code = DRAW_SHADER % mode
		_shaders.append(shader)
	_host = host
	_bloom = bloom
	_capture_layer = capture_layer
	_regular_material = capture_layer.material
	var gamma := bloom.presentation_lookup()
	_material.shader = Shader.new()
	_material.shader.code = PRESENT_SHADER
	_material.set_shader_parameter("grade", gamma != null)
	_material.set_shader_parameter("lookup", gamma)
	output = _viewport()
	host.add_child(output)
	backdrop = _viewport()
	_bloom.output.add_child(backdrop)
	var screen := TextureRect.new()
	screen.size = Vector2(SIZE)
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	screen.texture = _bloom.output.get_texture()
	var copy := ShaderMaterial.new()
	copy.shader = Shader.new()
	copy.shader.code = COPY_SHADER
	screen.material = copy
	output.add_child(screen)
	return true

func _viewport() -> SubViewport:
	var view := SubViewport.new()
	view.size = SIZE
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return view

func validate(packet: PackedByteArray, revision: int) -> Array[Dictionary]:
	if (packet.size() < 24 or packet.decode_u32(0) != 0x31444941
			or packet.decode_u32(4) != packet.size() or packet.decode_u64(8) != revision):
		return []
	var count := packet.decode_u32(16)
	var backgrounds := packet.decode_u32(20)
	if backgrounds < 1 or backgrounds > 2 or count < backgrounds or count > 20:
		return []
	var offset := 24
	var rows: Array[Dictionary] = []
	var vertex_total := 0
	for index in count:
		if offset + 16 > packet.size():
			return []
		var atlas := packet.decode_u32(offset)
		var mode := packet.decode_u32(offset+4)
		var vertices := packet.decode_u32(offset+8)
		if (not _atlas.has(atlas) or mode > 1 or vertices < 4 or vertices > 96 or vertices % 4 != 0
				or packet.decode_u32(offset+12) != 0):
			return []
		var is_backdrop := index < backgrounds
		if (is_backdrop and (atlas != index+1 or mode != 0 or vertices != 4)) or (not is_backdrop and atlas <= 2):
			return []
		offset += 16
		vertex_total += vertices
		if vertex_total > 384 or offset + vertices*48 > packet.size():
			return []
		rows.append({"atlas":atlas,"mode":mode,"count":vertices,"offset":offset,"backdrop":is_backdrop})
		offset += vertices*48
	if offset != packet.size():
		return []
	return rows

func apply(packet: PackedByteArray, rows: Array[Dictionary], shade: Dictionary,
		campaign_room: Texture2D = null, room_is_shaded := false) -> void:
	if not active:
		active = true
		var bloom: SubViewport = _bloom.output
		bloom.reparent(output)
		_capture_layer.texture = output.get_texture()
		_capture_layer.material = _material
	var idx := 0
	for draw: Dictionary in rows:
		var target := backdrop if draw.backdrop else output
		for quad in range(0,draw.count,4):
			var node: MeshInstance2D
			if idx < _nodes.size():
				node = _nodes[idx]
				if node.get_parent() != target:
					node.reparent(target,false)
			else:
				node = MeshInstance2D.new()
				node.material = ShaderMaterial.new()
				target.add_child(node)
				_nodes.append(node)
				_node_words.append(PackedByteArray())
				_node_binding.append(Vector2i.ZERO)
			var start: int = draw.offset + quad*48
			var words := packet.slice(start,start+192)
			var binding := Vector2i(draw.atlas,draw.mode)
			if words != _node_words[idx] or binding != _node_binding[idx]:
				_draw_quad(node, packet, start, draw.atlas, draw.mode)
				_node_words[idx] = words
				_node_binding[idx] = binding
			node.z_index = idx + 1
			node.show()
			idx += 1
	for rest in range(idx,_nodes.size()):
		_nodes[rest].hide()
	var alpha: PackedByteArray = shade.alpha
	var opacity := Vector4.ZERO if room_is_shaded else Vector4(alpha[0], alpha[1], alpha[2], alpha[3]) / 255.0
	_bloom.set_intro_backdrop(campaign_room if campaign_room != null else backdrop.get_texture(),
		shade.rectangle, opacity, campaign_room != null)
	# The shade is applied in the following pass, independent of the backdrop draws.
	var last_backdrop: Dictionary = rows[packet.decode_u32(20) - 1]
	var backdrop_draws := packet.slice(24, int(last_backdrop.offset) + int(last_backdrop.count) * 48)
	if backdrop_draws != _backdrop_draws:
		_backdrop_draws = backdrop_draws
		backdrop.render_target_update_mode = SubViewport.UPDATE_ONCE
	output.render_target_update_mode = SubViewport.UPDATE_ONCE

func _draw_quad(node: MeshInstance2D, packet: PackedByteArray, offset: int, atlas: int, mode: int) -> void:
	var positions := PackedVector2Array()
	var coordinates := PackedVector2Array()
	var colors := PackedColorArray()
	for vertex in 4:
		var at := offset + vertex*48
		positions.append(Vector2(packet.decode_float(at),packet.decode_float(at+4)) + Vector2(0.5,0.5))
		coordinates.append(Vector2(packet.decode_float(at+12),packet.decode_float(at+16)))
		var value := packet.decode_u32(at+20)
		colors.append(Color8((value>>16)&255,(value>>8)&255,value&255,(value>>24)&255))
	var desc := []
	desc.resize(Mesh.ARRAY_MAX)
	desc[Mesh.ARRAY_VERTEX] = positions
	desc[Mesh.ARRAY_TEX_UV] = coordinates
	desc[Mesh.ARRAY_COLOR] = colors
	desc[Mesh.ARRAY_INDEX] = PackedInt32Array([0,1,3,1,2,3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,desc)
	node.mesh = mesh
	var material := node.material as ShaderMaterial
	material.shader = _shaders[mode]
	material.set_shader_parameter("atlas",_atlas[atlas])
	material.set_shader_parameter("uv_clamp",Vector4(packet.decode_float(offset+24),
		packet.decode_float(offset+28),packet.decode_float(offset+32),packet.decode_float(offset+36)))

func finish() -> void:
	if not active:
		return
	active = false
	_backdrop_draws = PackedByteArray()
	var bloom: SubViewport = _bloom.output
	bloom.reparent(_host)
	_bloom.restore_backdrop()
	_capture_layer.texture = bloom.get_texture()
	_capture_layer.material = _regular_material

func dispose() -> void:
	finish()
	if is_instance_valid(backdrop):
		backdrop.queue_free()
	if is_instance_valid(output):
		output.queue_free()
	_atlas.clear()
	_nodes.clear()
