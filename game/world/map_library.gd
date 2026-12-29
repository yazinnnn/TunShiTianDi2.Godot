extends RefCounted
## 标题出现时按开局路线预载，再准备其余地图。线程只持有门表、地图索引和只读图像，
## 不访问场景树、游戏进度、存档或渲染服务器。进入未就绪的地图时主线程可以直接准备它。

const Art = preload("map_art.gd")
const Images = preload("map_images.gd")
const GameData = preload("res://game/state/game_data.gd")
const View = preload("map_view.gd")
const StoryPages = preload("story_pages.gd")
const Textures = preload("res://game/rendering/map_textures.gd")
const Layout = preload("res://game/paper/layout.gd")
const FIRST := ["0D", "02", "00", "0B", "03", "0C", "09", "12"]
const WORKERS := 3
const RESIDENT_AREAS := 8
const RESIDENT_AREAS_LOW := 3
const AREA_LIMIT_LOW := 6
const PackedSurface = preload("res://game/paper/packed_surface.gd")
const MemoryMode = preload("res://game/state/memory_mode.gd")

var maps: Array
var by_code := {}
var doors := {}
var images: Images
var textures: Textures
var _art_source
var _mutex := Mutex.new()
var _threads: Array[Thread] = []
var _jobs: Array[Dictionary] = []
var _doors: Array
var _animations := {}
var _art := {}
var _layer_sets := {}
var _resident: Array[Area] = []
var _areas := {}
var _saved_world: Area
var _pending := 0
var _ready_count := 0
var _preparing := {}
var _low_memory := MemoryMode.low_memory()
var hits := 0
var misses := 0


# 只保留每张地图最近一次使用的布局。原始格与显示层都逐字节相符才可复用，
# 这样即便在同一间屋里读回旧档，也不会把开过的箱子或剧情桥面带过去。
class Area:
	var key: String
	var layout: Layout
	var tiles: Art
	var shades: PackedSurface
	var reflection: PackedSurface
	var raw_bytes: PackedByteArray
	var visual_bytes: PackedByteArray

	# 预装和游戏过程中生成的布局按同一规则收起。只压缩一次，重访时复用压缩结果。
	func park(textures: Textures = null):
		if layout.shade_map.get_data_size() >= 32768:
			if shades == null:
				shades = PackedSurface.new(layout.shade_map)
			if textures != null:
				textures.release(layout.shade_map)
			layout.shade_map = null
		if layout.mirror.get_data_size() >= 32768:
			if reflection == null:
				reflection = PackedSurface.new(layout.mirror)
			if textures != null:
				textures.release(layout.mirror)
			layout.mirror = null

	func activate(textures: Textures):
		if layout.shade_map == null:
			layout.shade_map = shades.unpack()
		if layout.mirror == null:
			layout.mirror = reflection.unpack()
		layout.upload(textures)

	func matches(art: Art, raw: Image, visual: Image, signs: Dictionary) -> bool:
		return (
			tiles == art
			and layout.signs == signs
			and raw_bytes == raw.get_data()
			and visual_bytes == visual.get_data()
		)


func _init(data := GameData.new(), source = null):
	# 地图索引、原图与不可变图块可共享。场景各自拥有可写格网、布局和预载线程。
	if source != null:
		_art_source = source
		maps = source.maps
		by_code = source.by_code
		doors = source.doors
		images = source.images
		textures = source.textures
		return
	images = Images.new()
	textures = Textures.new()
	maps = data.table("index")
	for i in maps.size():
		by_code[maps[i].code] = i
	for row in data.table("doors"):
		var tile := Vector2i(row[0], row[1])
		if not doors.has(tile):
			doors[tile] = row


func start(preferred := "", world_changes: Array = []) -> void:
	# 低内存设备不预载全部地图，进入地图时由 layout_for 按需构建。
	if _low_memory:
		return
	if not _threads.is_empty():
		prioritize(preferred)
		return
	_doors = doors.values().duplicate(true)
	var order := FIRST.duplicate()
	for entry: Dictionary in maps:
		if entry.code != "01" and entry.code not in FIRST:
			order.append(entry.code)
	if preferred in order and preferred != FIRST[0]:
		order.erase(preferred)
		order.insert(1, preferred)
	for code in order:
		var entry: Dictionary = maps[by_code[code]]
		var art: Dictionary = maps[by_code[View.ART_MAP.get(code, code)]]
		var job := {
			"entry": entry.duplicate(true),
			"art": art.duplicate(true),
			"changes": world_changes if code == "00" else [],
		}
		_jobs.append(job)
		_preparing[entry.key] = true
	_ready_count = 0
	_pending = _jobs.size()
	var count := clampi(OS.get_processor_count() - 2, 1, WORKERS)
	for i in count:
		var worker := Thread.new()
		if worker.start(_worker, Thread.PRIORITY_LOW) == OK:
			_threads.append(worker)
	if _threads.is_empty():
		_jobs.clear()
		_preparing.clear()
		_pending = 0


