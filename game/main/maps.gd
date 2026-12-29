extends Node2D
@export var home_enabled := false
var people := preload("res://game/world/people.gd").new()
var front := preload("res://game/main/front.gd").new()
var maps: Array
var index := 0
const March := preload("res://game/world/field_march.gd")
# 队伍默认使用赤兔马步幅（每格 8 帧），穿脱坐骑不叠加。
const PLAYER_MARCH_FLAGS := 0x02
# $67 的工作区是 FC 第 $0C–$11 页，导出图左右各有一页镜头余量。
const STONE_FIRST_COLUMN := 16
const STONE_COLUMNS := 6 * 16
const STONE_ENTRANCE := Vector2i(53, 15)
const STONE_EXIT := Vector2i(73, 35)
const Music := preload("res://game/audio/bgm.gd")
const Effects := preload("res://game/audio/sfx.gd")
var bgm: Music
var sfx: Effects
var _from_title := false
var _setup_steps: Array[Callable] = []
const AudioPanel = preload("res://game/ui/audio_panel.gd")
var audio_panel: AudioPanel
var blocked_direction := Vector2.ZERO
var march := March.new()
const MapAir = preload("res://game/rendering/map_air.gd")
var air: MapAir
var sign_sheet: ImageTexture
var boards: Array[Sprite2D] = []
var board_feet: Array[Vector2] = []
var capture_time := -1.
const MapLibrary = preload("res://game/world/map_library.gd")
const MemoryMode = preload("res://game/state/memory_mode.gd")
var game_data := preload("res://game/state/game_data.gd").new()
const AUDIT_TOOL := "res://tools/support/map_audit.gd"
const MapView = preload("res://game/world/map_view.gd")
const FieldWarmup = preload("res://game/rendering/field_warmup.gd")
var map_library: MapLibrary
var shop_signs := {}
var mat := ShaderMaterial.new()
var depth: ColorRect
var focus_input: BackBufferCopy
@onready var landscape: ColorRect = $Landscape
@onready var overlay: CanvasLayer = $Overlay
@onready var caption_label: Label = $Overlay/Caption
var room_focus := ShaderMaterial.new()
var field_focus := ShaderMaterial.new()
var grid: Image
var story_pages := preload("res://game/world/story_pages.gd").new()
var tomb := preload("res://game/world/tomb.gd").new()
var story_mask := 0
var finite_map := false
var pass_rim := false
var pos: Vector2
var dest: Vector2
var fly := false
var elapsed := 0.0
var frame_count := 0
const WORLD_WATER_PERIOD := 4.0  # 每四秒向右流过一格，原图为 16 像素。
var unlit := false
var interior_view := false
var court_view := false
var interior_lights := preload("res://game/paper/layout.gd").RoomLights.new()
var hdr_enabled := true
var fire_positions := PackedVector2Array()
var wall_fire_mask := 0
var cave_lights := preload("res://game/rendering/cave_lights.gd").new()
const SPRITE_LIGHT := preload("res://game/rendering/sprite_light.gdshader")
const CLOUD_NOISE := FieldWarmup.CLOUD_NOISE
const MapShadows = preload("res://game/rendering/map_shadows.gd")
var map_shadows: MapShadows


func sprite_light() -> ShaderMaterial:
	var result := ShaderMaterial.new()
	result.shader = SPRITE_LIGHT
	result.set_shader_parameter("cloud_noise", CLOUD_NOISE)
	return result


var overview := false
const FLAT := Vector4(1.0, 1.0, 0.0, 1.0)
const TOWN := Vector4(1.185, 1.025, 0.265, 1.24)
const WORLD := Vector4(1.112, 1.012, 0.18, 1.14)
const CAMP := Vector4(1.135, 1.016, 0.20, 1.16)
const HALL := Vector4(1.073, 1.008, 0.105, 1.09)
const CAVE := Vector4(1.052, 1.006, 0.08, 1.06)
var layer_view := 0
# 正式走图默认采用中度倾斜。正俯视、全图和调试图层仍保留原来的像素坐标。
var tilted := true
# 同一组露天山道固定使用正俯视。62 是未使用的山页，63 是同图集的湖，
# 不改变湖和其它地图的视角，也不改写存档中的全局选择。
const Mountains := preload("res://game/rendering/mountains.gd")
var mountain_clouds: ImageTexture


func on_mountain() -> bool:
	return index >= 0 and index < maps.size() and maps[index].code in Mountains.PATHS


func use_perspective() -> bool:
	return tilted and !on_mountain()


const MobileSurface = preload("res://game/rendering/mobile_surface.gd")
var split_flat := MobileSurface.split_flat()
var mobile_world: MobileSurface
const PaperStage = preload("res://game/paper/stage.gd")
var paper: PaperStage
const Fleet = preload("res://game/paper/fleet.gd")
var fleet: Fleet
var visual_grid: Image
var island_view := false
var layer_masks: Image
var display_art: Dictionary
var hidden_hud := false
var lens := FLAT
# zoom 是正俯视下的实际屏幕倍率。manual_zoom 仅用于核图工具锁定物理像素。
var zoom := PaperStage.FIELD_PIXEL_SCALE
var manual_zoom := false


func map_anchor(size: Vector2) -> Vector2:
	if overview:
		return size * Vector2(.5, .57)
	var center := size * .5
	if lens != FLAT or fly or fleet.visible or front.campaign.ferry.sailing:
		return center
	# 平面室内的精灵中心比原始格心高 3 个 FC 像素。只校正画面，不改变踩格点。
	var origin := center + (pos - actor_foot(pos) + Vector2(0, 7.5)) * zoom
	return origin.round() if is_equal_approx(zoom, roundf(zoom)) else origin


func camera_lens(kind: int) -> Vector4:
	if !use_perspective() or overview:
		return FLAT
	match kind:
		0, 5:
			return WORLD
		1:
			return TOWN
		2:
			return HALL
		4, 8, 12:
			return CAVE
		6, 9:
			return CAMP
	return FLAT


var panel: VBoxContainer
var list: ItemList
var songs: OptionButton


# 开场音乐留在根视口继续播放，避免重新挂载播放器时打断当前曲目。
func use_title_music(player: Music) -> void:
	_from_title = true
	process_mode = Node.PROCESS_MODE_DISABLED
	hide()
	front.hide()
	$Overlay.hide()
	bgm = player
	$Music.free()
	tree_exiting.connect(bgm.queue_free, CONNECT_ONE_SHOT)


func _ready() -> void:
	if not bgm:
		bgm = $Music
	sfx = bgm.sfx
	if map_library == null:
		map_library = MapLibrary.new(game_data)
	maps = map_library.maps
	by_code = map_library.by_code
	doors = map_library.doors
	# 每一步只创建本帧就能挂树的节点。即使关闭启动页，也能随场景完整释放。
	add_child(front)
	front.setup(self)
	_setup_steps = [_setup_rendering, _setup_atmosphere, _setup_paper, front.setup_screen]
	if _from_title:
		_setup_steps.append(_preload_maps)
	_setup_steps.append_array([_setup_controls, _setup_people, front.setup_story, _start_screen])
	# 地图工具和直接启动的场景仍在 ready 当帧可用。启动页每帧只取一小步。
	if not _from_title:
		while not prepare_next():
			pass
	if MemoryMode.low_memory():
		MemoryMode.log_memory("maps_ready")


func prepare_next() -> bool:
	if not _setup_steps.is_empty():
		_setup_steps.pop_front().call()
	return _setup_steps.is_empty()


func activate_title() -> void:
	process_mode = Node.PROCESS_MODE_INHERIT
	show()
	overlay.show()
	front.show()
	$CrtLayer.visible = $CrtLayer.mode != 0


func _setup_controls():
	panel = VBoxContainer.new()
	list = ItemList.new()
	songs = OptionButton.new()
	audio_panel = AudioPanel.new()
	# 初始控件用随包字库。读取个人设置后由 front.refresh_language 统一选择字体。
	var font := front.field.chinese.smooth_font()
	_setup_directory(font)
	setup_party()


func _setup_paper():
	paper = PaperStage.new()
	fleet = Fleet.new()
	paper.name = "PaperStage"
	add_world(paper)
	if mobile_world:
		paper.terrain.reparent(mobile_world.buffer, false)
		paper.backdrop.reparent(mobile_world.buffer, false)
		paper.finish.reparent(mobile_world.buffer, false)
	add_world(fleet)


func _setup_people():
	people.setup(self)


func add_world(node: Node) -> void:
	if mobile_world:
		if node == map_shadows or node == depth or node == air or node == focus_input:
			mobile_world.buffer.add_child(node)
		else:
			mobile_world.native.add_child(node)
	else:
		add_child(node)


func _world_resized() -> void:
	if grid:
		refresh()


