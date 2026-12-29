extends "res://game/title/menu.gd"
## 标题只用原画、字库、输入和声音。主场景在后台读取，完成前也能操作菜单、观看序章。
const GAME := "res://game/main.tscn"
const GameData = preload("res://game/state/game_data.gd")
const MemoryMode = preload("res://game/state/memory_mode.gd")
const Title = preload("res://game/title/title_art.gd")
const Layout = preload("res://game/ui/view_layout.gd")
const Fade = preload("res://game/rendering/screen_fade.gd")
const Prologue = preload("res://game/title/prologue.gd")
const Paths = preload("res://game/state/save_paths.gd")
const Bindings = preload("res://game/ui/field_input.gd")
const DialogueHold = preload("res://game/ui/dialogue_hold.gd")
const TouchStyle = preload("res://game/ui/field_options.gd").TouchStyle
const Effects = preload("res://game/audio/sfx.gd")
# 日版开机第 14 帧起计。第 44 帧全亮，320 帧开始淡出，350 帧全黑，352 帧接题字。
const PUBLISHER_FULL := 30.
const PUBLISHER_DIM := 306.
const PUBLISHER_DARK := 336.
const PUBLISHER_END := 338.
enum Phase { INTRO, MENU, PROLOGUE }
var phase := Phase.INTRO
var _publisher: Texture2D
var _publisher_ticks := 0.
var art := Title.new()
var pixel := true
var bgm
var sfx
var touch
var opening: Prologue
var _config := ConfigFile.new()
var _prefs := ""
var _keys := Bindings.DEFAULT_KEYS
var _pad := Bindings.DEFAULT_PAD
var _menu_pad := preload("res://game/ui/menu_pad.gd").new()
var _buttons := OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
var _pending := Action.NONE
var _opening_done := false
var _attached := false
var _warmup
var _data := GameData.new()
var _reader := Thread.new()
var _game


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		set_process(false)
		art.free()
		get_tree().change_scene_to_file.call_deferred(GAME)
		return
	_fit_windows_desktop()
	size = Title.SCREEN_SIZE
	get_viewport().gui_snap_controls_to_pixels = false
	art.top_level = true
	art.hide()
	add_child(art)
	art.setup()
	_publisher = preload("res://assets/title/capcom.png")
	_fit()
	get_viewport().size_changed.connect(_fit)
	_initialize.call_deferred()


# 只在默认窗口放不下时调整一次。按当前显示器的实际边框和标题栏预留空间。
func _fit_windows_desktop() -> void:
	if not OS.has_feature("windows") or "--resolution" in OS.get_cmdline_args():
		return
	var window := get_window()
	if window.mode != Window.MODE_WINDOWED:
		return
	var area := DisplayServer.screen_get_usable_rect(window.current_screen)
	var frame := window.get_size_with_decorations() - window.size
	var inset := window.position - window.get_position_with_decorations()
	var target := desktop_bounds(window.size, area, frame, inset)
	if not target.has_area():
		return
	window.size = target.size
	window.position = target.position


static func desktop_bounds(
	requested: Vector2i, area: Rect2i, frame := Vector2i.ZERO, inset := Vector2i.ZERO
) -> Rect2i:
	# Window.position 和 size 使用客户区坐标，工作区则要放得下整个窗口。
	area.position += inset
	area.size -= frame
	if not area.has_area() or (requested.x <= area.size.x and requested.y <= area.size.y):
		return Rect2i()
	# 小屏用足可用高度，方屏无需裁成 720 高，竖屏最多取一个正方形。
	var width := mini(requested.x, area.size.x)
	var target := Vector2i(width, mini(width, area.size.y))
	return Rect2i(area.position + (area.size - target) / 2, target)


func _fit() -> void:
	var view := get_viewport_rect().size
	if view.x <= 0. or view.y <= 0.:
		return
	art.fit(view)
	scale = Vector2.ONE * Layout.fc_scale(view)
	position = Layout.centered(view, scale.x)
	if opening and opening.dialogue:
		opening.dialogue.layout()
		opening.fit_picture()
	queue_redraw()


