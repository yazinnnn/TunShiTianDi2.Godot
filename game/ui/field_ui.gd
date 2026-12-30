extends Control
## 行军、设施与战斗共用确认、返回和方向键。每层保留自己的光标。
const Army = preload("res://game/state/army.gd")
const Records = preload("res://game/state/records.gd")
const SavePaths = preload("res://game/state/save_paths.gd")
const CrtLayer = preload("res://game/rendering/crt_layer.gd")
const Battle = preload("res://game/battle/battle.gd")
const Guide = preload("res://game/battle/strategy_guide.gd")
const Painter = preload("res://game/ui/field_paint.gd")
const FieldDialogue = preload("res://game/story/field_dialogue.gd")
const EnemyBook = preload("res://game/state/enemy_book.gd")
const Baima = preload("res://game/battle/baima_visitor.gd")
const PAGE_SIZE = 3
const WEAR_PAGE := 5
const FACILITY_PAGE := 8
const MAGIC_PAGE := 7
const RESULT_LINES := 3
const TextSpeed = preload("res://game/ui/text_speed.gd")
const TEXT_RATE := TextSpeed.RATE
const RUSH_SPEED := 2.0
const FAST_RUSH_SPEED := 4.0
const PARTY_COMMANDS = ["部将", "队列", "装备", "道具", "谋略"]
const COMMANDS = PARTY_COMMANDS + ["保存", "读取", "设置"]
var packs := preload("res://game/ui/inventory.gd").new()
var menu_pad := preload("res://game/ui/menu_pad.gd").new()
var ui
var host
var army := Army.new()
var records := Records.new()
var fight := Battle.new()
var thunder := preload("res://game/battle/thunder.gd").new()
var paint := Painter.new()
var march_map := preload("res://game/ui/march_map.gd").new()
var training := preload("res://game/ui/training.gd").new()
var inn := preload("res://game/ui/inn.gd").new()
var pages := []
var touch_options: Array = []
var current: Dictionary:
	get:
		return pages.back() if pages.size() else {}
var s: Dictionary:
	get:
		return army.state
var info := ""
var home_load := false
var combat := false
var rush := false
var stopping_rush := false
var result_at_front := false
var on_front_line: bool:
	get:
		return rush or stopping_rush
var timer := 0.
var hit_pause := 0.
var next_strike_sound := 0
var fast := false
var fast_text := false
var remember := true
var pixel := true
var chinese := preload("res://game/ui/chinese.gd").new()
var crt: CrtLayer
var fullscreen_pref := false
const MenuInput = preload("res://game/ui/field_input.gd")
const Options = preload("res://game/ui/field_options.gd")
const Layout = preload("res://game/ui/view_layout.gd")
const DISPLAY_OPTIONS := Options.DISPLAY
const CONFIG_ROWS := ["常用设置", "画面设置", "游戏辅助", "按键映射", "返回标题界面"]
const CONFIG_HELP := ["语言、文字、音量、音乐、按键记忆", "字体、CRT 滤镜、视角、全屏等", "随机遇敌、穿墙、倍率、双倍行军", "键盘、手柄", "返回标题，保留当前进度"]
const DEFAULT_KEYS := MenuInput.DEFAULT_KEYS
const DEFAULT_PAD := MenuInput.DEFAULT_PAD
const BASE_KEYS := MenuInput.BASE_KEYS
const KEY_NAMES := ["上", "下", "左", "右", "确认", "返回"]
var mapping: Array = DEFAULT_KEYS.duplicate()
var pad: Array = DEFAULT_PAD.duplicate()
var virtual_buttons := OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
## 隐藏只关掉显示，F1 和双指唤回时沿用上次的方向键。
var _last_touch_style := Options.TouchStyle.DISC
var touch_style: int:
	get:
		return _last_touch_style if virtual_buttons else Options.TouchStyle.HIDDEN
	set(value):
		virtual_buttons = value != Options.TouchStyle.HIDDEN
		if virtual_buttons:
			_last_touch_style = (
				Options.TouchStyle.CROSS if value == Options.TouchStyle.CROSS else Options.TouchStyle.DISC
			)
var swap_touch_ab := false
var touch_layout := {}
var listening := -1
var device := 0
var encounters := true
var fast_march := false
## 敌军决策：关闭时为 FC 原版指令，开启时为评分式强化 AI。
var enhanced_ai := false
## 两种战利品独立结算，掉落不受影响。
const MULTS := Options.MULTIPLIERS
var xp_mult := 1
var gold_mult := 1
var curtain := ColorRect.new()
var command := 0
var clock := 0.
var play_fraction := 0.
var chosen := {}
var slots := []
var slot_files: Array[bool] = []
var saved_slot := 1
var location: Dictionary
var show_slots := false
var prefs := "user://fc2_menu.cfg"


func setup(front):
	ui = front
	host = ui.host
	ui.touch.setting_tapped.connect(_touch_setting)
	Input.joy_connection_changed.connect(_joy_connection_changed)
	crt = host.get_node("CrtLayer")
	size = Vector2(1280, 720)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	army.setup(host.game_data)
	packs.setup(self)
	paint.setup(self)
	host.people.army = army
	records.setup(host, army)
	ui.add_child(curtain)
	curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	curtain.color = Color.BLACK
	curtain.hide()
	if host.bgm.settings_path == "":
		prefs = ""
		records.folder = "res://build/system/test_records"
	else:
		prefs = SavePaths.preference("fc2_menu.cfg")
		records.folder = SavePaths.records()
		load_prefs()
		refresh_slots()
	if "--touch-controls" in OS.get_cmdline_user_args():
		virtual_buttons = true
	hide()


func load_prefs():
	if prefs and FileAccess.file_exists(prefs):
		var cfg := ConfigFile.new()
		if cfg.load(prefs) == OK:
			_apply_prefs(cfg)


func _apply_prefs(cfg: ConfigFile):
	saved_slot = clampi(int(cfg.get_value("ui", "last_slot", 1)), 1, 15)
	fast = cfg.get_value("ui", "quick_battle", false)
	fast_text = cfg.get_value("ui", "instant_text", false)
	remember = cfg.get_value("ui", "remember", true)
	pixel = cfg.get_value("ui", "pixel", true)
	chinese.select(cfg.get_value("ui", "language", chinese.SIMPLIFIED))
	virtual_buttons = cfg.get_value("ui", "virtual_buttons", virtual_buttons)
	# 旧设置只记录开关，沿用原来的圆盘。
	var saved_style = cfg.get_value("ui", "touch_style", Options.TouchStyle.DISC)
	_last_touch_style = Options.TouchStyle.DISC
	if saved_style is int and saved_style == Options.TouchStyle.CROSS:
		_last_touch_style = Options.TouchStyle.CROSS
	swap_touch_ab = cfg.get_value("ui", "swap_touch_ab", false)
	touch_layout = ui.touch.Geometry.read(cfg.get_value("ui", "touch_layout", {}))
	mapping = MenuInput.read_binding(cfg, "keyboard", mapping)
	pad = MenuInput.read_binding(cfg, "controller", pad)
	MenuInput.sync_pad_directions(pad)
	encounters = cfg.get_value("ui", "encounters", true)
	var march_pref = cfg.get_value("ui", "fast_march", false)
	fast_march = march_pref is bool and march_pref
	var ai_pref = cfg.get_value("ui", "enhanced_ai", false)
	enhanced_ai = ai_pref is bool and ai_pref
	fight.enhanced_ai = enhanced_ai
	host.paper.set_outline(cfg.get_value("ui", "outline", true))
	host.paper.dof = cfg.get_value("ui", "dof", true)
	crt.load_preferences(cfg)
	host.tilted = cfg.get_value("ui", "tilted", true)
	fullscreen_pref = cfg.get_value("ui", "fullscreen", false)
	if (
		fullscreen_pref
		and "--windowed" not in OS.get_cmdline_args()
		and "--headless" not in OS.get_cmdline_args()
	):
		get_window().mode = Window.MODE_FULLSCREEN
	load_multipliers(cfg)
	if ui.box.field != null:
		ui.refresh_language()


func load_multipliers(cfg: ConfigFile):
	xp_mult = int(cfg.get_value("ui", "xp_mult", 1))
	gold_mult = int(cfg.get_value("ui", "gold_mult", 1))
	if not xp_mult in MULTS:
		xp_mult = 1
	if not gold_mult in MULTS:
		gold_mult = 1


func refresh_slots():
	slots.clear()
	slot_files.clear()
	show_slots = false
	for slot in range(1, Records.COUNT + 1):
		var data := records.read_summary(slot)
		var present := not data.is_empty() or records.exists(slot)
		slots.append(data)
		slot_files.append(present)
		show_slots = show_slots or present


func _draw():
	if not pages.is_empty():
		if combat and current.id != "inspect":
			scale = Vector2.ONE
			var shift := Vector2i.ZERO
			if current.id == "play" and not fight.story_page:
				shift = fight.playback.screen_shift(
					timer, playback_duration(), _pace_motion(), on_front_line, fast
				)
			# 战斗面板、部队和背景按同一整数像素位移。触屏控件留在原位。
			var pixels: Vector2 = (Vector2(shift) * ui.battlefield.CARD_PIXEL * ui.screen.scale).round()
			ui.battlefield.set_hit_shift(pixels)
			position = pixels / ui.screen.scale
		else:
			_fit_page()
		touch_options.clear()
		paint.render(self)


# 行军总览可以按 FC 宽度重排。仓库和图鉴等多列页面按内容宽度容纳，
# 都在同一控件上绘制，不会改变同层对白框或行军镜头。
func _fit_page() -> void:
	var view := get_viewport_rect().size
	var width: float = paint.page_width(self, view)
	var ratio := minf(view.x / width, view.y / Layout.DESIGN.y)
	scale = Vector2.ONE * (ratio / ui.screen.scale.x)
	position = (Layout.centered(view, ratio) - ui.screen.position) / ui.screen.scale


func cover_window(color: Color) -> void:
	# 面板按 1280×720 等比居中。蒙版按窗口反算到本控件坐标，包含宽屏两翼和窄屏上下边。
	var visible_rect := get_global_transform_with_canvas().affine_inverse() * get_viewport_rect()
	draw_rect(visible_rect.grow(1.), color)


func _joy_connection_changed(_device: int, _connected: bool):
	menu_pad.clear()


