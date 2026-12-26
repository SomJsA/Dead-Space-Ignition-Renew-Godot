extends RefCounted

const Raster := preload("res://trace_route_scene_surface.gdshader")
const LeftBacking := preload("res://trace_route_left_backing.gdshader")
const CabinetSurface := preload("res://trace_route_cabinet_surface.gdshader")
const HudEmission := preload("res://trace_route_hud_emission.gdshader")
const HudToolShade := preload("res://trace_route_hud_tool_shade.gdshader")
const LeftRailGlow := preload("res://trace_route_left_rail_glow.gdshader")
const HudIcon := preload("res://trace_route_hud_icon.gdshader")
const FieldGlobe := preload("res://trace_route_field_globe.gdshader")
const FieldTexturedDraws := preload("res://trace_route_field_textured_draws.gd")
const FieldRodCaps := preload("res://trace_route_field_rod_caps.gd")
const FieldTrailParticles := preload("res://trace_route_field_trail_particles.gd")
const OpeningWorld := preload("res://trace_route_opening_world.gd")
const FieldEffects := preload("res://trace_route_field_effects.gd")
const FieldLines := preload("res://trace_route_field_lines.gdshader")
const FieldCircuitShader := preload("res://trace_route_field_circuit.gdshader")
const OpeningColoredMesh := preload("res://trace_route_opening_colored_mesh.gd")
const FieldDigits := preload("res://trace_route_field_digits.gd")
const FieldLabel := preload("res://trace_route_field_label.gdshader")
const FieldSigns := preload("res://trace_route_field_signs.gd")
const FieldTerrain := preload("res://trace_route_field_terrain.gdshader")
const FieldPlayer := preload("res://trace_route_field_player.gdshader")
const RightCore := preload("res://trace_route_right_core.gdshader")
const RightGlow := preload("res://trace_route_right_glow.gdshader")
const FieldMatte := preload("res://trace_route_field_matte.gdshader")
const FieldPanel := preload("res://trace_route_field_panel.gd")
const FieldRefraction := preload("res://trace_route_field_refraction.gd")
const CabinetTrim := preload("res://trace_route_cabinet_trim.gdshader")
const CabinetStrips := preload("res://trace_route_cabinet_strips.gd")
const CabinetTrack := preload("res://trace_route_cabinet_track.gd")
const CabinetBloom := preload("res://trace_route_cabinet_bloom.gd")
const CabinetRim := preload("res://trace_route_cabinet_rim.gd")
const CabinetProgress := preload("res://trace_route_cabinet_progress.gd")
const FieldSparks := preload("res://trace_route_field_sparks.gd")
const FieldBloom := preload("res://trace_route_field_bloom.gd")
const Geometry := preload("res://act13_captured_geometry.gd")
const OUTPUT_SIZE := Vector2i(1280, 720)
const PLATE_SLOTS := [2, 3]
const HUD_FIRST_SLOT := 6
const HUD_END_SLOT := 12
const ICON_FIRST_SLOT := 16
const BUTTON_FIRST_SLOT := 20
const GLYPH_FIRST_SLOT := 24
const GLOBE_FIRST_SLOT := 32
const TERRAIN_FIRST_SLOT := 34
const FIELD_PLAYER_SLOT := 36
const RIGHT_CORE_SLOT := 37
const RIGHT_GLOW_SLOT := 38
const CABINET_END_FIRST_SLOT := 40
const FIELD_MATTE_SLOT := 42
const MASKED_CABINET_SLOT := 43
const CABINET_TRIM_SLOT := 45
const RIM_DEPTH_FIRST_SLOT := 49
const PROGRESS_DEPTH_SLOT := 54
const DETAILS_DEPTH_FIRST_SLOT := 55
const OPAQUE_HOUSING_SLOTS := [0, 1, 4, 5, 12, 13, 14, 15, 40, 41]
const CABINET_DEPTH_SLOTS := [0, 1, 4, 5, 40, 41, 43, 44, 45, 46, 47, 48]
const FIELD_MATTE_SIZE := Vector2i(820, 536)
const RIGHT_GLOW_X := 1088.0
const RIGHT_GLOW_SIZE := Vector2i(64, 720)
const BUTTON_CROP := Rect2i(180, 192, 112, 388)
const HUD_SHADE_CROP := Rect2i(48, 72, 242, 532)
const LEFT_BACKING_SIZE := Vector2i(320, OUTPUT_SIZE.y)
const HOUSING_PARAMETERS := ["base_layer", "detail_layer", "base_normal", "detail_normal", "reflection_weight"]

var _viewport: SubViewport
var _left_backing_viewport: SubViewport
var _left_backing_active := false
var _hud_viewport: SubViewport
var _hud_bevel: Array[MeshInstance3D] = []
var _hud_shade_viewport: SubViewport
var _hud_shade: Array[MeshInstance3D] = []
var _icon_viewport: SubViewport
var _glyph_viewport: SubViewport
var _terrain_viewport: SubViewport
var _field_player_viewport: SubViewport
var _player_effects: FieldEffects
var _field_speed_icons: FieldTexturedDraws
var _field_halo: FieldTexturedDraws
var _field_item_numbers: FieldTexturedDraws
var _field_rod_light: FieldTexturedDraws
var _field_rod_caps: FieldRodCaps
var _field_trail_particles: FieldTrailParticles
var _field_shimmer_particles: FieldTrailParticles
var _opening_world: OpeningWorld
var _player_effect_center := Vector2.ZERO
var _right_glow_viewport: SubViewport
var _right_glow_blockers: Array[MeshInstance3D]
var _field_matte_viewport: SubViewport
var _field_world_viewport: SubViewport
var _field_panel: FieldPanel
var _field_refraction: FieldRefraction
var _cabinet_bloom: CabinetBloom
var _cabinet_rim: CabinetRim
var _cabinet_progress: CabinetProgress
var _cabinet_strips: CabinetStrips
var _cabinet_track: CabinetTrack
var _field_matte_origin := Vector2.ZERO
var _field_player_origin := Vector2.ZERO
var _field_rivals: Dictionary[int, MeshInstance3D] = {}
var _rival_atlases: Dictionary[String, Texture2D] = {}
var _active_rival_slots: Array[int] = []
var _field_lines: MeshInstance3D
var _field_circuit_nodes: Array[OpeningColoredMesh] = []
var _field_circuit_meshes: Dictionary[String, ArrayMesh] = {}
var _native_line_decoder := false
var _field_digits: FieldDigits
var _field_label: MeshInstance3D
var _field_signs: FieldSigns
var _button_glyph_atlases: Array[Texture2D]
var _field_sparks: FieldSparks
var _field_bloom: FieldBloom
var _glow_line_mesh: ArrayMesh
var _glow_line_clip: Projection
var _hud_active := false
var _left_rail_glow: Array[MeshInstance3D] = []
var _icons_active := false
var _glyphs_active := false
var _terrain_active := false
var _field_player_active := false
var _right_glow_active := false
var _field_matte_active := false
var _bindings: Array[Dictionary] = []
var _counter_texture: Texture2D
var _counter_has_mipmaps := false
var _counter_bindings: Array[Dictionary] = []