func _setup_rendering() -> void:
	map_shadows = MapShadows.new()
	if MobileSurface.enabled():
		mobile_world = MobileSurface.new()
		mobile_world.name = "MobileWorld"
		add_child(mobile_world)
		landscape.reparent(mobile_world.buffer, false)
		get_viewport().size_changed.connect(_world_resized)
	mat.shader = MobileSurface.FLAT if split_flat else preload("res://game/rendering/land.gdshader")
	add_world(map_shadows)
	mat.set_shader_parameter("shadow_map", map_shadows.get_texture())
	landscape.material = mat
	sign_sheet = ImageTexture.create_from_image(preload("res://assets/world/shop.png"))


func _setup_atmosphere():
	air = MapAir.new()
	depth = ColorRect.new()
	focus_input = BackBufferCopy.new()
	air.name = "Atmosphere"
	add_world(air)
	mat.set_shader_parameter("cloud_noise", CLOUD_NOISE)
	room_focus.shader = load("res://game/rendering/depth.gdshader")
	field_focus.shader = MobileSurface.FINISH if mobile_world else preload("res://game/paper/finish.gdshader")
	if mobile_world:
		field_focus.set_shader_parameter("cloud_noise", CLOUD_NOISE)
	depth.material = room_focus
	depth.z_index = 300
	# 漂浮粒子采样地面后，景深另取包含队伍和粒子的完整画面。
	focus_input.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	focus_input.z_index = 299
	focus_input.name = "FocusInput"
	add_world(focus_input)
	add_world(depth)


func _setup_directory(font: Font) -> void:
	caption_label.add_theme_font_override("font", font)
	panel.hide()
	overlay.add_child(panel)
	panel.theme = Theme.new()
	panel.theme.default_font = font
	panel.position = Vector2(18, 60)
	panel.size = Vector2(390, 630)
	list.allow_search = false
	panel.add_child(list)
	var backing := StyleBoxFlat.new()
	backing.bg_color = Color("111d27db")
	backing.set_content_margin_all(5)
	list.add_theme_stylebox_override("panel", backing)
	panel.add_child(audio_panel)
	audio_panel.setup(bgm, songs)
	audio_panel.version_changed.connect(refresh)
	songs.add_item("")
	for id in bgm.titles.size():
		songs.add_item("")
	songs.item_selected.connect(func(slot): bgm.audition(slot - 1))
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.item_activated.connect(choose)
	list.item_selected.connect(func(_slot): sfx.play(Effects.CURSOR))


func refresh_language(font: Font):
	var chinese = front.field.chinese
	panel.theme.default_font = font
	caption_label.add_theme_font_override("font", font)
	songs.set_item_text(0, chinese.display("BGM  跟随地图"))
	for id in bgm.titles.size():
		songs.set_item_text(id + 1, chinese.display("试听  %02X   %s" % [id, bgm.titles[id]]))
	audio_panel.refresh_language(chinese)
	if panel.visible:
		populate_directory()


func _start_screen() -> void:
	if front.wu.active:
		return
	var args := OS.get_cmdline_user_args()
	var audit_mode := (
		OS.has_feature("editor") and ("--weather" in args or "--layers" in args or "--audit" in args)
	)
	if home_enabled and not audit_mode and "--maps" not in args:
		_show_title()
		return
	open_map(0)
	if audit_mode:
		var audit = load(AUDIT_TOOL).new(self)
		if "--weather" in args:
			audit.weather_shots()
		elif "--layers" in args:
			audit.layer_shots()
		else:
			audit.audit()


func _show_title() -> void:
	if MemoryMode.low_memory():
		_set_world_visible(false)
	get_window().title = front.field.chinese.window_title()
	if _from_title:
		front.change(front.Mode.MENU)
	else:
		front.title()
		_preload_maps()
	if not _from_title and DisplayServer.get_name() != "headless" and not MemoryMode.low_memory():
		var warmup := FieldWarmup.new()
		add_child(warmup)
		warmup.follow(front)


func _preload_maps() -> void:
	add_child(preload("res://game/main/load_ahead.gd").new())


# Windows 先通知窗口关闭，再销毁场景。提前收束预载，让引擎处理工作线程排队的资源释放。
func _notification(what: int):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		map_library.stop()


func _exit_tree():
	map_library.stop()


func populate_directory():
	list.clear()
	for e in maps:
		var title: String = e.code + "   " + e.name
		list.add_item(front.field.chinese.display(title))
	if index >= 0 and index < maps.size():
		list.select(index)
		list.ensure_current_is_visible()


func can_jump() -> bool:
	return front.campaign.step < 0 or noclip


func choose(k: int):
	if not can_jump():
		return
	if k >= 0 and k < maps.size():
		sfx.preview.stop()
		sfx.play(Effects.CONFIRM)
		panel.hide()
		open_map(k)


func show_music_selection():
	var track := bgm.current_track
	var field := bgm.field_track()
	var title: String = front.field.chinese.display("跟随地图  ·  " + bgm.titles[field])
	if songs.get_item_text(0) != title:
		songs.set_item_text(0, title)
	var slot := 0 if track == field else track + 1
	if songs.selected != slot:
		songs.select(slot)


func mount_signs(e: Dictionary):
	board_feet.clear()
	for board in boards:
		board.hide()
	shop_signs = MapView.shop_signs(e, grid, doors.values())
	for at: Vector2i in shop_signs:
		var n := board_feet.size()
		if n == boards.size():
			var sign := Sprite2D.new()
			sign.texture = sign_sheet
			sign.material = sprite_light()
			sign.hframes = 6
			sign.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			sign.name = "ShopSign%d" % n
			add_world(sign)
			var owner_layer := sign.get_parent()
			owner_layer.move_child(sign, air.get_index() if owner_layer == air.get_parent() else 0)
			boards.append(sign)
		boards[n].frame = shop_signs[at]
		board_feet.append(Vector2(at) * 16. + Vector2(8., 16.))


func draw_signs(size: Vector2, scale_factor: float, focus: Vector2):
	# 招牌上沿比屋面高 3 像素，底边距房屋脚线 19 像素。
	var flat := overview or layer_view != 0
	var anchor := map_anchor(size)
	for i in board_feet.size():
		var sign := boards[i]
		sign.visible = overview or layer_view != 1
		var light := sign.material as ShaderMaterial
		light.set_shader_parameter("board", true)
		light.set_shader_parameter("base_pixel", board_feet[i])
		if !flat and !unlit and !interior_view:
			paper.common(light)
		else:
			light.set_shader_parameter("fx", 0.)
		var delta := board_feet[i] - focus
		var factor := 1. if flat else 1. / (1. - lens.z * delta.y * scale_factor / size.y)
		var tilt := Vector2.ONE if flat else Vector2(lens.x, lens.y)
		var rise := 1. if flat else lens.w
		sign.position = (anchor + (delta * tilt - Vector2(0., 27. * rise)) * scale_factor * factor).round()
		sign.scale = Vector2(tilt.x, rise) * scale_factor * factor


# 赤壁水面和露天地面与室内共用图集。只对真正的房间保留黑色外部。
func room_backdrop(bank: int) -> int:
	var corner := grid.get_pixel(0, 0).r8
	if bank == 10 and corner == 0x45:
		return corner
	if bank == 2 and corner in [0xc9, 0xcf]:
		return corner
	return -1


func scenery_grid(raw: Image, key: String) -> Image:
	return MapView.scenery(map_library.images, raw, key)


func display_grid(kind: int, key: String) -> Image:
	var view := MapView.new()
	var result := view.display(map_library.images, grid, kind, key, island_view)
	mat.set_shader_parameter("empty_region", view.empty_region)
	return result


# 目录定位避开共享分屏的外部空格、门槛和返回格。实际传送仍由入口记录落点。
func directory_spot(entry: Dictionary) -> Vector2:
	# 从船阵南侧开口入镜，中央红船和我方航船不重叠。实际传送仍使用原落点。
	if entry.code == "0C":
		return Vector2(8.5, 10.5) * 16.
	var marker := Vector2i(entry.start[0], entry.start[1])
	var best := marker
	if entry.bank == 3:
		for y in mini(grid.get_height(), 8):
			for x in grid.get_width():
				if grid.get_pixel(x, y).r8 == 0x46:
					marker = Vector2i(x, y + 4)
					best = marker
	if !entry.fly and grid.get_pixelv(marker).g8 >= 8:
		var score := INF
		for y in grid.get_height():
			for x in grid.get_width():
				if grid.get_pixel(x, y).g8 > 2:
					continue
				var point := Vector2i(x, y)
				var dist := float(marker.distance_squared_to(point))
				for dir: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
					var q := point + dir
					if !Rect2i(Vector2i.ZERO, grid.get_size()).has_point(q) or grid.get_pixelv(q).g8 >= 8:
						dist += 3.
				if dist < score:
					score = dist
					best = point
	return Vector2(best) * 16. + Vector2(8, 8)