func _notification(what: int):
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		menu_pad.clear()


func start(from_home := false, in_battle := false):
	pages.clear()
	combat = in_battle
	home_load = from_home
	info = ""
	ui.change(ui.Mode.COMMAND)


func go(id: String, title: String, rows: Array, callback: Callable, extra := {}, sel := 0):
	menu_pad.stop()
	pages.append(
		{
			"id": id,
			"title": title,
			"rows": rows,
			"ok": callback,
			"extra": extra,
			"pos": clampi(sel, 0, maxi(0, rows.size() - 1))
		}
	)
	info = ""
	if id == "inspect":
		ui.align_screen()
	if id == "result":
		current.extra.remaining = fight.result.split("　", false)
		_next_result_page()
	elif pages[0].id == "market" and id != "market":
		_begin_text(Painter.shop_question(current))
	elif at_counter():
		if id == "shop":
			_show_counter()
		else:
			ui.box.hide()
			if counter_list():
				_begin_text(current.title)
	queue_redraw()


# 进度属于当前页，翻页或返回时不会把上一句的时间带入下一句。
# 只限制绘制的字数，战斗事件、排版和记录仍然使用全文。
func _begin_text(line: String) -> void:
	if fast_text or line.is_empty():
		current.erase("text_length")
		current.erase("print_line")
		current.erase("letters")
		return
	current.text_length = line.length()
	current.print_line = line
	current.letters = 0.


func visible_letters() -> int:
	return TextSpeed.prefix(current.print_line, current.letters) if current.has("text_length") else -1


# 剧情问答统一使用“是、否”和取消等同于“否”的输入规则。普通确认框的默认项仍是取消。
func story_question(question: String, answer: Callable, items := [], keep_page := false) -> void:
	start()
	var respond := func(i: int):
		if not items.is_empty():
			host.people.finish()
		close()
		answer.call(i)
	var extra := {"story": true}
	if not items.is_empty():
		extra.items = items
	go("confirm", question, ["是", "否"], respond, extra)
	if keep_page:
		ui.box.offer_choice()
	else:
		present_question()


func present_question() -> void:
	var items: Array = current.extra.get("items", [])
	ui.box.present(current.title, "", null, items[0] if not items.is_empty() else 0)
	ui.box.show()
	_begin_text(current.title)
	if not current.has("text_length"):
		ui.box.offer_choice()


func _finish_text() -> void:
	current.erase("text_length")
	current.erase("print_line")
	current.erase("letters")
	if current.extra.has("victor") and current.extra.first == 1:
		current.extra.cheer_start = clock
	if current.extra.erase("victory_at"):
		host.bgm.settle_battle()
	if current.extra.get("story", false):
		ui.box.offer_choice()
	queue_redraw()


func _advance_text(dt: float) -> void:
	var before := visible_letters()
	current.letters += dt * TEXT_RATE
	var count := visible_letters()
	if fast_text or count >= current.text_length:
		_finish_text()
	elif count != before:
		if current.extra.has("victory_at") and count >= current.extra.victory_at:
			current.extra.erase("victory_at")
			host.bgm.settle_battle()
		if current.extra.get("story", false):
			ui.box.print_to(count, host.sfx)
		queue_redraw()


func back():
	menu_pad.stop()
	if pages.size() == 2 and pages[0].id == "market":
		close()
		return
	if current.get("extra", {}).has("cancel"):
		current.extra.cancel.call()
		return
	if not pages.is_empty() and current.extra.get("story", false):
		current.ok.call(1)
		return
	if pages.size() <= 1:
		if combat:
			if current.id == "action":
				if fight.plans.size():
					fight.plans.erase(fight.plans.keys().back())
				if fight.plans.is_empty():
					battle_root()
				else:
					choose_turn()
			return
		close()
	else:
		if current.id == "bag":
			packs.remember()
		if current.id == "officer" and pages[-2].id == "members":
			pages[-2].pos = current.pos
		if current.id == "enemy_detail":
			pages[-2].pos = current.extra.positions[current.pos]
		if current.id == "inspect":
			ui.touch.set_inspecting_enemy(false)
			# 详情页翻到另一位后，返回战场时光标也跟随该部将。
			var unit: Dictionary = current.extra.units[current.pos]
			pages[-2].pos = pages[-2].extra.units.find(unit)
		pages.pop_back()
		if combat:
			ui.align_screen()
		info = ""
		if current.extra.has("greeting"):
			_show_counter()
	queue_redraw()


func close():
	var home_item: String = pages[0].title if home_load and not pages.is_empty() else ""
	pages.clear()
	info = ""
	if home_load:
		ui.home()
		if home_item in ui.title_screen.rows:
			ui.title_screen.cursor = ui.title_screen.rows.find(home_item)
	else:
		host.gate_delay = .08
		ui.change(ui.Mode.FIELD)
		host.refresh()
	home_load = false


func alert(line: String):
	info = line
	if current.get("extra", {}).has("greeting"):
		_show_counter()
	queue_redraw()


func confirm(question: String, action: Callable, confirm_label := "确定"):
	go(
		"confirm",
		question,
		["取消", confirm_label],
		func(i):
			back()
			if i == 1:
				action.call()
	)


func accept():
	var p := current
	if not p.is_empty() and p.rows.size():
		# 写档选项由写入结果决定音效，不与普通确认音叠播。
		var saving: bool = p.ok == _select_save_slot or p.pos == p.extra.get("save_at", -1)
		if not saving and p.id not in ["train", "inn"]:
			host.sfx.play(host.sfx.CONFIRM)
		p.ok.call(p.pos)
	queue_redraw()


func move_cursor(n: int):
	if current.rows.is_empty():
		return
	if current.extra.get("inspect", false):
		var u: Dictionary = current.extra.units[current.pos]
		var first: int = current.pos - u.slot
		current.pos = first + wrapi(u.slot + n, 0, fight.sides[u.side].size())
	else:
		current.pos = wrapi(current.pos + n, 0, current.rows.size())
	if current.id == "enemy_detail":
		current.extra.art_page = 0
	var clear_reply: bool = not info.is_empty() and current.extra.has("greeting")
	info = ""
	if clear_reply:
		_show_counter()
	host.sfx.play(0x1a)
	queue_redraw()


func list_page_size() -> int:
	if current.extra.has("page_size"):
		return current.extra.page_size
	match current.id:
		"wear":
			return WEAR_PAGE
		"withdraw", "members":
			return FACILITY_PAGE
		"magic":
			return MAGIC_PAGE
		"enemy_book":
			return EnemyBook.PAGE
		"slots":
			return PAGE_SIZE
	return 0


func turn_page(direction: int):
	if current.id == "equip":
		switch_wearer(direction)
		return
	var per_page := list_page_size()
	var n: int = current.rows.size()
	if per_page <= 0 or n <= per_page:
		return
	# 按页循环并保留行号，尾页不足一页时停在最后一行。
	var page := wrapi(current.pos / per_page + direction, 0, ceili(float(n) / per_page))
	var target := mini(n - 1, page * per_page + current.pos % per_page)
	move_cursor(target - current.pos)


func input_event(event: InputEvent):
	if pages.is_empty():
		return
	if current.extra.has("loading_slot"):
		# 已确认的记录仍可取消，不让卡顿时积压的确认键再次弹出选择框。
		if event is InputEventKey and event.pressed and event.keycode in ui.BACK:
			current.extra.erase("loading_slot")
			info = ""
			queue_redraw()
		return
	if not event is InputEventKey or not event.pressed:
		return
	var key: Key = event.keycode
	if current.id == "march_map":
		march_map.handle(self, event)
		return
	# 确认键读对白。取消键留给已显示的选项和总攻。
	var read_page: bool = key in ui.ACCEPT or key == KEY_SPACE
	var cancel: bool = key in ui.BACK
	if event.is_echo() and (read_page or cancel):
		return
	if current.id == "train" or inn.active:
		if key == KEY_F9 and not event.is_echo():
			if event.shift_pressed:
				ui.switch_audio()
			else:
				host.bgm.toggle_mute()
			return
		var service = training if current.id == "train" else inn
		if service.handle(read_page, cancel):
			return
	if current.id in ["siege", "retreat"]:
		return
	if combat and thunder.phase != thunder.Phase.IDLE:
		if not event.is_echo():
			thunder.press(self, key)
		return
	if combat and key == KEY_F10 and not event.is_echo():
		host.hdr_enabled = not host.hdr_enabled
		ui.battlefield.set_hdr(host.hdr_enabled)
		return
	# 对白第一次确认补全本页。店主说话期间仍可直接选购、连续购买。
	if current.has("text_length") and pages[0].id != "market" and not counter_list():
		if read_page:
			_finish_text()
			return
		if current.extra.get("story", false):
			return
	if current.id == "battle_text":
		if read_page:
			next_battle_text()
		return
	if current.id == "play":
		_playback_input(read_page, cancel)
		return
	if current.id == "result":
		if read_page:
			# 只响应实际翻页或合上战果，自动首显和补全文字不重复响。
			host.sfx.play(host.sfx.CONFIRM)
			if current.extra.remaining.is_empty():
				end_combat()
			else:
				_next_result_page()
		return
	MenuInput.keyboard(self, key, event.echo)


func _playback_input(read_page: bool, cancel: bool) -> void:
	if current.extra.has("ambush") and fight.actor.is_empty():
		return
	if on_front_line and cancel:
		# $E479、$97EF 总攻在本轮结束后恢复指令，保留已排队的行动。
		if rush:
			rush = false
			stopping_rush = true
			queue_redraw()
	elif fight.story_page and read_page:
		timer = 0.0


func open_commands():
	var rows := COMMANDS.duplicate()
	if not march_map.available(self).is_empty():
		rows.append(army.item(march_map.WORLD).name)
	open_march_menu(rows)


func open_march_menu(rows: Array):
	start()
	go("root", "行军", rows, dispatch, {}, command if remember else 0)


func dispatch(i: int):
	command = i
	match i:
		0:
			members("部将", func(id): officer(id))
		1:
			go("team", "队列", ["队列", "军师"], team)
		2:
			members(
				"装备",
				func(id):
					if id == Army.LADY:
						alert("夫人随队同行，无需装备")
					else:
						equipment(id)
			)
		3:
			packs.open()
		4:
			field_magic()
		5, 6:
			record_panel(i == 5)
		7:
			open_settings()
		8:
			march_map.open(self)