func configure(parent: Node, folder: String) -> bool:
	_native_line_decoder = ClassDB.class_exists("HleigTraceRouteFeed") and ClassDB.class_has_method("HleigTraceRouteFeed", "decode_line_stream")
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("scene-bindings.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 or not manifest.get("draws") is Array:
		return false
	if manifest.draws.size() not in [4, 6, 9, 12, 20, 24, 32, 34, 36, 37, 38, 40, 42, 43, 45, 49] or manifest.get("textures", []).size() != HOUSING_PARAMETERS.size():
		return false
	var glb_path := folder.path_join("scene-meshes.glb")
	if FileAccess.get_sha256(glb_path) != manifest.get("mesh_sha256"):
		return false
	var meshes := Geometry.import_meshes(glb_path)
	var textures := _read_layers(folder, "scene-surface-%d.dds", manifest.textures, HOUSING_PARAMETERS.size())
	if textures.is_empty():
		return false
	var cube_path := folder.path_join("scene-environment.rgba")
	if FileAccess.get_sha256(cube_path) != manifest.get("environment_sha256"):
		return false
	var cube := Geometry.cubemap_from_rgba(FileAccess.get_file_as_bytes(cube_path), 64)
	if cube == null:
		return false
	var hud_textures: Array[Texture2D] = []
	if manifest.draws.size() > HUD_FIRST_SLOT:
		hud_textures = _read_layers(folder, "scene-hud-%d.dds", manifest.get("hud_textures", []), 3)
		if hud_textures.is_empty():
			return false
	var icon_textures: Array[Texture2D] = []
	if manifest.draws.size() > ICON_FIRST_SLOT:
		icon_textures = _read_layers(folder, "scene-icon-%d.dds", manifest.get("icon_textures", []), 3)
		if icon_textures.is_empty():
			return false
	var firewall_active := _read_texture(folder.path_join("scene-hud-firewall-active.dds"),
		manifest.get("firewall_icon_atlas_sha256", ""))
	var button_texture: Texture2D
	if manifest.draws.size() > BUTTON_FIRST_SLOT:
		button_texture = _read_texture(folder.path_join("scene-buttons.dds"), manifest.get("button_texture", ""))
		if button_texture == null:
			return false
	var glyph_textures: Array[Texture2D] = []
	if manifest.draws.size() > GLYPH_FIRST_SLOT:
		glyph_textures = _read_layers(folder, "scene-button-glyph-%d.dds", manifest.get("button_glyph_textures", []), 3)
		if glyph_textures.is_empty():
			return false
		_button_glyph_atlases = glyph_textures
	var globe_textures: Array[Texture2D] = []
	if manifest.draws.size() > GLOBE_FIRST_SLOT:
		globe_textures = _read_layers(folder, "scene-field-globe-%d.dds", manifest.get("field_globe_textures", []), 2)
		if globe_textures.is_empty():
			return false
	var terrain_texture: Texture2D
	if manifest.draws.size() > TERRAIN_FIRST_SLOT:
		terrain_texture = _read_texture(folder.path_join("scene-field-terrain.dds"), manifest.get("field_terrain_texture", ""))
		if terrain_texture == null:
			return false
	var player_texture: Texture2D
	if manifest.draws.size() > FIELD_PLAYER_SLOT:
		player_texture = _read_texture(folder.path_join("scene-field-player.dds"), manifest.get("field_player_texture", ""))
		if player_texture == null:
			return false
	var right_glow_texture: Texture2D
	if manifest.draws.size() > RIGHT_GLOW_SLOT:
		right_glow_texture = _read_texture(folder.path_join("scene-right-glow.dds"), manifest.get("right_glow_texture", ""))
		if right_glow_texture == null:
			return false
	var matte_texture: Texture2D
	if manifest.draws.size() > FIELD_MATTE_SLOT:
		matte_texture = _read_texture(folder.path_join("scene-field-matte.dds"), manifest.get("field_matte_texture", ""))
		if matte_texture == null:
			return false
	var cabinet_textures: Array[Texture2D] = []
	if manifest.draws.size() > MASKED_CABINET_SLOT:
		cabinet_textures = _read_layers(folder, "scene-cabinet-%d.dds", manifest.get("cabinet_textures", []), 6)
		if cabinet_textures.is_empty() or not manifest.get("cabinet_lighting") is Dictionary:
			return false
	var trim_texture: Texture2D
	var trim_cube: Cubemap
	if manifest.draws.size() > CABINET_TRIM_SLOT:
		trim_texture = _read_texture(folder.path_join("scene-cabinet-trim.dds"), manifest.get("cabinet_trim_texture", ""))
		var trim_cube_path := folder.path_join("scene-cabinet-trim-cube.rgba")
		if trim_texture == null or FileAccess.get_sha256(trim_cube_path) != manifest.get("cabinet_trim_environment"):
			return false
		trim_cube = Geometry.cubemap_from_rgba(FileAccess.get_file_as_bytes(trim_cube_path), 64)
		if trim_cube == null:
			return false
	var rival_texture: Texture2D
	if manifest.has("field_rival_texture"):
		rival_texture = _read_texture(folder.path_join("scene-field-rival.dds"), manifest.field_rival_texture)
	var label_mesh: Mesh
	var label_texture: Texture2D
	var label_source: Variant = manifest.get("field_label")
	if label_source is Dictionary:
		var path := folder.path_join("scene-field-label.glb")
		if not manifest.get("field_panel") is Dictionary or FileAccess.get_sha256(path) != label_source.get("mesh_sha256"):
			return false
		label_mesh = Geometry.import_meshes(path).get("surface_field_label")
		label_texture = _read_texture(folder.path_join("scene-field-label.dds"), label_source.get("atlas_sha256", ""))
		if label_mesh == null or label_texture == null:
			return false
	var digits: FieldDigits
	if manifest.get("field_digits") is Dictionary:
		digits = FieldDigits.new()
		if not digits.configure(folder, manifest.field_digits):
			digits.free()
			return false
	var viewport := _new_viewport(OUTPUT_SIZE)
	var field_world := viewport
	if manifest.get("field_panel") is Dictionary:
		var panel := FieldPanel.new()
		var panel_data: Dictionary = manifest.field_panel
		var mask := _read_texture(folder.path_join("scene-field-panel-mask.dds"), panel_data.get("mask_sha256", ""))
		var coverage := _read_texture(folder.path_join("scene-field-panel-coverage.dds"), panel_data.get("coverage_sha256", ""))
		if not panel.configure(viewport, panel_data, mask, coverage):
			viewport.free()
			if digits != null:
				digits.free()
			return false
		var refraction_manifest := folder.path_join("scene-field-refraction.json")
		if FileAccess.file_exists(refraction_manifest):
			var guide: Variant = JSON.parse_string(FileAccess.get_file_as_string(refraction_manifest))
			if guide is Dictionary:
				var atlas := _read_texture(folder.path_join("scene-field-refraction.dds"), guide.get("texture_sha256", ""))
				var source := FieldRefraction.new()
				if source.configure(guide, atlas):
					panel.add_render_input(source.viewport())
					_field_refraction = source
		var intro_manifest := folder.path_join("scene-field-intro-scan.json")
		if FileAccess.file_exists(intro_manifest):
			var intro: Variant = JSON.parse_string(FileAccess.get_file_as_string(intro_manifest))
			var path := folder.path_join("scene-field-intro-scan.glb")
			if intro is Dictionary and FileAccess.get_sha256(path) == intro.get("mesh_sha256", ""):
				var mesh: Mesh = Geometry.import_meshes(path).get("field_intro_scan")
				var atlas := _read_texture(folder.path_join("scene-field-intro-scan.dds"), intro.get("atlas_sha256", ""))
				if mesh != null and atlas != null:
					panel.bind_intro_scan(mesh, atlas)
		_field_panel = panel
		field_world = _new_viewport(OUTPUT_SIZE)
	var hud_viewport := _new_viewport(Vector2i(320, OUTPUT_SIZE.y)) if not hud_textures.is_empty() else null
	var icon_viewport := _new_viewport(Vector2i(640, OUTPUT_SIZE.y)) if not icon_textures.is_empty() else null
	var glyph_size := Vector2i(2 * BUTTON_CROP.size.x, BUTTON_CROP.size.y)
	var glyph_viewport := _new_viewport(glyph_size) if not glyph_textures.is_empty() else null
	var terrain_viewport := _new_viewport(Vector2i(1600, 518)) if terrain_texture != null else null
	var player_viewport := _new_viewport(Vector2i(64, 64)) if player_texture != null else null
	var effects: Dictionary = manifest.get("field_effects", {})
	if player_viewport != null and not effects.is_empty():
		var halo := _read_texture(folder.path_join("scene-field-spark.dds"), manifest.get("field_sparks", {}).get("texture_sha256", ""))
		var flash := _read_texture(folder.path_join("scene-field-pickup.dds"), effects.get("pickup_sha256", ""))
		if halo != null and flash != null:
			_player_effects = FieldEffects.new()
			_player_effects.set_player_materials(halo, flash)
			player_viewport.add_child(_player_effects)
		var arrows := _read_texture(folder.path_join("scene-field-speed-arrows.dds"), effects.get("speed_arrows_sha256", ""))
		if arrows != null and field_world != viewport:
			_field_speed_icons = FieldTexturedDraws.new()
			_field_speed_icons.configure([arrows])
			field_world.add_child(_field_speed_icons)
	var right_glow_viewport := _new_viewport(Vector2i(RIGHT_GLOW_SIZE.x * 4, RIGHT_GLOW_SIZE.y)) if right_glow_texture != null else null
	var matte_viewport := _new_viewport(FIELD_MATTE_SIZE) if matte_texture != null else null
	var backing_viewport := _new_viewport(LEFT_BACKING_SIZE) if RenderingServer.get_current_rendering_method() != "gl_compatibility" else null
	for i in range(manifest.draws.size()):
		var row: Dictionary = manifest.draws[i]
		var mesh: Mesh = meshes.get(row.get("mesh"))
		var cutout_cabinet := i >= MASKED_CABINET_SLOT and i < CABINET_TRIM_SLOT
		if cutout_cabinet and mesh != null:
			mesh = _cabinet_coverage_mesh(mesh, row.get("coverage_uv", []))
		if mesh == null or not row.has_all(["vertex_prefix", "vertex_bytes", "scissor"]):
			if field_world != viewport:
				field_world.free()
			viewport.free()
			if hud_viewport != null:
				hud_viewport.free()
			if icon_viewport != null:
				icon_viewport.free()
			if glyph_viewport != null:
				glyph_viewport.free()
			if terrain_viewport != null:
				terrain_viewport.free()
			if player_viewport != null:
				player_viewport.free()
			if right_glow_viewport != null:
				right_glow_viewport.free()
			if matte_viewport != null:
				matte_viewport.free()
			if backing_viewport != null:
				backing_viewport.free()
			if digits != null:
				digits.free()
			_bindings.clear()
			return false
		var material := ShaderMaterial.new()
		var hud := i >= HUD_FIRST_SLOT and i < HUD_END_SLOT
		var icon := i >= ICON_FIRST_SLOT and i < GLYPH_FIRST_SLOT
		var glyph := i >= GLYPH_FIRST_SLOT and i < GLOBE_FIRST_SLOT
		var globe := i >= GLOBE_FIRST_SLOT and i < TERRAIN_FIRST_SLOT
		var terrain := i >= TERRAIN_FIRST_SLOT and i < FIELD_PLAYER_SLOT
		var player := i == FIELD_PLAYER_SLOT
		var right_core := i == RIGHT_CORE_SLOT
		var right_glow := i >= RIGHT_GLOW_SLOT and i < CABINET_END_FIRST_SLOT
		var matte := i == FIELD_MATTE_SLOT
		var cabinet_housing := cutout_cabinet or i in OPAQUE_HOUSING_SLOTS
		material.shader = CabinetSurface if cabinet_housing else HudIcon if icon else HudEmission if hud or glyph else Raster
		material.set_shader_parameter("source_scissor", Geometry.vector4(row.scissor))
		if hud:
			material.set_shader_parameter("sum_guest_values", true)
			var scan := i < HUD_FIRST_SLOT + 2
			material.set_shader_parameter("scanner", scan)
			material.set_shader_parameter("base_layer", hud_textures[0 if scan else 2])
			material.set_shader_parameter("scan_layer", hud_textures[1])
		elif glyph:
			var layer := i - GLYPH_FIRST_SLOT
			material.set_shader_parameter("base_layer", glyph_textures[[0, 0, 0, 0, 1, 2, 2, 1][layer]])
			material.set_shader_parameter("viewport_crop", Vector4(BUTTON_CROP.position.x, BUTTON_CROP.position.y,
				BUTTON_CROP.size.x, BUTTON_CROP.size.y))
			material.set_shader_parameter("atlas_pane", Vector2(0 if layer < 4 else BUTTON_CROP.size.x, glyph_size.x))
		elif player:
			material.shader = FieldPlayer
			material.render_priority = -4
			material.set_shader_parameter("player_atlas", player_texture)
		elif terrain:
			material.shader = FieldTerrain
			material.set_shader_parameter("terrain_atlas", terrain_texture)
			material.set_shader_parameter("atlas_pane", float(i - TERRAIN_FIRST_SLOT))
		elif globe:
			material.shader = FieldGlobe
			material.render_priority = -8
			material.set_shader_parameter("surface_layer", globe_textures[0])
			material.set_shader_parameter("earth_layer", globe_textures[1])
		elif right_core:
			material.shader = RightCore
		elif right_glow:
			material.shader = RightGlow
			material.set_shader_parameter("glow_atlas", right_glow_texture)
			material.set_shader_parameter("pane", 2.0 * (i - RIGHT_GLOW_SLOT))
		elif matte:
			material.shader = FieldMatte
			material.set_shader_parameter("matte_atlas", matte_texture)
			material.set_shader_parameter("crop_extent", Vector2(FIELD_MATTE_SIZE))
		elif i >= CABINET_TRIM_SLOT:
			material.shader = CabinetTrim
			material.set_shader_parameter("trim_mask", trim_texture)
			material.set_shader_parameter("trim_reflection", trim_cube)
			material.render_priority = 2
		elif not icon:
			material.set_shader_parameter("mask_only", i in PLATE_SLOTS)
			if i in PLATE_SLOTS:
				material.render_priority = 1
		if material.shader in [Raster, CabinetSurface] and i not in PLATE_SLOTS:
			_bind_lights(material, manifest.cabinet_lighting if cutout_cabinet else manifest.lighting)
			for j in range(HOUSING_PARAMETERS.size()):
				var source_texture := cabinet_textures[[0, 1, 3, 4, 5][j]] if cutout_cabinet else textures[j]
				material.set_shader_parameter(HOUSING_PARAMETERS[j], source_texture)
			material.set_shader_parameter("environment_map", cube)
			if cutout_cabinet:
				material.set_shader_parameter("cabinet_coverage", cabinet_textures[2])
				material.set_shader_parameter("cutout_cabinet", true)
		var target := right_glow_viewport if right_glow else player_viewport if player else terrain_viewport if terrain else glyph_viewport if glyph else icon_viewport if icon else hud_viewport if hud else viewport
		if matte:
			target = matte_viewport
		elif globe:
			target = field_world
		elif backing_viewport != null and i in PLATE_SLOTS:
			material.shader = LeftBacking
			material.set_shader_parameter("source_scissor", Geometry.vector4(row.scissor))
			target = backing_viewport
		var binding := {"mesh": _add_mesh(target, mesh, material),
			"material": material, "source": row}
		if icon:
			var button := i >= BUTTON_FIRST_SLOT
			var texture_index := 0 if button else int([0, 1, 1, 2][i - ICON_FIRST_SLOT])
			material.set_shader_parameter("icon_layer", button_texture if button else icon_textures[texture_index])
			material.set_shader_parameter("button_ring", button)
			if i in [17, 18] and firewall_active != null:
				binding.firewall_active = firewall_active
				binding.firewall_inactive = icon_textures[texture_index]
			var coverage := material.duplicate() as ShaderMaterial
			coverage.set_shader_parameter("coverage_pass", true)
			binding.coverage = _add_mesh(icon_viewport, mesh, coverage)
			binding.coverage_material = coverage
		elif right_glow:
			var coverage := material.duplicate() as ShaderMaterial
			coverage.set_shader_parameter("coverage_pass", true)
			binding.coverage = _add_mesh(right_glow_viewport, mesh, coverage)
			binding.coverage_material = coverage
		_bindings.append(binding)
	if manifest.get("field_lines", false) == true:
		var material := ShaderMaterial.new()
		material.shader = FieldLines
		_field_lines = _add_mesh(field_world, null, material)
	if digits != null:
		field_world.add_child(digits)
		_field_digits = digits
	if label_mesh != null:
		var material := ShaderMaterial.new()
		material.shader = FieldLabel
		material.render_priority = 14
		material.set_shader_parameter("label_atlas", label_texture)
		_field_label = _add_mesh(field_world, label_mesh, material)
		_field_label.hide()
	if FileAccess.file_exists(folder.path_join("scene-field-signs.json")):
		var signs := FieldSigns.new()
		if signs.configure(field_world, folder):
			_field_signs = signs
	parent.add_child(viewport)
	_viewport = viewport
	if backing_viewport != null:
		parent.add_child(backing_viewport)
		_left_backing_viewport = backing_viewport
	if field_world != viewport:
		_field_panel.add_render_input(field_world)
		_field_world_viewport = field_world
		_opening_world = _load_opening_world(folder, manifest.get("opening_world", {}), field_world)
		_field_item_numbers = _load_item_numbers(folder, manifest.get("field_item_numbers", {}), field_world)
		var rod_caps := _load_rod_lights(folder, manifest.get("field_rod_light", {}), field_world)
		var head_halos: Array[Mesh] = []
		var head_halo_atlas: Texture2D
		var halo_source: Dictionary = manifest.get("field_halo", {})
		var halo_mesh_path := folder.path_join("scene-field-halo.glb")
		if halo_source.has_all(["mesh_sha256", "atlas_sha256"]) and FileAccess.get_sha256(halo_mesh_path) == halo_source.mesh_sha256:
			var halo_meshes := Geometry.import_meshes(halo_mesh_path)
			var atlas := _read_texture(folder.path_join("scene-field-halo.dds"), halo_source.atlas_sha256)
			if atlas != null and halo_meshes.has_all(["field_halo_0", "field_halo_1", "field_halo_2"]):
				var layers: Array[Mesh] = [halo_meshes.field_halo_0, halo_meshes.field_halo_1, halo_meshes.field_halo_2]
				head_halos.assign(layers)
				head_halo_atlas = atlas
				var atlases: Array[Texture2D] = [atlas]
				var detail_hashes: Array = manifest.get("opening_world", {}).get("detail", {}).get("atlas_sha256", [])
				var firewall_wave: Texture2D
				if not detail_hashes.is_empty():
					firewall_wave = _read_texture(folder.path_join("scene-opening-detail-0.dds"), detail_hashes[0])
				if firewall_wave != null and halo_meshes.has_all(["field_halo_3", "field_halo_4"]):
					atlases.append(firewall_wave)
					layers.append(halo_meshes.field_halo_3)
					layers.append(halo_meshes.field_halo_4)
				if layers.size() == 5:
					var rings := _load_switch_rings(folder, manifest.get("field_switch_rings", {}))
					if not rings.is_empty():
						layers.append_array(rings.meshes)
						atlases.append_array(rings.atlases)
				_field_halo = FieldTexturedDraws.new()
				_field_halo.configure(atlases, layers, 11)
				field_world.add_child(_field_halo)
		var trail_atlas := _read_texture(folder.path_join("scene-field-trail-particles.dds"),
			manifest.get("field_trail_atlas_sha256", ""))
		if trail_atlas != null:
			_field_trail_particles = FieldTrailParticles.new()
			_field_trail_particles.configure(trail_atlas)
			field_world.add_child(_field_trail_particles)
		var shimmer_atlas := _read_texture(folder.path_join("scene-field-shimmer-particles.dds"),
			manifest.get("field_shimmer_atlas_sha256", ""))
		if shimmer_atlas != null:
			_field_shimmer_particles = FieldTrailParticles.new()
			_field_shimmer_particles.configure(shimmer_atlas, true)
			field_world.add_child(_field_shimmer_particles)
		var spark_source: Variant = manifest.get("field_sparks")
		if spark_source is Dictionary:
			var sparks := FieldSparks.new()
			if sparks.configure(folder, spark_source):
				field_world.add_child(sparks)
				_field_sparks = sparks
			else:
				sparks.free()
		if _field_sparks != null or _field_lines != null or _opening_world != null or _field_signs != null:
			_field_bloom = FieldBloom.new()
			var opening_meshes: Array[Mesh] = []
			if _opening_world != null:
				opening_meshes = _opening_world.emission_meshes()
			_field_bloom.configure(_field_panel, _field_sparks, _field_lines != null, opening_meshes, rod_caps)
			if _field_signs != null:
				_field_bloom.bind_signs(_field_signs)
			if _bindings.size() > FIELD_PLAYER_SLOT:
				_field_bloom.bind_head_glow(_bindings[FIELD_PLAYER_SLOT].mesh.mesh,
					player_texture, head_halos, head_halo_atlas)
		if rival_texture != null and _bindings.size() > FIELD_PLAYER_SLOT:
			var actor_mesh: Mesh = _bindings[FIELD_PLAYER_SLOT].mesh.mesh
			for slot in [1, 2]:
				_field_rivals[slot] = _rival_mesh(field_world, actor_mesh, rival_texture)
	if FileAccess.file_exists(folder.path_join("scene-cabinet-track.json")):
		var track := CabinetTrack.new()
		if not track.configure(viewport, folder):
			return false
		_cabinet_track = track
	if hud_viewport != null:
		parent.add_child(hud_viewport)
		_hud_viewport = hud_viewport
		if manifest.get("hud_bevel") is Dictionary and not _configure_hud_pieces(folder, manifest.hud_bevel, false):
			return false
		if manifest.get("hud_shade") is Dictionary:
			_hud_shade_viewport = _new_viewport(HUD_SHADE_CROP.size)
			parent.add_child(_hud_shade_viewport)
			if not _configure_hud_pieces(folder, manifest.hud_shade, true):
				return false
		if FileAccess.file_exists(folder.path_join("scene-left-rail-glow.json")) and not _configure_left_rail_glow(folder):
			return false
	if icon_viewport != null:
		parent.add_child(icon_viewport)
		_icon_viewport = icon_viewport
		var counter_path := folder.path_join("scene-hud-counter.json")
		if FileAccess.file_exists(counter_path):
			var counter_manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(counter_path))
			if counter_manifest is Dictionary and counter_manifest.get("schema") == 1:
				_counter_texture = _read_texture(folder.path_join("scene-hud-counter.dds"), counter_manifest.get("sha256", ""))
				_counter_has_mipmaps = int(counter_manifest.get("mipmaps", 0)) > 0
	if glyph_viewport != null:
		parent.add_child(glyph_viewport)
		_glyph_viewport = glyph_viewport
	if terrain_viewport != null:
		if _field_panel != null:
			_field_panel.add_render_input(terrain_viewport)
		else:
			parent.add_child(terrain_viewport)
		_terrain_viewport = terrain_viewport
	if player_viewport != null:
		if _field_panel != null:
			_field_panel.add_render_input(player_viewport)
		else:
			parent.add_child(player_viewport)
		_field_player_viewport = player_viewport
	if right_glow_viewport != null:
		var core: MeshInstance3D = _bindings[RIGHT_CORE_SLOT].mesh
		for pane in range(4):
			var blocker := ShaderMaterial.new()
			blocker.shader = RightGlow
			blocker.set_shader_parameter("pane", float(pane))
			blocker.set_shader_parameter("opaque_blocker", true)
			_right_glow_blockers.append(_add_mesh(right_glow_viewport, core.mesh, blocker))
		parent.add_child(right_glow_viewport)
		_right_glow_viewport = right_glow_viewport
	if matte_viewport != null:
		parent.add_child(matte_viewport)
		_field_matte_viewport = matte_viewport
	var rim := CabinetRim.new()
	if rim.configure(viewport, folder, cube):
		_cabinet_rim = rim
		if FileAccess.file_exists(folder.path_join("scene-cabinet-progress.json")):
			var progress := CabinetProgress.new()
			var join_top: ShaderMaterial = _bindings[CABINET_END_FIRST_SLOT].material if _bindings.size() > CABINET_END_FIRST_SLOT else null
			var join_bottom: ShaderMaterial = _bindings[CABINET_END_FIRST_SLOT + 1].material if _bindings.size() > CABINET_END_FIRST_SLOT + 1 else null
			if progress.configure(viewport, folder, rim, cube, join_top, join_bottom):
				_cabinet_progress = progress
	if FileAccess.file_exists(folder.path_join("scene-cabinet-strips.json")):
		var strips := CabinetStrips.new()
		if not strips.configure(viewport, folder):
			return false
		_cabinet_strips = strips
	if trim_texture != null:
		_cabinet_bloom = CabinetBloom.new()
		var has_depth := _cabinet_rim != null and _cabinet_rim.has_depth_sources
		_cabinet_bloom.configure(parent, has_depth)
		for slot in range(CABINET_TRIM_SLOT, _bindings.size()):
			_cabinet_bloom.register_mesh(slot, _bindings[slot].mesh.mesh, trim_texture)
		if _cabinet_strips != null:
			_cabinet_strips.bind_bloom(_cabinet_bloom)
		if _cabinet_track != null:
			_cabinet_track.bind_bloom(_cabinet_bloom)
		if _cabinet_progress != null:
			_cabinet_progress.bind_bloom(_cabinet_bloom)
		if right_glow_texture != null:
			for slot in range(RIGHT_CORE_SLOT, CABINET_END_FIRST_SLOT):
				_cabinet_bloom.register_mesh(slot, _bindings[slot].mesh.mesh, right_glow_texture, true, slot == RIGHT_CORE_SLOT)
		if has_depth:
			for slot in CABINET_DEPTH_SLOTS:
				var binding := _bindings[slot]
				var material: ShaderMaterial = binding.material
				var coverage: Texture2D
				if slot >= MASKED_CABINET_SLOT and slot < CABINET_TRIM_SLOT:
					coverage = material.get_shader_parameter("cabinet_coverage")
				_cabinet_bloom.register_depth(slot, binding.mesh.mesh, Geometry.vector4(binding.source.scissor), coverage)
			for i in range(_cabinet_rim.source_draws.size()):
				var draw := _cabinet_rim.source_draws[i]
				if draw == null:
					continue
				var scissor := Vector4(0, 368, 1280, 720) if i in [2, 3] else Vector4(0, 0, 1280, 368)
				_cabinet_bloom.register_depth(RIM_DEPTH_FIRST_SLOT + i, draw.mesh, scissor)
			if _cabinet_progress != null:
				_cabinet_bloom.register_depth(PROGRESS_DEPTH_SLOT, _cabinet_progress.rail.mesh, Vector4(0, 0, 1280, 368))
				for index in _cabinet_progress.details.size():
					_cabinet_bloom.register_depth(DETAILS_DEPTH_FIRST_SLOT + index,
						_cabinet_progress.details[index].mesh, Vector4(0, 0, 1280, 720))
	return true

