extends Node2D
## Independent diagnostic art driven by one original camera and actor snapshot.

const BACKGROUND := Color("101527")
const ROAD := Color("24364d")
const ROAD_DARK := Color("1e2e44")
const EDGE := Color("e8b86d")
const DIRECTION := Color("7897a8")
const PLAYER := Color("71f0e2")
const RIVAL := Color("fd8abe")
const CapturedSurface := preload("res://trace_route_captured_surface.gd")
const SceneBackground := preload("res://trace_route_background.gd")
const HudAddComposite := preload("res://trace_route_hud_add_composite.gdshader")
const HudShadeComposite := preload("res://trace_route_hud_tool_shade_composite.gdshader")
const HudIconComposite := preload("res://trace_route_hud_icon_composite.gdshader")
const HudButtonComposite := preload("res://trace_route_hud_button_composite.gdshader")
const RightGlowComposite := preload("res://trace_route_right_glow_composite.gdshader")
const FieldPanelComposite := preload("res://trace_route_field_panel_composite.gdshader")
const FieldPanel := preload("res://trace_route_field_panel.gd")
const CabinetBloomComposite := preload("res://trace_route_cabinet_bloom_composite.gdshader")
const SceneSurfaces := preload("res://trace_route_scene_surfaces.gd")
var show_logic_step := true

var _background: SceneBackground
var _scene_surfaces: Texture2D
var _field_world: Texture2D
var _panel_active := false
var _panel_layer: TextureRect
var _content := Node2D.new()
var _terrain := TextureRect.new()
var _field_player_visible := false
var _field_rival_slots: Array[int] = []
var _field_player_layer := Sprite2D.new()
var _field_player_rect := Rect2()
var _scene_hud: Sprite2D
var _scene_hud_shade: Sprite2D
var _left_backing: Sprite2D
var _scene_icons: TextureRect
var _right_glow: TextureRect
var _field_intro_scan: TextureRect
var _cabinet_bloom: Array[ColorRect] = []
var _field_matte: Sprite2D
var _scene_button_glyphs: TextureRect

var _camera: Projection
var _generation := 0
var _step := -1
var _origin := Vector3.ZERO
var _actors: Array = []
var _opening := false
var _result := 0
var _result_step := -1
var _reference_surface: CapturedSurface
var _reference_surface_visible := false

func _ready() -> void:
	_terrain.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_terrain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_terrain.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var additive := ShaderMaterial.new()
	additive.shader = HudButtonComposite
	_terrain.material = additive
	add_child(_terrain)
	_content.draw.connect(_draw_content)
	add_child(_content)
	_field_player_layer.centered = false
	_field_player_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var player_blend := CanvasItemMaterial.new()
	player_blend.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_field_player_layer.material = player_blend
	add_child(_field_player_layer)

func bind_background(folder: String) -> bool:
	var backdrop := SceneBackground.new()
	if not backdrop.bind_assets(folder):
		backdrop.free()
		return false
	_background = backdrop
	add_child(backdrop)
	move_child(backdrop, 0)
	return true

func set_terrain_surfaces(surface: Texture2D, rect: Array) -> void:
	if surface == null or rect.size() != 4:
		_terrain.texture = null
		return
	var extent := get_viewport_rect().size
	var start := Vector2(rect[0], rect[1])
	var end := Vector2(rect[2], rect[3])
	_terrain.position = start * extent
	_terrain.size = (end - start) * extent
	_terrain.texture = surface

func set_field_player_surface(surface: Texture2D, origin: Vector2, rect: Array) -> void:
	_field_player_visible = surface != null and rect.size() == 4
	_field_player_layer.texture = surface if _field_player_visible else null
	var ratio := get_viewport_rect().size / Vector2(1280, 720)
	_field_player_layer.position = origin * ratio
	_field_player_layer.scale = ratio
	if _field_player_visible:
		var start := Vector2(rect[0], rect[1])
		_field_player_rect = Rect2(start, Vector2(rect[2], rect[3]) - start)
	_content.queue_redraw()

