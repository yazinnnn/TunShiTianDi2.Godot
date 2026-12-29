extends CanvasLayer
## 标题、主页和对话。地图输入在这些界面打开时暂停，音乐与文字提示独立播放。
const Effects = preload("res://game/audio/sfx.gd")
const Fade = preload("res://game/rendering/screen_fade.gd")
const Roster = preload("res://game/ui/roster.gd")
const GOLD := Color("ffca59")
const CYAN := Color("8fe6dc")
const PAPER := Color("fff5dc")
const MUTED := Color("b1c1c5")
const Menu = preload("res://game/title/menu.gd")
const TextSpeed = preload("res://game/ui/text_speed.gd")
const DialogueHold = preload("res://game/ui/dialogue_hold.gd")
var dialogue_hold := DialogueHold.new()
const ACCEPT := Menu.ACCEPT
const BACK := Menu.BACK
enum Mode {
	FIELD, TITLE, MENU, BOOK, TALK, COMMAND, SAIL, APPROACH, ATTRACT, PROLOGUE, ENCOUNTER, SIEGE, ENDING
}
const Ending = preload("res://game/story/ending.gd")
const MemoryMode = preload("res://game/state/memory_mode.gd")
var ending: Ending
var wu := preload("res://game/wu/wu_runtime.gd").new()
var shade := ColorRect.new()
var shade_tween: Tween
var pending_field_key := 0
const Campaign = preload("res://game/story/campaign_runtime.gd")
var campaign: Campaign
const FieldUI = preload("res://game/ui/field_ui.gd")
var field: FieldUI
var touch: Node
const TitleScreen = preload("res://game/title/title_screen.gd")
var title_screen: TitleScreen

var host
var wipe := preload("res://game/battle/encounter.gd").new()
const Siege = preload("res://game/story/xuzhou_siege.gd")
var siege: Siege
const MobileSurface = preload("res://game/rendering/mobile_surface.gd")
var mobile_battle: MobileSurface
var battlefield := preload("res://game/battle/battle_canvas.gd").new()
var screen: Control
var black := ColorRect.new()
const TitleArt = preload("res://game/title/title_art.gd")
const Layout = preload("res://game/ui/view_layout.gd")
var art: TitleArt
var roster: Roster
const DialogueBox = preload("res://game/ui/dialogue_box.gd")
var box: DialogueBox
var words: Label
var gate_dialogue := []
var portrait: TextureRect
var mode := Mode.FIELD
var from_home := false
var page := 0
var pages := PackedStringArray()
var page_item := 0
var letters := 0.
var page_holds: Dictionary = {}
var page_delay := 0.
var _last_page_offer := Callable()
var talking := -1
var fixed_labels := {}


func setup(app):
	host = app
	layer = 12
	shade.color = Color(0., 0., 0., 0.)
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	black.color = Color.BLACK
	add_child(black)
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if MobileSurface.enabled():
		mobile_battle = MobileSurface.new()
		mobile_battle.battle = true
		mobile_battle.name = "MobileBattle"
		mobile_battle.hide()
		add_child(mobile_battle)
		mobile_battle.buffer.add_child(battlefield)
		black.visibility_changed.connect(_show_map)
	else:
		add_child(battlefield)
	battlefield.setup()
	if mobile_battle:
		battlefield.formation.reparent(mobile_battle.native, false)
	add_child(wipe)
	wipe.setup()
	# 战场盖满窗口，暂停下层地图的绘制。独立的 CanvasLayer 继续接收菜单与战斗输入。
	battlefield.visibility_changed.connect(_show_battlefield)