func _read_layers(folder: String, pattern: String, hashes: Array, count: int) -> Array[Texture2D]:
	var textures: Array[Texture2D] = []
	if hashes.size() != count:
		return textures
	for i in range(count):
		var texture := _read_texture(folder.path_join(pattern % i), hashes[i])
		if texture == null:
			return []
		textures.append(texture)
	return textures

func _read_texture(path: String, hash: String) -> Texture2D:
	if hash.is_empty() or FileAccess.get_sha256(path) != hash:
		return null
	var image := Geometry.read_dds_image(path)
	return ImageTexture.create_from_image(image) if image != null else null

func _add_mesh(parent: Node, mesh: Mesh, material: ShaderMaterial) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.extra_cull_margin = 10000.0
	instance.material_override = material
	instance.hide()
	parent.add_child(instance)
	return instance

func _cabinet_coverage_mesh(source: Mesh, uv: Array) -> ArrayMesh:
	if source.get_surface_count() != 1:
		return null
	var arrays := source.surface_get_arrays(0)
	if uv.size() != arrays[Mesh.ARRAY_VERTEX].size():
		return null
	var coordinates := PackedFloat32Array()
	for pair: Array in uv:
		if pair.size() != 2:
			return null
		coordinates.append_array(PackedFloat32Array(pair))
	arrays[Mesh.ARRAY_CUSTOM0] = coordinates
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh

func _new_viewport(size: Vector2i) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.add_child(Camera3D.new())
	return viewport

func _bind_lights(material: ShaderMaterial, lights: Dictionary) -> void:
	var directions := PackedVector3Array()
	var colors := PackedVector3Array()
	for i in range(4):
		directions.append(Geometry.vector3(lights.directions[i]))
		colors.append(Geometry.vector3(lights.colors[i]))
	material.set_shader_parameter("light_direction", directions)
	material.set_shader_parameter("light_color", colors)
	material.set_shader_parameter("ambient", Geometry.vector3(lights.ambient))
	material.set_shader_parameter("grazing_color", Geometry.vector3(lights.grazing_color))
	material.set_shader_parameter("grazing_power", float(lights.grazing_power))
	material.set_shader_parameter("detail_intensity", float(lights.detail_intensity))

func has_left_backing(packet: Dictionary) -> bool:
	if _bindings.size() <= ICON_FIRST_SLOT:
		return false
	var confirmed := 0
	for draw: Dictionary in packet.get("scene_draws", []):
		var slot := int(draw.get("slot", -1))
		if slot >= HUD_END_SLOT and slot < ICON_FIRST_SLOT:
			var source: Dictionary = _bindings[slot].source
			if draw.get("vertex_prefix") == source.vertex_prefix and draw.get("vertex_bytes") == source.vertex_bytes:
				confirmed |= 1 << (slot - HUD_END_SLOT)
	return confirmed == (1 << (ICON_FIRST_SLOT - HUD_END_SLOT)) - 1