# 三个仓库共享 6D 的图。进门前一格与返回朝向也在存档的路径里。
func warehouse_site() -> String:
	if maps[index].code != "6D" or history.is_empty():
		return ""
	var back: Array = history.back()
	var origin: Array = maps[back[0]].origin
	var door := Vector2i(back[1] / 16) + Vector2i(origin[0], origin[1])
	var sites: Dictionary = front.field.army.db.warehouseDoors
	# 新记录停在门格。兼容手动选图和旧记录中保留的门前一格。
	for at: Vector2i in [door, door - Vector2i(back[2])]:
		var key := "%d,%d" % [at.x, at.y]
		if sites.has(key):
			return sites[key]
	return ""


func treasure_key(at: Vector2i) -> String:
	var key := "%d,%d" % [at.x, at.y]
	var site := warehouse_site()
	if site in ["22", "6C"]:
		key += "@" + site
	return key


# $D9FA–$DA4D 只替换已登记宝箱的图块编号。通行属性、底色和原始图集不变。
func update_chests(entry: Dictionary, loading := false, pending_key := "", undo := false):
	var field = front.field
	if not field or not field.army or field.s.is_empty():
		return
	var origin := Vector2i(entry.origin[0], entry.origin[1])
	var bounds := Rect2i(Vector2i.ZERO, grid.get_size())
	var changed := false
	for key in field.s.found.keys() if loading else [pending_key]:
		if not field.army.db.chests.has(key):
			continue
		var coordinate: String = key.get_slice("@", 0)
		var world := Vector2i(int(coordinate.get_slice(",", 0)), int(coordinate.get_slice(",", 1)))
		var at := world - origin
		if not bounds.has_point(at):
			continue
		if treasure_key(world) != key:
			continue
		var tile := grid.get_pixelv(at)
		if tile.r8 != (1 if undo else 0):
			continue
		tile.r8 = 0 if undo else 1
		grid.set_pixelv(at, tile)
		if not loading and visual_grid != grid:
			visual_grid.set_pixelv(at, tile)
		changed = true
	# 在同一个洞内换档时，原来开过的箱子也可能需要重新合上。
	if paper.key == entry.code and (changed or loading and paper.city.grid.get_data() != grid.get_data()):
		paper.key = ""
	if changed and not loading:
		var texture: ImageTexture = mat.get_shader_parameter("grid")
		texture.update(visual_grid)
		refresh()


func update_story_pages():
	if story_pages.mask(front.campaign, maps[index].key) == story_mask:
		return
	open_map(index, false, -1, true, true)


# 直接选图与新游戏共用第一处野外入口。门表的顺序决定多入口城镇的默认出口。
func append_world_return(code: String):
	for row in doors.values():
		if row[2] != code or row[1] < 1020 or row[1] >= 1380:
			continue
		var tile := Vector2(row[0], row[1] - 1020)
		history.append([int(row[1] >= 1200), tile * 16 + Vector2(8, 8), Vector2.DOWN])
		return


func _set_world_visible(on: bool) -> void:
	for node in [landscape, paper, air, depth, focus_input, map_shadows, fleet]:
		if node != null and is_instance_valid(node):
			node.visible = on


func open_map(
	map_index: int, keep_trail := false, priority := -1, keep_music := false, redraw := false
) -> void:
	MemoryMode.log_memory("P:open_map %d" % map_index)
	if MemoryMode.low_memory():
		_set_world_visible(true)
	front.pending_field_key = 0
	if !keep_trail and !redraw:
		history.clear()
	blocked_direction = Vector2.ZERO
	gate_delay = 0.
	overview = false
	index = wrapi(map_index, 0, maps.size())
	var entry: Dictionary = maps[index]
	var art := _map_art(entry)
	# 赤壁船阵和商店共享图块库，行船时单独选曲。
	if not redraw:
		# $F2D4 → $BD00 切图、离开迷宫或读档时重新累计，不清除杀毒计和烟遁计。
		# 只重绘宝箱与机关页时保留累计步数。
		front.field.s.steps = 0
		front.campaign.ferry.canal.reset(entry.code)
		# 通关档会保留洛阳住宿标记。终曲只贯穿最后一次朝见和演职员表。
		var flags: Dictionary = front.field.s.flags
		bgm.finale = (
			front.mode == front.Mode.ENDING
			or (
				front.campaign.chapter == 6
				and not front.wu.active
				and flags.get("luoyang_rest", false)
				and not flags.get("end_done", false)
			)
		)
		bgm.enter_map(int(art.bank), entry.code == "0C", keep_music)
	MemoryMode.log_memory("P:open_map before_layers %s" % entry.code)
	_load_map_layers(entry, art)
	MemoryMode.log_memory("P:open_map after_layers %s" % entry.code)
	# 宝箱或剧情页改变时只重建画面，保留队伍、居民与正在播放的音乐。
	if not redraw:
		_place_at_entrance(entry, keep_trail, priority)
	MemoryMode.log_memory("P:open_map after_entrance %s" % entry.code)
	refresh()
	MemoryMode.log_memory("P:open_map after_refresh %s" % entry.code)


func _map_art(entry: Dictionary) -> Dictionary:
	# $918D 离开景帝陵二层就复原。缩地、战败回城与普通楼梯共用换图逻辑。
	if entry.code != "55" and front.campaign.chapter == 6:
		front.field.s.flags.erase("tomb_floor")
	var mask_now := story_pages.mask(front.campaign, entry.key)
	if mask_now != story_mask:
		paper.key = ""
	story_mask = mask_now
	var base_key: String = MapView.ART_MAP.get(entry.code, entry.code)
	var art_key := story_pages.art_key(base_key, story_mask)
	if art_key == "3B" and story_mask & story_pages.Well.PAGE:
		return maps[by_code[art_key]].merged({"well_layers": maps[by_code["0F"]].layers})
	return maps[by_code[art_key]]


func _load_map_layers(entry: Dictionary, art: Dictionary) -> void:
	MemoryMode.log_memory("P:layers start %s" % entry.code)
	# 通行格和显示格可共用图像。先还原通行格上的事件和宝箱，再取显示层。
	grid = map_library.images.image(entry.grid).duplicate()
	story_pages.apply_to(grid, entry.key, story_mask)
	if split_flat:
		var shader := MobileSurface.OUTDOOR
		if on_mountain():
			shader = MobileSurface.RIDGE
		elif paper.Layout.is_room(art, grid) or int(entry.kind) in [4, 8]:
			shader = MobileSurface.FLAT
		if mat.shader != shader:
			mat.shader = shader
			mat.set_shader_parameter("cloud_noise", CLOUD_NOISE)
			mat.set_shader_parameter("shadow_map", map_shadows.get_texture())
	update_chests(entry, true)
	mount_signs(entry)
	var fires := PackedVector2Array()
	for location in entry.fires:
		fires.append(Vector2(location[0], location[1]))
	wall_fire_mask = tomb.append_lights(entry.code, fires)
	mat.set_shader_parameter("wall_fire_mask", wall_fire_mask)
	fire_positions = fires.duplicate()
	MemoryMode.log_memory("P:layers before_tiles %s" % entry.code)
	var tiles := map_library.tile_set(entry, art)
	MemoryMode.log_memory("P:layers after_tiles %s" % entry.code)
	var layer_image := tiles.mask
	mat.set_shader_parameter("layers", map_library.textures.texture(layer_image))
	_bind_map_edges(entry, art)
	if island_view:
		paper.key = ""
	island_view = false
	visual_grid = display_grid(int(entry.kind), entry.key)
	if visual_grid != grid and entry.key == "00":
		story_pages.apply_to(visual_grid, entry.key, story_mask)
	mat.set_shader_parameter("fire_walls", cave_lights.configure(fire_positions, visual_grid, layer_image))
	display_art = art
	interior_view = paper.Layout.is_room(art, grid)
	depth.material = room_focus if interior_view else field_focus
	court_view = interior_view and paper.Layout.throne_column(art, grid) >= 0
	if interior_view:
		interior_lights.collect(grid, int(art.bank), court_view)
	layer_masks = layer_image
	var map_grid := ImageTexture.create_from_image(visual_grid)
	MemoryMode.log_memory("P:layers after_map_grid %s" % entry.code)
	mat.set_shader_parameter("grid", map_grid)
	air.select_map(entry, map_grid, fire_positions, wall_fire_mask)
	room_focus.set_shader_parameter("grid", map_grid)
	MemoryMode.log_memory("P:layers before_bind_tiles %s" % entry.code)
	_bind_tile_textures(entry, art, tiles)
	MemoryMode.log_memory("P:layers after_bind_tiles %s" % entry.code)
	map_shadows.set_map(mat)
	MemoryMode.log_memory("P:layers end %s" % entry.code)