func setup_screen():
	field = FieldUI.new()
	touch = preload("res://game/ui/touch_controls.tscn").instantiate()
	title_screen = TitleScreen.new()
	screen = Control.new()
	art = TitleArt.new()
	roster = Roster.new()
	box = DialogueBox.new()
	words = box.words
	portrait = box.portrait
	add_child(screen)
	# screen 整体缩放后再按窗口像素对齐。逐层按局部坐标取整会使文字和框错开。
	get_viewport().gui_snap_controls_to_pixels = false
	screen.theme = Theme.new()
	screen.theme.default_font = field.chinese.smooth_font()
	screen.size = art.SCREEN_SIZE
	black.add_child(art)
	art.setup()
	get_viewport().size_changed.connect(fit)
	fit()
	screen.add_child(title_screen)
	screen.add_child(roster)
	roster.setup(self)
	screen.add_child(box)
	screen.add_child(field)
	field.setup(self)
	box.setup(field)
	add_child(touch)
	if not visible:
		field.crt.hide()


func setup_story():
	campaign = Campaign.new()
	ending = Ending.new()
	siege = Siege.new()
	touch.key_pressed.connect(touch_key)
	touch.restore_requested.connect(toggle_touch)
	host.panel.visibility_changed.connect(refresh_touch)
	refresh_touch()
	title_screen.setup(self)
	campaign.setup(self)
	screen.add_child(ending)
	ending.setup(self)
	add_child(siege)
	siege.setup(self)
	wu.setup(self)
	refresh_language()
	change(Mode.FIELD)


func _show_battlefield() -> void:
	host.visible = not battlefield.visible
	if not battlefield.visible and field:
		battlefield.set_hit_shift(Vector2.ZERO)
		field.position = Vector2.ZERO
	if mobile_battle:
		mobile_battle.visible = battlefield.visible
	host.bgm.set_battle_visible(battlefield.visible)


func _show_map() -> void:
	host.mobile_world.visible = not black.visible


func refresh_language():
	var chinese = field.chinese
	# 原生控件（目录、人物查阅等）需要独立的字号。正文和菜单由 pixel_run 按实际宽度选取。
	var font: Font = chinese.smooth_font() if field.pixel else chinese.system_font()
	screen.theme.default_font = font
	get_window().title = chinese.window_title()
	for label_node in fixed_labels:
		label_node.text = chinese.display(fixed_labels[label_node])
	host.refresh_language(font)
	roster.refresh_language()
	if box.visible:
		box.refresh_language()
	if ending.visible and ending.shot.has("role"):
		ending.role.text = chinese.display(ending.shot.role)
	title_screen.queue_redraw()
	field.queue_redraw()


func border(fill: Color, edge: Color, width := 2) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = edge
	style.set_border_width_all(width)
	style.set_corner_radius_all(5)
	return style


func picture(parent: Control, rect: TextureRect, area: Rect2):
	parent.add_child(rect)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.position = area.position
	rect.size = area.size
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func label(
	parent: Control,
	node: Label,
	content: String,
	area: Rect2,
	pt: int,
	ink: Color,
	align := HORIZONTAL_ALIGNMENT_CENTER
):
	parent.add_child(node)
	if not content.is_empty():
		fixed_labels[node] = content
	node.text = field.chinese.display(content)
	node.position = area.position
	node.size = area.size
	node.horizontal_alignment = align
	node.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	node.add_theme_font_size_override("font_size", pt)
	node.add_theme_color_override("font_color", ink)


func align_screen() -> void:
	var size := get_viewport().get_visible_rect().size
	if size.x <= 0. or size.y <= 0.:
		return
	var ratio := minf(size.x / screen.size.x, size.y / screen.size.y)
	var battle: bool = mode == Mode.COMMAND and field.combat and field.current.get("id") != "inspect"
	if battle or mode in [Mode.TITLE, Mode.MENU, Mode.PROLOGUE]:
		ratio = Layout.fc_scale(size)
	elif mode == Mode.ATTRACT:
		ratio = minf(size.x / 960., size.y / screen.size.y)
	screen.scale = Vector2.ONE * ratio
	screen.position = Layout.bottom(size, ratio) if battle else Layout.centered(size, ratio)