func _initialize() -> void:
	await RenderingServer.frame_post_draw
	await get_tree().process_frame
	_prefs = Paths.preference("fc2_menu.cfg")
	# 低内存模式：标题界面不加载主场景和数据，等玩家真正进入游戏时再按需加载。
	if not MemoryMode.low_memory():
		_reader.start(_load_game.bind(_data))
	if FileAccess.file_exists(_prefs):
		_config.load(_prefs)
	var chinese := preload("res://game/ui/chinese.gd").new()
	chinese.select(_config.get_value("ui", "language", chinese.SIMPLIFIED))
	pixel = _config.get_value("ui", "pixel", true)
	$CrtLayer.load_preferences(_config)
	get_window().title = chinese.window_title()
	if _config.get_value("ui", "fullscreen", false) and "--windowed" not in OS.get_cmdline_args():
		get_window().mode = Window.MODE_FULLSCREEN

	bgm = preload("res://game/audio/music.tscn").instantiate()
	get_tree().root.add_child(bgm)
	sfx = bgm.sfx
	ink.ui = self
	ink.chinese = chinese
	texture_filter = TEXTURE_FILTER_NEAREST
	if not pixel:
		theme = Theme.new()
		theme.default_font = chinese.system_font()
	ink.setup_icons()
	set_rows(Paths.has_saves(Paths.records()))
	petals.hide()
	_setup_input()
	if not MemoryMode.low_memory():
		_warmup = load("res://game/rendering/field_warmup.gd").new()
		add_child(_warmup)
	else:
		MemoryMode.log_memory("title_init")
		var timer := Timer.new()
		timer.wait_time = 5.0
		timer.autostart = true
		timer.timeout.connect(func(): MemoryMode.log_memory("title_tick"))
		add_child(timer)


# 后台只读取资源。主线程收回结果后再实例化场景、连接音乐和输入。
static func _load_game(data: GameData) -> PackedScene:
	data.prepare()
	return load(GAME) as PackedScene


func _setup_input() -> void:
	_keys = Bindings.read_binding(_config, "keyboard", _keys)
	_pad = Bindings.read_binding(_config, "controller", _pad)
	_buttons = (
		_config.get_value("ui", "virtual_buttons", _buttons)
		or "--touch-controls" in OS.get_cmdline_user_args()
	)
	touch = preload("res://game/ui/touch_controls.tscn").instantiate()
	add_child(touch)
	touch.key_pressed.connect(_touch_key)
	touch.restore_requested.connect(_toggle_buttons)
	_refresh_buttons()


func _refresh_buttons() -> void:
	var style := TouchStyle.HIDDEN
	if _buttons:
		var saved = _config.get_value("ui", "touch_style", TouchStyle.DISC)
		style = TouchStyle.CROSS if saved == TouchStyle.CROSS else TouchStyle.DISC
	var layout: int = touch.Layout.MENU if phase == Phase.PROLOGUE else touch.Layout.FIELD
	var custom: Dictionary = touch.Geometry.read(_config.get_value("ui", "touch_layout", {}))
	touch.configure(style, _config.get_value("ui", "swap_touch_ab", false), layout, custom)


func _toggle_buttons() -> void:
	_buttons = not _buttons
	_refresh_buttons()
	_config.set_value("ui", "virtual_buttons", _buttons)
	_config.save(_prefs)