func apply_exchange(packet: Dictionary, draw_plate := false, event: Dictionary = {}) -> bool:
	if _viewport == null:
		return false
	var started := false
	_left_backing_active = false
	_hud_active = false
	_icons_active = false
	_glyphs_active = false
	_terrain_active = false
	_field_player_active = false
	_right_glow_active = false
	for blocker in _right_glow_blockers:
		blocker.hide()
	_field_matte_active = false
	for binding: Dictionary in _bindings:
		binding.mesh.hide()
		if binding.has("coverage"):
			binding.coverage.hide()
	for draw: Dictionary in packet.get("scene_draws", []):
		var slot := int(draw.get("slot", -1))
		if slot < 0 or slot >= _bindings.size() or not draw.has_all(["vertex_prefix", "vertex_bytes", "pose", "normal_basis", "eye", "tint_alpha", "alpha_reference"]):
			continue
		if slot in PLATE_SLOTS and not draw_plate:
			continue
		var binding := _bindings[slot]
		if draw.vertex_prefix != binding.source.vertex_prefix or draw.vertex_bytes != binding.source.vertex_bytes:
			continue
		if draw.pose.columns.size() != 32 or draw.normal_basis.size() != 12 or draw.eye.size() != 3:
			continue
		var material: ShaderMaterial = binding.material
		var clip := Geometry.projection(draw.pose.columns, 0)
		material.set_shader_parameter("source_clip", clip)
		if _left_backing_viewport != null and slot in PLATE_SLOTS:
			material.set_shader_parameter("alpha_scale", float(draw.tint_alpha))
			material.set_shader_parameter("alpha_test", float(draw.alpha_reference))
			binding.mesh.show()
			_left_backing_active = true
			started = true
			continue
		if _cabinet_bloom != null and slot >= RIGHT_CORE_SLOT and slot < CABINET_END_FIRST_SLOT and draw.has("right_bloom"):
			_cabinet_bloom.observe_right(slot, draw, clip, Geometry.projection(draw.pose.columns, 16))
		if slot >= RIGHT_GLOW_SLOT and slot < CABINET_END_FIRST_SLOT:
			if _update_right_glow(binding, draw, clip):
				binding.mesh.show()
				binding.coverage.show()
				_right_glow_active = true
			continue
		if slot == FIELD_MATTE_SLOT:
			if _update_field_matte(material, draw, packet.get("field_rect", [])):
				binding.mesh.show()
				_field_matte_active = true
			continue
		if slot == RIGHT_CORE_SLOT:
			if _update_right_core(material, draw):
				for blocker in _right_glow_blockers:
					(blocker.material_override as ShaderMaterial).set_shader_parameter("source_clip", clip)
					blocker.show()
				binding.mesh.show()
				started = true
			continue
		if slot == FIELD_PLAYER_SLOT:
			if _update_field_player(material, draw, packet.get("field_rect", [])):
				binding.mesh.show()
				_field_player_active = true
			continue
		if slot >= TERRAIN_FIRST_SLOT and slot < FIELD_PLAYER_SLOT:
			if _update_terrain(material, draw):
				binding.mesh.show()
				_terrain_active = true
			continue
		if slot >= GLOBE_FIRST_SLOT and slot < TERRAIN_FIRST_SLOT:
			if _update_globe(material, draw, packet.get("field_rect", [])):
				binding.mesh.show()
				started = true
			continue
		if slot >= GLYPH_FIRST_SLOT and slot < GLOBE_FIRST_SLOT:
			var fallback: int = [0, 0, 0, 0, 1, 2, 2, 1][slot - GLYPH_FIRST_SLOT]
			var atlas := int(draw.get("button_glyph_atlas", fallback))
			if atlas < 0 or atlas >= _button_glyph_atlases.size():
				continue
			material.set_shader_parameter("base_layer", _button_glyph_atlases[atlas])
			material.set_shader_parameter("alpha_scale", float(draw.tint_alpha))
			if not _update_hud(material, draw):
				continue
			binding.mesh.show()
			_glyphs_active = true
			continue
		if slot >= ICON_FIRST_SLOT and slot < GLYPH_FIRST_SLOT:
			if draw.get("texture_mix", []).size() != 2:
				continue
			var button_light: Array = draw.get("button_light", [])
			if slot >= BUTTON_FIRST_SLOT and button_light.size() != 3:
				continue
			var coverage: ShaderMaterial = binding.coverage_material
			coverage.set_shader_parameter("source_clip", clip)
			for shader: ShaderMaterial in [material, coverage]:
				shader.set_shader_parameter("color_gain", float(draw.texture_mix[0]))
				shader.set_shader_parameter("alpha_test", float(draw.alpha_reference))
				if binding.has("firewall_active"):
					shader.set_shader_parameter("icon_layer", binding.firewall_active
						if draw.get("firewall_active_atlas", false) else binding.firewall_inactive)
				if slot >= BUTTON_FIRST_SLOT:
					shader.set_shader_parameter("button_light", Geometry.vector3(button_light))
					shader.set_shader_parameter("button_alpha", float(draw.tint_alpha))
			binding.mesh.show()
			binding.coverage.show()
			_icons_active = true
			continue
		material.set_shader_parameter("alpha_scale", float(draw.tint_alpha))
		if slot >= HUD_FIRST_SLOT and slot < HUD_END_SLOT:
			if not _update_hud(material, draw):
				continue
			binding.mesh.show()
			_hud_active = true
			continue
		var world := Geometry.projection(draw.pose.columns, 16)
		material.set_shader_parameter("source_world", world)
		var basis: Array = draw.normal_basis
		material.set_shader_parameter("source_normal_basis", Basis(Geometry.vector3(basis.slice(0, 3)),
			Geometry.vector3(basis.slice(4, 7)), Geometry.vector3(basis.slice(8, 11))))
		material.set_shader_parameter("eye", Geometry.vector3(draw.eye))
		if slot >= CABINET_TRIM_SLOT:
			if not _update_trim(material, draw):
				continue
			_cabinet_bloom.observe(slot, draw, clip, world)
		elif slot >= MASKED_CABINET_SLOT:
			var uv: Array = draw.get("texture_rows", [])
			if uv.size() != 16:
				continue
			material.set_shader_parameter("coverage_rows", PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(4, 7))]))
		if slot < CABINET_TRIM_SLOT:
			material.set_shader_parameter("alpha_test", float(draw.alpha_reference) if slot in PLATE_SLOTS or slot >= MASKED_CABINET_SLOT else 0.0)
		binding.mesh.show()
		started = true
		if _cabinet_bloom != null:
			_cabinet_bloom.observe_depth(slot, material)
	var progress_draw: Dictionary = packet.get("cabinet_progress", {})
	if _cabinet_progress != null and _cabinet_progress.present(progress_draw):
		started = true
		if _cabinet_bloom != null:
			_cabinet_progress.present_bloom(progress_draw, _cabinet_bloom)
			_cabinet_bloom.observe_depth(PROGRESS_DEPTH_SLOT, _cabinet_progress.rail.material_override)
	if _cabinet_progress != null and _cabinet_progress.present_details(packet.get("cabinet_details", [])):
		started = true
		if _cabinet_bloom != null:
			for index in _cabinet_progress.details.size():
				var detail := _cabinet_progress.details[index]
				if detail.visible:
					_cabinet_bloom.observe_depth(DETAILS_DEPTH_FIRST_SLOT + index, detail.material_override)
	var rim_casters := 0
	if _cabinet_rim != null:
		started = _cabinet_rim.apply_exchange(packet) or started
		if _cabinet_bloom != null and _cabinet_rim.has_depth_sources:
			for i in range(_cabinet_rim.source_draws.size()):
				var caster := _cabinet_rim.source_draws[i]
				if caster != null and caster.visible:
					if _cabinet_bloom.observe_depth(RIM_DEPTH_FIRST_SLOT + i, caster.material_override) and i < CabinetRim.RIGHT_CAP_SLOT:
						rim_casters += 1
	var spark_state: Dictionary = packet.get("field_sparks", {})
	var sparks_active := _field_sparks != null and _field_sparks.apply_exchange(spark_state, packet.get("field_rect", []))
	started = started or sparks_active
	_bind_active_rivals(packet)
	started = started or not _active_rival_slots.is_empty()
	if _field_lines != null:
		_field_lines.hide()
		_glow_line_mesh = null
		if _update_field_lines(packet):
			_field_lines.show()
			started = true
	if _field_speed_icons != null:
		_field_speed_icons.apply_exchange(packet.get("field_speed_icons", []), packet.get("field_rect", []))
	if _field_item_numbers != null:
		started = _field_item_numbers.apply_exchange(packet.get("field_item_numbers", []),
			packet.get("field_rect", [])) or started
	if _field_rod_light != null:
		started = _field_rod_light.apply_exchange(packet.get("field_rod_lights", []),
			packet.get("field_rect", [])) or started
	if _field_rod_caps != null:
		started = _field_rod_caps.apply_exchange(packet.get("field_rod_caps", []),
			packet.get("field_rect", [])) or started
	if _field_trail_particles != null:
		started = _field_trail_particles.apply_exchange(packet.get("field_trail_particles", []),
			packet.get("field_rect", [])) or started
	if _field_shimmer_particles != null:
		started = _field_shimmer_particles.apply_exchange(packet.get("field_shimmer_particles", []),
			packet.get("field_rect", [])) or started
	if _opening_world != null:
		started = _opening_world.apply_exchange(packet) or started
	var has_halo := _field_halo != null and _field_halo.apply_exchange(packet.get("field_halo", []), packet.get("field_rect", []))
	started = started or has_halo
	if _player_effects != null and _field_player_active:
		_player_effects.observe_inventory(event)
		_player_effects.update_player(_player_effect_center, _player_effects.pickup_strength(), has_halo)
	if _field_bloom != null:
		var lighting := _field_bloom.apply_exchange(spark_state if sparks_active else {},
			_glow_line_mesh, _glow_line_clip, packet)
		_field_panel.set_field_bloom(lighting)
	started = _update_field_circuits(packet) or started
	if _field_digits != null and _field_digits.apply_exchange(packet.get("field_digits", {}), packet.get("field_rect", [])):
		started = true
	if _field_label != null and _update_field_label(packet.get("field_label", {}), packet.get("field_rect", [])):
		started = true
	if _field_signs != null:
		started = _field_signs.present(packet.get("field_signs", []), packet.get("field_rect", [])) or started
	if _cabinet_strips != null:
		_cabinet_strips.apply_exchange(packet.get("cabinet_strips", []))
	if _cabinet_track != null:
		started = _cabinet_track.present(packet.get("cabinet_track", [])) or started
		if _cabinet_bloom != null:
			for draw: Dictionary in packet.get("cabinet_track_bloom", []):
				_cabinet_bloom.observe_track(draw)
	if started:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		if _field_world_viewport != null:
			_field_world_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _update_hud_pieces(_hud_bevel, packet.get("hud_bevel", []), false):
		_hud_active = true
	if _update_hud_pieces(_hud_shade, packet.get("hud_shade", []), true):
		_hud_shade_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _left_backing_active:
		_left_backing_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _update_left_rail_glow(packet.get("left_rail_glow", [])):
		_hud_active = true
	if _hud_active:
		_hud_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _counter_texture != null:
		var counters_active := _update_counter_bindings(packet.get("hud_counters", []))
		_icons_active = _icons_active or counters_active
	if _icons_active:
		_icon_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _glyphs_active:
		_glyph_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _terrain_active:
		_terrain_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _field_player_active:
		_field_player_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _right_glow_active:
		_right_glow_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _field_matte_active:
		_field_matte_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _field_panel != null:
		if _field_refraction != null:
			_field_panel.set_field_refraction(_field_refraction.apply_exchange(packet.get("field_refraction", {})))
		_field_panel.apply_exchange(packet, _field_world_viewport.get_texture(), terrain_texture(), field_player_texture(), _field_player_origin)
	if _cabinet_bloom != null:
		_cabinet_bloom.submit(rim_casters == CabinetRim.DRAW_COUNT)
	return started

func _load_switch_rings(folder: String, source: Dictionary) -> Dictionary:
	var path := folder.path_join("scene-field-switch-rings.glb")
	var hashes: Array = source.get("atlas_sha256", [])
	if hashes.size() != 2 or FileAccess.get_sha256(path) != source.get("mesh_sha256", ""):
		return {}
	var imported := Geometry.import_meshes(path)
	var meshes: Array[Mesh] = []
	var atlases: Array[Texture2D] = []
	for slot in 2:
		var mesh: Mesh = imported.get("switch_ring_%d" % slot)
		var atlas := _read_texture(folder.path_join("scene-field-switch-ring-%d.dds" % slot), hashes[slot])
		if mesh == null or atlas == null:
			return {}
		meshes.append(mesh)
		atlases.append(atlas)
	return {"meshes": meshes, "atlases": atlases}


func _load_rod_lights(folder: String, source: Dictionary, parent: Node) -> Array[Mesh]:
	var mesh_path := folder.path_join("scene-field-rod-light.glb")
	var atlas_path := folder.path_join("scene-field-rod-light.rgba")
	if (not source.has_all(["mesh_sha256", "atlas_sha256"]) or FileAccess.get_sha256(mesh_path) != source.mesh_sha256
			or FileAccess.get_sha256(atlas_path) != source.atlas_sha256):
		return []
	var pixels := FileAccess.get_file_as_bytes(atlas_path)
	var meshes := Geometry.import_meshes(mesh_path)
	if pixels.size() != 32 * 256 * 4 or not meshes.has_all(["rod_streak", "rod_caps"]):
		return []
	var atlas := ImageTexture.create_from_image(Image.create_from_data(32, 256, false, Image.FORMAT_RGBA8, pixels))
	_field_rod_light = FieldTexturedDraws.new()
	_field_rod_light.configure([atlas], [meshes.rod_streak], 8)
	parent.add_child(_field_rod_light)
	var cap_meshes: Array[Mesh] = [meshes.rod_caps]
	if meshes.has_all(["rod_caps_a", "rod_caps_b"]):
		cap_meshes.append(meshes.rod_caps_a)
		cap_meshes.append(meshes.rod_caps_b)
	_field_rod_caps = FieldRodCaps.new()
	_field_rod_caps.configure(cap_meshes)
	parent.add_child(_field_rod_caps)
	return cap_meshes