func open_enemy_book():
	start(true)
	var entries: Array = records.shared.collection(records, host.grid != null)
	show_book("图鉴", entries, open_enemy_detail)
	if records.shared.dirty:
		alert("图鉴暂未保存，请检查存档目录")


func show_book(title: String, entries: Array, select_entry: Callable, extra := {}):
	var rows := []
	var positions := []
	for i in entries.size():
		var unit: Dictionary = entries[i]
		if unit.is_empty():
			rows.append("？？？")
		else:
			rows.append(army.who(unit.id))
			positions.append(i)
	go("enemy_book", title, rows, select_entry, extra.merged({"units": entries, "positions": positions}))


func open_enemy_detail(i: int):
	var positions: Array = current.extra.positions
	var selected := positions.find(i)
	if selected < 0:
		return
	# 详情页只在已收录的将领之间切换，返回时还原其在图鉴中的固定位置。
	var entries: Array = current.extra.units
	var units := positions.map(func(index): return entries[index])
	go(
		"enemy_detail",
		"武将详情",
		units.map(func(u): return army.who(u.id)),
		func(_i): Painter.Gallery.change_page(current),
		{"units": units, "positions": positions},
		selected
	)


func names(ids: Array) -> Array:
	return ids.map(func(id): return army.who(id))


func members(title: String, callback: Callable, ids := []):
	if ids.is_empty():
		ids = s.order
	go("members", title, names(ids), func(i): callback.call(ids[i]), {"ids": ids})


func officer(id: int):
	var ids: Array = current.extra.ids
	go("officer", "部将", names(ids), func(_i): back(), {"ids": ids}, ids.find(id))


func team(k: int):
	if k == 1:
		members(
			"任命军师",
			func(id):
				var index := Army.Deployment.appoint(army, id)
				if index in [Army.Deployment.entry.advice.appoint, Army.Deployment.entry.advice.dismiss]:
					back()
				alert(ui.campaign.text_all[index].replace("{actor}", army.who(id)))
		)
	else:
		# 与一代相同，逐人排定，全选完才写入队列。夫人是二代固定同行位。
		var waiting: Array = s.order.duplicate()
		waiting.erase(Army.LADY)
		go(
			"order",
			"队列",
			names(waiting),
			pick_order,
			{"waiting": waiting, "placed": [], "indices": [], "cancel": undo_order}
		)


func pick_order(i: int):
	var edit: Dictionary = current.extra
	if edit.waiting.is_empty():
		finish_order()
		return
	edit.indices.append(i)
	edit.placed.append(edit.waiting.pop_at(i))
	if edit.waiting.is_empty():
		var next: Array = edit.placed.duplicate()
		if Army.LADY in s.order:
			next.insert(s.order.find(Army.LADY), Army.LADY)
		if next != s.order:
			# 日版 $84FB 只写 $6078 行军次序。军师随武将，阵法仍按新阵位生效。
			Army.March.slots(s)
			s.order.assign(next)
		update_walk()
	refresh_order()


func undo_order():
	var edit: Dictionary = current.extra
	if edit.waiting.is_empty():
		finish_order()
	elif edit.placed.is_empty():
		close()
	else:
		edit.waiting.insert(edit.indices.pop_back(), edit.placed.pop_back())
		refresh_order()


func refresh_order():
	current.pos = 0
	current.rows = names(current.extra.waiting) if not current.extra.waiting.is_empty() else [""]
	queue_redraw()


func finish_order():
	host.form_up(host.facing[0], true)
	close()


func update_walk():
	Army.March.slots(s)
	var ids := army.marching()
	if ids.is_empty() and Army.Deployment.luofeng_retreat(s):
		host.walk_count = 0
	else:
		show_walkers(ids)


func show_walkers(ids: Array):
	if ids.is_empty():
		return
	for i in 3:
		var id: int = ids[mini(i, ids.size() - 1)]
		var sheet := army.sheet(id)
		host.sync_flat_sheet(host.party[i], sheet)
		host.paper.frames[i] = sheet
	host.paper.set_outline(host.paper.outlined)
	host.walk_count = mini(ids.size(), 3)


func item_label(row: Array) -> String:
	return ("装  " if row[2] else "") + army.item(row[0]).name + (" ×%d" % row[1] if row[1] > 1 else "")


func pack_rows(list: Array) -> Array:
	return list.map(item_label)


func equipment(id: int, sel := 0):
	go(
		"equip",
		"装备",
		["最强装备", "全部卸下"] + Army.GEAR,
		func(i):
			if i < 2:
				army.equip_set(id, i == 0)
				if i == 0:
					current.pos = 2  # 武器栏，左右可直接切换武将。
					current.extra.header = 0
				alert("已穿戴最强装备" if not i else "已全部卸下")
			else:
				slot_choices(id, i - 2),
		{"id": id},
		sel
	)


func can_switch_wearer() -> bool:
	return (
		current.id == "equip"
		and pages.size() > 1
		and pages[-2].id == "members"
		and pages[-2].extra.ids.size() > (2 if Army.LADY in pages[-2].extra.ids else 1)
	)


func switch_wearer(direction: int):
	if not can_switch_wearer():
		return
	var menu: Dictionary = pages[-2]
	var ids: Array = menu.extra.ids
	var slot: int = current.pos
	menu.pos = wrapi(menu.pos + direction, 0, ids.size())
	if ids[menu.pos] == Army.LADY:
		menu.pos = wrapi(menu.pos + direction, 0, ids.size())
	pages.pop_back()
	# 重新绑定本人的装备回调，避免切换后仍操作上一名武将。
	equipment(ids[menu.pos], slot)
	host.sfx.play(0x1a)


func slot_choices(id: int, slot: int):
	var list: Array = army.equipment_options(id)
	var slots := army.gear(id)
	var rows := []
	var refs := []
	for i in list.size():
		var k: int = list[i][0]
		if army.slot(k) != mini(slot, Army.TREASURE) or not army.compatible(id, k):
			continue
		if list[i][2]:
			if slots[slot] != k:
				continue
		elif slot >= Army.TREASURE and k in slots:
			continue
		var held: bool = i >= army.loadout(id).size() + s.armory.size()
		rows.append(
			"卸下 " + army.item(k).name if list[i][2] else ("随身　" if held else "") + item_label(list[i])
		)
		refs.append(i)
	if rows.is_empty():
		alert("暂无可用的宝物" if slot >= Army.TREASURE else "暂无可用的" + Army.GEAR[slot])
		return
	go(
		"wear",
		"",
		rows,
		func(i):
			var msg := army.equip(id, refs[i], slot)
			back()
			alert(msg),
		{"id": id, "refs": refs, "slot": slot}
	)


func spells(list: Array) -> Array:
	return list.map(func(k): return "%s     %2d" % [army.spell(k).name, army.spell(k).cost])


func field_magic():
	if not s.advisor:
		alert("请在队列中任命军师")
		return
	go("arts", "行军谋略", ["计 策", "阵 型"], magic_list)


func magic_list(index: int):
	var list := army.skills(s.advisor, true).filter(func(k): return (k >= 21 and k <= 30) == (index == 1))
	if not list.size():
		alert("暂未习得")
		return
	go(
		"magic",
		"行军谋略",
		spells(list),
		func(i):
			var k: int = list[i]
			if k >= 21 and k <= 30:
				alert(army.apply_formation(k))
				return
			var cost: int = army.spell(k).cost
			if army.available() < cost:
				alert("谋略值不足")
				return
			if k == 49 or k == 50:
				Army.March.countdown(s, k)
				s.spent += cost
				host.sfx.play(host.sfx.CAST)
				alert("已施展" + army.spell(k).name)
			elif k == 51:
				# 缩地计只在实际离开迷宫时扣点。禁用地点和没有回程记录时都保留谋略值。
				if not host.retreat_to_field():
					alert("此处无法施展缩地计")
					return
				s.spent += cost
				close()
			else:
				members("选择施术对象", _march_recovery.bind(k))
				current.extra.march_spell = k
				if k == 52:
					var first := _next_fallen(0)
					if first >= 0:
						current.pos = first
					else:
						alert("没有阵亡武将"),
		{"id": s.advisor, "spells": list}
	)


# 用当前菜单的真实队列取人。护送者和零兵仍可行动的武将不属于招魂目标。
func _next_fallen(start: int) -> int:
	var ids: Array = current.extra.ids
	for offset in ids.size():
		var pos := (start + offset) % ids.size()
		if ids[pos] != Army.LADY and not army.standing(ids[pos]):
			return pos
	return -1


# 回复保持当前人，招魂顺次移到下个阵亡者。每次确认只施计一次。
func _march_recovery(id: int, k: int):
	var revive := k == 52
	if revive and _next_fallen(current.pos) < 0:
		alert("没有阵亡武将")
		return
	var cost: int = army.spell(k).cost
	if army.available() < cost:
		alert("谋略值不足")
		return
	# 首次手动选错人沿用 $B4D2 的扣点顺序。连续施展时保护无效目标。
	if current.extra.get("repeating", false):
		if id == Army.LADY or army.standing(id) == revive:
			alert("对这位武将无效")
			return
		if not revive and army.member(id).hp >= army.maximum(id):
			alert("兵力已满")
			return
	s.spent += cost
	var msg := army.cast_heal(k, s.advisor, id)
	current.extra.repeating = true
	if msg:
		update_walk()
		host.sfx.play(0x37 if revive else 0x33)
	if revive:
		var next := _next_fallen(current.pos + 1)
		if next >= 0:
			current.pos = next
		elif msg:
			msg += "　全员在场"
	alert(msg if msg else "对这位武将无效")


func delete_panel():
	refresh_slots()
	if not show_slots:
		# 菜单打开后，最后一份存档可能已被另一个窗口删除。
		ui.home()
		return
	start(true)
	go("slots", "删除存档", range(1, Records.COUNT + 1), func(i): confirm_delete(i + 1), {}, saved_slot - 1)


func slot_revision(num: int) -> Array:
	# 本机版与日版可共用目录。确认时只允许删除弹窗打开时的那份记录。
	var file := records.path(num)
	var revision := []
	for path in [file, file + ".bak"]:
		revision.append(FileAccess.get_sha256(path) if FileAccess.file_exists(path) else null)
	return revision