func _bind_map_edges(entry: Dictionary, art: Dictionary) -> void:
	mat.set_shader_parameter("loop_columns", STONE_COLUMNS if entry.code == "67" else 0)
	var backdrop_tile := room_backdrop(int(art.bank)) if int(entry.kind) in [2, 3] else 0
	if int(entry.kind) == 1:
		backdrop_tile = paper.Layout.city_backdrop(grid, int(art.bank))
	mat.set_shader_parameter("backdrop_tile", backdrop_tile)
	# 洞窟和陵墓留黑。露天山道用相邻 FC 分屏续铺，通行仍按原图。
	finite_map = int(entry.kind) in [4, 8]
	pass_rim = entry.code in MapView.RIMS
	var rim_texture: ImageTexture
	if pass_rim:
		rim_texture = map_library.textures.texture(map_library.images.image("rims/%s.png" % entry.key))
	for surface in [mat, room_focus]:
		surface.set_shader_parameter("map_rim", rim_texture)
		surface.set_shader_parameter("show_rim", pass_rim)
	mat.set_shader_parameter("finite_map", finite_map)
	room_focus.set_shader_parameter("black_exterior", backdrop_tile < 0 or finite_map)


func _bind_tile_textures(entry: Dictionary, art: Dictionary, tiles: MapLibrary.Art) -> void:
	var textures := map_library.textures
	mat.set_shader_parameter("shadow_atlas", textures.texture(tiles.shadow))
	elapsed = 0.
	frame_count = tiles.count
	mat.set_shader_parameter("atlas", textures.texture(tiles.atlas))
	mat.set_shader_parameter("custom_paint", tiles.custom)
	mat.set_shader_parameter("painted", textures.texture(tiles.painted))
	mat.set_shader_parameter("bank_id", int(art.bank))
	mat.set_shader_parameter("kind", int(entry.kind))
	mat.set_shader_parameter("city", entry.kind == 1)
	var mountain := on_mountain()
	mat.set_shader_parameter("mountain_relief", mountain)
	if mountain:
		if !mountain_clouds:
			mountain_clouds = ImageTexture.create_from_image(
				map_library.images.image("rims/65.png").get_region(Rect2i(0, 0, 16, 15))
			)
		if split_flat:
			# 65、66、68 的邻屏已含相同的云页。其余山道只取云页，不打开邻屏延展。
			if not pass_rim:
				mat.set_shader_parameter("map_rim", mountain_clouds)
		else:
			mat.set_shader_parameter("cloud_page", mountain_clouds)


func _place_at_entrance(entry: Dictionary, keep_trail: bool, priority: int) -> void:
	people.reset(self, entry, priority)
	pos = (
		Vector2(entry.start[0], entry.start[1]) * 16 + Vector2(8, 8) if keep_trail else directory_spot(entry)
	)
	dest = pos
	fly = entry.fly
	if !keep_trail and index >= 2:
		append_world_return(entry.code)
	form_up(Vector2.UP if (entry.bank == 3 or entry.code == "0C") and !keep_trail else Vector2.DOWN)


# 原版跨海航线把船从 (425,148) 移到 (58,336)，两端沿用同一套存档坐标。
# 进出村、存档还原和坐船都由实际落点选择显示层，不额外设置剧情标志。
const YAMATAI_AREA := Rect2i(0, 255, 128, 105)


func sync_world_view():
	var island := YAMATAI_AREA.has_point(Vector2i((pos / 16.).floor()))
	if island == island_view:
		return
	island_view = island
	visual_grid = display_grid(0, "00")
	if !island:
		story_pages.apply_to(visual_grid, "00", story_mask)
	var texture := mat.get_shader_parameter("grid") as ImageTexture
	texture.update(visual_grid)
	paper.key = ""


func refresh() -> void:
	var native_size := get_viewport_rect().size
	var size := native_size
	if size.x <= 0. or size.y <= 0.:
		return
	if !manual_zoom:
		zoom = paper.field_scale(size.y, paper.flat_zoom)
	overlay.scale = Vector2.ONE * minf(native_size.x / 1280., native_size.y / 720.)
	landscape.size = size
	depth.size = size
	var phase := int(elapsed * 60.0 / 16.0) % frame_count if frame_count > 0 else -1
	var entry: Dictionary = maps[index]
	var use_stage := use_perspective() and !overview and layer_view == 0
	var lit := !unlit and !interior_view
	# 南北两张大地图的第二帧只交换水色。固定原图，沿水层移动取样点。
	if entry.kind == 0:
		phase = 0
	_select_view(entry, phase, lit, use_stage)
	var bounds := Vector2(grid.get_size()) * 16
	var scale_factor := _overview_scale(size, bounds) if overview else zoom
	lens = FLAT if layer_view != 0 else camera_lens(int(entry.kind))
	var focus := bounds * .5 if overview else (pos.round() if lens == FLAT else pos)
	var anchor := map_anchor(size)
	var view_size := size / scale_factor
	var hdr := _update_lighting(use_stage, lit, focus, view_size)
	_update_camera(anchor, view_size, scale_factor, focus)
	if use_stage or (depth.visible and lit):
		_ensure_layout(entry)
	if entry.kind == 0:
		var surface: ShaderMaterial = paper.backdrop.material if use_stage else mat
		surface.set_shader_parameter(
			"water_offset", fposmod(elapsed, WORLD_WATER_PERIOD) / WORLD_WATER_PERIOD
		)
	if mobile_world:
		var pitch := zoom if not use_stage and !overview and layer_view == 0 else 0.
		var grove := int(entry.bank) == 7 and paper.all_items.size() >= 100
		if use_stage and (int(entry.bank) in [5, 16] or grove):
			# 水道、森林和水洞的地面采样以原图像素为限，人物和界面始终按设备像素绘制。
			pitch = floorf(paper.field_scale(size.y))
		mobile_world.set_source_pitch(pitch)
		mobile_world.bind_pixels(mat)
		mobile_world.bind_pixels(depth.material)
		paper.backdrop.visible = use_stage
		if use_stage:
			mobile_world.bind_pixels(paper.backdrop.material)
			mobile_world.bind_pixels(paper.finish.material)
		else:
			paper.finish.hide()
	if use_stage:
		for actor in party:
			actor.hide()
		for board in boards:
			board.hide()
		MemoryMode.log_memory("P:refresh before_draw_view")
		paper.draw_view(self, size, phase)
		MemoryMode.log_memory("P:refresh after_draw_view")
		air.update_view(size, paper.zoom / 16., paper.eye * 16., capture_time, lit, paper)
		focus_input.visible = air.visible
	else:
		if depth.visible and lit:
			paper.flat_lighting(self, size, phase, focus)
		draw_signs(size, scale_factor, focus)
		air.update_view(size, zoom, focus, capture_time, depth.visible and lit, null, anchor)
		draw_party(size)
	if fleet.visible:
		fleet.display(self, size, scale_factor, focus)
	_draw_story_objects(entry.code, use_stage, anchor - focus * scale_factor, scale_factor)
	people.draw(self, size, use_stage)
	_update_caption(entry, hdr, lit)
	MemoryMode.log_memory("P:refresh end")


func _select_view(entry: Dictionary, phase: int, lit: bool, use_stage: bool) -> void:
	mat.set_shader_parameter("phase", phase)
	mat.set_shader_parameter("layer_view", 0 if overview else layer_view)
	depth.visible = lit and !overview and layer_view == 0
	focus_input.visible = depth.visible and air.effect != air.Effect.CLEAR
	if entry.key == "00":
		sync_world_view()
	fleet.visible = entry.code == "0C" and (overview or layer_view != 1)
	mat.set_shader_parameter("unlit_view", !lit or overview or layer_view != 0)
	mat.set_shader_parameter("overview", overview)
	paper.visible = use_stage
	landscape.visible = !use_stage
	depth.visible = depth.visible and !use_stage
	air.z_index = 3100 if use_stage else 250
	focus_input.z_index = 3101 if use_stage else 299
	mat.set_shader_parameter("walking", !fly and !overview and entry.code != "0C")


