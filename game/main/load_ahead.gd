extends Node
## 标题和开场对白期间分帧预热音频、地图和战斗特效。战场背景随主场景异步加载。
const Records = preload("res://game/state/records.gd")
const MemoryMode = preload("res://game/state/memory_mode.gd")
const UPLOAD_BUDGET_US := 1400
const CUES := [0x3c, 0x1a, 0x2c, 0x29, 0x2b]
const MUSIC := [0, 0x0e, 0x0b, 7, 1, 0x12, 3, 0x16, 0x0a]
var _host
var _places: Array[String] = ["0D", "02", "00", "0B", "03", "0C"]
var _collection := Thread.new()
var _images: Array[Image] = []
var _audio := 0


func _ready() -> void:
	_host = get_parent()
	# 低内存设备完全跳过预热（地图、地图纹理、音频、战斗特效都按需加载）。
	if MemoryMode.low_memory():
		MemoryMode.log_memory("load_ahead_skip")
		_places.clear()
		queue_free()
		return
	var record := _last_record()
	var preferred := ""
	var changes: Array = []
	if not record.is_empty():
		var file: String = _host.front.field.records.collection_path()
		_collection.start(Records.read_document.bind(file), Thread.PRIORITY_LOW)
		preferred = _host.maps[_host.by_code[record.at[0]]].key
		if preferred != _places[0]:
			_places.erase(preferred)
			_places.insert(1, preferred)
		# 北部地图覆盖最广。只为最近档多备这一张，保留新游戏使用的原图。
		var pages = _host.story_pages
		var mask: int = pages.mask_for_state(record.state, "00")
		changes = pages.changes("00", mask).duplicate(true)
	_host.map_library.start(preferred, changes)


func _last_record() -> Dictionary:
	var field = _host.front.field
	var index: int = field.saved_slot - 1
	if index < 0 or index >= field.slots.size():
		return {}
	return field.slots[index]


func _process(_delta):
	if _collection.is_started() and not _collection.is_alive():
		_host.front.field.records.accept_collection(_collection.wait_to_finish())
	var ui = _host.front
	var audience: bool = ui.mode == ui.Mode.TALK and _host.maps[_host.index].code == "0D"
	if not audience and ui.mode not in [ui.Mode.TITLE, ui.Mode.MENU, ui.Mode.PROLOGUE, ui.Mode.COMMAND]:
		_prepare_battle(ui.battlefield)
		return
	if _audio < CUES.size():
		_host.sfx.clip(CUES[_audio])
		_audio += 1
		return
	if _audio == CUES.size():
		ui.title_screen.opening.prepare()
		_audio += 1
		return
	var song := _audio - CUES.size() - 1
	if song < MUSIC.size():
		_host.bgm.song(MUSIC[song])
		_audio += 1
		return
	if MemoryMode.low_memory():
		# 低内存设备也不预载战斗特效和攻击图集，留到进入战斗时按需加载。
		_finish_when_ready()
		return
	if _images.is_empty():
		if _places.is_empty():
			_prepare_battle(ui.battlefield)
			return
		var key: String = _places.front()
		_images = _host.map_library.ready_images(key)
		if _images.is_empty():
			return
		_places.pop_front()
	var until := Time.get_ticks_usec() + UPLOAD_BUDGET_US
	while not _images.is_empty() and Time.get_ticks_usec() < until:
		_host.map_library.textures.texture(_images.pop_front())


func _prepare_battle(stage) -> void:
	if stage.visible:
		_finish_when_ready()
		return
	# 跳过菜单直接遇敌时，先上传攻击图集。
	if _host.front.mode == _host.front.Mode.ENCOUNTER and not stage.strike.texture:
		stage.strike.prepare()
		return
	if stage.fire.frames.is_empty():
		stage.fire.prepare()
		return
	if not stage.tactics.prepare_next():
		return
	if not stage.burning.bank:
		stage.burning.prepare(stage.fire)
		return
	if not stage.strike.texture:
		stage.strike.prepare()
	_finish_when_ready()


func _finish_when_ready() -> void:
	if not _collection.is_started():
		queue_free()


func _exit_tree() -> void:
	if _collection.is_started():
		_collection.wait_to_finish()