func fit():
	var size := get_viewport().get_visible_rect().size
	if size.x <= 0. or size.y <= 0.:
		return
	art.fit(size)
	align_screen()
	if title_screen.visible:
		title_screen.queue_redraw()
	# 菜单和交谈时行军暂停，变更窗口尺寸仍需立即更新下层地图。
	if host.grid and not battlefield.visible and not black.visible:
		host.refresh()
	if box.is_visible_in_tree():
		box.layout()
	if mode == Mode.PROLOGUE:
		title_screen.opening.fit_picture()
	if field.visible:
		field.queue_redraw()


func busy() -> bool:
	return mode != Mode.FIELD


func confirm_held() -> bool:
	return DialogueHold.pressed(touch, field.mapping, field.pad)


func change(state: Mode):
	field.menu_pad.clear()
	pending_field_key = 0
	if state not in [Mode.TALK, Mode.FIELD]:
		dialogue_hold.reset()
	mode = state
	align_screen()
	refresh_touch()
	field.visible = state == Mode.COMMAND
	# 古城只开对白框，保留遇敌消隐后已经展开的城池全景。
	var gate_talk := state == Mode.TALK and not gate_dialogue.is_empty()
	if not gate_talk and (not field.visible or not field.combat):
		battlefield.hide()
	title_screen.enter(state)
	black.visible = (
		title_screen.visible or mode in [Mode.TITLE, Mode.BOOK] or (state == Mode.COMMAND and field.home_load)
	)
	if mode == Mode.TITLE:
		art.start()
	else:
		art.hide()
	box.visible = mode == Mode.TALK
	roster.visible = mode == Mode.BOOK
	if busy():
		host.get_node("Overlay/Caption").hide()
	elif host.grid:
		host.refresh()


func title():
	change(Mode.TITLE)
	host.bgm.stop()


func home():
	if wu.active:
		wu.menu.camp()
		return
	host.bgm.audition(Menu.HOME_TRACK)
	change(Mode.MENU)


func switch_audio():
	var enable: bool = not host.bgm.orchestral
	host.bgm.set_versions(enable, enable)
	host.audio_panel.sync_modes()
	host.bgm.save_settings()
	host.sfx.play(Effects.CONFIRM)


func resume_game():
	host.bgm.return_to_map()
	change(Mode.FIELD)


func xuzhou():
	MemoryMode.log_memory("P:xuzhou")
	host.noclip = false
	host.layer_view = 0
	# 开局落在大殿。直接建立两级回程，免去在同一帧装入又销毁徐州城。
	host.history.clear()
	host.append_world_return("02")
	host.history.append([host.by_code["02"], Vector2(10, 14) * 16 + Vector2(8, 8), Vector2.DOWN])
	host.open_map(host.by_code["0D"], true)
	MemoryMode.log_memory("P:xuzhou_after_open_map")
	host.pos = Vector2(7, 6) * 16 + Vector2(8, 8)
	host.form_up(Vector2.UP)
	host.gate_delay = .14


func open_book():
	from_home = mode == Mode.MENU
	change(Mode.BOOK)
	roster.open()


func close_book():
	if from_home:
		home()
	else:
		change(Mode.FIELD)


func visit(id: int, alternate: bool):
	if not host.can_jump():
		return
	var row: Dictionary = host.people.cast[id]
	if row.codes.is_empty():
		return
	var code: String = row.codes[0]
	if host.grid and row.codes.has(host.maps[host.index].code):
		code = host.maps[host.index].code
	elif code == "00" and row.y >= 1200:
		code = "01"
	if not host.grid:
		host.noclip = false
	host.people.alternate_id = id if alternate else -1
	host.layer_view = 0
	host.open_map(host.by_code[code], false, id)
	var reached: bool = host.people.approach(host, id)
	change(Mode.FIELD)
	if reached and not row.lines.is_empty():
		talk()
	else:
		host.sfx.play(Effects.CURSOR)
		host.refresh()