func _update_lighting(use_stage: bool, lit: bool, focus: Vector2, view_size: Vector2) -> bool:
	# 两个视角共用室内灯位。
	var flat_shadows := interior_view and !unlit and !use_stage and !overview and layer_view == 0
	var flat_court := flat_shadows
	interior_lights.bind(mat, flat_shadows)
	room_focus.set_shader_parameter("room_rgb", flat_shadows)
	room_focus.set_shader_parameter("court", flat_court)
	if flat_court and hdr_enabled:
		depth.show()
	mat.set_shader_parameter("room_shadows", flat_shadows)
	# 城池等小图直接使用已经烘好的投影，只有分区地图和房间读取当前视野的阴影缓冲。
	if flat_shadows or (depth.visible and (not mobile_world or int(maps[index].kind) in [0, 4, 5, 8, 12])):
		map_shadows.sync_view(mat, focus, view_size, lens)
	var hdr := hdr_enabled and (depth.visible or (use_stage and lit))
	air.shader_mat.set_shader_parameter("hdr_enabled", hdr)
	air.set_evening(paper.evening)
	room_focus.set_shader_parameter("hdr_enabled", hdr)
	return hdr


func _update_camera(anchor: Vector2, view_size: Vector2, scale_factor: float, focus: Vector2) -> void:
	for shader: ShaderMaterial in [mat, room_focus]:
		shader.set_shader_parameter("pixel_origin", anchor)
		shader.set_shader_parameter("pixel_scale", scale_factor if lens == FLAT and !overview else 0.)
		shader.set_shader_parameter("lens", lens)
		shader.set_shader_parameter("show_rim", pass_rim and !overview and layer_view == 0)
		shader.set_shader_parameter("view_size", view_size)
		shader.set_shader_parameter("focus", focus)


func _ensure_layout(entry: Dictionary) -> void:
	if paper.key != entry.code:
		MemoryMode.log_memory("P:ensure_layout %s" % entry.code)
		var terrain: Dictionary = entry.merged({"slope_key": "00_isle"}) if island_view else entry
		paper.load_area(self, terrain, display_art, visual_grid)
		MemoryMode.log_memory("P:ensure_layout_done %s" % entry.code)
	air.bind_layout(paper.city)


func _draw_story_objects(code: String, use_stage: bool, origin: Vector2, scale_factor: float) -> void:
	var story = front.campaign
	# 赤壁船阵与渡船共用水面，同一帧只显示其中一种。
	if people.cue.begins_with("naval_"):
		story.ferry.hide()
		story.chibi_fleet.display(self, use_stage, origin, scale_factor)
	else:
		story.chibi_fleet.hide()
		var first_crossing: bool = story.chapter == 1 and code == "00" and story.step >= story.Step.FERRY
		var ferry_here: bool = (
			story.ferry.canal.active or story.ferry.sailing or first_crossing or story.has_sea_route()
		)
		if ferry_here and not overview and layer_view == 0:
			var returning: bool = story.chapter == 1 and story.step == story.Step.COMPLETE
			story.ferry.display(self, returning, use_stage, origin, scale_factor)
		else:
			story.ferry.hide()
	if front.wu.active:
		front.wu.voyage.display(use_stage, origin, scale_factor)
	tomb.display(self, code, use_stage, origin, scale_factor)


func _update_caption(entry: Dictionary, hdr: bool, lit: bool) -> void:
	if front.wu.active:
		# 东征的地点和下一步只在行军菜单查看，地图上保持与主线相同的画面。
		caption_label.hide()
		caption_label.text = ""
		return
	var debug_view := not home_enabled or overview or fly or layer_view > 0
	caption_label.visible = panel.visible or (not hidden_hud and debug_view and not front.busy())
	if not caption_label.visible:
		return
	var palette := "真彩"
	if hdr:
		palette += " · HDR→SDR"
	if !lit and !overview:
		palette += " · 无打光"
	var location := (
		"%s  %s  /  %d, %d  ·  %s  ·  %s"
		% [
			entry.code,
			entry.name,
			pos.x / 16,
			pos.y / 16,
			"自由镜头" if fly else ("穿墙" if noclip else "行走"),
			"全图" if overview else palette
		]
	)
	var sound := "中式交响" if bgm.orchestral else "FC 原版"
	if bgm.muted:
		sound += " · 静音"
	var caption := location + "   ·   " + sound
	if panel.visible:
		caption = "地图与音频   ·   " + sound
	elif layer_view > 0 and !overview:
		caption = "%s  %s" % [entry.code, "地面" if layer_view == 1 else "前景"]
	caption = front.field.chinese.display(caption)
	if caption_label.text != caption:
		caption_label.text = caption
		var font := caption_label.get_theme_font("font")
		var width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
		caption_label.add_theme_font_size_override("font_size", mini(18, floori(18. * 1230. / width)))


func valid(p: Vector2) -> bool:
	var k := Vector2i(p / 16)
	return (
		p.x >= 0
		and p.y >= 0
		and Rect2i(Vector2i.ZERO, grid.get_size()).has_point(k)
		and grid.get_pixelv(k).g8 <= 9
	)


func audition_battle(event: InputEventKey):
	if bgm.in_battle_music():
		bgm.settle_battle(!event.shift_pressed)
	elif bgm.current_track in [bgm.DEFEAT, bgm.VICTORY]:
		bgm.return_to_map()
	else:
		bgm.enter_battle(3 + int(event.shift_pressed) + 2 * int(event.ctrl_pressed))


const Controls = preload("res://game/ui/field_input.gd")


func _input(event: InputEvent) -> void:
	# 虚拟键先接收原生触点，未命中的触点也不能传给菜单或系统控件。
	if not panel.visible and front.mode != front.Mode.ENDING and front.touch.capture(event):
		get_viewport().set_input_as_handled()
		return
	if not Controls.supported(event):
		get_viewport().set_input_as_handled()
		return
	if front.mode == front.Mode.ENDING:
		return
	if panel.visible and event is InputEventJoypadButton and event.pressed:
		var button: InputEvent = front.field.mapped_key(event)
		if button is InputEventKey and button.keycode in front.BACK:
			_toggle_directory()
			return
	if not panel.visible:
		if (
			event is InputEventKey and event.pressed and not event.echo
			and event.keycode == KEY_F1 and front.field.listening < 0
		):
			front.toggle_touch()
			get_viewport().set_input_as_handled()
			return
		if front.handle(event):
			return
		# 方向由行军逐帧读取，已映射的按键不能再触发原始快捷键。
		if event is InputEventKey and event.keycode in front.field.mapping:
			get_viewport().set_input_as_handled()
			return
	if front.wu.active and not (event is InputEventKey and event.keycode == KEY_F9):
		return
	if event is InputEventKey and event.pressed and !event.echo:
		_handle_shortcut(event)


func _toggle_directory() -> void:
	get_viewport().set_input_as_handled()
	panel.visible = !panel.visible
	if panel.visible:
		sfx.play(Effects.CONFIRM)
		populate_directory()
		show_music_selection()
		list.grab_focus()
	else:
		sfx.preview.stop()
		sfx.play(Effects.CURSOR)
	refresh()


func _handle_shortcut(event: InputEventKey) -> void:
	if event.keycode in [KEY_TAB, KEY_ESCAPE]:
		_toggle_directory()
		return
	if event.keycode == KEY_F8:
		bgm.set_late_chapter(!bgm.late_chapter)
		return
	if event.keycode == KEY_F9:
		if event.shift_pressed:
			var enable := !bgm.orchestral
			bgm.set_versions(enable, enable)
			audio_panel.sync_modes()
			bgm.save_settings()
		else:
			bgm.toggle_mute()
		refresh()
		return
	if panel.visible:
		return
	if event.keycode in [KEY_PAGEUP, KEY_PAGEDOWN, KEY_SPACE, KEY_BACKSPACE] and not can_jump():
		return
	match event.keycode:
		KEY_PAGEUP:
			sfx.play(Effects.CURSOR)
			open_map(index - 1)
		KEY_PAGEDOWN:
			sfx.play(Effects.CURSOR)
			open_map(index + 1)
		KEY_HOME:
			paper.reset_camera()
			manual_zoom = false
			if can_jump():
				open_map(index)
			else:
				refresh()
		KEY_F7:
			audition_battle(event)
		KEY_F10:
			hdr_enabled = !hdr_enabled
		KEY_F5:
			overview = false
			layer_view = (layer_view + 1) % 3
		KEY_T:
			paper.night = !paper.night
		KEY_H:
			hidden_hud = !hidden_hud
		KEY_F11:
			paper.set_outline(!paper.outlined)
		KEY_F12:
			paper.dof = !paper.dof
		KEY_F4:
			if not fly:
				noclip = !noclip
		KEY_BACKSPACE:
			backtrack()
		KEY_M:
			overview = !overview
		KEY_F2:
			overview = false
			unlit = !unlit
		KEY_SPACE:
			_toggle_free_camera()


func _toggle_free_camera() -> void:
	if not fly:
		fly = true
		return
	var landing := (pos / 16).floor() * 16 + Vector2(8, 8)
	if (valid(landing) or (noclip and in_bounds(landing))) and not people.occupied(landing):
		dest = landing
		pos = landing
		fly = false
		form_up()
	else:
		open_map(index)