func _touch_key(code: Key, echo: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.echo = echo
	_handle(event)


func _input(event: InputEvent) -> void:
	if not touch or _attached:
		return
	if touch.capture(event) or not Bindings.supported(event):
		get_viewport().set_input_as_handled()
		return
	var translated := (
		_menu_pad.motion(event) if event is InputEventJoypadMotion else Bindings.translate(event, _keys, _pad)
	)
	if translated:
		_handle(translated)


func _handle(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: Key = event.keycode
	var confirm := key in ACCEPT or key == KEY_SPACE
	var back := key in BACK
	if _pending == Action.NONE or back:
		ticks = 0.
	if key == KEY_F1:
		_toggle_buttons()
	elif key == KEY_F9:
		if event.shift_pressed:
			var enabled: bool = not bgm.orchestral
			bgm.set_versions(enabled, enabled)
			bgm.save_settings()
		else:
			bgm.toggle_mute()
	elif phase == Phase.INTRO:
		if confirm:
			_show_menu()
	elif phase == Phase.PROLOGUE:
		if confirm and not _opening_done:
			opening.confirm()
	elif _pending != Action.NONE:
		if back:
			_pending = Action.NONE
			sfx.play(Effects.CURSOR)
	else:
		_choose(menu_action(event))
	queue_redraw()


func _begin_load_game() -> void:
	if MemoryMode.low_memory() and not _reader.is_started() and _game == null:
		MemoryMode.log_memory("load_game_start")
		_reader.start(_load_game.bind(_data))


func _choose(action: Action) -> void:
	match action:
		Action.MOVE:
			sfx.play(Effects.CURSOR)
		Action.BACK:
			sfx.play(Effects.CURSOR)
			bgm.stop()
			petals.hide()
			phase = Phase.INTRO
			art.start()
		Action.SELECT:
			sfx.play(Effects.CONFIRM)
			_begin_load_game()
			if rows[cursor] == "开始游戏":
				petals.hide()
				phase = Phase.PROLOGUE
				opening = Prologue.new()
				opening.start(self, _config.get_value("ui", "instant_text", false), _opening_finished)
				_refresh_buttons()
			else:
				_pending = action
		Action.LOAD:
			cursor = rows.find("读取记录")
			_begin_load_game()
			_pending = action
		Action.BOOK:
			_begin_load_game()
			_pending = action


func _opening_finished() -> void:
	_opening_done = true


func _show_menu() -> void:
	_publisher = null
	phase = Phase.MENU
	petals.show()
	petal_time = 0.
	cursor = 0
	ticks = 0.
	art.hide()
	bgm.audition(HOME_TRACK)
	queue_redraw()


func _process(dt: float) -> void:
	if not touch or _attached:
		return
	var loading := _pending == Action.LOAD or (_pending == Action.SELECT and rows[cursor] == "读取记录")
	var reveal := phase == Phase.INTRO and art.ticks < Title.DRAW_TICK
	if _publisher:
		reveal = _publisher_ticks >= PUBLISHER_FULL and _publisher_ticks < PUBLISHER_DIM
	if _warmup:
		_warmup.prepare_start(_config.get_value("ui", "tilted", true), reveal, loading, phase == Phase.PROLOGUE)
	if _publisher:
		var before := _publisher_ticks
		_publisher_ticks += dt * 60.
		if _publisher_ticks >= PUBLISHER_END:
			_publisher = null
			art.start()
			queue_redraw()
		elif before < PUBLISHER_FULL or _publisher_ticks >= PUBLISHER_DIM:
			queue_redraw()
		return
	if phase == Phase.INTRO:
		var before := art.ticks
		art.advance_intro(dt)
		if before < Title.SWORD_TICK and art.ticks >= Title.SWORD_TICK:
			sfx.play(0x3c)
		if art.ticks >= Title.MENU_TICK:
			_show_menu()
		return
	ticks += dt * 60.
	if phase == Phase.MENU:
		petal_time += dt
	# 只有读完最后一页并播完转场，才可以在主场景就绪时直接进入大殿。
	if phase == Phase.PROLOGUE and not _opening_done:
		opening.advance(dt, DialogueHold.pressed(touch, _keys, _pad))
	queue_redraw()
	if _game:
		if loading and _game.mobile_world and _warmup:
			_warmup.prepare_record(_game.front.field)
		if _game.prepare_next():
			_enter_game()
		return
	if _reader.is_alive():
		return
	if MemoryMode.low_memory() and not _reader.is_started():
		return
	var scene: PackedScene = _reader.wait_to_finish() if _reader.is_started() else _load_game(_data)
	if scene == null:
		push_error("无法打开游戏主场景")
		set_process(false)
		return
	_game = scene.instantiate()
	_game.game_data = _data
	_game.use_title_music(bgm)
	get_tree().root.add_child(_game)


func _enter_game() -> void:
	# 同帧移交，不重放落剑、音乐或玩家刚才的操作。
	_attached = true
	MemoryMode.log_memory("enter_game")
	var game = _game
	var tree := get_tree()
	game.activate_title()
	tree.current_scene = game
	var ui = game.front
	if _warmup:
		_warmup.reparent(game, false)
		_warmup.follow(ui)
	var menu = ui.title_screen
	if phase == Phase.PROLOGUE:
		ui.change(ui.Mode.PROLOGUE)
		menu.opening = opening
		opening.attach(menu, ui.box)
		opening.host = game
		opening.on_finish = menu.finish_opening
		ui.touch.inherit_confirm(touch)
		if _opening_done:
			menu.finish_opening()
	else:
		var selected: int = menu.rows.find(rows[cursor])
		menu.cursor = maxi(0, selected)
		menu.ticks = ticks
		menu.petal_time = petal_time
		if selected >= 0:
			menu.apply_menu_action(_pending, false)
	$CrtLayer.hide()
	touch.hide()
	hide()
	queue_free()


func _draw() -> void:
	if phase != Phase.MENU:
		draw_rect(get_global_transform().affine_inverse() * get_viewport_rect(), Color.BLACK)
	if _publisher:
		# 直接绘制日版完整的 256×240 帧，和题字共用整数倍率，只对整张图做淡入淡出。
		var extent := _publisher.get_size() * art.scale
		var rect := Rect2(((get_viewport_rect().size - extent) * .5).round(), extent)
		var alpha := Fade.blackout(_publisher_ticks, 0., PUBLISHER_FULL, PUBLISHER_DIM, PUBLISHER_DARK)
		draw_texture_rect(_publisher, get_global_transform().affine_inverse() * rect, false, Color(1., 1., 1., alpha))
	elif phase == Phase.MENU:
		paint_menu(art, cursor, _pending in [Action.SELECT, Action.LOAD])


func _exit_tree() -> void:
	# 先收回还在解析的脚本，再让引擎销毁脚本语言和渲染资源。
	if _reader.is_started():
		_reader.wait_to_finish()
	if not _attached and is_instance_valid(_game):
		_game.queue_free()
	elif not _attached and is_instance_valid(bgm):
		bgm.queue_free()