func confirm_delete(num: int):
	var revision := slot_revision(num)
	if revision == [null, null]:
		if not slots[num - 1].is_empty():
			refresh_slots()
		alert("存档 %d 为空" % num)
		return
	var question := ("存档 %d 及其备份将永久删除。" if revision[1] != null else "存档 %d 将永久删除。") % num
	confirm(question, delete_if_current.bind(num, revision), "删除")


func delete_if_current(num: int, revision: Array):
	if slot_revision(num) != revision:
		refresh_slots()
		alert("存档已变化，请重新选择")
		return
	var removed := records.erase(num)
	refresh_slots()
	alert("存档 %d 已删除" % num if removed else "删除失败，请检查存档目录")


func record_panel(save: bool, from_home := false) -> void:
	if from_home:
		start(true)
	refresh_slots()
	var title := "保存记录" if save else "读取记录"
	var select: Callable = _select_save_slot if save else _select_load_slot
	go("slots", title, range(1, Records.COUNT + 1), select, {}, saved_slot - 1)


# 菜单行从 0 开始，磁盘槽位从 1 开始。
func _select_save_slot(index: int) -> void:
	var slot := index + 1
	if Records.expedition_record(slots[index]):
		alert("东征记录请保留，另选存档位")
		return
	if records.exists(slot):
		host.sfx.play(host.sfx.CONFIRM)
		confirm_save("覆盖第 %02d 份记录？" % slot, save_now.bind(slot))
	else:
		save_now(slot)


func _select_load_slot(index: int) -> void:
	if current.extra.has("loading_slot"):
		return
	var slot := index + 1
	var record: Dictionary = slots[index]
	if record.is_empty():
		alert("记录损坏" if records.exists(slot) else "空记录")
		return
	if Records.expedition_record(record):
		alert("请用含东征的版本读取此档")
		return
	# 确认框打开时优先准备玩家实际选择的地图。南北两页共享同一张大地图。
	var target: Dictionary = host.maps[host.by_code[record.at[0]]]
	host.map_library.prioritize(target.key)
	var question := "主记录异常，读取第 %02d 格的备份？" if record.get("from_backup", false) else "读取第 %02d 份记录？"
	confirm(question % slot, _load_slot.bind(slot))


func _load_slot(slot: int) -> void:
	# 后台正在组装目标地图时保留列表和返回键。直到真正读档才重新校验文件并提交进度。
	var record: Dictionary = slots[slot - 1]
	var key: String = host.maps[host.by_code[record.at[0]]].key
	if host.map_library.preparing(key):
		var panel := current
		panel.extra.loading_slot = slot
		alert("读取记录…")
		while host.map_library.preparing(key):
			await get_tree().process_frame
			if not is_same(panel, current) or panel.extra.get("loading_slot") != slot:
				return
		panel.extra.erase("loading_slot")
	if not records.restore(slot):
		alert("记录无法读取，当前进度已保留")
		return
	saved_slot = slot
	save_prefs()
	home_load = false
	close()


func confirm_save(question: String, action: Callable, label := "确定"):
	confirm(question, action, label)
	current.extra.save_at = 1


func save_result(ok: bool, message: String):
	host.sfx.play(host.sfx.SAVE if ok else host.sfx.CONFIRM)
	alert(message)


func save_now(num: int):
	if not records.write(num):
		save_result(false, records.save_error)
		return
	saved_slot = num
	save_prefs()
	refresh_slots()
	save_result(true, "已保存到第 %02d 格" % num)


func open_settings(from_title := false):
	if from_title:
		start(true)
	# 标题页只显示不依赖当前进度的三组设置。
	var groups: Array = [0, 1, 3] if from_title else range(CONFIG_ROWS.size())
	var names := groups.map(func(i): return CONFIG_ROWS[i])
	go("config", "设置", names, func(i): settings(groups[i]), {"groups": groups})


func settings(index: int):
	if index == 4:
		pages.clear()
		ui.title()
		return
	if index == 3:
		go("mapping", "按键映射", KEY_NAMES + ["恢复默认"], begin_bind)
		return
	var options: Array = [Options.GENERAL, DISPLAY_OPTIONS, Options.GAMEPLAY][index]
	go("settings", CONFIG_ROWS[index], options, func(k): adjust(k, 1))


func is_fullscreen() -> bool:
	# Windows 还会将正好覆盖屏幕的无边框窗口识别为独占全屏。
	return get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


func option(index: int) -> Array:
	return Options.describe(self, index)


func _touch_setting(point: Vector2) -> void:
	if not visible or pages.is_empty() or current.id != "settings" or current.rows != DISPLAY_OPTIONS:
		return
	var local := get_global_transform().affine_inverse() * point
	for option in touch_options:
		if option[0].has_point(local):
			menu_pad.stop()
			adjust(option[1], option[2])
			return


func adjust(pos: int, delta: int) -> void:
	current.pos = pos
	Options.adjust(self, current.rows[pos], delta)


func preference_config() -> ConfigFile:
	var cfg := ConfigFile.new()
	var opts = {
		"last_slot": saved_slot,
		"quick_battle": fast,
		"instant_text": fast_text,
		"remember": remember,
		"outline": host.paper.outlined,
		"dof": host.paper.dof,
		"pixel": pixel,
		"language": chinese.language,
		"encounters": encounters,
		"fast_march": fast_march,
		"enhanced_ai": enhanced_ai,
		"xp_mult": xp_mult,
		"gold_mult": gold_mult,
		"keyboard": mapping.duplicate(),
		"controller": pad.duplicate(),
		"virtual_buttons": virtual_buttons,
		"touch_style": _last_touch_style,
		"swap_touch_ab": swap_touch_ab,
		"touch_layout": touch_layout.duplicate(true)
	}
	opts.merge(
		{
			"crt": crt.mode != CrtLayer.Mode.OFF,
			"crt_mode": crt.mode,
			"tilted": host.tilted,
			"fullscreen": fullscreen_pref
		}
	)
	for k in opts:
		cfg.set_value("ui", k, opts[k])
	return cfg


func save_prefs() -> bool:
	if prefs and preference_config().save(prefs) != OK:
		alert("设置未写入，请检查目录权限")
		return false
	return true


func _save_bindings(keys: Array, buttons: Array, message: String) -> void:
	var previous_keys := mapping
	var previous_pad := pad
	mapping = keys
	pad = buttons
	if not save_prefs():
		mapping = previous_keys
		pad = previous_pad
		return
	MenuInput.sync_pad_directions(pad)
	alert(message if prefs else "按键仅本次生效")


func begin_bind(index: int):
	if index == KEY_NAMES.size():
		_save_bindings(DEFAULT_KEYS.duplicate(), DEFAULT_PAD.duplicate(), "已恢复默认按键")
	else:
		menu_pad.clear()
		listening = index
		alert("请按新键，Esc 或手柄返回键取消" if device == 0 else "请按下手柄按键，Esc 取消")


func mapped_key(event: InputEvent) -> InputEvent:
	var keyboard := event is InputEventKey
	var controller := event is InputEventJoypadButton
	if listening >= 0:
		if not (keyboard or controller) or not event.pressed or event.is_echo():
			return null
		# 手柄录入时返回键本身也要能重新分配。
		if (
			(keyboard and event.keycode == KEY_ESCAPE)
			or (controller and device == 0 and event.button_index == pad[5])
		):
			listening = -1
			alert("")
			return null
		if keyboard != (device == 0):
			return null
		var code: int = event.keycode if keyboard else event.button_index
		if keyboard and MenuInput.reserved_key(code):
			alert("此键已有固定用途，请换一个按键")
			return null
		var keys := mapping.duplicate()
		var buttons := pad.duplicate()
		var values := keys if keyboard else buttons
		var old := values.find(code)
		if old >= 0:
			values[old] = values[listening]
		values[listening] = code
		listening = -1
		_save_bindings(keys, buttons, "已保存按键")
		return null
	if ui.mode in [ui.Mode.MENU, ui.Mode.BOOK, ui.Mode.COMMAND, ui.Mode.ATTRACT]:
		if event is InputEventJoypadMotion:
			var direction := menu_pad.motion(event)
			if direction:
				menu_pad.track(direction)
			return direction
		if controller:
			var mapped := MenuInput.translate(event, mapping, pad)
			if mapped is InputEventKey:
				menu_pad.track(mapped)
			return mapped
		if keyboard and event.pressed:
			menu_pad.stop()
	return MenuInput.translate(event, mapping, pad)


func held(index: int, devices: Array) -> bool:
	if ui.touch.held(index) or Input.is_key_pressed(mapping[index]):
		return true
	for id in devices:
		if Input.is_joy_button_pressed(id, pad[index]):
			return true
	return false


func town_data() -> Dictionary:
	var site: int = host.people.town
	var town: Dictionary = army.db.town[site]
	if not town.inn and not town.goal and not town.goods and not town.arms:
		return army.db.town[2]
	return town


func counter_offers(row: Dictionary, in_story: bool) -> bool:
	if row.get("lines", []).is_empty():
		return false
	var code := int(row.lines[0])
	return (row.get("counter", false) and code in [0x56, 0x7a, 0x8c]) or (in_story and code == 0x79)


func at_counter() -> bool:
	# 自由挑战也用 shop，只有三种柜台保留店员的末页对白。
	return not pages.is_empty() and pages[0].extra.has("greeting")


func counter_list() -> bool:
	return at_counter() and current.id in ["members", "deposit", "withdraw"]


func _show_counter():
	ui.box.present(info if info else current.extra.greeting, "", null)
	ui.box.offer_choice()


func service(row: Dictionary, greeting := ""):
	start()
	location = town_data()
	var k: int = row.lines[0]
	if greeting.is_empty() and k in [0x56, 0x79, 0x7a, 0x8c]:
		var line: String = FieldDialogue.system["%x" % k].split("\f")[-1]
		greeting = FieldDialogue.with_leader(line, army.speaker_name())
	match k:
		0x40:
			inn.begin(self)
		0x49, 0x4e:
			var goods: Array = army.db.shops[
				location.arms if k == 0x49 else (location.goods if location.goods else 1)
			]
			go(
				"market",
				"武器店" if k == 0x49 else "道具店",
				["买入", "卖出"],
				market_tab,
				{"goods": goods, "positions": [0, 0]}
			)
			market_tab(0)
		0x56:
			go(
				"shop",
				"编成所",
				["查看部将", "编入队伍", "离开队伍", "离开"],
				office,
				{"greeting": greeting, "office": true, "cancel": office.bind(3)}
			)
		0x79, 0x7a:
			go("shop", "役所", ["保存记录", "读取记录", "离开"], _record_service, {"greeting": greeting})
		0x8c:
			go("shop", "保管所", ["寄存", "取回", "离开"], storage, {"greeting": greeting})
		0x98:
			if not location.goal:
				location = army.db.town[2]
			training.begin(self)
		_:
			close()