func configure_reference_surface(folder: String) -> bool:
	if _reference_surface != null:
		return false
	var surface := CapturedSurface.new()
	if not surface.configure(self, folder):
		return false
	_reference_surface = surface
	return true

func read_reference_surface() -> Image:
	return _reference_surface.texture().get_image() if _reference_surface_visible else null

func has_matching_reference_surface() -> bool:
	return _reference_surface_visible

func select_reference_surface_channel(channel: int) -> bool:
	return _reference_surface_visible and _reference_surface.select_channel(channel)

func accepts_surface_camera(columns: Array) -> bool:
	return _step >= 0 and columns.size() == 32 and _same_camera(
		_matrix(columns, 0) * _matrix(columns, 16).inverse(), _camera)

func reset_for_title_reload() -> void:
	_generation = 0
	_step = -1
	_actors.clear()
	_opening = false
	_result = 0
	_result_step = -1
	_reference_surface_visible = false


func apply_opening_frame(event: Dictionary, witness: Dictionary) -> bool:
	if (event.step != witness.step or event.generation < _generation or event.generation != witness.generation
			or event.revision != witness.revision or (event.generation == _generation and event.step <= _step)):
		return false
	_opening = true
	_result = 0
	_result_step = -1
	_actors.clear()
	_reference_surface_visible = false
	_generation = event.generation
	_step = event.step
	if _background != null:
		_background.apply_exchange(witness.get("background", []))
	queue_redraw()
	_content.queue_redraw()
	return true

func apply_frame(event: Dictionary, witness: Dictionary) -> bool:
	if (event.is_empty() or witness.is_empty() or event.step != witness.step
			or event.generation < _generation or (event.generation == _generation and event.step <= _step)
			or event.generation != witness.generation or event.revision != witness.revision
			or event.actors.is_empty() or witness.actor_draws.size() != event.actors.size()):
		return false
	var track_words: Array = witness.track.columns
	if int(witness.track.ordinal) < 1 or track_words.size() != 32:
		return false
	var track_camera := _matrix(track_words, 0) * _matrix(track_words, 16).inverse()
	var by_slot: Dictionary[int, Dictionary] = {}
	for observed: Dictionary in witness.actor_draws:
		var slot := int(observed.slot)
		if by_slot.has(slot):
			return false
		by_slot[slot] = observed
	var drawn: Array[Dictionary] = []
	var player_position := Vector3.INF
	for actor: Dictionary in event.actors:
		var slot := int(actor.original_slot)
		var observed: Dictionary = by_slot.get(slot, {})
		if observed.is_empty() or actor.seat != observed.seat:
			return false
		by_slot.erase(slot)
		var pos: Array = observed.position
		if actor.position.distance_to(Vector3(pos[0], pos[1], pos[2])) > 0.00001:
			return false
		if int(observed.draw.ordinal) <= 0:
			if slot == 0:
				return false
			continue
		var words: Array = observed.draw.columns
		if words.size() != 32:
			return false
		var transform := _matrix(words, 16)
		if (Vector3(transform.w.x, transform.w.y, transform.w.z).distance_to(actor.position) > 0.00001
				or not _same_camera(_matrix(words, 0) * transform.inverse(), track_camera)):
			return false
		drawn.append(actor)
		if slot == 0 and int(actor.seat) == 1:
			player_position = actor.position
	if not player_position.is_finite():
		return false
	if event.generation != _generation:
		_result = 0
		_result_step = -1
	_opening = false
	_camera = track_camera
	_origin = player_position
	# Keep overlapping markers independent of the producer array order.
	drawn.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.original_slot) < int(b.original_slot))
	_actors = drawn
	_generation = event.generation
	_step = event.step
	_reference_surface_visible = _reference_surface != null and _reference_surface.select(witness)
	if _background != null:
		_background.apply_exchange(witness.get("background", []))
	queue_redraw()
	_content.queue_redraw()
	return true

func show_native_result(step: int, result: int) -> void:
	_result_step = step
	_result = result
	queue_redraw()
	_content.queue_redraw()

