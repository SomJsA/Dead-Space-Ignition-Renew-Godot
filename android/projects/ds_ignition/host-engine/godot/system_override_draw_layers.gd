extends RefCounted

const GRID_SHADER := preload("res://system_override_display_grid.gdshader")
const PANEL_SHADER := preload("res://system_override_display_panel.gdshader")
const CABINET_SHADER := preload("res://system_override_display_cabinet.gdshader")
const QUAD_ORDER := [0, 1, 3, 2]

const SHADER := preload("res://system_override_verified_draw.gdshader")

static func projection(rows: Array) -> Projection:
	var columns: Array[Vector4] = []
	for row: Array in rows:
		columns.append(Vector4(row[0], row[1], row[2], row[3]))
	return Projection(columns[0], columns[1], columns[2], columns[3])

static func mesh(draw: Dictionary) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices := PackedVector3Array()
	var texcoords := PackedVector2Array()
	for xyz: Array in draw.xyz:
		vertices.append(Vector3(xyz[0], xyz[1], xyz[2]))
	for uv: Array in draw.uv:
		texcoords.append(Vector2(uv[0], uv[1]))
	if draw.has("normals"):
		var normals := PackedVector3Array()
		for value: Array in draw.normals:
			normals.append(Vector3(value[0],value[1],value[2]))
		arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = texcoords
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(draw.triangles)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func display_viewport(parent: Node, size: Vector2i) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	parent.add_child(viewport)
	return viewport

static func textures(folder: String) -> Dictionary:
	var textures := {}
	for name in ["foreground.dds", "cabinet.dds", "panel.dds", "grid-1024.dds"]:
		var image := read_dds(folder.path_join(name))
		if image == null:
			return {}
		textures[name] = ImageTexture.create_from_image(image)
	var rgba := FileAccess.get_file_as_bytes(folder.path_join("grid-256.rgba"))
	if rgba.size() != 256 * 256 * 4:
		return {}
	textures["grid-256.rgba"] = ImageTexture.create_from_image(Image.create_from_data(256, 256, false, Image.FORMAT_RGBA8, rgba))
	return textures

static func read_dds(path: String) -> Image:
	var image := Image.new()
	if image.load_dds_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
		return null
	if OS.has_feature("android") and image.is_compressed() and image.decompress() != OK:
		return null
	return image

static func tile(tile: Dictionary, atlas: Texture2D) -> Polygon2D:
	var polygon := Polygon2D.new()
	var points := PackedVector2Array()
	var texcoords := PackedVector2Array()
	var colors := PackedColorArray()
	for at: int in QUAD_ORDER:
		points.append(point(tile.xy[at]))
		texcoords.append(point(tile.uv[at]) * atlas.get_size())
		colors.append(color(tile.color[at]))
	polygon.polygon = points
	polygon.uv = texcoords
	polygon.vertex_colors = colors
	polygon.texture = atlas
	polygon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var material := ShaderMaterial.new()
	material.shader = GRID_SHADER
	var uv: Array = tile.uv_clamp
	material.set_shader_parameter("atlas_bounds", Vector4(uv[0], uv[1], uv[2], uv[3]))
	polygon.material = material
	return polygon

static func panel_mesh(part: Dictionary) -> ArrayMesh:
	var data := mesh(part).surface_get_arrays(0)
	var uv := PackedVector2Array()
	var colors := PackedColorArray()
	for pair: Array in part.uv2:
		uv.append(point(pair))
	for tint: Array in part.colors:
		colors.append(color(tint))
	data[Mesh.ARRAY_TEX_UV2] = uv
	data[Mesh.ARRAY_COLOR] = colors
	var panel := ArrayMesh.new()
	panel.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return panel

static func material(shader: Shader, clip: Projection, texture: Texture2D, gain: float,
		pixel_center := Vector2.ZERO) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("original_camera_clip", clip)
	material.set_shader_parameter("original_pixel_center", pixel_center)
	material.set_shader_parameter("zero_to_one_clip", RenderingServer.get_current_rendering_method() != "gl_compatibility")
	material.set_shader_parameter("original_material", texture)
	material.set_shader_parameter("fragment_gain", gain)
	return material

static func color(channels: Array) -> Color:
	return Color(channels[0], channels[1], channels[2], channels[3])

static func point(xy: Array) -> Vector2:
	return Vector2(xy[0], xy[1])