func prioritize(key: String):
	if key.is_empty():
		return
	_mutex.lock()
	for i in _jobs.size():
		if _jobs[i].entry.key == key:
			var next := _jobs[i]
			_jobs.remove_at(i)
			_jobs.push_front(next)
			break
	_mutex.unlock()


func stop():
	_mutex.lock()
	_jobs.clear()
	_preparing.clear()
	_mutex.unlock()
	for worker in _threads:
		worker.wait_to_finish()
	_threads.clear()


func preparing(key: String) -> bool:
	_mutex.lock()
	var pending := _preparing.has(key)
	_mutex.unlock()
	return pending


func progress() -> Vector2i:
	_mutex.lock()
	var value := Vector2i(_ready_count, _pending)
	_mutex.unlock()
	return value


func _worker():
	while true:
		_mutex.lock()
		if _jobs.is_empty():
			_mutex.unlock()
			return
		var job: Dictionary = _jobs.pop_front()
		_mutex.unlock()
		_prepare(job.entry, job.art, job.changes)
		_mutex.lock()
		_preparing.erase(job.entry.key)
		_ready_count += 1
		_mutex.unlock()


func _prepare(entry: Dictionary, art: Dictionary, changes: Array) -> void:
	var tiles := tile_set(entry, art)
	var raw := images.image(entry.grid)
	if entry.code in View.RIMS:
		images.image("rims/%s.png" % entry.key)
	var signs := View.shop_signs(entry, raw, _doors)
	var view := View.new()
	var visual := view.display(images, raw, int(entry.kind), entry.key, false)
	_store(entry.key, _build(entry, art, tiles, raw, visual, signs))
	if entry.key == "00":
		if not changes.is_empty():
			_prepare_saved_world(entry, art, tiles, changes)
		# 北、南两页和旧档的剧情层都已就绪。进入大地图不必等待海岛分屏。
		_mutex.lock()
		_preparing.erase(entry.key)
		_mutex.unlock()
		# 邪马台沿用大地图的碰撞与存档坐标，但补景和坡度来自另一分屏。
		var island := entry.merged({"slope_key": "00_isle"})
		var coast := view.display(images, raw, int(entry.kind), entry.key, true)
		_store("00_isle", _build(island, art, tiles, raw, coast, signs))


# 与 maps.open_map 的顺序一致。先更新通行图，再在补景之后补回剧情格。
# 只发布已经建好的布局。切换存档或跳过开场都不需要等待此任务。
func _prepare_saved_world(entry: Dictionary, art: Dictionary, tiles: Art, changes: Array) -> void:
	var raw := images.image("grids/00.png").duplicate() as Image
	StoryPages.apply_changes(raw, changes)
	var visual := View.scenery(images, raw, "00")
	if visual != raw:
		StoryPages.apply_changes(visual, changes)
	var area := _build(entry, art, tiles, raw, visual, {})
	area.park()
	_mutex.lock()
	_saved_world = area
	_mutex.unlock()


func _store(key: String, area: Area):
	area.park()
	_mutex.lock()
	# 如果玩家已抢先进入，保留玩家看到的实际场景。
	if not _areas.has(key):
		_areas[key] = area
	_mutex.unlock()
	_trim_areas()


func _animation(art: Dictionary) -> Image:
	if art.cycle.is_empty():
		return null
	var name: String = art.cycle[0]
	_mutex.lock()
	var result: Image = _animations.get(name)
	_mutex.unlock()
	if result == null:
		result = images.motion(art)
		Layout.fix_house_colors(result, int(art.bank))
		_mutex.lock()
		result = _animations.get_or_add(name, result)
		_mutex.unlock()
	return result