func _record_service(index: int) -> void:
	if index == 2:
		close()
	elif index == 1:
		record_panel(false)
	else:
		# $079 和 $07A 共用 $9879。$72 第一页由 $98E3 计算离下一级的差额，第二页才询问。
		var text: String = FieldDialogue.system["72"]
		if s.level >= 99:
			text = "已经达到最高等级。\f" + text.get_slice("\f", 1)
		else:
			var needed := maxi(0, int(army.db.xp[s.level]) - s.xp)
			text = text.replace("{value}", str(needed))
			# 六位数时按语意断行，避免十四列的末尾只剩一个句号。
			if text.get_slice("\f", 0).length() > ui.box.Metrics.COLUMNS:
				text = text.replace("经验就能", "经验\n就能")
		ui.talking = -1
		ui.open_pages(text, {}, 0, _offer_record)


func _offer_record() -> void:
	ui.change(ui.Mode.COMMAND)
	go("confirm", ui.pages[ui.page], ["是", "否"], _answer_record, {"record_question": true})
	ui.box.offer_choice()


func _answer_record(index: int) -> void:
	back()
	if index == 0:
		record_panel(true)


func market_tab(tab: int):
	var shop: Dictionary = pages[0]
	if pages.size() > 1:
		if tab == shop.pos:
			return
		shop.extra.positions[shop.pos] = pages[1].pos
		if shop.pos == 0:
			shop.extra.receiver = pages[2].pos if current.id == "members" else pages[1].extra.receiver
		else:
			packs.remember()
		pages.resize(1)
		host.sfx.play(0x1a)
	shop.pos = tab
	if tab == 1:
		packs.open(shop.extra.positions[1])
		return
	var goods: Array = shop.extra.goods
	var rows := []
	for k in goods:
		rows.append("%s　%d 金" % [army.item(k).name, army.item(k).price])
	go(
		"offers",
		shop.title,
		rows,
		func(i): shop_recipient(goods[i]),
		{"goods": goods, "receiver": shop.extra.get("receiver", 0)},
		shop.extra.positions[0]
	)


func shop_recipient(k: int):
	var price: int = army.item(k).price
	if price <= 0 or price > s.gold:
		alert("金钱不足，还差 %d 金" % (price - s.gold) if price > 0 else "这件物品不出售")
		return
	var gear := army.slot(k) >= 0
	var ids: Array = s.order.duplicate()
	var rows := names(ids)
	if not gear:
		ids.append(0)
		rows.append("辎重")
	go(
		"members",
		"把" + army.item(k).name + "交给谁？",
		rows,
		func(i):
			if gear:
				shop_equipment(ids[i], k)
			else:
				shop_confirm(ids[i], k),
		{"ids": ids},
		current.extra.receiver
	)


func shop_equipment(id: int, k: int):
	var error := army.equipment_buyer_error(id)
	if error:
		alert(error)
		return
	# 两个回答都购买一件。返回键仍由 back() 退回选人，不发生交易。
	go(
		"confirm",
		"要让%s现在装备%s吗？" % [army.who(id), army.item(k).name],
		["是", "否"],
		func(i):
			if i == 0:
				choose_wear_slot(id, k, false, func(target): _buy_equipment(id, k, target))
			else:
				_buy_equipment(id, k),
		{"receiver": current.pos, "equipment": true}
	)


func _buy_equipment(id: int, k: int, target := -1):
	var before: int = s.gold
	var delivery := Army.Delivery.WEAR if target >= 0 else Army.Delivery.CARRY
	var msg := army.buy(id, k, delivery, target)
	if s.gold != before:
		pages[1].extra.receiver = pages[2].pos
		pages.resize(2)
		menu_pad.stop()
	alert(msg)


# 从辎重取出宝物时，满包仍可替换已佩戴的宝物。购买时在选人页先检查余格。
func choose_wear_slot(id: int, k: int, from_bag: bool, done: Callable):
	if not army.compatible(id, k):
		alert(army.who(id) + "不能装备" + army.item(k).name)
		return
	var target := army.slot(k)
	if target == Army.TREASURE:
		var slots := army.gear(id)
		if k in slots:
			alert("已经装备了" + army.item(k).name)
			return
		target = slots.find(0, Army.TREASURE)
		if target < 0 or (not from_bag and army.used_slots(id) >= Army.LIMIT):
			var options := []
			var refs := []
			for j in range(Army.TREASURE, Army.WEAR_LIMIT):
				if slots[j]:
					options.append(Army.GEAR[j] + "　" + army.item(slots[j]).name)
					refs.append(j)
			if refs.is_empty():
				alert("随身已满，" + army.item(k).name + "仍在辎重")
				return
			go("treasure_slot", "替换哪件宝物？", options, func(i): done.call(refs[i]), {"slots": refs})
			return
	done.call(target)


func shop_confirm(id: int, k: int):
	var overflow := id != 0 and not army.can_carry(id, k)
	var receiver := 0 if overflow else id
	var name_text: String = army.item(k).name
	var destination: String = army.who(receiver) + "携带" if receiver else "放入辎重"
	var question := "购入%s，%s？" % [name_text, destination]
	if overflow:
		question = "%s随身已满，买入%s放入辎重？" % [army.who(id), name_text]
	# 买入始终在右上行，和下一件共用触点。卖出、丢弃和覆盖存档仍走普通确认。
	go(
		"confirm",
		question,
		["是", "否"],
		_buy_one.bind(id, receiver, k),
		{"receiver": pages[2].extra.ids.find(receiver), "bought": 0}
	)


func _buy_one(choice: int, id: int, receiver: int, k: int):
	if choice != 0:
		back()
		return
	var prompt := current
	var before: int = s.gold
	var msg := army.buy(receiver, k)
	if s.gold == before:
		back()
		alert(msg)
		return
	if prompt.extra.bought == 0:
		pages[1].extra.receiver = pages[2].extra.ids.find(id)
		# 连买时保留确认框，按一次返回键就能回到商品列表。
		pages.resize(2)
		pages.append(prompt)
	prompt.extra.bought += 1
	var item := army.item(k)
	if prompt.extra.bought > 1:
		msg += "　共买了 %d 件" % prompt.extra.bought
	# 道具装满时先结束连买，转入辎重需要重新确认。
	if s.gold < item.price:
		msg += "　再买还差 %d 金" % (item.price - s.gold)
		back()
	elif receiver and not army.can_carry(receiver, k):
		msg += "　随身已满"
		back()
	else:
		prompt.rows = ["再买一件", "返回"]
		var destination := "交给" + army.who(receiver) if receiver else "放入辎重"
		prompt.title = "再买%s，%s？每件 %d 金" % [item.name, destination, item.price]
		if prompt.extra.bought == 1:
			_begin_text(prompt.title)
	alert(msg)


func storage(k: int):
	if k == 0:
		members(
			"要寄存哪位武将的物品？",
			func(id):
				var list := army.bag(id)
				if list.is_empty():
					alert(FieldDialogue.system["92"].replace("{actor}", army.who(id)))
				else:
					go(
						"deposit",
						"要寄存哪件物品？",
						pack_rows(list),
						func(i):
							var msg := army.transfer(list, i, s.store, 64)
							back()
							alert(msg),
						{"id": id}
					)
		)
	elif k == 1:
		if s.store.is_empty():
			alert(FieldDialogue.system["93"])
			return
		go(
			"withdraw",
			FieldDialogue.system["95"],
			pack_rows(s.store),
			func(i):
				members(
					FieldDialogue.system["8f"],
					func(id):
						var msg := army.transfer(s.store, i, army.bag(id))
						back()
						back()
						alert(msg)
				)
		)
	else:
		close()


func office_text(event: String, id := 0) -> String:
	var body: String = ui.campaign.text_for(Army.Deployment.office.lines[event])
	return body.replace("{actor}", army.who(id)) if id else body


func office_reply(event: String, id := 0):
	var body := office_text(event, id)
	if event in ["joined", "left"]:
		body = office_text("accept") + "\f" + body
	close()
	ui.talking = -1
	ui.open_pages(body)


func transfer_officer(id: int, joining: bool):
	ui.campaign.roster.transfer(id, joining)
	update_walk()


func office(k: int):
	var rules: Dictionary = Army.Deployment.office
	var available: Array = s.reserve.filter(func(id): return not Army.Deployment.stationed(s, id))
	# $8FF7 只有离队可略过空名册。入蜀五人令优先于普通七人上限。
	if k in [0, 1] and available.is_empty():
		office_reply("empty")
		return
	match k:
		0:
			members(office_text("view"), func(id): officer(id), available)
		1:
			if s.order.size() >= Army.Deployment.limit(s):
				office_reply("expedition" if Army.Deployment.expedition(s) else "full")
				return
			members(
				office_text("join"),
				func(id):
					transfer_officer(id, true)
					office_reply("joined", id),
				available
			)
		2:
			if available.size() >= rules.capacity:
				office_reply("capacity")
				return
			# $9180 先选将再判断，庞统有独立两页说明。
			members(
				office_text("leave"),
				func(id):
					if Army.Deployment.locked(s, id):
						office_reply("adviser" if id == rules.special else "locked", id)
						return
					if army.active().size() <= 1:
						office_reply("last", id)
						return
					transfer_officer(id, false)
					office_reply("left", id)
			)
		_:
			office_reply("cancel")
			return
	current.extra.cancel = office.bind(3)


# 日版 $8CCB–$8CEB 只保留最后丢下的一件。坐标随地图原点换算，
# 三间共用场景的仓库沿用各自的宝箱编号，避免从另一间仓库捡走。
func search_key(point: Vector2) -> String:
	var origin: Array = host.maps[host.index].origin
	return host.treasure_key(Vector2i(point / 16) + Vector2i(origin[0], origin[1]))


func discard_one(list: Array, index: int) -> void:
	var k: int = list[index][0]
	if not army.can_discard(k):
		return
	s.dropped = [search_key(host.pos), k]
	army.take(list, index)