func _overview_scale(size: Vector2, bounds: Vector2) -> float:
	return minf(size.x / bounds.x, size.y / bounds.y) * .78


func animate_dialogue(dt: float):
	# 对话只推进画面时间和待机帧，不走格、不消耗移动计时，也不触发行军事件。
	var previous := floori(elapsed * March.NTSC_FRAMES_PER_SECOND)
	elapsed += dt
	for tick in floori(elapsed * March.NTSC_FRAMES_PER_SECOND) - previous:
		gait = March.advance_gait(gait, false)
	if layer_view == 0:
		paper.evening = move_toward(paper.evening, float(paper.night), dt * 1.17)
	people.advance(self, dt, true)
	refresh()


var _mem_elapsed := 0.0


func _process(dt):
	if MemoryMode.low_memory():
		_mem_elapsed += dt
		if _mem_elapsed >= 2.0:
			_mem_elapsed = 0.0
			MemoryMode.log_memory("proc mode=%d grid=%s frames=%d bgm=%s" % [
				front.mode, str(grid != null), Engine.get_frames_drawn(), str(bgm.playing)])
	if front.wu.active:
		front.wu.town.update_rain(dt)
	if grid and front.mode in [front.Mode.FIELD, front.Mode.TALK, front.Mode.COMMAND]:
		front.field.count_time(dt)
	if front.busy():
		if (
			grid
			and (
				front.mode == front.Mode.TALK
				or (front.mode == front.Mode.COMMAND and front.box.visible and not front.field.inn.active)
			)
		):
			animate_dialogue(dt)
		front.advance(dt)
		return
	elapsed += dt
	if panel.visible:
		show_music_selection()
		return
	if overview:
		refresh()
		return
	if use_perspective() and layer_view == 0:
		var turn := float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q))
		if turn != 0.:
			paper.move_camera(Vector2(turn * dt * .34, 0.))
	if layer_view == 0:
		paper.evening = move_toward(paper.evening, float(paper.night), dt * 1.17)
	people.advance(self, dt)
	if fly:
		var v := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		var keys := front.field.mapping
		v += Vector2(
			int(Input.is_key_pressed(keys[3])) - int(Input.is_key_pressed(keys[2])),
			int(Input.is_key_pressed(keys[1])) - int(Input.is_key_pressed(keys[0]))
		)
		pos = (pos + v.normalized() * dt * 210).clamp(
			Vector2.ZERO, Vector2(grid.get_size() * 16) - Vector2.ONE
		)
	else:
		var direction := walking_direction()
		# 加速只增加玩家走格的逻辑帧数。松开方向后走完本格，站立时恢复正常步态。
		var moving := direction != Vector2.ZERO or pos != dest
		var speed := 2 if front.field.fast_march and moving else 1
		walk(direction, march.motion_delta(dt), speed)
		if front.busy():
			return
	refresh()


func walking_direction() -> Vector2:
	var held := 0
	var devices := Input.get_connected_joypads()
	if Input.is_action_pressed("ui_left") or front.field.held(2, devices):
		held |= March.LEFT
	if Input.is_action_pressed("ui_right") or front.field.held(3, devices):
		held |= March.RIGHT
	if Input.is_action_pressed("ui_up") or front.field.held(0, devices):
		held |= March.UP
	if Input.is_action_pressed("ui_down") or front.field.held(1, devices):
		held |= March.DOWN
	var heading := March.direction(held)
	return [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT][heading] if heading >= 0 else Vector2.ZERO