func tile_set(entry: Dictionary, art: Dictionary) -> Art:
	if _art_source != null:
		return _art_source.tile_set(entry, art)
	var key: String = entry.key + "/" + art.key
	if art.has("well_layers"):
		key += "/well"
	_mutex.lock()
	var result: Art = _art.get(key)
	_mutex.unlock()
	if result == null:
		# 同层表的城镇复用遮罩和投影。山道依赖石块的原图颜色，单独区分。
		var layer_key := "%s/%d/%d" % [art.layers, art.kind, art.bank]
		if entry.code in Art.Mountains.PATHS or art.has("well_layers"):
			layer_key += "/" + key
		_mutex.lock()
		var shared: Art = _layer_sets.get(layer_key)
		_mutex.unlock()
		result = Art.new()
		result.prepare(images, entry, art, _animation(art), shared)
		_mutex.lock()
		_layer_sets.get_or_add(layer_key, result)
		result = _art.get_or_add(key, result)
		_mutex.unlock()
	return result


func _build(
	entry: Dictionary, art: Dictionary, tiles: Art, raw: Image, visual: Image, signs: Dictionary
) -> Area:
	var area := Area.new()
	area.key = entry.get("slope_key", entry.key)
	area.raw_bytes = raw.get_data()
	area.visual_bytes = visual.get_data()
	area.tiles = tiles
	area.layout = Layout.new(tiles.layer_heights)
	area.layout.build(
		entry, art, raw, visual, tiles.mask, signs, images, tiles.painted if tiles.count else null
	)
	return area


func layout_for(entry: Dictionary, art: Dictionary, raw: Image, visual: Image, signs: Dictionary) -> Layout:
	var key: String = entry.get("slope_key", entry.key)
	var tiles := tile_set(entry, art)
	var area := _find_layout(key, tiles, raw, visual, signs)
	if area != null:
		hits += 1
	else:
		misses += 1
		# 当前格网仍可能开箱或切换剧情。不要把运行中可写的 Image 留给下一次读档。
		var raw_copy := raw.duplicate() as Image
		var visual_copy := raw_copy if raw == visual else visual.duplicate() as Image
		area = _build(entry, art, tiles, raw_copy, visual_copy, signs)
	_mutex.lock()
	_areas[key] = area
	if _saved_world == area:
		_saved_world = null
	_mutex.unlock()
	_activate(area)
	_trim_areas()
	return area.layout


# 预热、同图换档和切图使用完全一样的命中条件，避免沿用旧宝箱或桥面。
func _find_layout(key: String, tiles: Art, raw: Image, visual: Image, signs: Dictionary) -> Area:
	_mutex.lock()
	var cached: Area = _areas.get(key)
	var saved := _saved_world
	_mutex.unlock()

	if cached != null and cached.matches(tiles, raw, visual, signs):
		return cached
	if saved != null and saved.key == key and saved.matches(tiles, raw, visual, signs):
		return saved
	for recent in _resident:
		if recent.key == key and recent != cached and recent.matches(tiles, raw, visual, signs):
			return recent
	return null


func _activate(area: Area):
	_resident.erase(area)
	_resident.append(area)
	var limit := RESIDENT_AREAS_LOW if _low_memory else RESIDENT_AREAS
	if _resident.size() > limit:
		var old: Area = _resident.pop_front()
		old.park(textures)
	area.activate(textures)


# 低内存设备只保留最近几张地图布局，避免长时间游戏后 _areas 无限增长。
func _trim_areas() -> void:
	if not _low_memory:
		return
	_mutex.lock()
	if _areas.size() <= AREA_LIMIT_LOW:
		_mutex.unlock()
		return
	var removable: Array[String] = []
	for key in _areas.keys():
		if _areas.size() - removable.size() <= AREA_LIMIT_LOW:
			break
		var area: Area = _areas[key]
		if area == _saved_world or _resident.has(area):
			continue
		removable.append(key)
	_mutex.unlock()
	for key in removable:
		_mutex.lock()
		var area: Area = _areas.get(key)
		_areas.erase(key)
		_mutex.unlock()
		if area != null:
			area.park(textures)


# 只从已经发布的布局提取纹理。后台仍在准备时返回空列表，不在标题界面等待。
func ready_images(key: String) -> Array[Image]:
	_mutex.lock()
	var area: Area = _areas.get(key)
	_mutex.unlock()
	if area == null:
		return []
	_activate(area)
	var city := area.layout
	var art := area.tiles
	var result: Array[Image] = [
		art.mask,
		art.shadow,
		art.atlas,
		art.painted,
		city.floor_grid,
		city.shade_map,
		city.mirror,
		city.anim if city.anim_count else city.atlas
	]
	if city.slopes != null:
		result.append(city.slopes)
	return result