func _load_item_numbers(folder: String, source: Dictionary, parent: Node) -> FieldTexturedDraws:
	var path := folder.path_join("scene-field-item-numbers.glb")
	var checksums: Array = source.get("atlas_sha256", [])
	if checksums.size() != 3 or FileAccess.get_sha256(path) != source.get("mesh_sha256", ""):
		return null
	var atlases: Array[Texture2D] = []
	for index in checksums.size():
		var filename := folder.path_join("scene-field-item-numbers-%d.rgba" % index)
		var pixels := FileAccess.get_file_as_bytes(filename)
		if pixels.size() != 64 * 64 * 4 or FileAccess.get_sha256(filename) != checksums[index]:
			return null
		var image := Image.create_from_data(64, 64, false, Image.FORMAT_RGBA8, pixels)
		atlases.append(ImageTexture.create_from_image(image))
	var meshes := Geometry.import_meshes(path)
	var parts: Array[Mesh] = []
	for index in 6:
		var mesh: Mesh = meshes.get("field_item_numbers_%d" % index)
		if mesh == null:
			return null
		parts.append(mesh)
	var renderer := FieldTexturedDraws.new()
	renderer.configure(atlases, parts, 7)
	parent.add_child(renderer)
	return renderer

func _load_opening_world(folder: String, source: Dictionary, parent: Node) -> OpeningWorld:
	var path := folder.path_join("scene-opening-world.glb")
	if not source.has_all(["mesh_sha256", "atlas_sha256", "overlay_sha256"]) or FileAccess.get_sha256(path) != source.mesh_sha256:
		return null
	var atlas := _read_texture(folder.path_join("scene-opening-world.dds"), source.atlas_sha256)
	var overlay := _read_texture(folder.path_join("scene-opening-world-overlay.dds"), source.overlay_sha256)
	var meshes := Geometry.import_meshes(path)
	var ribbon: Mesh = meshes.get("opening_ribbon")
	var flash: Mesh = meshes.get("opening_flash")
	if atlas == null or overlay == null or ribbon == null or flash == null:
		return null
	var parts: Array[Mesh] = []
	for index in 5:
		var mesh: Mesh = meshes.get("opening_world_%d" % index)
		if mesh == null:
			return null
		parts.append(mesh)
	var world := OpeningWorld.new()
	world.configure(parts, atlas, overlay, ribbon, flash)
	_configure_opening_detail(world, folder, source.get("detail", {}))
	parent.add_child(world)
	return world

func _configure_opening_detail(world: OpeningWorld, folder: String, source: Dictionary) -> void:
	var path := folder.path_join("scene-opening-detail.glb")
	var checksums: Array = source.get("atlas_sha256", [])
	var mesh_count := int(source.get("mesh_count", 9))
	if not mesh_count in [9, 11] or checksums.size() != 2 or FileAccess.get_sha256(path) != source.get("mesh_sha256", ""):
		return
	var atlases: Array[Texture2D] = []
	for index in checksums.size():
		var atlas := _read_texture(folder.path_join("scene-opening-detail-%d.dds" % index), checksums[index])
		if atlas == null:
			return
		atlases.append(atlas)
	var meshes := Geometry.import_meshes(path)
	var parts: Array[Mesh] = []
	for index in mesh_count:
		var mesh: Mesh = meshes.get("opening_detail_%d" % index)
		if mesh == null:
			return
		parts.append(mesh)
	world.configure_detail(parts, atlases)

func _configure_hud_pieces(folder: String, source: Dictionary, shade: bool) -> bool:
	var name := "hud-shade" if shade else "hud-bevel"
	var stem := "surface_" + name.replace("-", "_")
	var path := folder.path_join("scene-%s.glb" % name)
	if FileAccess.get_sha256(path) != source.get("mesh_sha256"):
		return false
	var meshes := Geometry.import_meshes(path)
	var atlas := _read_texture(folder.path_join("scene-%s.dds" % name), source.get("atlas_sha256", ""))
	if atlas == null or not meshes.has_all([stem + "_0", stem + "_1", stem + "_2"]):
		return false
	var target := _hud_shade_viewport if shade else _hud_viewport
	var pieces := _hud_shade if shade else _hud_bevel
	for i in range(4):
		var material := ShaderMaterial.new()
		material.shader = HudToolShade if shade else HudEmission
		if shade:
			material.set_shader_parameter("shade_atlas", atlas)
			material.set_shader_parameter("crop", Vector4(HUD_SHADE_CROP.position.x, HUD_SHADE_CROP.position.y, HUD_SHADE_CROP.size.x, HUD_SHADE_CROP.size.y))
		else:
			material.set_shader_parameter("base_layer", atlas)
			material.set_shader_parameter("sample_mipmaps", true)
			material.set_shader_parameter("sum_guest_values", true)
		material.set_shader_parameter("source_scissor", Vector4(0.0, 0.0, 1280.0, 368.0) if i < 2 else Vector4(0.0, 368.0, 1280.0, 720.0))
		var mesh: Mesh = meshes["%s_%d" % [stem, [0, 1, 1, 2][i]]]
		var piece := _add_mesh(target, mesh, material)
		piece.hide()
		pieces.append(piece)
	return true

func _update_hud_pieces(pieces: Array[MeshInstance3D], rows: Array, shade: bool) -> bool:
	if pieces.is_empty():
		return false
	var update := false
	for piece: MeshInstance3D in pieces:
		update = update or piece.visible
		piece.hide()
	for row: Dictionary in rows:
		var index := int(row.get("piece", -1))
		var columns: Array = row.get("pose", {}).get("columns", [])
		if index < 0 or index >= pieces.size() or columns.size() != 32:
			continue
		var piece := pieces[index]
		var material := piece.material_override as ShaderMaterial
		material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
		if not shade:
			material.set_shader_parameter("texture_mix", Vector2(float(row.get("gain", 0.0)), 0.0))
		material.set_shader_parameter("alpha_scale", float(row.get("opacity", 0.0)))
		material.set_shader_parameter("alpha_test", float(row.get("alpha_reference", 1.0)))
		piece.show()
		update = true
	return update

func _update_field_label(data: Dictionary, field_rect: Array) -> bool:
	var was_visible := _field_label.visible
	_field_label.hide()
	var pose: Array = data.get("pose", {}).get("columns", [])
	var uv: Array = data.get("uv", [])
	if pose.size() != 32 or uv.size() != 6 or field_rect.size() != 4:
		return was_visible
	var clip := Projection(Geometry.vector4(pose.slice(0, 4)), Geometry.vector4(pose.slice(4, 8)),
		Geometry.vector4(pose.slice(8, 12)), Geometry.vector4(pose.slice(12, 16)))
	var material := _field_label.material_override as ShaderMaterial
	material.set_shader_parameter("source_clip", clip)
	material.set_shader_parameter("field_rect", Geometry.vector4(field_rect))
	material.set_shader_parameter("uv_rows", PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))]))
	material.set_shader_parameter("gain", float(data.get("gain", 0.0)))
	material.set_shader_parameter("alpha_reference", float(data.get("alpha_reference", 1.0)))
	_field_label.show()
	return true

func cabinet_bloom_regions() -> Array[Rect2]:
	return _cabinet_bloom.regions() if _cabinet_bloom != null else []

func uses_cabinet_strips() -> bool:
	return _cabinet_strips != null

func uses_left_rail_glow() -> bool:
	return not _left_rail_glow.is_empty()

func _configure_left_rail_glow(folder: String) -> bool:
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("scene-left-rail-glow.json")))
	if not source is Dictionary or source.get("schema") != 1:
		return false
	var path := folder.path_join("scene-left-rail-glow.glb")
	if FileAccess.get_sha256(path) != source.get("mesh_sha256", ""):
		return false
	var atlas := _read_texture(folder.path_join("scene-left-rail-glow.dds"), source.get("atlas_sha256", ""))
	var meshes := Geometry.import_meshes(path)
	if atlas == null or meshes.size() != 4:
		return false
	for i in 4:
		if not meshes.get("left_rail_%d" % i) is Mesh:
			return false
	for i in 4:
		var shader := ShaderMaterial.new()
		shader.shader = LeftRailGlow
		shader.set_shader_parameter("scissor", Vector4(0, 0, 320, 368) if i < 2 else Vector4(0, 368, 320, 720))
		shader.set_shader_parameter("atlas", atlas)
		_left_rail_glow.append(_add_mesh(_hud_viewport, meshes["left_rail_%d" % i], shader))
	return true

func _update_left_rail_glow(draws: Array) -> bool:
	for mesh in _left_rail_glow:
		mesh.hide()
	var active := false
	for draw: Dictionary in draws:
		var slot := int(draw.get("slot", -1))
		if slot < 0 or slot >= _left_rail_glow.size() or not draw.has_all(["pose", "uv_rows", "lighting", "alpha_reference"]):
			continue
		var columns: Array = draw.pose.get("columns", [])
		var uv: Array = draw.uv_rows
		var light: Array = draw.lighting
		if columns.size() != 32 or uv.size() != 6 or light.size() != 27:
			continue
		var mesh := _left_rail_glow[slot]
		var shader := mesh.material_override as ShaderMaterial
		shader.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
		shader.set_shader_parameter("uv_rows", Geometry.vectors3([uv.slice(0, 3), uv.slice(3, 6)]))
		shader.set_shader_parameter("ambient", Geometry.vector3(light.slice(0, 3)))
		var directions := PackedVector3Array()
		var colors := PackedVector3Array()
		for i in range(3, 15, 3):
			directions.append(Geometry.vector3(light.slice(i, i + 3)))
			colors.append(Geometry.vector3(light.slice(i + 12, i + 15)))
		shader.set_shader_parameter("light_direction", directions)
		shader.set_shader_parameter("light_color", colors)
		shader.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
		mesh.show()
		active = true
	return active

