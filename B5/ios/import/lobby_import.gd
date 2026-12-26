var _documents := ""
var _validate_franco: Callable
var _import_button: Button
var _import_thread: Thread
var _importer: FrancoImporter
var _last_progress := -1

func configure_franco_import(documents: String, validate: Callable) -> void:
	_documents = documents
	_validate_franco = validate

func _import_text(zh: String, en: String) -> String:
	return zh if OS.get_locale_language() == "zh" else en

func _prepare_import(box: VBoxContainer) -> void:
	if _documents.is_empty():
		return
	_import_button = _button(box, _import_text("导入 Franco.marker", "Import Franco.marker"), _begin_import)
	var target := _documents.path_join("Franco")
	_import_button.visible = not DirAccess.dir_exists_absolute(target)
	if not _import_button.visible:
		# An incomplete transfer must remain recoverable from the lobby.
		_import_button.visible = not _validate_franco.call(target)
		if _import_button.visible:
			_status_message(_import_text("已有 Franco 目录未通过检查，请备份并移走后再导入。", "Back up and move the incomplete Franco folder before importing."))
		return
	if _import_button.visible and FileAccess.file_exists(_documents.path_join("Franco.marker")):
		_status_message(_import_text("已找到数据包，点下方按钮导入一次。", "Package found. Tap Import Franco.marker once."))

func _begin_import() -> void:
	if _busy or _in_game or _cold_relaunch_required or not _room.is_empty():
		return
	var target := _documents.path_join("Franco")
	if DirAccess.dir_exists_absolute(target) or FileAccess.file_exists(target):
		_finish_import("ready" if _validate_franco.call(target) else "conflict")
		return
	if not FileAccess.file_exists(_documents.path_join("Franco.marker")):
		_finish_import("missing")
		return
	_busy = true
	_update_controls()
	_import_button.disabled = true
	_last_progress = -1
	_importer = FrancoImporter.new()
	_import_thread = Thread.new()
	if _import_thread.start(_importer.extract.bind(_documents)) != OK:
		_finish_import("failed")

func _poll_import() -> void:
	if _import_thread.is_alive():
		var progress := _importer.progress()
		if progress != _last_progress:
			_last_progress = progress
			_status_message(_import_text("正在导入并校验 %d%%，请保持应用打开。", "Importing and checking %d%%. Keep the app open.") % progress)
		return
	var result: String = _import_thread.wait_to_finish()
	if result == "ok":
		result = _importer.publish(_documents, _validate_franco)
	_finish_import(result)

func _finish_import(result: String) -> void:
	if _importer != null:
		_importer.discard()
	_import_thread = null
	_importer = null
	_busy = false
	_update_controls()
	_import_button.disabled = false
	match result:
		"ready":
			_import_button.hide()
			_game = _resolve_game_root.call()
			_status_message(_import_text("游戏数据已就绪。可以在「文件」中移走原始包。", "Game data ready. You can move the original archive out of the app folder."))
		"missing":
			_status_message(_import_text("在「文件」中把 Franco.marker 放到「我的 iPhone」下的游戏目录，再点导入。", "In Files, copy Franco.marker to this app under On My iPhone, then tap Import."))
		"space":
			_status_message(_import_text("可用空间不足或无法写入。请腾出空间后重试。", "Not enough space or cannot write. Free up space and try again."))
		"conflict":
			_status_message(_import_text("已有 Franco 目录，已保留。请备份并移走旧目录后重试。", "Existing Franco folder preserved. Back it up and move it aside before retrying."))
		"bad":
			_status_message(_import_text("数据包未通过校验。请等文件复制完成，或换用完整的 Franco.marker。", "Package check failed. Finish copying or replace it with a complete Franco.marker."))
		_:
			_status_message(_import_text("导入中断，请重试。", "Import interrupted. Try again."))

func _exit_tree() -> void:
	if _import_thread != null and _import_thread.is_started():
		_importer.cancel()
		_import_thread.wait_to_finish()
		_importer.discard()