func talk():
	MemoryMode.log_memory("P:talk")
	talking = host.people.begin(host)
	if campaign.talk(talking):
		return
	if talking >= 0 and host.people.cast[talking].lines.is_empty():
		host.people.finish()
		host.sfx.play(Effects.CURSOR)
		return
	if (
		talking >= 0
		and host.people.cast[talking].counter
		and int(host.people.cast[talking].lines[0]) in [0x40, 0x98]
	):
		field.service(host.people.cast[talking])
		return
	var alternate: bool = (
		host.people.alternate_id == talking
		or (campaign.step >= campaign.Step.RETURN and host.maps[host.index].code == "02")
	)
	var text: String = host.people.text_for(talking, alternate)
	if talking >= 0 and field.counter_offers(host.people.cast[talking], campaign.step >= 0):
		open_pages(text, {}, 0, _enter_counter)
	else:
		open_pages(text)


func _enter_counter():
	var row: Dictionary = host.people.cast[talking]
	host.people.finish()
	talking = -1
	field.service(row, pages[page])


# 主线从姓名前缀识别换人。单独提供头像的剧情由调用者分段，并保留原有避头标点规则。
func dialogue_pages(text: String, explicit_speaker := false) -> PackedStringArray:
	var result := PackedStringArray()
	for section in text.split("\f", false):
		var rows := PackedStringArray()
		var speaker := ""
		for line in section.split("\n", not explicit_speaker):
			var colon := line.find("：")
			var named: bool = (
				not explicit_speaker
				and colon > 0
				and colon <= 4
				and host.people.by_name.has(line.left(colon))
			)
			if named and not rows.is_empty():
				result.append("\n".join(rows))
				rows.clear()
			if named:
				speaker = line.left(colon)
			var remaining := line
			while true:
				if rows.size() == 3:
					result.append("\n".join(rows))
					rows.clear()
				var width := box.Metrics.COLUMNS
				# 有头像时姓名只用于识别说话人，第一行可用完整的十四列。
				if (
					named
					and remaining == line
					and int(host.people.row_for(host.people.by_name[speaker]).face) >= 0
				):
					width += colon + 1
				var prefix := ""
				if rows.is_empty() and speaker and not remaining.begins_with(speaker + "："):
					prefix = speaker + "："
					# 无头像的续页，姓名仍占正文列数。
					if int(host.people.row_for(host.people.by_name[speaker]).face) < 0:
						width -= prefix.length()
				width = field.paint.terms.wrap_at(remaining, width)
				if (
					explicit_speaker
					and width > 1
					and width < remaining.length()
					and remaining[width] in "，。！？、；：”」"
				):
					width -= 1
				rows.append(prefix + remaining.left(width))
				if remaining.length() <= width:
					break
				remaining = remaining.substr(width)
		if not rows.is_empty():
			result.append("\n".join(rows))
	return result


func open_pages(text: String, waits: Dictionary = {}, item_id := 0, offer := Callable()):
	begin_pages(dialogue_pages(text), waits, item_id, offer)


func begin_pages(content: PackedStringArray, waits: Dictionary = {}, item_id := 0, offer := Callable()):
	_last_page_offer = offer
	page_item = item_id
	page_holds = waits
	page_delay = 0.
	pages = content
	if pages.is_empty():
		pages.append("")
	host.refresh()
	change(Mode.TALK)
	page = 0
	show_page()


func gu_cheng():
	var key := "171" if campaign.Two.won(field.s.flags, 16) else "170"
	gate_dialogue = campaign.battle_record(key, 3)
	campaign.dialogue = true
	campaign.actions.push_front(["flag", "done_16"])
	talking = -1
	var content := PackedStringArray()
	for p in gate_dialogue:
		# 续页也带上说话人，供 show_page 选取对应的头像。
		var who: String = field.army.who(p.actor.id)
		content.append(who + "：" + p.line.trim_prefix(who + "：").replace("　", "\n"))
	begin_pages(content)


## 过场字幕随行走脚本计时。保留人物头像和对白框，但不等待按键或播放翻页声。
func show_caption(line: String):
	talking = -1
	page_item = 0
	pages = PackedStringArray([line])
	page = 0
	box.show()
	show_page()
	box.reveal()
	box.arrow.hide()


