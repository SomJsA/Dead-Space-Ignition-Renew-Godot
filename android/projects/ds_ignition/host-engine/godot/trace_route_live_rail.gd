extends TextureRect
## An optional source-backed layer for a currently matched Trace Route exchange.

const Surface := preload("res://trace_route_captured_surface.gd")
const ADD_SRC_ALPHA := 0x01060106

var _folder := ""
var _assets: Dictionary = {}
var _surface: Surface
var _mesh_key: Array = []
var _mix_key: Array = []
var surface_builds := 0
var mesh_replacements := 0
var mix_updates := 0
var draw_ordinal := 0
var swap := 0

func bind_assets(folder: String) -> bool:
	if folder.is_empty():
		return false
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("live-rail.json")))
	if not source is Dictionary or not source.has_all(["color_page", "scan_page", "texture_sha256", "scan_sha256"]):
		return false
	if FileAccess.get_sha256(folder.path_join("track-reference.dds")) != source.texture_sha256:
		return false
	if FileAccess.get_sha256(folder.path_join("scan-mask.png")) != source.scan_sha256:
		return false
	_folder = folder
	_assets = source
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = additive
	hide()
	return true

func apply_exchange(witness: Dictionary, composition: Node2D) -> bool:
	var report: Variant = witness.get("rail")
	if not report is Dictionary or not report.has_all(["pose", "vertex", "indices", "uv", "mix", "tl", "br",
			"blend", "alpha_control", "alpha_reference", "color_page", "scan_page"]):
		hide()
		return false
	if (report.color_page != _assets.color_page or report.scan_page != _assets.scan_page
			or int(report.blend) != ADD_SRC_ALPHA or int(report.alpha_control) & 31 != 14
			or not report.pose is Dictionary or not report.pose.has_all(["columns", "ordinal"])
			or not composition.accepts_surface_camera(report.pose.columns)):
		hide()
		return false
	var tl := _packed_xy(report.tl)
	var br := _packed_xy(report.br)
	var region := Rect2i(tl, br - tl)
	var key: Array = [report.vertex, report.indices, report.uv]
	var mix: Array = [report.mix, report.alpha_reference]
	var changed_mesh := _mesh_key != key
	var changed_mix := _mix_key != mix
	var columns: Array = report.pose.columns.slice(0, 16)
	if _surface == null or changed_mesh or changed_mix:
		var input := _new_receipt(witness, report, region, columns)
		if input.is_empty():
			hide()
			return false
		if _surface == null:
			var fresh := Surface.new()
			if not fresh.configure_receipt(self, _folder, input):
				hide()
				return false
			_surface = fresh
			texture = _surface.texture()
			surface_builds += 1
		else:
			if not _surface.refresh_playfield(input, changed_mesh, changed_mix):
				hide()
				return false
			mesh_replacements += int(changed_mesh)
			mix_updates += int(changed_mix)
		_mesh_key = key
		_mix_key = mix
	if not _surface.update_playfield_projection(columns, region):
		hide()
		return false
	draw_ordinal = int(report.pose.ordinal)
	swap = int(witness.swap)
	show()
	return true

func _new_receipt(witness: Dictionary, report: Dictionary, region: Rect2i, columns: Array) -> Dictionary:
	var vertices: PackedByteArray = report.vertex.hex_decode()
	var indices: PackedByteArray = report.indices.hex_decode()
	if (vertices.size() != 112 or indices.size() != 12 or not report.uv is Array
			or report.uv.size() != 24 or not report.mix is Array or report.mix.size() != 9):
		return {}
	var pos: Array = []
	var uv: Array = []
	var detail: Array = []
	var scan: Array = []
	var tint: Array = []
	var order: Array = []
	for index in range(4):
		var base := index * 28
		pos.append([_big_endian(vertices, base, 4).decode_float(0), _big_endian(vertices, base + 4, 4).decode_float(0),
			_big_endian(vertices, base + 8, 4).decode_float(0)])
		var coordinates: Array = []
		for component in range(4):
			coordinates.append(_big_endian(vertices, base + 20 + 2 * component, 2).decode_half(0))
		uv.append(_texture_uv(report.uv, 0, coordinates[0], coordinates[1]))
		detail.append(_texture_uv(report.uv, 8, coordinates[2], coordinates[3]))
		scan.append(_texture_uv(report.uv, 16, coordinates[2], coordinates[3]))
		tint.append([vertices[base + 17] / 255.0, vertices[base + 18] / 255.0, vertices[base + 19] / 255.0,
			vertices[base + 16] / 255.0])
	for index in range(6):
		order.append(_big_endian(indices, 2 * index, 2).decode_u16(0))
	var ref := PackedByteArray()
	ref.resize(4)
	ref.encode_u32(0, int(report.alpha_reference))
	return {
		"version": 1, "step": witness.step, "revision": witness.revision, "generation": witness.generation,
		"swap": witness.swap, "draw": report.pose.ordinal, "texture_sha256": _assets.texture_sha256,
		"positions": pos, "uv": uv, "indices": order, "columns": columns,
		"scissor": [region.position.x, region.position.y, region.end.x, region.end.y],
		"mix": {"detail_uv": detail, "scan_uv": scan, "vertex_color": tint, "scan_sha256": _assets.scan_sha256,
			"backing_color": report.mix.slice(3, 6), "tint_color": report.mix.slice(6, 9), "tint_amount": report.mix[2],
			"intensity": report.mix[0], "scan_amount": report.mix[1], "use_color_mipmaps": true,
			"alpha_test": {"compare": "greater_equal", "reference": ref.decode_float(0)}},
	}

static func _packed_xy(value: int) -> Vector2i:
	return Vector2i(value & 0x7fff, (value >> 16) & 0x7fff)

static func _big_endian(bytes: PackedByteArray, offset: int, count: int) -> PackedByteArray:
	var data := bytes.slice(offset, offset + count)
	data.reverse()
	return data

static func _texture_uv(words: Array, offset: int, u: float, v: float) -> Array:
	return [u * words[offset] + v * words[offset + 1] + words[offset + 2],
		1.0 - (u * words[offset + 4] + v * words[offset + 5] + words[offset + 6])]
