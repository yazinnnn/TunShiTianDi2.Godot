extends "res://game/title/menu.gd"
## 标题下的主菜单、待机列传和开场。所有输入已由行军菜单的按键表转换。
const Roll = preload("res://game/title/officer_roll.gd")
const MemoryMode = preload("res://game/state/memory_mode.gd")
const Fade = preload("res://game/rendering/screen_fade.gd")
# 主菜单沿用原卡的待机时长。
const IDLE_TICKS := 1750.
const FADE_TICKS := 31
var opening := preload("res://game/title/prologue.gd").new()
var ui
var host
var field
var return_cursor := 0
var pixel: bool:
	get:
		return field.pixel


func setup(front):
	ui = front
	host = ui.host
	field = ui.field
	size = ui.screen.size
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ink.ui = self
	ink.army = field.army
	ink.icons = field.paint.icons
	ink.chinese = field.chinese
	hide()


func enter(mode: int):
	ticks = 0.
	cursor = 0
	if mode == ui.Mode.MENU:
		petal_time = 0.
		set_rows(field.records.has_saves())
	elif petals and mode != ui.Mode.ATTRACT:
		petals.hide()
	modulate = Color.WHITE
	visible = mode in [ui.Mode.MENU, ui.Mode.ATTRACT, ui.Mode.PROLOGUE]
	if visible:
		queue_redraw()


func start_game():
	ui.change(ui.Mode.PROLOGUE)
	opening.start(host, field.fast_text, finish_opening)


func finish_opening() -> void:
	MemoryMode.log_memory("P:finish_opening")
	ui.campaign.new_game()
	MemoryMode.log_memory("P:after_new_game")
	if ui.confirm_held():
		ui.dialogue_hold.inherit_press(opening.hold)
	ui.talk()
	MemoryMode.log_memory("P:after_talk")


func finish_roll():
	var selected := rows[return_cursor]
	ui.home()
	cursor = maxi(0, rows.find(selected))


func choose_menu(sound := true):
	if sound:
		host.sfx.play(ui.Effects.CONFIRM)
	match rows[cursor]:
		"开始游戏":
			if host.grid:
				field.start(true)
				field.confirm("重新开始游戏？", start_game)
			else:
				start_game()
		"读取记录":
			field.record_panel(false, true)
		"删除存档":
			field.delete_panel()
		"图鉴":
			field.open_enemy_book()
		"设置":
			field.open_settings(true)


func advance(dt: float):
	ticks += dt * 60.
	if ui.mode == ui.Mode.MENU and ticks >= IDLE_TICKS:
		var elapsed := ticks - IDLE_TICKS
		return_cursor = cursor
		ui.change(ui.Mode.ATTRACT)
		ticks = elapsed
		host.bgm.audition(HOME_TRACK)
	match ui.mode:
		ui.Mode.ATTRACT:
			if petals and ticks >= FADE_TICKS:
				petals.hide()
			if ticks >= Roll.DURATION:
				finish_roll()
				return
			# 黑底菜单整体调暗。逐层降低透明度会让剑身透过副标题的黑色字影。
			var light := fade_alpha()
			modulate = Color(light, light, light) if ticks < FADE_TICKS else Color(1., 1., 1., light)
		ui.Mode.MENU:
			petal_time += dt
		ui.Mode.PROLOGUE:
			opening.advance(dt, ui.confirm_held())
		_:
			return
	queue_redraw()


func fade_alpha() -> float:
	if ticks < FADE_TICKS:
		return 1. - Fade.rise(ticks, 0., FADE_TICKS)
	return Roll.alpha(ticks)


func input_event(event: InputEvent):
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: Key = event.keycode
	var confirm: bool = key in ui.ACCEPT or key == KEY_SPACE
	if ui.mode == ui.Mode.PROLOGUE:
		if confirm:
			opening.confirm()
		queue_redraw()
		return
	if ui.mode == ui.Mode.ATTRACT:
		finish_roll()
		return
	apply_menu_action(menu_action(event))


func apply_menu_action(action: Action, sound := true) -> void:
	match action:
		Action.BACK:
			host.sfx.play(ui.Effects.CURSOR)
			if host.grid:
				ui.resume_game()
			else:
				ui.title()
		Action.LOAD:
			field.record_panel(false, true)
		Action.BOOK:
			ui.open_book()
		Action.MOVE:
			host.sfx.play(ui.Effects.CURSOR)
		Action.SELECT:
			choose_menu(sound)
	queue_redraw()


func _draw():
	if ui.mode == ui.Mode.ATTRACT and ticks >= FADE_TICKS:
		Roll.paint(self, ink, floori(ticks))
		return
	match ui.mode:
		ui.Mode.MENU, ui.Mode.ATTRACT:
			paint_menu(ui.art, return_cursor if ui.mode == ui.Mode.ATTRACT else cursor)