func show_page():
	dialogue_hold.new_page()
	if wu.speaking:
		wu.present_page()
		return
	var line := pages[page].trim_prefix("：")
	var speaker := talking
	var colon := line.find("：")
	if colon > 0 and colon < 5:
		var who := line.left(colon)
		if host.people.by_name.has(who):
			if talking < 0 or who != host.people.cast[talking].name:
				speaker = host.people.by_name[who]
			line = line.substr(colon + 1).strip_edges()
	var face: Texture2D = host.people.portrait(speaker)
	var speaker_name: String = host.people.row_for(speaker).name if speaker >= 0 else ""
	# 无头像时让原文里已有的姓名在第一行显示，旁白与无名居民使用整行。
	if not face and not speaker_name.is_empty() and pages[page].begins_with(speaker_name + "："):
		line = pages[page]
	var right: bool = not gate_dialogue.is_empty() and gate_dialogue[page].actor.side == 1
	present_dialogue(line, speaker_name, face, right, Effects.CONFIRM)


func present_dialogue(line: String, speaker_name: String, face: Texture2D, right: bool, cue: int):
	box.right_side = right
	box.present(line, speaker_name, face, page_item)
	letters = 0.
	if mode == Mode.APPROACH:
		return
	if cue >= 0:
		host.sfx.play(cue)
	if field.fast_text or (dialogue_hold.active and confirm_held()):
		reveal()


func reveal():
	box.reveal()
	if campaign.dialogue:
		campaign.on_page_revealed()
	elif page == pages.size() - 1 and _last_page_offer.is_valid():
		# 末页读完才给出选项，之前的对白仍由普通翻页和长按逻辑处理。
		var offer := _last_page_offer
		_last_page_offer = Callable()
		offer.call()


func advance_page():
	if page_delay > 0:
		return
	dialogue_hold.new_page()
	if not box.complete:
		reveal()
	elif page + 1 < pages.size():
		# 郑玄写信。$D4D8 行内调用位于下一页开头，先等 $C31A 设置的帧数。
		page_delay = float(page_holds.get(str(page + 1), 0))
		if page_delay > 0:
			box.arrow.hide()
			return
		page += 1
		show_page()
	else:
		if campaign.dialogue:
			end_talk()
			return
		end_talk()
		if talking >= 0:
			var row: Dictionary = host.people.cast[talking]
			if row.counter:
				field.service(row)
			elif campaign.step < 0 and int(row.id) in [0x19, 0x17, 0x13, 0xf1]:
				for n in 4:
					if field.army.db.battles[n][0] == int(row.id):
						field.challenge(n)
						break


func end_talk():
	page_delay = 0.
	page_holds = {}
	if not gate_dialogue.is_empty():
		gate_dialogue.clear()
		box.right_side = false
		host.bgm.return_to_map()
	host.people.finish()
	host.gate_delay = .1
	host.sfx.play(Effects.CURSOR)
	change(Mode.FIELD)
	if wu.speaking:
		wu.after_talk()
	elif campaign.dialogue:
		campaign.resume_dialogue()
	if mode != Mode.TALK:
		dialogue_hold.reset()


func encounter(group: int):
	if mode == Mode.ENCOUNTER:
		return
	change(Mode.ENCOUNTER)
	host.bgm.stop()
	host.sfx.play(Effects.ENCOUNTER)
	wipe.start(group, group == 16 and campaign.chapter == 2 and campaign.Two.gucheng_open(campaign.step))
	host.refresh()