func recover_dropped() -> void:
	var row: Array = s.get("dropped", [])
	if row.is_empty() or row[0] != search_key(host.pos):
		ui.campaign.say(ui.campaign.text_for("003"))
		return
	var k: int = row[1]
	s.erase("dropped")
	var result: int = army.receive_item(k, true)
	host.sfx.play(0x1d)
	var note := "，已放入辎重" if result == army.Receipt.STOCK else ""
	announce_pickup("找到了" + army.item(k).name + note, k)


# FC 调查用 $60..$63（队长脚下）。地图目录仍可从相邻格快速预览。
func investigate() -> bool:
	if ui.campaign.investigate():
		return true
	var cells := [host.pos]
	var searched := false
	if ui.campaign.step < 0:
		cells.append(host.pos + host.facing[0] * 16)
	for p in cells:
		var key := search_key(p)
		var item: int = army.db.chests.get(key, army.db.hidden.get(key, 0))
		if not item:
			continue
		if ui.campaign.step >= 0 and not s.found.has(key):
			if (
				key == "312,1879"
				and not s.flags.get("meng_pass", false)
				and not s.flags.get("map_done", false)
			):
				ui.campaign.say(ui.campaign.text_for("5e7"))
				return true
			# $8857 先封住荆州宝座前的兵符，$8C42 赤壁之后再放出。
			# 提前调查时当作空格，仍能捡回自己放在地上的东西。
			if key == "247,561" and (s.chapter < 5 or (s.chapter == 5 and not s.flags.get("done_37", false))):
				continue
		if not s.found.has(key):
			ui.campaign.run([["say", "002"], ["search", key, item]])
			return true
		searched = true
		break
	# $82A3 → $8308 地上物品排在未取的宝箱与隐藏物品之后，不写入开箱记录。
	if s.has("dropped") and s.dropped[0] == search_key(host.pos):
		ui.campaign.run([["say", "002"], ["recover_dropped"]])
		return true
	if ui.campaign.step < 0 and not searched:
		return false
	ui.campaign.run([["say", "002"], ["say", "003"]])
	return true


func reveal_treasure(key: String, k: int):
	if army.db.chests.has(key):
		host.sfx.play(0x1c)
		host.update_chests(host.maps[host.index], false, key)
		ui.campaign.run([["say", "005"], ["receive", key, k]])
	else:
		receive_treasure(key, k)


# FC $783E3 调查道具从 $6A 起播 $18。郑玄的信另走剧情交付。
func announce_pickup(message: String, k: int, story_gift := false):
	if k == 0x6f:
		ui.campaign.map_guard(true)
	if story_gift or k >= 0x6a or k == 0x64:
		host.bgm.celebrate()
	ui.campaign.say(message, false, {}, k)


func receive_treasure(key: String, k: int):
	if s.found.has(key):
		ui.campaign.say(ui.campaign.text_for("003"))
		return
	var message := army.collect(key, k)
	host.sfx.play(0x1d)
	if not army.db.chests.has(key):
		message = message.replace("得到了", "找到了")
	announce_pickup(message, k)


static func _army_name(leader: String) -> String:
	return leader if leader.ends_with("军") else leader + "军"


func challenge(group: int):
	start()
	go(
		"shop",
		_army_name(army.who(army.db.battles[group][0])),
		["交战", "离开"],
		func(i):
			if i:
				close()
			else:
				ui.encounter(group)
	)


func step_effects(on_water := false) -> bool:
	if (
		not host.home_enabled
		or host.noclip
		or host.fly
		or (not on_water and ui.busy())
		or host.layer_view
		or host.overview
	):
		return false
	var ground: int = host.tile_flag(Vector2i(host.pos / 16.))
	return Army.March.apply(self, ground, on_water)


func field_step():
	if (
		not encounters
		or not host.home_enabled
		or host.noclip
		or host.fly
		or ui.busy()
		or host.layer_view
		or host.overview
	):
		return
	if fight.encounter(army, host):
		ui.encounter(Battle.RANDOM_ENCOUNTER)


func begin_combat(group: int, from_inn := false):
	var entering: bool = ui.mode == ui.Mode.ENCOUNTER
	# 切入指令界面之前就确定是战斗，避免触控键先套用普通菜单的缩小布局。
	start(false, true)
	result_at_front = false
	rush = false
	stopping_rush = false
	var scene := _deploy_local(group)
	fight.xp_mult = xp_mult
	fight.gold_mult = gold_mult
	ui.battlefield.present(host, scene)
	if from_inn:
		fight.field_fire = true
		go("inn_battle", "", [], Callable())
		return
	if entering or ui.campaign.is_siege(group):
		ui.siege.opening()
	else:
		open_battle()


func _deploy_local(group: int) -> int:
	var e = host.maps[host.index]
	# $B2C2 地形决定兵种，$B3CB 在编队后才覆盖战场背景。
	var at := Vector2i(host.pos / 16)
	var tiles := []
	var bounds := Rect2i(Vector2i.ZERO, host.grid.get_size())
	for offset in army.db.rules.search:
		var pt := at + Vector2i(offset[0], offset[1])
		tiles.append(host.tile_flag(pt) if bounds.has_point(pt) else 0)
	var land := Battle.Patrol.landscape(tiles)
	var forced: int = army.db.rules.terrain[e.source] & 31
	var area := {
		"site": e.source, "cell": at + Vector2i(e.origin[0], e.origin[1]), "land": land, "tile": tiles[4]
	}
	fight.start(army, group, forced if forced else land, area)
	for y in range(-2, 3):
		for x in range(-2, 3):
			var pos := at + Vector2i(x, y)
			if not bounds.has_point(pos):
				continue
			var tile: int = host.tile_flag(pos)
			if tile == 10:
				fight.near_water = true
			if tile in [3, 12]:
				fight.near_trees = true
	return ui.battlefield.scene_for(e, fight)


func baima_challenge() -> bool:
	return Baima.begin(self)


func open_battle():
	# $8F2E 馆驿的 #156 及转场已经结束。$E2E5 从此处接手，不重复开场。
	if current.get("id") == "inn_battle":
		ui.siege.muster(true)
		return
	if fight.fixed == 32 and ui.campaign.battle_allowed(32):
		# 华容道只显示战场和对话，不下令、不做普通战斗结算。
		battle_text("opening", end_combat)
		return
	if fight.fixed == 115 and ui.campaign.battle_allowed(115):
		battle_text("opening", func(): thunder.start(self))
		return
	if fight.fixed == 43 and ui.campaign.battle_allowed(43):
		# $AD52→$309→$AD57，这一组只演对白，没有行动、掉落和战果结算。
		battle_text(
			"opening",
			func():
				fight.ended = "lure"
				end_combat()
		)
		return
	var lines: Array = ui.campaign.battle_lines(fight.fixed, "opening")
	show_battle_lines("opening", lines, deploy_units)


func deploy_units():
	if ui.siege.part == ui.siege.Part.OPENING:
		ui.siege.muster()
		return
	# 不经遇敌消隐直接打开战场的预览。
	host.bgm.enter_battle(ui.siege.track())
	opening_turn()


# $97AF → #67 → $F315。偷袭提示期间只有敌军整列上前，行动顺序不重新抽取。
func ambush_tick() -> int:
	if not current.get("extra", {}).has("ambush"):
		return -1
	var frames: PackedInt32Array = current.extra.ambush
	return frames[3] - ceili(timer * 60. - .00001) if fight.actor.is_empty() else frames[3]


func opening_turn(first_move := -1, ambush := PackedInt32Array()):
	if fight.fixed == 67 and fight.ended == "lose" and Army.Deployment.luofeng_retreat(s):
		# $B50E 追兵战没有可下令的人。敌军先行动一次，$A216 才检出全灭。
		fight.ended = ""
		play_round()
		return
	if fight.ended:
		settle()
		return
	if first_move < 0:
		first_move = fight.opening(fight.rand(64))
	match first_move:
		Battle.Opening.ENEMIES:
			fight.turn(true)
			play_round(ui.campaign.text_all["67"].replace("{actor}", fight.sides[1][0].title))
			if ambush.size() == 4:
				current.extra.ambush = ambush.duplicate()
				timer = (ambush[3] - ambush[0]) / 60.
		Battle.Opening.ALLIES:
			fight.initiative_bonus = true
			battle_text_line(
				ui.campaign.text_all["66"].replace("{actor}", fight.sides[1][0].title), battle_root
			)
		Battle.Opening.RUSH, Battle.Opening.PURSUIT:
			rush = true
			play_round()
		_:
			battle_root()


func battle_text_line(line: String, then: Callable):
	pages.clear()
	go("battle_text", "", [], then, {"lines": [{"actor": {}, "line": line}], "event": "initiative"})
	next_battle_text()


func battle_text(event: String, then: Callable):
	show_battle_lines(event, ui.campaign.battle_lines(fight.fixed, event), then)


func show_battle_lines(event: String, lines: Array, then: Callable):
	if lines.is_empty():
		then.call()
		return
	pages.clear()
	go("battle_text", "", [], then, {"lines": lines, "event": event})
	next_battle_text()


func next_battle_text():
	var lines: Array = current.extra.lines
	if lines.is_empty():
		fight.story_page = false
		fight.actor = {}
		current.ok.call()
		return
	if lines[0].get("order_pause", false):
		lines[0].erase("order_pause")
		thunder.orders(self)
		return
	var page: Dictionary = lines.pop_front()
	fight.scenery_page = page
	fight.actor = page.actor
	fight.message = page.line
	fight.story_page = true
	_begin_battle_dialogue()
	if (
		fight.fixed == 116
		and lines.is_empty()
		and current.extra.event == "opening"
		and ui.campaign.battle_allowed(116)
	):
		thunder.start(self)
	host.sfx.play(page.get("sfx", 0x2c))
	queue_redraw()


func battle_root():
	rush = false
	stopping_rush = false
	if fight.ended:
		settle()
		return
	pages.clear()
	fight.plans.clear()
	chosen = fight.pending()
	if chosen.is_empty():
		play_round()
		return
	go("battle", chosen.title, ["攻击", "总攻", "谋略", "部将", "宝物", "撤退"], combat_command)