func get_marker_position() -> Vector2:
	var actor := _project(_origin)
	if _field_player_visible and actor.is_finite():
		return _field_player_rect.position * get_viewport_rect().size + actor * _field_player_rect.size
	return actor

func get_track_test_position() -> Vector2:
	return _project(_origin + Vector3(-2.45, 2.15 - _origin.y, 0))

func set_scene_surfaces(surface: Texture2D) -> void:
	_scene_surfaces = surface
	queue_redraw()
	_content.queue_redraw()

func set_field_rival_slots(slots: Array[int]) -> void:
	_field_rival_slots = slots
	_content.queue_redraw()

func set_left_backing(surface: Texture2D) -> void:
	if _left_backing == null:
		if surface == null:
			return
		_left_backing = Sprite2D.new()
		_left_backing.centered = false
		_left_backing.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var composite := ShaderMaterial.new()
		composite.shader = HudShadeComposite
		_left_backing.material = composite
		add_child(_left_backing)
		var upper_layer := _scene_hud_shade if _scene_hud_shade != null else _scene_hud
		if upper_layer != null:
			move_child(_left_backing, upper_layer.get_index())
	_left_backing.texture = surface
	_left_backing.scale = get_viewport_rect().size / Vector2(1280.0, 720.0)

func set_hud_shade(surface: Texture2D) -> void:
	if _scene_hud_shade == null:
		if surface == null:
			return
		_scene_hud_shade = Sprite2D.new()
		_scene_hud_shade.centered = false
		_scene_hud_shade.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var composite := ShaderMaterial.new()
		composite.shader = HudShadeComposite
		_scene_hud_shade.material = composite
		add_child(_scene_hud_shade)
		if _scene_hud != null:
			move_child(_scene_hud_shade, _scene_hud.get_index())
	var fit := get_viewport_rect().size / Vector2(1280.0, 720.0)
	_scene_hud_shade.position = Vector2(SceneSurfaces.HUD_SHADE_CROP.position) * fit
	_scene_hud_shade.scale = fit
	_scene_hud_shade.texture = surface

func set_hud_surfaces(surface: Texture2D) -> void:
	if _scene_hud == null:
		if surface == null:
			return
		_scene_hud = Sprite2D.new()
		_scene_hud.centered = false
		if RenderingServer.get_current_rendering_method() == "gl_compatibility":
			var additive := CanvasItemMaterial.new()
			additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			_scene_hud.material = additive
		else:
			var additive := ShaderMaterial.new()
			additive.shader = HudAddComposite
			_scene_hud.material = additive
		add_child(_scene_hud)
	_scene_hud.texture = surface
	_scene_hud.scale = get_viewport_rect().size / Vector2(1280, 720)

func set_icon_surfaces(surface: Texture2D) -> void:
	if _scene_icons == null:
		if surface == null:
			return
		_scene_icons = TextureRect.new()
		_scene_icons.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_scene_icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_scene_icons.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_scene_icons.size = Vector2(320, 720)
		var composite := ShaderMaterial.new()
		composite.shader = HudIconComposite
		_scene_icons.material = composite
		add_child(_scene_icons)
	_scene_icons.texture = surface
	_scene_icons.scale = get_viewport_rect().size / Vector2(1280, 720)

func set_right_glow_surface(surface: Texture2D) -> void:
	if _right_glow == null:
		if surface == null:
			return
		_right_glow = TextureRect.new()
		_right_glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_right_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_right_glow.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_right_glow.size = SceneSurfaces.RIGHT_GLOW_SIZE
		var composite := ShaderMaterial.new()
		composite.shader = RightGlowComposite
		_right_glow.material = composite
		add_child(_right_glow)
	var ratio := get_viewport_rect().size / Vector2(1280, 720)
	_right_glow.position = Vector2(SceneSurfaces.RIGHT_GLOW_X, 0.0) * ratio
	_right_glow.scale = ratio
	_right_glow.texture = surface

