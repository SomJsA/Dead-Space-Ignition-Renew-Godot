# Compiled into ios_lan_debug.gd to retain the original signed PCK layout.
class FrancoImporter extends RefCounted:
	const MARKER := "Franco.marker"
	const MANIFEST := "Franco.SHA256"
	const MAX_ENTRY := 160 * 1024 * 1024
	const MAX_TOTAL := 5 * 1024 * 1024 * 1024
	const RESERVE := 64 * 1024 * 1024

	var _mutex := Mutex.new()
	var _cancelled := false
	var _progress := 0
	var _scratch := ""

	func cancel() -> void:
		_mutex.lock()
		_cancelled = true
		_mutex.unlock()

	func progress() -> int:
		_mutex.lock()
		var amount := _progress
		_mutex.unlock()
		return amount

	func _advance(value: int) -> bool:
		_mutex.lock()
		_progress = value
		var running := not _cancelled
		_mutex.unlock()
		return running

	# ZIPReader materializes one entry in memory. Bound all allocations before
	# handing the archive to the reader, including the two metadata entries.
	func _index(path: String) -> Dictionary:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null or file.get_length() < 22:
			return {}
		var length := file.get_length()
		file.seek(length - 22)
		var footer := file.get_buffer(22)
		if footer.size() != 22 or footer.decode_u32(0) != 0x06054b50:
			return {}
		var count := footer.decode_u16(10)
		var start := footer.decode_u32(16)
		if footer.decode_u32(4) != 0 or footer.decode_u16(8) != count or footer.decode_u16(20) != 0:
			return {}
		var end := start + footer.decode_u32(12)
		if count < 2 or count > 512:
			return {}
		# Python's writer emits a ZIP64 end record past 2 GiB, even when
		# all directory lengths and offsets fit in the ordinary footer.
		if end == length - 98:
			file.seek(end)
			var wide := file.get_buffer(76)
			if wide.size() != 76 or wide.decode_u32(0) != 0x06064b50 or wide.decode_u64(4) != 44:
				return {}
			if wide.decode_u64(16) != 0 or wide.decode_u64(24) != count or wide.decode_u64(32) != count:
				return {}
			if wide.decode_u64(40) != footer.decode_u32(12) or wide.decode_u64(48) != start:
				return {}
			if wide.decode_u32(56) != 0x07064b50 or wide.decode_u32(60) != 0 or wide.decode_u64(64) != end or wide.decode_u32(72) != 1:
				return {}
		elif end != length - 22:
			return {}
		file.seek(start)
		var entries := {}
		var seen := {}
		var total := 0
		var safe := RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9._ /-]*$")
		for i in count:
			var header := file.get_buffer(46)
			if header.size() != 46 or header.decode_u32(0) != 0x02014b50:
				return {}
			var flags := header.decode_u16(8)
			var method := header.decode_u16(10)
			var packed := header.decode_u32(20)
			var size := header.decode_u32(24)
			var name_length := header.decode_u16(28)
			var extra := header.decode_u16(30)
			var comment := header.decode_u16(32)
			var kind := (header.decode_u32(38) >> 28) & 15
			var local := header.decode_u32(42)
			if local == 0xffffffff:
				if extra != 12:
					return {}
				file.seek(file.get_position() + name_length)
				var offset := file.get_buffer(12)
				if offset.size() != 12 or offset.decode_u32(0) != 0x00080001:
					return {}
				local = offset.decode_u64(4)
				file.seek(file.get_position() - name_length - 12)
			if flags not in [0, 0x800] or method not in [0, 8] or header.decode_u16(34) != 0:
				return {}
			if name_length < 1 or name_length > 240 or size > MAX_ENTRY or local + 30 + packed > start:
				return {}
			var raw := file.get_buffer(name_length)
			var name := raw.get_string_from_ascii()
			if raw.size() != name_length or name.to_ascii_buffer() != raw or safe.search(name) == null:
				return {}
			var key := name.trim_suffix("/").to_lower()
			if seen.has(key):
				return {}
			seen[key] = true
			for component in key.split("/"):
				if component.is_empty() or component == "." or component == ".." or component != component.strip_edges():
					return {}
			var next := file.get_position() + extra + comment
			if next > end:
				return {}
			file.seek(local)
			var local_header := file.get_buffer(30)
			if local_header.size() != 30 or local_header.decode_u32(0) != 0x04034b50:
				return {}
			if local_header.decode_u16(6) != flags or local_header.decode_u16(8) != method:
				return {}
			if local_header.decode_u16(26) != name_length or file.get_buffer(name_length) != raw:
				return {}
			if file.get_position() + local_header.decode_u16(28) + packed > start:
				return {}
			file.seek(next)
			if name.ends_with("/"):
				if size != 0 or kind not in [0, 4]:
					return {}
				continue
			if kind not in [0, 8] or size == 0 or packed == 0 or (method == 0 and size != packed):
				return {}
			if (name == MARKER and size > 128) or (name == MANIFEST and size > 256 * 1024):
				return {}
			total += size
			if total > MAX_TOTAL:
				return {}
			entries[name] = size
		if file.get_position() != end or not entries.has(MARKER) or not entries.has(MANIFEST):
			return {}
		return {"files": entries, "total": total}

	func _manifest(archive: ZIPReader, files: Dictionary) -> Dictionary:
		var marker := archive.read_file(MARKER)
		if marker.size() != files[MARKER] or marker.get_string_from_utf8().strip_edges() != "HLEIG-FRANCO-DATA-1":
			return {}
		var content := archive.read_file(MANIFEST)
		if content.size() != files[MANIFEST]:
			return {}
		var expected := {}
		var expression := RegEx.create_from_string("^([0-9a-fA-F]{64}) \\*(.+)$")
		for line in content.get_string_from_utf8().trim_prefix("\ufeff").trim_suffix("\n").split("\n"):
			var match_line := expression.search(line.trim_suffix("\r"))
			if match_line == null:
				return {}
			var name := match_line.get_string(2)
			if not files.has(name) or expected.has(name) or name in [MARKER, MANIFEST]:
				return {}
			expected[name] = match_line.get_string(1).to_lower()
		if expected.size() + 2 != files.size():
			return {}
		return expected

	func _write_one(archive: ZIPReader, name: String, size: int, expected: String) -> String:
		var data := archive.read_file(name)
		if data.size() != size:
			return "bad"
		var path := _scratch.path_join(name)
		if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
			return "space"
		var output := FileAccess.open(path, FileAccess.WRITE)
		if output == null:
			return "space"
		var stored := output.store_buffer(data)
		output.flush()
		output.close()
		if not stored or FileAccess.get_size(path) != size:
			return "space"
		if not expected.is_empty() and FileAccess.get_sha256(path) != expected:
			return "bad"
		return "ok"

	func extract(documents: String) -> String:
		var path := documents.path_join(MARKER)
		if not FileAccess.file_exists(path):
			return "missing"
		var index := _index(path)
		if index.is_empty():
			return "bad"
		var directory := DirAccess.open(documents)
		if directory == null or directory.get_space_left() < int(index.total) + RESERVE:
			return "space"
		var archive := ZIPReader.new()
		if archive.open(path) != OK:
			return "bad"
		var expected := _manifest(archive, index.files)
		if expected.is_empty():
			archive.close()
			return "bad"
		_scratch = documents.path_join(".franco-import-" + Crypto.new().generate_random_bytes(16).hex_encode())
		if DirAccess.make_dir_absolute(_scratch) != OK:
			_scratch = ""
			archive.close()
			return "space"
		var written := 0
		for name in index.files:
			if not _advance(int(99.0 * written / int(index.total))):
				archive.close()
				return "cancelled"
			var result := _write_one(archive, name, index.files[name], expected.get(name, ""))
			if result != "ok":
				archive.close()
				return result
			written += int(index.files[name])
		archive.close()
		return "ok"

	# Commit on the main thread only after the host validates its own catalog.
	func publish(documents: String, validate: Callable) -> String:
		var target := documents.path_join("Franco")
		if _scratch.is_empty() or not validate.call(_scratch):
			return "bad"
		if DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
			return "conflict"
		if DirAccess.rename_absolute(_scratch, target) != OK:
			return "conflict"
		_scratch = ""
		return "ready"

	func discard() -> void:
		if not _scratch.is_empty():
			_remove_scratch(_scratch)
			_scratch = ""

	func _remove_scratch(path: String) -> void:
		var directory := DirAccess.open(path)
		if directory == null:
			return
		for file in directory.get_files():
			directory.remove(file)
		for child in directory.get_directories():
			if not directory.is_link(child):
				_remove_scratch(path.path_join(child))
		DirAccess.remove_absolute(path)