var noclip := true
var doors: Dictionary = {}
const DOOR_FACING := [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
var door_directions: Dictionary = {}
var gate_entries: Dictionary = preload("res://data/maps/gate_entries.json").data.duplicate(true)
var by_code: Dictionary = {}
var history: Array = []
var party: Array[Sprite2D] = []
var walk_count := 3
var cast_feet := PackedVector2Array()
var foot_rects := PackedVector4Array()
var spots: Array[Vector2] = []
var goals: Array[Vector2] = []
var facing: Array[Vector2] = []
var step_from: Vector2
var step_flags := PLAYER_MARCH_FLAGS
var pending: Array = []
var returning := false
var gait := 0
var walk_clock := 0.
var gate_delay := 0.


func setup_party():
	for row in game_data.table("door_facing"):
		door_directions[Vector2i(row[0], row[1])] = DOOR_FACING[int(row[2])]
	cast_feet.resize(3)
	foot_rects.resize(3)
	for i in 3:
		var strip: Image = PaperStage.HEROES[i]
		var actor := Sprite2D.new()
		actor.name = ["LiuBei", "GuanYu", "ZhangFei"][i]
		actor.material = sprite_light()
		actor.texture = ImageTexture.create_from_image(strip)
		actor.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		actor.hframes = 6
		add_world(actor)
		party.append(actor)


# 读档和剧情定位都优先保留原始格。让回到出生点的居民让开，不能挪到出入口。
func place_party(direction: Vector2):
	var npc = people.at_cell(pos)
	if npc:
		for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			var q: Vector2 = pos + d * 16
			if not valid(q) or people.occupied(q) or grid.get_pixelv(Vector2i(q / 16)).g8 >= 8:
				continue
			if doors.has(Vector2i(q / 16 + people.origin)):
				continue
			npc.cell = q
			npc.at = q
			npc.goal = q
			break
	form_up(direction)


func form_up(direction := Vector2.DOWN, through_gate := false):
	# 双向洞口的守卫有时正站在落点。保留传送表的位置，才能原路退出。
	if not fly and not through_gate and people.occupied(pos):
		for offset: Vector2 in [Vector2.DOWN, Vector2.UP, Vector2.LEFT, Vector2.RIGHT]:
			var empty := pos + offset * 16
			if valid(empty) and not people.occupied(empty) and grid.get_pixelv(Vector2i(empty / 16)).g8 < 8:
				pos = empty
				direction = -offset
				break
	gait = 0
	step_flags = PLAYER_MARCH_FLAGS
	walk_clock = 0.
	march._previous_field_delta = 0.
	spots.clear()
	goals.clear()
	facing.clear()
	pending = []
	returning = false
	dest = pos
	step_from = pos
	# 切图没有可跟随的脚印。从同一落点开始，走一步才留下一个队尾位置。
	for i in 3:
		spots.append(pos)
		goals.append(pos)
		facing.append(direction)


func party_member_visible(i: int) -> bool:
	if people.Cues.hide_party(people.cue):
		return false
	if people.cue in ["invitation", "departing"] and (i > 0 or 107 + spots[i].y - pos.y >= 248):
		return false
	if front.campaign.ferry.canal.gathering and spots[i] == pos:
		return false
	if front.campaign.ferry.joining(spots[i]):
		return false
	# 原地和折返时同一个位置只画排在最前的人及其脚影。
	return (
		i < walk_count
		and !fly
		and not front.wipe.hide_actors
		and not front.campaign.ferry.aboard()
		and spots.find(spots[i]) == i
	)


func actor_foot(point: Vector2, lighting := false) -> Vector2:
	if fleet.visible:
		return point + Vector2(0, 16. * fleet.WATERLINE)
	if front.campaign.ferry.aboard() or front.campaign.ferry.joining(point):
		return point + Vector2(0, 16. * front.campaign.ferry.WATERLINE)
	# 大地图、城镇和村落的门槛在 16 像素格的最后一行。脚点不跨入下一格。
	# 洞窟和室内保留台阶、床铺和高台原有的取样高度。
	if int(maps[index].kind) in [0, 1, 6, 9]:
		return point + Vector2(0, 7.5)
	return point + Vector2(0, 2. if lighting or use_perspective() else 4.5)


# 两种镜头共用逐帧扩边后的颜色。中心仍是原 16×16 的中心，脚点、影子不缩放。
func sync_flat_sheet(actor: Sprite2D, sheet: Dictionary):
	var tex: Texture2D = sheet.outlined if paper.outlined else sheet.plain
	if actor.texture == tex:
		return
	actor.texture = tex


func draw_flat_actor(actor: Sprite2D, point: Vector2, d: Vector2, step: int, size: Vector2, i := -1):
	actor.flip_h = d.x > 0
	var light := actor.material as ShaderMaterial
	actor.frame = (
		0 if actor.hframes == 1 else (4 if d.x else (2 if d.y < 0 else 0)) + March.gait_frame(step)
	)
	var anchor := point.round() if lens == FLAT else point
	var base := actor_foot(anchor)
	var source := actor_foot(point, true)
	var fire := (
		cave_lights.incident(source / 16., capture_time if capture_time >= 0. else elapsed)
		if !unlit
		else Vector3.ZERO
	)
	light.set_shader_parameter("torch_light", fire)
	light.set_shader_parameter("base_pixel", source)
	if !interior_view and !unlit and layer_view == 0 and !overview:
		paper.common(light)
		light.set_shader_parameter("explorer", actor_foot(pos, true) / 16.)
		paper.flat_fire(light)
	else:
		light.set_shader_parameter("fx", 0.)
		light.set_shader_parameter("fire_lit", false)
	var screen_origin := map_anchor(size)
	var foot := base - pos
	var depth_factor := 1. / (1. - lens.z * foot.y * zoom / size.y)
	var factor := depth_factor * (1. + .2 * lens.z)
	var projected := foot * Vector2(lens.x, lens.y) * depth_factor
	if lens == FLAT:
		actor.position = screen_origin + (base - pos.round() - Vector2(0, 7.5)) * zoom
	else:
		actor.position = (screen_origin + (projected - Vector2(0, 7.5) * factor) * zoom).round()
	actor.scale = Vector2.ONE * zoom * factor
	actor.z_index = clampi(roundi(point.y - pos.y) * 3 + 110 - i, 1, 220)
	if i < 0:
		return
	cast_feet[i] = base
	# 一代脚影位于精灵中心下方 7.5 像素，中心向右偏 2.5。与人物共用透视倍率。
	var extent := Vector2(22, 10) * factor
	var bias := Vector2(2.5, 7.5) - Vector2(fire.x, fire.y) * 2.6
	var origin := (actor.position - screen_origin) / zoom + bias * factor - extent * .5
	origin = origin.snapped(Vector2(.25, .25))
	foot_rects[i] = Vector4(origin.x, origin.y, extent.x, extent.y)


func draw_party(size: Vector2):
	for i in 3:
		var actor := party[i]
		actor.visible = party_member_visible(i) and !overview and layer_view == 0 and !fleet.visible
		if actor.visible:
			sync_flat_sheet(actor, paper.frames[i])
			draw_flat_actor(actor, spots[i], facing[i], gait, size, i)
		else:
			foot_rects[i] = Vector4.ZERO
	if !fly and !overview and layer_view == 0 and !unlit:
		mat.set_shader_parameter("foot_rects", foot_rects)


func in_bounds(q: Vector2) -> bool:
	return Rect2(Vector2.ZERO, Vector2(grid.get_size()) * 16).has_point(q)


# 按住方向只触发一次撞墙、拦路对白或城门事件。松开或走出一步后允许再次触发。
func first_contact(d: Vector2) -> bool:
	if blocked_direction == d:
		return false
	blocked_direction = d
	return true


func try_step(point: Vector2, direction: Vector2, passable: bool):
	if passable:
		blocked_direction = Vector2.ZERO
		begin_party_step(point)
	elif first_contact(direction):
		sfx.play(Effects.WALL)


func tile_flag(cell: Vector2i) -> int:
	return grid.get_pixelv(cell).g8 if Rect2i(Vector2i.ZERO, grid.get_size()).has_point(cell) else -1


# $95C2 查事件 $74、当前格和朝向。北门始终能退回五丈原。南边石墙及其后的
# 双向门都要检查，穿墙行走也不能从侧面绕过剧情，或在墙中读档后直接出阵。
func _stone_path(cell: Vector2i, d: Vector2) -> bool:
	if cell.y <= STONE_ENTRANCE.y:
		return cell == STONE_ENTRANCE or (cell == STONE_ENTRANCE + Vector2i.UP and d == Vector2.UP)
	if cell.y < STONE_EXIT.y:
		return true
	return (
		d == Vector2.DOWN
		and (cell == STONE_EXIT or cell == STONE_EXIT + Vector2i.DOWN)
		and front.field.s.flags.get("bagua_done", false)
	)


func start_step(d: Vector2):
	if d == Vector2.ZERO:
		blocked_direction = Vector2.ZERO
		return
	var q := pos + d * 16
	var cell: Vector2i = Vector2i((q / 16).floor())
	var origin: Array = maps[index].origin
	var key := cell + Vector2i(origin[0], origin[1])
	var flag := tile_flag(cell)
	var link: Array = doors.get(key, [])
	# 同一格的新野有三张不同阶段的门表，按当前章选择。
	if key == Vector2i(233, 1160) and front.campaign.step >= 0 and front.campaign.middle_xinye():
		link = [233, 1160, "3C", 24, 43, 0] if front.campaign.late_xinye() else [233, 1160, "3B", 15, 28, 0]
	# 邻图也可能共用边界坐标，越界只允许明确的传送记录。
	if flag == -1 and !link.is_empty() and int(link[5]) == 0:
		link = []
	if link.is_empty() and flag == 8:
		link = doors.get(key - Vector2i.RIGHT, [])
	# 大地图的普通陆地不能触发双向传送。旧门表在柴桑渡南侧的路和草地上仍有两个营地入口。
	if not link.is_empty() and index < 2 and int(link[5]) == 1 and flag >= 0 and flag < 8:
		link = []
	# 日版 $BD49–$BD68 只跳过廖化森林入口的传送。交酒并答应救人前，这格仍能经过。
	if key == Vector2i(169, 1179) and front.campaign.step >= 0:
		if front.campaign.chapter < 6 or not front.field.s.flags.get("wine_given", false):
			link = []
	facing[0] = d
	if front.wu.active:
		front.wu.step(q, cell, d, flag, link)
		return
	if front.campaign.before_step(cell, d, link):
		return
	var canal = front.campaign.ferry.canal
	if canal.can_enter(q, flag):
		try_step(q, d, true)
		return
	if canal.riding and flag >= 0 and flag < 8:
		canal.disembark(self, d)
	if maps[index].code == "67" and front.campaign.step >= 0:
		if not _stone_path(cell, d):
			try_step(q, d, false)
			return
		if cell == STONE_EXIT:
			# 暗门仍用原石堆。再往南一步执行正常门表、过图与队伍落点。
			try_step(q, d, true)
			return
	# 固定战与剧情移动已在 before_step 接管。正常行军不能踩过守门人的脚下
	# 触发传送（涪水杨怀、楼梯上的彭义等）。地图预览仍可直接查看入口。
	if people.occupied(q) and (link.is_empty() or front.campaign.step >= 0):
		return
	if !link.is_empty():
		pending = link
	elif !history.is_empty() and (flag == 9 or flag == -1):
		returning = true
	else:
		try_step(q, d, flag >= 0 and (noclip or flag <= 9))
		return
	try_step(q, d, true)


# 演出也沿队首走过的格子跟随，但不执行门格、遇敌或行军事件。
func begin_party_step(q: Vector2):
	step_flags = PLAYER_MARCH_FLAGS
	step_from = pos
	dest = q
	gait = March.begin_walking_step(gait)
	goals[0] = dest
	# 同一代 PartyTrail，每人只走到前一人刚离开的格子，掉头也沿原路。
	for i in range(1, 3):
		goals[i] = spots[i - 1]
		if goals[i] != spots[i]:
			facing[i] = (goals[i] - spots[i]).normalized()


func move_party(pixels: int):
	for i in 3:
		spots[i] = spots[i].move_toward(goals[i], pixels)
	pos = spots[0]


func backtrack():
	if history.is_empty():
		return
	var saved: Array = history.pop_back()
	# $BF44 普通出口固定朝南。剧情回程和调试返回仍可指定自己的朝向。
	var normal_exit := returning
	var exit_face: Vector2 = Vector2.DOWN if normal_exit else saved[2]
	# $601C/6020 记录的是踏入的门格。只有场景回调改写回程坐标才偏移。
	var story = front.campaign
	if story.step >= 0 and maps[saved[0]].code in ["00", "01"]:
		var town: String = maps[index].code
		var flags: Dictionary = story.field.s.flags
		var back := Vector2i(saved[1] / 16)
		# 建宁粮寨栈道北口为双向传送，南口只读普通门表。由北口折返时也回原南门。
		if town == "5D":
			back = Vector2i(107, 200)
		if town == "02":
			back = Vector2i(story.data.xuzhou[0], story.data.xuzhou[1])
		if town == "09" and back.x == 320:
			back = Vector2i(320, 29)
			if story.chapter == 2:
				# $AC5A 未合队的关羽从南边回来。刘备未与两人会合前只能回北边。
				if story.view == "guan":
					back.y = 30
				elif (
					flags.get("guanding_wait", false)
					and (story.Two.awaiting(flags, 2) or story.Two.awaiting(flags, 3))
				):
					back.y = 28
		if town == "P37-5" and story.chapter == 2 and story.step >= story.Two.Step.XINGYANG:
			back = Vector2i(274, 123)
		if town == "1B":
			# $ABE1 未得到胡班放行时只退回南面。$A658 家书改回关口格。
			back = Vector2i(279, 108 if story.chapter > 2 or story.step >= story.Two.Step.QIN_QI else 109)
		if story.chapter == 6:
			if town == "9C" and story.step == story.Six.Step.SHU and not flags.get("ma_done", false):
				back.y = 124
			if town == "82" and not flags.get("bo_done", false):
				back.y = 81
			if town == "30" and not flags.get("done_80", false):
				back.y = 149 if pos.y > 14 * 16 else 147
			if town == "4A":
				# 日版 $B69D 雒城兵士在绵竹未放火时改写 $601C。按 15 行一屏换回地图格。
				# 在出城时重算这条只读条件，兼容回程栈里只保存了门格的旧档。
				var writes: Dictionary = story.resident_dialogue.placement.arrival(story, 0x4a)
				if writes.has(0x601c):
					back.y += int(writes[0x601c]) - posmod(back.y, 15)
			if town == "31":
				back.y = 204 if flags.get("pass_clear", false) else 203
		saved = [saved[0], Vector2(back) * 16 + Vector2(8, 8), saved[2]]
	var from_anding: bool = maps[index].code == "8D" and maps[saved[0]].code in ["00", "01"]
	open_map(saved[0], true)
	pos = saved[1]
	# 姜维的候场格在安定南门。出城即交战，保留玩家原来的回程格，避免整队被挤走一格。
	if (from_anding and people.by_role(282)) or (valid(pos) and grid.get_pixelv(Vector2i(pos / 16)).g8 == 8):
		place_party(exit_face)
	else:
		form_up(exit_face)
	if normal_exit:
		facing.fill(exit_face)
	gate_delay = .18


# $B551、$B565。缩地直接恢复 $67ED 的世界地图坐标，清空楼梯深度。
# 这里不能逐层触发普通出门的剧情回调和音效。
func retreat_to_field() -> bool:
	if not preload("res://game/battle/formation_rules.gd").allows_exit(int(maps[index].source)):
		return false
	for i in range(history.size() - 1, -1, -1):
		var entry: Array = history[i]
		if int(entry[0]) >= 2:
			continue
		var landing: Vector2 = entry[3] if entry.size() > 3 else entry[1]
		sfx.play(0x2a)
		open_map(entry[0])
		pos = landing
		place_party(Vector2.DOWN)
		facing.fill(Vector2.DOWN)
		gate_delay = .18
		return true
	return false


func door_transition(target: int):
	# 只有走到门格、出口或楼梯才播 $2B。新开局、读档、复归和过场也会重建回程栈。
	sfx.play(Effects.TRAVEL)
	if int(maps[index].kind) != int(maps[target].kind):
		front.soften_travel()


func arrive(timed_door := false):
	if returning:
		if not history.is_empty():
			door_transition(history.back()[0])
		backtrack()
	elif !pending.is_empty():
		var row := pending
		if not timed_door:
			door_transition(by_code[row[2]])
		# $BE16 保存来向供城关回调使用。$BE24 普通门、$BEDE 双向传送各读门表朝向。
		var d: Vector2 = door_directions.get(Vector2i(row[0], row[1]), Vector2.UP)
		var incoming := facing[0]
		var from_world := index < 2
		if int(row[5]) == 0 or (index < 2 and int(by_code[row[2]]) >= 2):
			var back: Vector2 = pos if front.campaign.step >= 0 and int(row[5]) == 0 else step_from
			var entry := [index, back, Vector2.DOWN]
			# $BE9C 双向门的常规回程格和缩地计记录的入口可相差一格。
			if from_world and back != pos and pos.distance_squared_to(back) == 256.:
				entry.append(pos)
			history.append(entry)
		if int(by_code[row[2]]) < 2:
			history.clear()
		open_map(by_code[row[2]], true, -1, timed_door)
		pos = Vector2(row[3], row[4]) * 16 + Vector2(8, 8)
		# $885B 检查原来向非零时，八处城关按 $8878 改落在北门口，朝南。
		var gate_code: String = row[2]
		if gate_code == "27":
			front.campaign.ferry.canal.dock(row[4] == 59)
		if from_world and incoming != Vector2.UP and gate_entries.has(gate_code):
			d = Vector2.DOWN
			var north: Array = gate_entries[gate_code].north
			pos = Vector2(north[0], north[1]) * 16 + Vector2(8, 8)
		fly = false
		if !valid(pos) and row[2] != "67":
			# 少量特殊传送的原始落点在障碍内，优先在同侧最近的通路落脚。
			var start := pos
			for radius in range(1, 5):
				for offset in [d, -d, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
					var candidate: Vector2 = start + offset * 16 * radius
					if valid(candidate):
						pos = candidate
						break
				if valid(pos):
					break
		form_up(d, int(row[5]) != 0)
		facing.fill(d)
		gate_delay = .18


func step_seconds() -> float:
	return (
		16.0
		/ March.pixels_per_frame(step_flags if pos != dest else PLAYER_MARCH_FLAGS)
		/ March.NTSC_FRAMES_PER_SECOND
	)


# $95AA 只在东西两侧循环。队尾和上一步的起点一起平移，步态、计步和遇敌照常。
func _wrap_stone_maze() -> void:
	var column := floori(pos.x / 16.)
	var wrapped := wrapi(column, STONE_FIRST_COLUMN, STONE_FIRST_COLUMN + STONE_COLUMNS)
	if wrapped == column:
		return
	var offset := Vector2((wrapped - column) * 16, 0)
	pos += offset
	step_from += offset
	dest += offset
	for i in spots.size():
		spots[i] += offset
		goals[i] += offset


func walk(d: Vector2, dt: float, speed: int):
	if gate_delay > 0:
		gate_delay -= dt
		return
	walk_clock += dt * March.NTSC_FRAMES_PER_SECOND * speed
	# 144 Hz 下 12 次 5/12 帧的和可能落在整数的前一个浮点数。
	var ticks := floori(walk_clock + 1.e-9)
	walk_clock = maxf(0., walk_clock - ticks)
	for tick in ticks:
		if pos == dest:
			start_step(d)
		if gate_delay > 0 or front.busy():
			break
		gait = March.advance_gait(gait, pos != dest, step_flags)
		if pos == dest:
			continue
		move_party(March.pixels_per_frame(step_flags))
		# 日版 $F455 在首帧走完后已用目标格检查机关。快走只影响前 2 像素，
		# $F4FC 随后清快走位。进格还走 14 帧，转向再走 16 帧。
		if (
			step_flags
			and pos != dest
			and maps[index].code == "56"
			and not noclip
			and front.campaign.chapter == 6
			and tomb.turns.has(Vector2i(dest / 16))
		):
			step_flags = 0
		if pos == dest:
			if maps[index].code == "67":
				_wrap_stone_maze()
			if front.field.step_effects():
				break
			if not finish_landing():
				break


# 日版 $F5D2 完成行军效果之后才执行到达事件、门和转向指令。
# 有提示时在末页关闭后回到这里，不能让到期提示吃掉一次传送或强制移动。
func finish_landing() -> bool:
	if front.wu.active:
		front.wu.landed()
		return gate_delay <= 0 and not front.busy()
	var travel := returning or not pending.is_empty()
	var previous: String = maps[index].code
	if travel and front.campaign.before_travel():
		return false
	arrive()
	var canal = front.campaign.ferry.canal
	if canal.active and not canal.riding and pos == canal.moored:
		canal.collect(self)
		return false
	if front.campaign.arrived(previous, travel):
		return false
	# $F445 在原版脚本 $18..$1B 期间跳过遇敌。转向后按 $F4FC 算速度。
	var redirected := false
	if not travel and previous == "56" and front.campaign.chapter == 6 and not noclip:
		if tomb.redirect(self):
			return true
		redirected = tomb.turns.has(Vector2i(step_from / 16))
	if not travel and not redirected:
		front.field.field_step()
		# $8E73..$8E9B 在落地判定后归零。踏入边缘的一步仍按原步数判定。
		if (
			previous == "P125-18"
			and front.campaign.chapter == 6
			and front.campaign.Progress.cartridge_chapter(front.field.s) == 5
			and Rect2i(20, 2, 6, 6).has_point(Vector2i(pos / 16))
		):
			front.field.s.steps = 0
	front.finish_step(travel)
	return gate_delay <= 0 and not front.busy()


# 地图回归工具用同一套真实移动和过门逻辑设置起点。
func route_step(d: Vector2, expected: String):
	gate_delay = 0
	walk(d, step_seconds(), 1)
	assert(maps[index].code == expected, "Expected " + expected + " got " + maps[index].code)


func place_test(x: int, y: int):
	pos = Vector2(x, y) * 16 + Vector2(8, 8)
	form_up(Vector2.UP)
	gate_delay = 0


func test_travel():
	var audit = load(AUDIT_TOOL).new(self)
	await audit.test_travel()