func cabinet_bloom_levels() -> Array[Texture2D]:
	return _cabinet_bloom.levels() if _cabinet_bloom != null else []

func field_rival_slots() -> Array[int]:
	return _active_rival_slots

func _rival_mesh(parent: Node, geometry: Mesh, atlas: Texture2D) -> MeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = FieldPlayer
	material.set_shader_parameter("player_atlas", atlas)
	material.set_shader_parameter("target_size", Vector2(OUTPUT_SIZE))
	material.render_priority = 12
	return _add_mesh(parent, geometry, material)

func _rival_atlas(actor: Dictionary) -> Texture2D:
	var name: String = actor.get("rival_atlas_key", "")
	if _rival_atlases.has(name):
		return _rival_atlases[name]
	var encoded: String = actor.get("rival_atlas", "")
	if name.length() != 16 or encoded.length() != 2048:
		return null
	var blocks := encoded.hex_decode()
	if blocks.size() != 1024:
		return null
	var image := Image.create_from_data(32, 32, false, Image.FORMAT_DXT5, blocks)
	var atlas := ImageTexture.create_from_image(image)
	if _rival_atlases.size() >= 32:
		_rival_atlases.erase(_rival_atlases.keys()[0])
	_rival_atlases[name] = atlas
	return atlas

func _bind_active_rivals(packet: Dictionary) -> void:
	_active_rival_slots = []
	if _field_rivals.is_empty():
		return
	for node in _field_rivals.values():
		node.hide()
	var rect: Array = packet.get("field_rect", [])
	if rect.size() != 4 or float(rect[2]) <= float(rect[0]) or float(rect[3]) <= float(rect[1]):
		return
	for actor: Dictionary in packet.get("actor_draws", []):
		var slot := int(actor.get("slot", -1))
		var draw: Dictionary = actor.get("draw", {})
		var shading: Array = actor.get("rival_material", [])
		if slot < 1 or slot >= 32 or actor.get("seat") != 0 or shading.size() != 2 or int(draw.get("ordinal", 0)) <= 0:
			continue
		var atlas := _rival_atlas(actor)
		if atlas != null and not _field_rivals.has(slot):
			var source := _field_rivals[1]
			_field_rivals[slot] = _rival_mesh(source.get_parent(), source.mesh, atlas)
		if not _field_rivals.has(slot):
			continue
		var matrix: Array = draw.get("columns", [])
		if matrix.size() != 32 or float(matrix[15]) <= 0.0:
			continue
		var node := _field_rivals[slot]
		var material := node.material_override as ShaderMaterial
		if atlas != null:
			material.set_shader_parameter("player_atlas", atlas)
		material.set_shader_parameter("source_clip", Geometry.projection(matrix, 0))
		material.set_shader_parameter("field_rect", Geometry.vector4(rect))
		material.set_shader_parameter("color_gain", float(shading[0]))
		material.set_shader_parameter("alpha_reference", float(shading[1]))
		node.show()
		_active_rival_slots.append(slot)

func uses_field_digits() -> bool:
	return _field_digits != null

func uses_field_lines() -> bool:
	return _field_lines != null

func _update_field_circuits(packet: Dictionary) -> bool:
	if _field_world_viewport == null:
		return false
	if _field_circuit_meshes.size() > 128:
		_field_circuit_meshes.clear()
	var shapes: Array[ArrayMesh] = []
	var field_rect: Array = packet.get("field_rect", [])
	for data: Dictionary in packet.get("field_circuit_meshes", []).slice(0, 24):
		var key: String = data.get("key", "")
		var mesh: ArrayMesh = _field_circuit_meshes.get(key)
		if mesh == null and key.length() == 16:
			mesh = OpeningColoredMesh.decode_source_mesh(data.get("vertices", ""), data.get("indices", ""))
			if mesh != null:
				_field_circuit_meshes[key] = mesh
		shapes.append(mesh)
	var used := 0
	for draw: Dictionary in packet.get("field_circuit_draws", []).slice(0, 64):
		var index := int(draw.get("mesh", -1))
		if index < 0 or index >= shapes.size() or shapes[index] == null:
			continue
		if used == _field_circuit_nodes.size():
			var circuit := OpeningColoredMesh.new()
			circuit.configure(shapes[index], false, 1, FieldCircuitShader)
			_field_world_viewport.add_child(circuit)
			_field_circuit_nodes.append(circuit)
		var node := _field_circuit_nodes[used]
		node.mesh = shapes[index]
		node.apply_exchange(draw, field_rect)
		used += 1
	for index in range(used, _field_circuit_nodes.size()):
		_field_circuit_nodes[index].hide()
	return used > 0

func _update_field_lines(packet: Dictionary) -> bool:
	var lines: Dictionary = packet.get("field_lines", {})
	var rect: Array = packet.get("field_rect", [])
	if lines.is_empty() or rect.size() != 4 or float(rect[2]) <= float(rect[0]) or float(rect[3]) <= float(rect[1]):
		return false
	var encoded: String = lines.get("vertices", "")
	var columns: Array = lines.get("pose", {}).get("columns", [])
	if not _valid_line_encoding(encoded) or columns.size() != 32:
		return false
	var bytes := encoded.hex_decode()
	if bytes.size() * 2 != encoded.length():
		return false
	var mesh := _line_mesh(bytes)
	if mesh == null:
		return false
	var clip := Geometry.projection(columns, 0)
	_field_lines.mesh = mesh
	var material: ShaderMaterial = _field_lines.material_override
	material.set_shader_parameter("source_clip", clip)
	material.set_shader_parameter("field_rect", Geometry.vector4(rect))
	if _field_bloom != null:
		var glow: Dictionary = lines.get("glow", {})
		if glow.get("same", false) == true:
			_glow_line_mesh = _line_mesh(bytes, true)
		elif not glow.is_empty():
			_glow_line_mesh = _line_mesh(_glow_line_stream(bytes, glow), true)
		if _glow_line_mesh != null:
			var glow_columns: Array = lines.get("glow_pose", {}).get("columns", columns)
			_glow_line_clip = Geometry.projection(glow_columns, 0) if glow_columns.size() == 32 else clip
	return true

func _valid_line_encoding(value: String) -> bool:
	return value.length() >= 64 and value.length() <= 1048576 and value.length() % 64 == 0

func _glow_line_stream(base: PackedByteArray, glow: Dictionary) -> PackedByteArray:
	var encoded: String = glow.get("vertices", "")
	if not _valid_line_encoding(encoded):
		return PackedByteArray()
	var vertices := encoded.hex_decode()
	if 2 * vertices.size() != encoded.length():
		return PackedByteArray()
	if not glow.has("insert_at"):
		return vertices
	const stride := 16
	var insert_at := int(glow.insert_at) * stride
	var remove_at := int(glow.get("remove_at", -1)) * stride
	var remove_count := int(glow.get("remove_count", -1)) * stride
	if (insert_at < 0 or remove_at < insert_at or remove_count < 0 or remove_at + remove_count > base.size()
			or insert_at % 32 != 0 or remove_at % 32 != 0 or remove_count % 32 != 0):
		return PackedByteArray()
	if base.size() - remove_count + vertices.size() > 524288:
		return PackedByteArray()
	return base.slice(0, insert_at) + vertices + base.slice(insert_at, remove_at) + base.slice(remove_at + remove_count)

func _line_mesh(bytes: PackedByteArray, with_endpoints := false) -> ArrayMesh:
	var decoded := _decode_line_stream(bytes, with_endpoints)
	if decoded.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = decoded[0]
	arrays[Mesh.ARRAY_COLOR] = decoded[1]
	var layout := 0
	if with_endpoints:
		arrays[Mesh.ARRAY_CUSTOM0] = decoded[2]
		layout = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays, [], {}, layout)
	return mesh

func _decode_line_stream(bytes: PackedByteArray, with_endpoints: bool) -> Array:
	if _native_line_decoder:
		return ClassDB.class_call_static("HleigTraceRouteFeed", "decode_line_stream", bytes, with_endpoints)
	if bytes.is_empty():
		return []
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var count := bytes.size() / 16
	vertices.resize(count)
	colors.resize(count)
	for index in range(count):
		var offset := index * 16
		vertices[index] = Vector3(bytes.decode_float(offset), bytes.decode_float(offset + 4), bytes.decode_float(offset + 8))
		if not vertices[index].is_finite():
			return []
		colors[index] = Color8(bytes[offset + 13], bytes[offset + 14], bytes[offset + 15], bytes[offset + 12])
	var endpoints := PackedFloat32Array()
	if with_endpoints:
		endpoints.resize(4 * count)
		for index in count:
			var other := vertices[index ^ 1]
			var offset := index * 4
			endpoints[offset] = other.x
			endpoints[offset + 1] = other.y
			endpoints[offset + 2] = other.z
			endpoints[offset + 3] = float(index & 1)
	return [vertices, colors, endpoints]

func _update_counter_bindings(rows: Array) -> bool:
	for binding: Dictionary in _counter_bindings:
		binding.color.hide()
		binding.coverage.hide()
	var active := false
	var next_slot := 0
	for index in mini(rows.size(), 12):
		var row: Dictionary = rows[index]
		var columns: Array = row.get("pose", {}).get("columns", [])
		var source: String = row.get("vertices", "")
		var gain := float(row.get("gain", NAN))
		var threshold := float(row.get("alpha_reference", NAN))
		if columns.size() != 32 or source.length() != 192 or not is_finite(gain) or not is_finite(threshold):
			continue
		if next_slot == _counter_bindings.size():
			_counter_bindings.append(_new_counter_binding())
		var binding := _counter_bindings[next_slot]
		next_slot += 1
		if source != binding.source:
			var mesh := _counter_mesh(source.hex_decode())
			if mesh == null:
				continue
			binding.color.mesh = mesh
			binding.coverage.mesh = mesh
			binding.source = source
		var scissor := Vector4(0, 368, 1280, 720) if row.get("lower", false) else Vector4(0, 0, 1280, 368)
		var clip := Geometry.projection(columns, 0)
		for instance: MeshInstance3D in [binding.color, binding.coverage]:
			var mat := instance.material_override as ShaderMaterial
			mat.set_shader_parameter("source_clip", clip)
			mat.set_shader_parameter("source_scissor", scissor)
			mat.set_shader_parameter("color_gain", gain)
			mat.set_shader_parameter("alpha_test", threshold)
			instance.show()
		active = true
	return active