func advance(dt: float):
	if mode in [Mode.COMMAND, Mode.BOOK] and not touch.editor:
		var direction := field.menu_pad.advance(dt)
		if direction != KEY_NONE:
			touch_key(direction, true)
	if mode == Mode.ENDING:
		ending.advance(dt)
		return
	if mode == Mode.SIEGE:
		siege.advance(dt)
		return
	if mode == Mode.ENCOUNTER:
		var hidden := wipe.hide_actors
		if wipe.advance(dt):
			if wipe.group == 16 and campaign.chapter == 2 and campaign.Two.gucheng_open(campaign.step):
				# $F7DE → $9535 第66帧，$AC6C 第110帧，$D297 第135帧。
				black.visible = wipe.ticks < 110.
				if not black.visible and not battlefield.visible:
					# $AC8C 首访与重访共用城景，不开战、不列阵。
					battlefield.present(host, battlefield.CITY)
					battlefield.show_units(0)
				if not black.visible:
					Fade.cover(field.curtain, 1. - Fade.rise(wipe.ticks, 110., 132.))
				if wipe.ticks >= 135.:
					gu_cheng()
			else:
				field.begin_combat(wipe.group)
		elif hidden != wipe.hide_actors:
			host.refresh()
		return
	if mode == Mode.APPROACH:
		campaign.advance_approach(dt)
		return
	if mode == Mode.SAIL:
		if wu.active:
			wu.voyage.advance(dt)
			return
		campaign.advance_ferry(dt, host.walking_direction())
		return
	if mode == Mode.TITLE:
		var before := art.ticks
		art.advance(dt)
		if before < art.SWORD_TICK and art.ticks >= art.SWORD_TICK:
			host.sfx.play(0x3c)
		if art.ticks >= art.MENU_TICK:
			home()
			title_screen.advance((art.ticks - art.MENU_TICK) / 60.)
	elif title_screen.visible:
		title_screen.advance(dt)
	elif mode == Mode.COMMAND:
		field.advance(dt)
	if mode != Mode.TALK:
		return
	dialogue_hold.update(dt, confirm_held())
	if wu.speaking and wu.knocks_left:
		wu.advance_knocks(dt)
	if page_delay > 0:
		page_delay = maxf(0., page_delay - dt * 60.)
		if page_delay < 0.0001:
			page_delay = 0.
			page += 1
			show_page()
		return
	if box.complete:
		box.tick(dt)
		if dialogue_hold.should_turn(dt, box.source_line.length()):
			advance_page()
		return
	if dialogue_hold.active:
		reveal()
		return
	letters += dt * field.TEXT_RATE
	box.print_to(TextSpeed.prefix(box.source_line, letters), host.sfx)
	if box.complete:
		reveal()


func field_action(key: int):
	if busy() or host.fly or host.overview or host.layer_view != 0:
		return
	if host.pos != host.dest:
		# 每格最后三帧允许提前按一次。落地时自动剧情、切图和随机遇敌优先。
		if host.pos.distance_to(host.dest) <= 6.:
			pending_field_key = key
		return
	if wu.active:
		wu.action(key in ACCEPT)
		return
	if key in ACCEPT:
		if host.people.look(host, host.pos, host.facing[0]):
			talk()
		elif not field.investigate():
			field.open_commands()
	else:
		field.open_commands()


func soften_travel():
	# 只压低室内外切换最初的亮度，不延迟剧情、输入和镜头定位。
	if shade_tween:
		shade_tween.kill()
	shade.color.a = .32
	shade_tween = create_tween()
	shade_tween.tween_property(shade, "color:a", 0., .16).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func finish_step(travel: bool):
	var key := pending_field_key
	pending_field_key = 0
	if key and not travel and host.gate_delay <= 0:
		field_action(key)


func refresh_touch():
	var style := field.touch_style
	# 两个场景的触控都是独立 CanvasLayer，遮住场景本身并不会遮住虚拟键。
	if (
		host.panel.visible
		or mode == Mode.ENDING
		or is_instance_valid(wu.session)
		or host.is_queued_for_deletion()
	):
		style = field.Options.TouchStyle.HIDDEN
	var layout: int = touch.Layout.FIELD
	if mode == Mode.ATTRACT:
		# 列传也只响应按键，保留玩家设置的虚拟键供随时返回。
		layout = touch.Layout.ATTRACT
	elif field.combat:
		layout = touch.Layout.BATTLE
	elif mode in [Mode.BOOK, Mode.COMMAND, Mode.TALK, Mode.PROLOGUE]:
		layout = touch.Layout.MENU
	touch.configure(style, field.swap_touch_ab, layout, field.touch_layout)
	if not field.combat:
		touch.read_menu(mode in [Mode.COMMAND, Mode.BOOK])