func set_cabinet_bloom(levels: Array[Texture2D], regions: Array[Rect2]) -> void:
	while _cabinet_bloom.size() < regions.size():
		var rect := ColorRect.new()
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.z_index = 16
		var material := ShaderMaterial.new()
		material.shader = CabinetBloomComposite
		material.set_shader_parameter("glow_half", levels[0])
		material.set_shader_parameter("glow_quarter", levels[1])
		material.set_shader_parameter("glow_eighth", levels[2])
		rect.material = material
		add_child(rect)
		_cabinet_bloom.append(rect)
	var extent := get_viewport_rect().size
	for i in _cabinet_bloom.size():
		var rect := _cabinet_bloom[i]
		rect.visible = i < regions.size()
		if rect.visible:
			var bounds := regions[i]
			rect.position = bounds.position * extent
			rect.size = bounds.size * extent
			(rect.material as ShaderMaterial).set_shader_parameter("scene_bounds",
				Vector4(bounds.position.x, bounds.position.y, bounds.size.x, bounds.size.y))

func set_field_matte_surface(surface: Texture2D, origin: Vector2) -> void:
	if _field_matte == null:
		if surface == null:
			return
		var additive := CanvasItemMaterial.new()
		additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		_field_matte = Sprite2D.new()
		_field_matte.centered = false
		_field_matte.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_field_matte.material = additive
		add_child(_field_matte)
	var ratio := get_viewport_rect().size / Vector2(1280, 720)
	_field_matte.position = origin * ratio
	_field_matte.scale = ratio
	_field_matte.texture = surface

func set_field_intro_scan(surface: Texture2D, origin: Vector2) -> void:
	if _field_intro_scan == null:
		if surface == null:
			return
		_field_intro_scan = TextureRect.new()
		_field_intro_scan.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_field_intro_scan.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_field_intro_scan.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_field_intro_scan.size = FieldPanel.SIZE
		var material := ShaderMaterial.new()
		material.shader = FieldPanelComposite
		_field_intro_scan.material = material
		add_child(_field_intro_scan)
		move_child(_field_intro_scan, _content.get_index())
	var ratio := get_viewport_rect().size / Vector2(1280, 720)
	_field_intro_scan.scale = ratio
	_field_intro_scan.position = origin * ratio
	_field_intro_scan.texture = surface

func set_field_panel_surface(surface: Texture2D, origin: Vector2, world: Texture2D) -> void:
	var active := surface != null
	if active and _panel_layer == null:
		_panel_layer = TextureRect.new()
		_panel_layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_panel_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_panel_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_panel_layer.size = FieldPanel.SIZE
		var material := ShaderMaterial.new()
		material.shader = FieldPanelComposite
		_panel_layer.material = material
		add_child(_panel_layer)
		move_child(_panel_layer, _content.get_index())
	if _panel_layer != null:
		var ratio := get_viewport_rect().size / Vector2(1280, 720)
		_panel_layer.scale = ratio
		_panel_layer.position = origin * ratio
		_panel_layer.texture = surface
	_terrain.visible = not active
	_field_player_layer.visible = not active
	_field_world = world if not active else null
	if _panel_active != active:
		_panel_active = active
		queue_redraw()
	_content.queue_redraw()

func set_button_glyph_surfaces(surface: Texture2D) -> void:
	if _scene_button_glyphs == null:
		if surface == null:
			return
		_scene_button_glyphs = TextureRect.new()
		_scene_button_glyphs.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_scene_button_glyphs.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_scene_button_glyphs.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_scene_button_glyphs.size = SceneSurfaces.BUTTON_CROP.size
		var composite := ShaderMaterial.new()
		composite.shader = HudButtonComposite
		_scene_button_glyphs.material = composite
		add_child(_scene_button_glyphs)
	var ratio := get_viewport_rect().size / Vector2(1280, 720)
	_scene_button_glyphs.position = Vector2(SceneSurfaces.BUTTON_CROP.position) * ratio
	_scene_button_glyphs.scale = ratio
	_scene_button_glyphs.texture = surface

func _matrix(data: Array, start: int) -> Projection:
	return Projection(
		Vector4(data[start], data[start + 1], data[start + 2], data[start + 3]),
		Vector4(data[start + 4], data[start + 5], data[start + 6], data[start + 7]),
		Vector4(data[start + 8], data[start + 9], data[start + 10], data[start + 11]),
		Vector4(data[start + 12], data[start + 13], data[start + 14], data[start + 15]))