func _new_counter_binding() -> Dictionary:
	var mat := ShaderMaterial.new()
	mat.shader = HudIcon
	mat.set_shader_parameter("icon_layer", _counter_texture)
	if _counter_has_mipmaps:
		mat.set_shader_parameter("icon_atlas_mipped", _counter_texture)
		mat.set_shader_parameter("use_mipped_atlas", true)
	var coverage := mat.duplicate() as ShaderMaterial
	coverage.set_shader_parameter("coverage_pass", true)
	return {"color":_add_mesh(_icon_viewport, null, mat),
		"coverage":_add_mesh(_icon_viewport, null, coverage), "source":""}

func _counter_mesh(bytes: PackedByteArray) -> ArrayMesh:
	if bytes.size() != 96:
		return null
	var positions := PackedVector3Array()
	var colors := PackedColorArray()
	var coordinates := PackedVector2Array()
	for index in range(4):
		var offset := index * 24
		for word in [offset, offset + 4, offset + 8]:
			var big := bytes.slice(word, word + 4)
			big.reverse()
			for j in range(4):
				bytes[word + j] = big[j]
		var point := Vector3(bytes.decode_float(offset), bytes.decode_float(offset + 4), bytes.decode_float(offset + 8))
		var uv := PackedByteArray([bytes[offset + 21], bytes[offset + 20], bytes[offset + 23], bytes[offset + 22]])
		var coord := Vector2(uv.decode_half(0), 1.0 - uv.decode_half(2))
		if not point.is_finite() or not coord.is_finite():
			return null
		positions.append(point)
		coordinates.append(coord)
		colors.append(Color8(bytes[offset + 17], bytes[offset + 18], bytes[offset + 19], bytes[offset + 16]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_TEX_UV] = coordinates
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([3, 1, 0, 2, 1, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _update_right_core(material: ShaderMaterial, draw: Dictionary) -> bool:
	var lights: Array = draw.get("right_lighting", [])
	if lights.size() != 33 or draw.get("texture_mix", []).size() != 2:
		return false
	_bind_right_light(material, lights)
	material.set_shader_parameter("base_color", Geometry.vector3(lights.slice(27, 30)))
	material.set_shader_parameter("emission_color", Geometry.vector3(lights.slice(30, 33)))
	material.set_shader_parameter("color_gain", float(draw.texture_mix[0]))
	return true

func _update_trim(material: ShaderMaterial, draw: Dictionary) -> bool:
	var light: Array = draw.get("right_lighting", [])
	var color: Array = draw.get("trim_colors", [])
	var uv: Array = draw.get("texture_rows", [])
	if light.size() != 33 or color.size() != 6 or uv.size() != 16:
		return false
	_bind_right_light(material, light)
	material.set_shader_parameter("uv_rows", PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(4, 7))]))
	material.set_shader_parameter("unlit_color", Geometry.vector3(light.slice(27, 30)))
	material.set_shader_parameter("lit_color", Geometry.vector3(color.slice(0, 3)))
	material.set_shader_parameter("reflection_weight", Geometry.vector3(color.slice(3, 6)))
	return true

func _update_right_glow(binding: Dictionary, draw: Dictionary, clip: Projection) -> bool:
	var lights: Array = draw.get("right_lighting", [])
	var uv: Array = draw.get("texture_rows", [])
	if lights.size() != 33 or uv.size() != 16:
		return false
	var rows := PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(4, 7))])
	for material: ShaderMaterial in [binding.material, binding.coverage_material]:
		material.set_shader_parameter("source_clip", clip)
		material.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
		material.set_shader_parameter("uv_rows", rows)
		_bind_right_light(material, lights)
	return true

func _bind_right_light(material: ShaderMaterial, lights: Array) -> void:
	var directions := PackedVector3Array()
	var colors := PackedVector3Array()
	for channel in range(4):
		directions.append(Geometry.vector3(lights.slice(3 + 3 * channel, 6 + 3 * channel)))
		colors.append(Geometry.vector3(lights.slice(15 + 3 * channel, 18 + 3 * channel)))
	material.set_shader_parameter("ambient", Geometry.vector3(lights.slice(0, 3)))
	material.set_shader_parameter("light_direction", directions)
	material.set_shader_parameter("light_color", colors)

func right_glow_texture() -> Texture2D:
	return _right_glow_viewport.get_texture() if _right_glow_active else null

func field_player_texture() -> Texture2D:
	return _field_player_viewport.get_texture() if _field_player_active else null

func field_player_origin() -> Vector2:
	return _field_player_origin

func field_matte_texture() -> Texture2D:
	return _field_matte_viewport.get_texture() if _field_matte_active else null

func field_matte_origin() -> Vector2:
	return _field_matte_origin

func field_intro_scan_texture() -> Texture2D:
	return _field_panel.intro_texture() if _field_panel != null else null

func field_panel_texture() -> Texture2D:
	return _field_panel.texture() if _field_panel != null else null

func field_panel_origin() -> Vector2:
	return _field_panel.origin if _field_panel != null else Vector2.ZERO

func field_world_viewport() -> SubViewport:
	return _field_world_viewport

func field_world_texture() -> Texture2D:
	return _field_world_viewport.get_texture() if _field_world_viewport != null else null

func _update_field_matte(material: ShaderMaterial, draw: Dictionary, rect: Array) -> bool:
	if rect.size() != 4:
		return false
	var start := Vector2(rect[0], rect[1]) * Vector2(OUTPUT_SIZE)
	var extent := Vector2(rect[2], rect[3]) * Vector2(OUTPUT_SIZE) - start
	if not extent.is_finite() or extent.x <= 0.0 or extent.y <= 0.0:
		return false
	if extent.x > FIELD_MATTE_SIZE.x - 8 or extent.y > FIELD_MATTE_SIZE.y - 8 or not _update_terrain(material, draw):
		return false
	_field_matte_origin = start.floor() - Vector2(4.0, 4.0)
	material.set_shader_parameter("crop_origin", _field_matte_origin)
	return true

func _update_field_player(material: ShaderMaterial, draw: Dictionary, rect: Array) -> bool:
	if rect.size() != 4 or float(rect[2]) <= float(rect[0]) or float(rect[3]) <= float(rect[1]):
		return false
	if draw.get("texture_mix", []).size() != 2:
		return false
	var anchor := Geometry.vector4(draw.pose.columns.slice(12, 16))
	if anchor.w <= 0.0:
		return false
	var src := Vector2(0.5 + 0.5 * anchor.x / anchor.w, 0.5 - 0.5 * anchor.y / anchor.w)
	var origin := Vector2(rect[0], rect[1])
	var extent := Vector2(rect[2], rect[3]) - origin
	var center := (origin + src * extent) * Vector2(OUTPUT_SIZE)
	_field_player_origin = center.round() - Vector2(32.0, 32.0)
	_player_effect_center = center - _field_player_origin
	material.set_shader_parameter("field_rect", Geometry.vector4(rect))
	material.set_shader_parameter("crop_origin", _field_player_origin)
	material.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
	material.set_shader_parameter("color_gain", float(draw.texture_mix[0]))
	return true

func _update_terrain(material: ShaderMaterial, draw: Dictionary) -> bool:
	if draw.get("texture_rows", []).size() != 16 or draw.get("texture_mix", []).size() != 2:
		return false
	var rows := PackedVector3Array()
	rows.append(Geometry.vector3(draw.texture_rows.slice(0, 3)))
	rows.append(Geometry.vector3(draw.texture_rows.slice(4, 7)))
	material.set_shader_parameter("uv_rows", rows)
	material.set_shader_parameter("alpha_scale", float(draw.tint_alpha))
	material.set_shader_parameter("alpha_reference", float(draw.alpha_reference))
	material.set_shader_parameter("color_gain", float(draw.texture_mix[0]))
	return true

func _update_globe(material: ShaderMaterial, draw: Dictionary, rect: Array) -> bool:
	var source: Array = draw.get("globe_material", [])
	if rect.size() != 4 or float(rect[2]) <= float(rect[0]) or float(rect[3]) <= float(rect[1]):
		return false
	if source.size() != 8 or not _update_hud(material, draw):
		return false
	material.set_shader_parameter("field_rect", Geometry.vector4(rect))
	material.set_shader_parameter("source_eye", Geometry.vector3(draw.eye))
	material.set_shader_parameter("sample_gain", Geometry.vector3(source.slice(0, 3)))
	material.set_shader_parameter("rim_parameters", Vector3(source[3], source[4], draw.texture_mix[1]))
	material.set_shader_parameter("rim_color", Geometry.vector3(source.slice(5, 8)))
	material.set_shader_parameter("alpha_scale", float(draw.tint_alpha))
	return true

func _update_hud(material: ShaderMaterial, draw: Dictionary) -> bool:
	if draw.get("texture_rows", []).size() != 16 or draw.get("texture_mix", []).size() != 2:
		return false
	var rows := PackedVector3Array()
	for i in range(4):
		rows.append(Geometry.vector3(draw.texture_rows.slice(4 * i, 4 * i + 3)))
	material.set_shader_parameter("uv_transform", rows)
	material.set_shader_parameter("texture_mix", Vector2(draw.texture_mix[0], draw.texture_mix[1]))
	material.set_shader_parameter("alpha_test", float(draw.alpha_reference))
	return true

func texture() -> Texture2D:
	return _viewport.get_texture()

func left_backing_texture() -> Texture2D:
	return _left_backing_viewport.get_texture() if _left_backing_active else null

func hud_shade_texture() -> Texture2D:
	for piece: MeshInstance3D in _hud_shade:
		if piece.visible:
			return _hud_shade_viewport.get_texture()
	return null

func hud_texture() -> Texture2D:
	return _hud_viewport.get_texture() if _hud_active else null

func icon_texture() -> Texture2D:
	return _icon_viewport.get_texture() if _icons_active else null

func terrain_texture() -> Texture2D:
	return _terrain_viewport.get_texture() if _terrain_active else null

func button_glyph_texture() -> Texture2D:
	return _glyph_viewport.get_texture() if _glyphs_active else null