func combat_command(i: int):
	if fight.duel() and i in [1, 2, 3, 5, 6]:
		return
	match i:
		0:
			target("hit", 0, 1)
		1:
			rush = true
			play_round()
		2:
			combat_magic()
		3:
			# 敌我双方含倒地部将均可查看，同名兵士按阵位区分。查看不占用出手指令。
			var units: Array = fight.sides[0] + fight.sides[1]
			go(
				"target",
				"选择部将",
				units.map(func(u): return u.title),
				func(j): _inspect_unit(units[j]),
				{"units": units, "inspect": true},
				fight.sides[0].size()
			)
		4:
			combat_items()
		5:
			if fight.escape(int(host.pos.y / 16)):
				settle()
			else:
				play_round("撤退失败")
		6:
			plan("guard", {}, 0)


func _inspect_unit(selected: Dictionary) -> void:
	var team: Array = fight.sides[selected.side]
	var extra := {"units": team}
	ui.touch.set_inspecting_enemy(selected.side == 1)
	if selected.side == 1 and not _story_victory_without_rewards():
		extra.drops = fight.preview_drops()
	go("inspect", "部将", team.map(func(u): return u.title), func(_i): back(), extra, team.find(selected))


func choose_turn():
	pages.clear()
	chosen = fight.pending()
	if chosen.is_empty():
		play_round()
		return
	go("action", chosen.title, ["攻击", "部将", "谋略", "宝物", "防御"], func(i): combat_command([0, 3, 2, 4, 6][i]))


func combat_magic():
	if not s.advisor:
		alert("尚未任命军师")
		return
	if not army.standing(s.advisor):
		alert("军师已阵亡")
		return
	var available := fight.tactics()
	if available.is_empty():
		alert("军师尚未习得计策")
		return
	# $A4FA 窗口 36。四系各留当前最高阶，末行是两个独立入口。
	var primary := [0, 0, 0, 0]
	var forms := []
	var other := []
	for k in available:
		if k <= 20:
			primary[army.spell(k).kind] = k
		elif k <= 30:
			forms.append(k)
		else:
			other.append(k)
	var rows := primary.map(func(k): return army.spell(k).name if k else "")
	rows.append_array(["阵法", "计策"])
	go(
		"spell",
		"谋略",
		rows,
		func(n):
			if n < 4:
				select_spell(primary[n])
			elif n == 4:
				spell_book("阵法", forms)
			else:
				spell_book("计策", other),
		{"spells": primary + [0, 0], "books": [forms.size(), other.size()]},
		rows.find_custom(func(label): return not label.is_empty())
	)


# 子菜单保留完整索引，跨过第三行时按六格换页，确认始终施展选中的计策。
func spell_book(title: String, known: Array):
	if known.is_empty():
		alert("尚未习得" + title)
		return
	var rows := known.map(func(k): return army.spell(k).name)
	go(
		"spell",
		title,
		rows,
		func(i): select_spell(known[i]),
		{"spells": known, "cancel": cancel_spell, "page_size": 6}
	)


func cancel_spell():
	# $A535 / $99E8 直接回到这名武将的指令，前面武将的命令和预留点数不动。
	while pages.size() > 1 and current.id in ["target", "spell"]:
		pages.pop_back()
	info = ""
	queue_redraw()


func select_spell(k: int):
	if not k:
		cancel_spell()
		return
	var f := army.spell(k)
	var notice := Guide.order_notice(fight, k)
	if notice:
		alert(notice)
	elif k == 30:
		target("spell", k, 0)
	elif f.kind == 4 or not f.target:
		plan("spell", {}, k)
	else:
		target("spell", k, 0 if f.target == 1 else 1)


func combat_items():
	var list := army.bag(chosen.id)
	if list.is_empty():
		alert("没有物品")
	else:
		go(
			"consume",
			"宝物",
			pack_rows(list),
			func(j):
				var k: int = list[j][0]
				var mode := Army.Items.target(k)
				if k in Army.Items.STORY_ITEMS:
					var allowed := fight.story_item_allowed(chosen, k)
					if k == Army.Items.STRATAGEM_BAG:
						allowed = allowed and ui.campaign.battle_allowed(42)
					mode = 0 if allowed else -1
				if mode == 0:
					plan("item", chosen, k)
				elif mode > 0:
					target("item", k, 1 if mode == 128 else 0)
				else:
					alert("战斗中无法使用"),
			{"items": list}
		)


func target(action: String, k: int, side: int):
	var choices := fight.targets(side, action, k)
	var list: Array = choices.units
	if list.is_empty():
		alert("没有可选的目标")
	else:
		go(
			"target",
			"选择阵眼" if action == "spell" and k == 30 else "选择目标",
			list.map(func(u): return u.title),
			func(i): plan(action, list[i], k),
			choices,
			choices.start
		)
		if action == "spell":
			current.extra.spell_id = k
			current.extra.cancel = cancel_spell


func plan(action: String, to: Dictionary, k: int):
	fight.plans[chosen.slot] = fight.choice(action, to, k)
	choose_turn()


func play_round(notice := ""):
	pages.clear()
	fight.actor = {}
	fight.victim = {}
	fight.strikes.clear()
	fight.changes.clear()
	fight.cue = 0
	if notice.is_empty() and fight.ended == "":
		fight.turn()
	hit_pause = 0.
	go("play", "", [], Callable())
	if not notice.is_empty():
		fight.message = notice
		timer = .5
		current.extra.notice_duration = timer
		return
	fight.message = ""
	timer = 0.
	# 普通下令先收起指令框，下一帧再出手。总攻无停顿。
	if rush and not fight.ended and not play_action():
		battle_root()


func play_action() -> bool:
	current.extra.erase("notice_duration")
	var round_before := fight.round_no - int(fight.showing_expiry)
	if current.extra.has("baima_target"):
		Baima.cast_next(self)
	elif not fight.step():
		if fight.fixed == 14 and round_before == 1 and fight.round_no == 2 and ui.campaign.battle_allowed(14):
			# $A34E 一轮后士兵持公文赶到，夏侯惇拒绝放行。下轮张辽才到。
			rush = false
			stopping_rush = false
			battle_text("dispatch", battle_root)
			return true
		if (
			round_before == 1
			and fight.round_no == 2
			and fight.fixed in [66, 69]
			and ui.campaign.battle_allowed(fight.fixed)
		):
			# $A472、$A4D1 第一回合末以 473、48B 的 F9 回调离开战斗。
			if fight.fixed == 66:
				for u in fight.sides[0]:
					if u.id == 15:
						fight.set_hp(u, 0)
			fight.ended = "win"
			fight.timed_exit = "round"
			settle()
			return true
		if fight.fixed == 41 and round_before == 1 and fight.round_no == 2 and ui.campaign.battle_allowed(41):
			rush = false
			stopping_rush = false
			battle_text("withdraw", battle_root)
			return true
		return false
	if fight.timed_exit and ui.campaign.battle_allowed(fight.fixed):
		if fight.fixed == 42 and fight.tactic == Battle.Items.STRATAGEM_BAG:
			host.sfx.play(host.sfx.CAST)
		settle()
		return true
	if fight.fixed == 67 and fight.reinforcement_page and ui.campaign.battle_allowed(67):
		# $A4AC：援军出现、旁白、孔明说话，再给全队下令。
		rush = false
		stopping_rush = false
		fight.reinforcement_page = false
		fight.reinforcement_lines.clear()
		battle_text("relief", _finish_relief)
		return true
	# $ADC8 剧情强制恢复手动指令，伏兵对白不能被总攻跳过。
	if fight.story_page:
		rush = false
		stopping_rush = false
		_begin_battle_dialogue()
	timer = action_duration()
	next_strike_sound = 0
	if fight.playback.scripted:
		fight.playback.audio(0, host.sfx)
	elif fight.cue and fight.strikes.is_empty():
		host.sfx.play(fight.cue)
	return true


func _finish_relief():
	fight.finish_reinforcement()
	battle_root()


# 日版 $A946–$A9AE：出招和命中分开下令。沿用原动画的步进、挥击帧数和受击帧。
func advance_strike_audio():
	var fx = ui.battlefield.strike
	var elapsed: float = (1. - maxf(0., timer - playback_duration()) / basic_duration()) * fx.ticks(fight)
	var length: int = fx.cycle(fight.actor.id)
	while next_strike_sound < fight.strikes.size() * 2:
		var i := next_strike_sound >> 1
		var impact := bool(next_strike_sound & 1)
		var tick: int = fx.STEP + i * length + (length - fx.IMPACT if impact else 0)
		if elapsed + 0.0001 < tick:
			break
		next_strike_sound += 1
		var sound: int = fight.strikes[i].x
		if sound == 0x3d:
			if not impact:
				host.sfx.play(sound)
			continue
		var bow: bool = army.officer(fight.actor.id).weapon == 4
		if impact:
			host.sfx.play(0x26 if bow else 0x27)
		else:
			host.sfx.play(0x25 if bow else sound)


func count_time(dt: float):
	play_fraction += dt
	if play_fraction >= 1.:
		s.seconds += int(play_fraction)
		play_fraction -= floorf(play_fraction)


# 取消总攻后，本轮已排好的行动仍按同一速度播完。剧情对白另行等待确认。
func _battle_seconds(normal: float, front: float, quick: float) -> float:
	if on_front_line:
		return quick / FAST_RUSH_SPEED if fast else front / RUSH_SPEED
	return quick if fast else normal


func _clip_duration(seconds: float, strikes := 0) -> float:
	return _battle_seconds(seconds, maxf(.25 * strikes, seconds * .36), maxf(.17 * strikes, seconds * .23))


# 日版核对需要逐帧对齐。总攻另行分配动作内的时间，整招倍率不变。
func _pace_motion() -> bool:
	return not fast and not on_front_line and not fight.jp_orders and fight.playback.saved_ticks > 0


func playback_duration() -> float:
	if _pace_motion():
		return (fight.playback.ticks - fight.playback.saved_ticks) / 60.
	return _clip_duration(fight.playback.ticks / 60.)


func report_letters(index: int) -> int:
	var duration := playback_duration()
	return fight.playback.report_letters(index, duration - timer, duration, _pace_motion(), on_front_line)