func toggle_touch():
	if touch.editor:
		return
	field.virtual_buttons = not field.virtual_buttons
	refresh_touch()
	field.save_prefs()
	field.queue_redraw()


func touch_key(code: Key, echo: bool):
	if not echo:
		field.menu_pad.stop()
	var event := InputEventKey.new()
	event.pressed = true
	event.echo = echo
	event.keycode = code
	if field.listening >= 0:
		if code == KEY_X:
			event.keycode = KEY_ESCAPE
			field.mapped_key(event)
		return
	handle(event, true)


# 关口等待可用任意按键跳过。等候孔明时只接受确认和取消。
func _disturbs_sleep(event: InputEvent) -> bool:
	var any_press: bool = campaign.code == "31"
	if event is InputEventKey:
		if not event.pressed or event.echo:
			return false
		return any_press or event.keycode in ACCEPT or event.keycode in BACK
	return false


func _handle_approach(event: InputEvent) -> void:
	# 行走、转身和接近只由剧情时钟推进。打断休息仍使用剧情原有的按键判断。
	if campaign.walk_scene.quiet and _disturbs_sleep(event):
		campaign.disturb_sleep()


func handle(event: InputEvent, virtual := false) -> bool:
	if mode == Mode.ENDING:
		return true
	if not virtual:
		event = field.mapped_key(event)
		if not event:
			return true
	if mode == Mode.SIEGE:
		return true
	if mode == Mode.APPROACH:
		_handle_approach(event)
		return true
	if mode == Mode.SAIL:
		return true
	if mode == Mode.ENCOUNTER:
		return true
	if mode == Mode.COMMAND:
		field.input_event(event)
		get_viewport().set_input_as_handled()
		return true
	if mode in [Mode.TITLE, Mode.MENU] and event is InputEventKey and event.pressed:
		title_screen.ticks = 0.
	if (
		busy()
		and mode != Mode.BOOK
		and event is InputEventKey
		and event.pressed
		and not event.echo
		and event.keycode == KEY_F9
	):
		if not event.shift_pressed:
			host.bgm.toggle_mute()
		else:
			switch_audio()
		return true
	if title_screen.visible:
		title_screen.input_event(event)
		get_viewport().set_input_as_handled()
		return true
	if mode == Mode.BOOK:
		if event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_Y:
			roster.toggle()
			get_viewport().set_input_as_handled()
		elif (
			event is InputEventKey
			and event.pressed
			and (not event.echo or event.keycode in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT])
			and roster.handle(event.keycode)
		):
			get_viewport().set_input_as_handled()
		return true
	if not event is InputEventKey or not event.pressed or event.echo:
		return busy()
	var key: Key = event.keycode
	match mode:
		Mode.TITLE:
			if key in ACCEPT or key == KEY_SPACE:
				home()
		Mode.FIELD:
			if wu.active and key in [KEY_L, KEY_N, KEY_ESCAPE, KEY_TAB]:
				if host.pos == host.dest:
					wu.menu.camp()
			elif key in ACCEPT or key in [KEY_X, KEY_K, KEY_C]:
				field_action(key)
			elif key == KEY_L and not host.fly and not host.overview and host.pos == host.dest:
				field.start()
				field.record_panel(false)
			elif key == KEY_N:
				open_book()
			elif key == KEY_ESCAPE and host.home_enabled and not host.overview:
				home()
			else:
				return false
		Mode.TALK:
			if key in ACCEPT or key == KEY_SPACE:
				advance_page()
	get_viewport().set_input_as_handled()
	return true
