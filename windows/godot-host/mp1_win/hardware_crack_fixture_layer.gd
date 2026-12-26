extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const Optics := preload("res://act13_mirror_optics.gd")
const Feed := preload("res://act13_state_feed.gd")
const Mirrors := preload("res://mp1_win/act13_mirrors.gd")
const STAND := preload("res://hardware_crack_untextured_stands.gdshader")
const FIXED_POSE_MAGIC := 0x3146504d
const FIXED_POSE_COUNT := 4
const FIXED_POSE_HEADER := 16
const FIXED_POSE_RECORD := 12
const FIXED_PIVOT_MESH := "device-3b3690"

var _fixtures: Array[Dictionary] = []
var _live_pivots := {}
var _last_live_transforms := {}
var _live_grid := Vector2i.ZERO
var _live_camera: Projection
var live_swap := 0

func configure(root: String, course: String, grid: Vector2i, reference: Projection, target: SubViewport,
		component_assets: String, live_fixed := false, steady_room_receivers := false) -> bool:
	var model := root.path_join("fixtures.glb")
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("fixtures.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 or manifest.get("course") != course \
			or FileAccess.get_sha256(model) != manifest.get("model_sha256") \
			or not manifest.get("fixtures") is Array or not manifest.get("textures") is Dictionary:
		return false
	var dimensions: Variant = manifest.get("grid")
	if not dimensions is Array or dimensions.size() != 2 or Vector2i(int(dimensions[0]), int(dimensions[1])) != grid:
		return false
	var meshes := Geometry.import_meshes(model)
	var textures := {}
	for filename: String in manifest.textures:
		var path := root.path_join(filename)
		var row: Dictionary = manifest.textures[filename]
		if filename.get_file() != filename or FileAccess.get_sha256(path) != row.get("sha256"):
			return false
		var texture := Geometry.import_base_texture(path, int(row.get("mips", -1)))
		if texture == null:
			return false
		textures[filename] = texture
	var glyph := Shader.new()
	glyph.code = Optics.SHADER % [", blend_mix, depth_draw_never", "#define RECEIVER_GLYPH"]
	var ring := Shader.new()
	ring.code = Optics.SHADER % ["", "#define RING"]
	var carrier := Shader.new()
	carrier.code = Optics.SHADER % [", blend_mix, depth_draw_never", "#define CARRIER"]
	var scan := Shader.new()
	scan.code = Optics.SHADER % [", blend_add, depth_draw_never", "#define SCAN"]
	var optic := Shader.new()
	optic.code = Optics.SHADER % ["", "#define OPAQUE"]
	var shell := Shader.new()
	shell.code = Mirrors.MIRROR_SHADER
	var reflection := {} if steady_room_receivers else _reflections(component_assets.path_join("mirror"))
	var tile_types := [13, 14] if steady_room_receivers else [0, 4, 5, 6, 10]
	var prepared: Array[Dictionary] = []
	for row: Dictionary in manifest.fixtures:
		var mesh: Mesh = meshes.get(row.get("mesh"))
		var world: Array = row.get("world", [])
		var cell_data: Array = row.get("cell", [])
		if mesh == null or world.size() != 4 or cell_data.size() != 2:
			return false
		var cell := Vector2i(int(cell_data[0]), int(cell_data[1]))
		var tile_type := int(row.get("cell_type", 0))
		var emitter := int(row.get("emitter_kind", -1))
		if not Rect2i(Vector2i.ZERO, grid).has_point(cell) or tile_type not in tile_types \
				or (tile_type == 0 and emitter not in [0, 1]):
			return false
		var transform := Projection(Geometry.vector4(world[0]), Geometry.vector4(world[1]),
			Geometry.vector4(world[2]), Geometry.vector4(world[3]))
		var texture: Texture2D = textures.get(row.get("texture"))
		var material := ShaderMaterial.new()
		var node_transform := Transform3D.IDENTITY
		var clip := reference * transform
		var role: String = row.get("role", "")
		if steady_room_receivers and (role not in ["optic", "ring"] or emitter != -1):
			return false
		if live_fixed and (tile_type != 10 or role not in ["stand", "shell"]):
			return false
		var scan_phase := NAN
		if role == "glyph":
			if texture == null:
				return false
			material.shader = glyph
			material.render_priority = -2
			material.set_shader_parameter("opacity", row.get("opacity", 0.5))
			material.set_shader_parameter("source_texture", texture)
		elif role == "scan":
			scan_phase = float(row.get("phase", NAN))
			var opacity := float(row.get("opacity", NAN))
			if texture == null or not scan_phase >= 0.0 or scan_phase > 1.0 \
					or not opacity >= 0.0 or opacity > 1.0:
				return false
			material.shader = scan
			material.render_priority = -3
			material.set_shader_parameter("original_scan_phase", scan_phase)
			material.set_shader_parameter("opacity", opacity)
			material.set_shader_parameter("source_texture", texture)
		elif role == "optic":
			if texture == null:
				return false
			material.shader = optic
			material.set_shader_parameter("source_texture", texture)
		elif role == "ring":
			var tint: Array = row.get("tint", [])
			if tint.size() != 3 or not Geometry.vector3(tint).is_finite():
				return false
			material.shader = ring
			material.set_shader_parameter("ring_tint", Geometry.vector3(tint))
		elif role == "carrier":
			material.shader = carrier
			material.render_priority = -4
			Optics.bind_carrier_material(material, row.lighting)
		elif role == "stand":
			material.shader = STAND
			var lighting: Dictionary = row.lighting
			for key: String in ["ambient", "tint"]:
				material.set_shader_parameter(key, Geometry.vector3(lighting[key]))
			if lighting.has("emission"):
				var emission := Geometry.vector3(lighting.emission)
				if not emission.is_finite():
					return false
				material.set_shader_parameter("emission", emission)
			_bind_directions(material, lighting, "directions")
		elif role == "shell":
			if texture == null or not reflection.has(row.reflection):
				return false
			material.shader = shell
			var lighting: Dictionary = row.lighting
			lighting["directional"] = lighting.directions
			Geometry.set_material_lights(material, lighting)
			material.set_shader_parameter("normal_correction", Basis.IDENTITY)
			material.set_shader_parameter("original_base", texture)
			material.set_shader_parameter("original_detail", reflection.detail)
			material.set_shader_parameter("reflection_map", reflection[row.reflection])
			material.set_shader_parameter("base_tint", lighting.base_tint)
			material.set_shader_parameter("detail_gain", lighting.detail_gain)
			node_transform = Transform3D(Basis(_xyz(transform.x), _xyz(transform.y), _xyz(transform.z)), _xyz(transform.w))
			clip = reference
		else:
			return false
		material.set_shader_parameter("original_clip", clip)
		var cell_index := cell.y * grid.x + cell.x
		var prepared_row := {"cell": cell_index, "type": tile_type, "mesh": mesh,
			"material": material, "transform": node_transform, "emitter": emitter, "scan": is_finite(scan_phase)}
		if live_fixed:
			var captured_pose := Transform3D(Basis(_xyz(transform.x), _xyz(transform.y), _xyz(transform.z)), _xyz(transform.w))
			if not captured_pose.is_finite():
				return false
			prepared_row["live_world"] = captured_pose
			prepared_row["live_stand"] = role == "stand"
			if role == "stand":
				prepared_row["live_lights"] = {"directions": row.lighting.directions,
					"point_positions": row.lighting.point_positions}
			if row.get("mesh") == FIXED_PIVOT_MESH:
				if _live_pivots.has(cell_index):
					return false
				_live_pivots[cell_index] = captured_pose
		prepared.append(prepared_row)
	if live_fixed:
		if prepared.size() != FIXED_POSE_COUNT * 8 or _live_pivots.size() != FIXED_POSE_COUNT:
			return false
		var group_counts := {}
		for row in prepared:
			if not _live_pivots.has(row.cell):
				return false
			group_counts[row.cell] = int(group_counts.get(row.cell, 0)) + 1
		if group_counts.values().any(func(count: int) -> bool: return count != 8):
			return false
		_live_grid = grid
		_live_camera = reference
	for row: Dictionary in prepared:
		var node := MeshInstance3D.new()
		node.mesh = row.mesh
		node.transform = row.transform
		node.material_override = row.material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.extra_cull_margin = 10000.0
		node.hide()
		target.add_child(node)
		var fixture := {"node": node, "cell": row.cell, "type": row.type, "emitter": row.emitter, "scan": row.scan}
		if live_fixed:
			fixture["live_world"] = row.live_world
			fixture["live_stand"] = row.live_stand
			if row.live_stand:
				fixture["live_lights"] = row.live_lights
		_fixtures.append(fixture)
	return not _fixtures.is_empty()

func present(state: Dictionary) -> void:
	var cells: PackedByteArray = state.board_cells
	var phase: float = state.draw_swap.get("receiver_scan_phase", NAN)
	var sources := {}
	for emitter: Dictionary in state.emitters:
		if emitter.kind in [0, 1] and not emitter.legs.is_empty():
			sources[emitter.kind] = true
	for fixture: Dictionary in _fixtures:
		var offset: int = fixture.cell * Feed.CELL_SIZE
		fixture.node.visible = sources.has(fixture.emitter) if fixture.emitter >= 0 \
			else offset < cells.size() and cells[offset] == fixture.type
		if fixture.node.visible and fixture.scan and is_finite(phase):
			fixture.node.material_override.set_shader_parameter("original_scan_phase", phase)

func show_steady_room_receivers() -> void:
	for fixture: Dictionary in _fixtures:
		fixture.node.show()

func present_fixed_pose(raw: PackedByteArray) -> bool:
	if (_live_grid == Vector2i.ZERO or raw.size() != FIXED_POSE_HEADER + FIXED_POSE_COUNT * FIXED_POSE_RECORD
			or raw.decode_u32(0) != FIXED_POSE_MAGIC or raw.decode_u32(8) != FIXED_POSE_COUNT or raw.decode_u32(12) != 0):
		return false
	var swap := raw.decode_u32(4)
	if swap <= live_swap:
		return false
	var transforms := {}
	for index in range(FIXED_POSE_COUNT):
		var at := FIXED_POSE_HEADER + index * FIXED_POSE_RECORD
		var column := raw.decode_u32(at)
		var row := raw.decode_u32(at + 4)
		var yaw := raw.decode_float(at + 8)
		if (column >= _live_grid.x or row >= _live_grid.y or not is_finite(yaw)
				or absf(yaw) > PI + 0.00001):
			return false
		var cell := row * _live_grid.x + column
		if not _live_pivots.has(cell) or transforms.has(cell):
			return false
		var pivot: Transform3D = _live_pivots[cell]
		var baseline := atan2(pivot.basis.x.y, pivot.basis.x.x)
		var basis := Basis(Vector3.BACK, yaw - baseline)
		transforms[cell] = Transform3D(basis, pivot.origin - basis * pivot.origin)
	live_swap = swap
	if transforms == _last_live_transforms:
		return false
	_last_live_transforms = transforms
	for fixture: Dictionary in _fixtures:
		var turn: Transform3D = transforms[fixture.cell]
		var world: Transform3D = turn * fixture.live_world
		var node: MeshInstance3D = fixture.node
		if fixture.live_stand:
			var material := node.material_override as ShaderMaterial
			material.set_shader_parameter("original_clip", _live_camera * Projection(world))
			var world_to_local := turn.basis.transposed()
			for parameter: String in fixture.live_lights:
				var vectors: Array[Vector3] = []
				for baseline_vector: Array in fixture.live_lights[parameter]:
					vectors.append(world_to_local * Geometry.vector3(baseline_vector))
				material.set_shader_parameter(parameter, vectors)
		else:
			node.transform = world
		node.show()
	return true

static func _reflections(root: String) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("mirror-material.json")))
	if not manifest is Dictionary or not manifest.get("authored_cube") is Dictionary or not manifest.get("scene_cubes") is Dictionary:
		return {}
	var detail := Geometry.read_dds_cube(root, manifest.authored_cube.faces, 256, 8)
	if detail == null:
		return {}
	var result := {"detail": detail}
	for name: String in ["component", "shell"]:
		var data: Dictionary = manifest.scene_cubes.get(name, {})
		var path := root.path_join("mirror-environment-%s.rgba" % name)
		if int(data.get("size", 0)) != 64 or FileAccess.get_sha256(path) != data.get("sha256"):
			return {}
		var cube := Geometry.cubemap_from_rgba(FileAccess.get_file_as_bytes(path), 64)
		if cube == null:
			return {}
		result[name] = cube
	return result

static func _bind_directions(material: ShaderMaterial, lights: Dictionary, direction_key: String) -> void:
	for field: String in [direction_key, "directional_colors", "point_positions", "point_scales", "point_colors"]:
		var vectors: Array[Vector3] = []
		for vector: Array in lights[field]:
			vectors.append(Geometry.vector3(vector))
		material.set_shader_parameter(field, vectors)

static func _xyz(column: Vector4) -> Vector3:
	return Vector3(column.x, column.y, column.z)