func playback_tick() -> int:
	if not fight.playback.ticks:
		return -1
	if _pace_motion():
		var length := fight.playback.ticks - fight.playback.saved_ticks
		var elapsed := clampi(length - ceili(timer * 60. - .00001), 0, length)
		return fight.playback.normal_tick(elapsed)
	var tick := maxi(
		0, fight.playback.ticks - ceili(timer * float(fight.playback.ticks) / playback_duration() - .00001)
	)
	if on_front_line and not fight.playback.swings.is_empty():
		return fight.playback.rush_tick(tick)
	return tick


func action_duration() -> float:
	if fight.story_page:
		return 1.
	if fight.playback.ticks:
		# 武力击破静寂阵时，普通攻击先播，随后全队现身。
		if not fight.playback.scripted and (not fight.strikes.is_empty() or not fight.changes.is_empty()):
			return basic_duration() + playback_duration()
		return playback_duration()
	return basic_duration()


func basic_duration() -> float:
	if fight.story_page:
		return 1.
	if not fight.strikes.is_empty():
		var seconds: float = ui.battlefield.strike.ticks(fight) / 60.
		return _clip_duration(seconds, fight.strikes.size())
	if fight.fire_round == fight.round_no and fight.actor.is_empty() and fight.effect_id() == 2:
		return _clip_duration(preload("res://game/battle/battle_fire.gd").seconds(true))
	if fast or on_front_line:
		return _battle_seconds(.65, .25, .13)
	var effect := fight.effect_id()
	if effect in [1, 2]:
		return preload("res://game/battle/battle_fire.gd").seconds(fight.large_fire)
	if effect:
		return ui.battlefield.tactics.seconds(effect)
	return .65


func _advance_action(dt: float):
	timer -= dt
	if fight.playback.scripted:
		fight.playback.audio(playback_tick(), host.sfx)
	elif not fight.strikes.is_empty():
		advance_strike_audio()


func _begin_battle_dialogue():
	ui.dialogue_hold.new_page()
	_begin_text(fight.message)
	if ui.dialogue_hold.active and ui.confirm_held() and current.has("text_length"):
		_finish_text()


func _read_battle_dialogue(dt: float):
	var hold = ui.dialogue_hold
	hold.update(dt, ui.confirm_held())
	if not hold.active:
		return
	if current.has("text_length"):
		_finish_text()
	elif hold.should_turn(dt, fight.message.length()):
		if current.id == "battle_text":
			next_battle_text()
		else:
			# 仅释放等确认的剧情台词。战斗动作和下一回合的指令仍由原流程接管。
			timer = 0.


func advance(dt: float):
	clock += dt
	if not pages.is_empty() and current.id == "train":
		training.advance(dt)
		return
	if inn.active:
		inn.advance(dt)
		# 荥阳已经转入战斗时，馆驿仍在淡入。不要让墙头火苗等到对白开始才动。
		if combat and fight.field_fire:
			queue_redraw()
		return
	# 部将详情都是静态内容，切将、改变语言或窗口尺寸时由相应事件重画。
	if pages.is_empty() or current.id == "inspect":
		return
	if current.has("text_length"):
		_advance_text(dt)
	if not combat:
		return
	if thunder.phase != thunder.Phase.IDLE:
		thunder.advance(self, dt)
		queue_redraw()
		return
	if fight.story_page and (current.id == "battle_text" or (current.id == "play" and timer > 0.)):
		_read_battle_dialogue(dt)
		queue_redraw()
		return
	if not fight.story_page or current.id != "play":
		ui.dialogue_hold.reset()
	if current.id in ["siege", "retreat"]:
		ui.siege.advance(dt)
		queue_redraw()
		return
	if current.id == "play":
		# 只暂停可见的命中帧，原行动次序、伤害、攻击帧和音效次数不变。
		if (
			dt < .09
			and not on_front_line
			and not fast
			and timer > 0.
			and not fight.playback.scripted
			and not fight.strikes.is_empty()
		):
			if hit_pause > 0.:
				hit_pause = maxf(0., hit_pause - dt)
				if fight.field_fire or ui.battlefield.fire_phase >= 0:
					queue_redraw()
				return
			var fx = ui.battlefield.strike
			for j in fight.strikes.size():
				var strike: Vector2i = fight.strikes[j]
				if strike.x == 0x3d or strike.y <= 0:
					continue
				# timer 为倒计时，当前命中点需加上之后几段连击的时长。
				var remaining: int = fight.strikes.size() - 1 - j
				var impact_frame: float = fx.BACK + fx.IMPACT - 1 + remaining * fx.cycle(fight.actor.id)
				var mark: float = playback_duration() + impact_frame / 60.
				if timer > mark and timer - dt <= mark:
					dt = timer - mark
					hit_pause = (3. if fight.is_critical(strike.x) else 1.) / 60.
					break
		else:
			hit_pause = 0.
		var timed_rush := on_front_line and timer > 0.
		_advance_action(dt)
		# 逐帧减 1/60 后只剩浮点尾数时，本帧即应进入下一条行动。
		if timer <= .0000001:
			var leftover := -timer
			if fight.ended:
				settle()
			elif not play_action():
				if rush:
					play_round()
				else:
					battle_root()
			# 连续总攻时把本帧余下的时间交给下一招，避免每人多等一帧。
			# 即使卡帧也保留每招的画面，切到对白时不带入余量。
			if timed_rush and on_front_line and leftover > 0. and leftover < timer:
				_advance_action(leftover)
	queue_redraw()


func _story_victory_without_rewards() -> bool:
	return fight.fixed in Battle.STORY_EXITS and ui.campaign.battle_allowed(fight.fixed)


func settle():
	result_at_front = on_front_line
	rush = false
	stopping_rush = false
	if fight.ended == "pursuit":
		end_combat()
		return
	if ui.campaign.battle_allowed(fight.fixed):
		# $AAAD 与回合末回调直接衔接剧情，不能再添一页手写战果。
		if fight.ended == "baima":
			if current.extra.has("baima_target"):
				Baima.withdraw(self)
				return
			battle_text("baima", finish_scene)
			return
		if fight.timed_exit:
			if fight.fixed == 42 and fight.ended in ["lure", "withdraw"]:
				battle_text(fight.timed_exit, end_combat)
			elif fight.timed_exit == "petition":
				battle_text("petition", offer_zhou_cang)
			elif fight.timed_exit == "round":
				battle_text("round", finish_story_victory)
			else:
				battle_text(fight.timed_exit, finish_scene)
			return
	if fight.ended == "win" and _story_victory_without_rewards():
		battle_text("victory", finish_story_victory)
		return
	if fight.ended in ["win", "passage"]:
		battle_text("victory", show_result)
	else:
		show_result()


func finish_story_victory():
	# 日版 $BE15 清掉背水、静寂和八卦等临时阵形后才进洛阳第二战。保留普通阵。
	EnemyBook.record(fight, host.maps[host.index].name)
	fight.finish(true)
	end_combat()


func finish_scene():
	EnemyBook.record(fight, host.maps[host.index].name)
	fight.finish()
	end_combat()


func offer_zhou_cang():
	# $9814 可当场谢绝。拒绝后周仓留在山寨，进门交谈由 $167 开始。
	pages.clear()
	var question := "收周仓为步卒？"
	go(
		"confirm",
		question,
		["是", "否"],
		func(i):
			ui.box.hide()
			if i == 0:
				ui.campaign.roster.join(12)
			var choice: Dictionary = ui.campaign.Choices.data["167"]
			var key: String = choice["yes" if i == 0 else "no"][0]
			var line: String = ui.campaign.text_for(key).trim_prefix("周仓：")
			pages.clear()
			go(
				"battle_text",
				"",
				[],
				finish_scene,
				{"event": "zhou", "lines": [{"actor": {"side": 1, "id": 12}, "line": "周仓：" + line}]}
			)
			next_battle_text()
			if i == 0:
				host.bgm.celebrate(),
		{"story": true}
	)
	present_question()


func show_result():
	EnemyBook.record(fight, host.maps[host.index].name)
	fight.finish()
	if ui.campaign.step >= 0:
		var enemy := _army_name(fight.sides[1][0].title)
		match fight.ended:
			"lose":
				fight.result = ui.campaign.data.text["03c"].replace("{enemy}", enemy)
			"escape":
				fight.result = ui.campaign.data.text["02e"]
	if fight.ended == "escape":
		ui.siege.retreat(ui.campaign.is_siege(fight.fixed))
		return
	var extra := {}
	if fight.ended in ["baima", "passage", "petition"]:
		host.bgm.return_to_map()
	elif fight.ended == "win" and not fast_text:
		# $A190 停战斗曲，$03B 胜利句显示完才由 $A19A 起胜利曲。
		host.bgm.stop()
		extra.victory_at = fight.result.get_slice("　", 0).length()
	else:
		host.bgm.settle_battle(fight.ended == "win")
	open_result(extra)


func open_result(extra := {}):
	# 只有正常战果才转身。限时收兵和放行不庆祝。
	var won: bool = fight.ended == "win" and fight.result_codes.has(0x3b)
	if won or fight.ended == "lose":
		extra.victor = 0 if won else 1
		extra.cheer_start = clock
	pages.clear()
	go("result", "", [], Callable(), extra)


# 只翻阅已经结算好的战果。整场结果保留在 fight.result，翻页不重复发奖。
func _next_result_page():
	var rows: PackedStringArray = current.extra.remaining
	var first: int = current.extra.get("first", 0)
	var count := mini(RESULT_LINES, rows.size())
	# $D6CA 逐条等确认。不要把两名将领或两个等级塞进同一框。
	if not fight.result_codes.is_empty():
		count = 1
		var code := fight.result_codes[first] if first < fight.result_codes.size() else -1
		current.extra.code = code
		if code == 0x2a:
			host.bgm.level_up()
	current.title = "　".join(rows.slice(0, count))
	current.extra.first = first + count
	current.extra.remaining = rows.slice(count)
	_begin_text(current.title)
	queue_redraw()


func end_combat():
	if ui.siege.part == ui.siege.Part.OPENING:
		ui.siege.start(ui.siege.Part.IDLE)
	combat = false
	if fight.ended == "lose" and ui.campaign.step < 0:
		for id in s.order:
			army.replenish(id)
		s.spent = 0
		ui.xuzhou()
	update_walk()
	close()
	if host.bgm.in_battle_music() or host.bgm.current_track in [host.bgm.VICTORY, host.bgm.DEFEAT, host.bgm.LEVEL_UP]:
		host.bgm.return_to_map()
	ui.campaign.after_battle(fight.fixed, fight.ended)