func _same_camera(left: Projection, right: Projection) -> bool:
	for column in range(4):
		for row in range(4):
			var value: float = left[column][row] - right[column][row]
			if not is_finite(value) or absf(value) > 0.001:
				return false
	return true

func _project(world: Vector3) -> Vector2:
	var clip := _camera * Vector4(world.x, world.y, world.z, 1.0)
	if clip.w <= 0.35:
		return Vector2.INF
	var device := Vector2(clip.x, -clip.y) / clip.w
	return (device * 0.5 + Vector2.ONE * 0.5) * get_viewport_rect().size

func _draw() -> void:
	if _opening:
		return
	draw_rect(get_viewport_rect(), BACKGROUND)
	if _step < 0 or _panel_active:
		return
	var first_tile := floori(_origin.x / 3.0) - 11
	for index in range(first_tile, first_tile + 25):
		_draw_road(index)

func _draw_content() -> void:
	if _step < 0:
		return
	if _scene_surfaces != null:
		_content.draw_texture_rect(_scene_surfaces, get_viewport_rect(), false)
	if _field_world != null:
		_content.draw_texture_rect(_field_world, get_viewport_rect(), false)
	if _opening:
		return
	if _reference_surface_visible and _reference_surface.fits_playfield():
		_content.draw_texture_rect(_reference_surface.texture(), get_viewport_rect(), false)
	for actor: Dictionary in _actors:
		if actor.seat != 1 and not actor.original_slot in _field_rival_slots:
			_draw_actor(actor.position, RIVAL)
	if not _field_player_visible:
		_draw_actor(_origin, PLAYER)
	var font := ThemeDB.fallback_font
	if show_logic_step:
		_content.draw_string(font, Vector2(22, 33), "TRACE STATE  /  %05d" % _step, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, PLAYER)
	if _result > 0:
		var baseline := get_viewport_rect().size.y - 28.0
		_content.draw_rect(Rect2(Vector2(14, baseline - 26), Vector2(350, 40)), BACKGROUND)
		_content.draw_string(font, Vector2(22, baseline), "ORIGINAL RESULT  /  %s  /  %05d" % [
			"COMPLETE" if _result == 1 else "FAILED", _result_step], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, PLAYER)

func _draw_road(tile: int) -> void:
	var start := float(tile) * 3.0
	var near_left := _project(Vector3(start, -4.2, _origin.z))
	var far_left := _project(Vector3(start + 3.0, -4.2, _origin.z))
	var far_right := _project(Vector3(start + 3.0, 4.2, _origin.z))
	var near_right := _project(Vector3(start, 4.2, _origin.z))
	if not (near_left.is_finite() and far_left.is_finite() and far_right.is_finite() and near_right.is_finite()):
		return
	var points := PackedVector2Array([near_left, far_left, far_right, near_right])
	draw_colored_polygon(points, ROAD if tile % 2 == 0 else ROAD_DARK)
	draw_line(near_left, far_left, EDGE, 2.0, true)
	draw_line(near_right, far_right, EDGE, 2.0, true)
	var trace_start := _project(Vector3(start + 0.35, 0.0, _origin.z))
	var trace_end := _project(Vector3(start + 1.45, 0.0, _origin.z))
	if trace_start.is_finite() and trace_end.is_finite():
		draw_line(trace_start, trace_end, DIRECTION, 1.5, true)

func _draw_actor(world: Vector3, color: Color) -> void:
	var center := _project(world)
	var outer := _project(world + Vector3(0, 0.27, 0))
	if not (center.is_finite() and outer.is_finite()):
		return
	var radius := clampf(center.distance_to(outer), 5, 23)
	_content.draw_circle(center, radius + 3, BACKGROUND)
	_content.draw_arc(center, radius + 2, 0, TAU, 24, color, 1.7, true)
	_content.draw_circle(center, radius * 0.86, color, true, -1.0, true)
