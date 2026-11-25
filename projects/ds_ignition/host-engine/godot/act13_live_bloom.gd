extends RefCounted

const COMPOSITION = preload("res://act13_composition.gdshader")
const BLOOM_PASS = preload("res://act13_bloom_pass.gdshader")
const SIZE := Vector2i(1280, 720)
const LEVEL_SIZES := [Vector2i(640, 360), Vector2i(320, 180), Vector2i(160, 90)]

class BeamEmission extends Node2D:
	var paths: Array[PackedVector2Array] = []
	var colors: Array[Color] = []
	var widths: Array[float] = []

	func _draw() -> void:
		for index in range(paths.size()):
			if not paths[index].is_empty():
				draw_multiline(paths[index], colors[index], widths[index])

var output: SubViewport
var _levels: Array[SubViewport] = []
var _emitter: BeamEmission
var _populated := false
var _compositor: ShaderMaterial

func configure(calibration: Dictionary, board: SubViewport, backdrop: Texture2D,
		board_premultiplied := false) -> bool:
	var beam = calibration.get("beams")
	if calibration.get("schema") != 1 or not beam is Array or beam.size() != 2 \
			or backdrop == null or board.size != SIZE:
		return false
	var colors: Array[Color] = []
	var widths: Array[float] = []
	for palette: Variant in beam:
		if not palette is Dictionary or not palette.get("rgb") is Array or palette.rgb.size() != 3 \
				or not palette.get("width") is float or palette.width <= 0.0 or palette.width > 8.0:
			return false
		var color := Color8(int(palette.rgb[0]), int(palette.rgb[1]), int(palette.rgb[2]))
		if color == Color.BLACK:
			return false
		colors.append(color)
		widths.append(palette.width)

	output = _new_viewport(SIZE)
	for dimensions: Vector2i in LEVEL_SIZES:
		_levels.append(_new_viewport(dimensions))
	output.add_child(_levels[2])
	_levels[2].add_child(_levels[1])
	_levels[1].add_child(_levels[0])
	output.add_child(board)

	_emitter = BeamEmission.new()
	_emitter.colors = colors
	_emitter.widths = widths
	_emitter.scale = Vector2(0.5, 0.5)
	_levels[0].add_child(_emitter)
	for index in range(1, _levels.size()):
		var filter := ShaderMaterial.new()
		filter.shader = BLOOM_PASS
		filter.set_shader_parameter("previous_level", _levels[index - 1].get_texture())
		_add_quad(_levels[index], filter)

	var compositor := ShaderMaterial.new()
	_compositor = compositor
	compositor.shader = COMPOSITION
	compositor.set_shader_parameter("board", board.get_texture())
	compositor.set_shader_parameter("original_backdrop", backdrop)
	compositor.set_shader_parameter("layer_board_over_backdrop", true)
	compositor.set_shader_parameter("board_premultiplied", board_premultiplied)
	compositor.set_shader_parameter("flat_composition", true)
	for index in range(_levels.size()):
		compositor.set_shader_parameter("glow%d" % index, _levels[index].get_texture())
	_add_quad(output, compositor)
	return true

func attach_hud(viewport: SubViewport, region: Rect2i, board: SubViewport = null) -> void:
	output.add_child(viewport)
	if board != null:
		# The HUD blends over the board from this render pass.
		board.reparent(viewport)
	var origin := Vector2(region.position) / Vector2(SIZE)
	var dimensions := Vector2(region.size) / Vector2(SIZE)
	_compositor.set_shader_parameter("hud_tools", viewport.get_texture())
	_compositor.set_shader_parameter("hud_region", Vector4(origin.x, origin.y, dimensions.x, dimensions.y))

func show_hud(visible: bool) -> void:
	_compositor.set_shader_parameter("hud_tools_active", visible)

func update(paths: Array[PackedVector2Array], board_changed: bool) -> bool:
	var changed := not _populated or _emitter.paths != paths
	if changed:
		_emitter.paths = paths
		_emitter.queue_redraw()
		for level in _levels:
			level.render_target_update_mode = SubViewport.UPDATE_ONCE
		_populated = true
	if changed or board_changed:
		output.render_target_update_mode = SubViewport.UPDATE_ONCE
	return changed

func invalidate() -> void:
	_populated = false

static func _new_viewport(dimensions: Vector2i) -> SubViewport:
	var target := SubViewport.new()
	target.size = dimensions
	target.transparent_bg = true
	target.disable_3d = true
	target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return target

static func _add_quad(target: SubViewport, layout: ShaderMaterial) -> void:
	var quad := ColorRect.new()
	quad.size = target.size
	quad.material = layout
	target.add_child(quad)
