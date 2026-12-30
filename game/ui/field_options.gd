extends RefCounted
## 菜单按显示顺序排列。编号用于识别选项，移动一行无需跟着修改取值和切换逻辑。
enum Option {
	MUSIC,
	EFFECTS,
	MUSIC_VOLUME,
	EFFECT_VOLUME,
	TEXT_SPEED,
	BATTLE_SPEED,
	REMEMBER,
	PERSPECTIVE,
	OUTLINE,
	DEPTH,
	PIXEL_FONT,
	FULLSCREEN,
	ENCOUNTERS,
	NOCLIP,
	EXPERIENCE,
	GOLD,
	TOUCH_STYLE = 17,
	SWAP_TOUCH = 18,
	CRT = 19,
	LANGUAGE = 20,
	TOUCH_LAYOUT = 21,
	FAST_MARCH = 22,
	ENEMY_AI = 23,
}
enum TouchStyle { HIDDEN, DISC, CROSS }
const TOUCH_LABELS := ["隐藏", "圆盘", "十字键"]
const GENERAL := [
	Option.LANGUAGE,
	Option.TEXT_SPEED,
	Option.MUSIC_VOLUME,
	Option.EFFECT_VOLUME,
	Option.MUSIC,
	Option.EFFECTS,
	Option.BATTLE_SPEED,
	Option.REMEMBER,
]
const DISPLAY := [
	Option.PIXEL_FONT,
	Option.CRT,
	Option.PERSPECTIVE,
	Option.OUTLINE,
	Option.DEPTH,
	Option.FULLSCREEN,
	Option.TOUCH_STYLE,
	Option.SWAP_TOUCH,
	Option.TOUCH_LAYOUT,
]
const GAMEPLAY := [
	Option.ENCOUNTERS, Option.NOCLIP, Option.EXPERIENCE, Option.GOLD, Option.FAST_MARCH, Option.ENEMY_AI
]
const MULTIPLIERS := [0, 1, 4, 8]


static func _toggle(enabled: bool) -> String:
	return "开启" if enabled else "关闭"


# 每次绘制只读当前行，音量和倍率不需要为其它行构造字符串。
static func describe(field, option: int) -> Array:
	var host = field.host
	match option:
		Option.LANGUAGE:
			return ["语言", "正體中文" if field.chinese.language == field.chinese.TRADITIONAL else "简体中文"]
		Option.MUSIC:
			return ["背景音乐", "中式交响" if host.bgm.orchestral else "FC版"]
		Option.EFFECTS:
			return ["音效", "立体增强" if host.sfx.stereo else "FC版"]
		Option.MUSIC_VOLUME:
			return ["音乐音量", "%d%%" % host.bgm.music_level]
		Option.EFFECT_VOLUME:
			return ["音效音量", "%d%%" % host.bgm.effects_level]
		Option.TEXT_SPEED:
			return ["文字速度", "瞬间" if field.fast_text else "正常"]
		Option.BATTLE_SPEED:
			return ["战斗速度", "快速" if field.fast else "正常"]
		Option.REMEMBER:
			return ["按键记忆", _toggle(field.remember)]
		Option.PERSPECTIVE:
			return ["地图视角", "低透视" if host.use_perspective() else "正俯视"]
		Option.OUTLINE:
			return ["人物描边", _toggle(host.paper.outlined)]
		Option.DEPTH:
			return ["景深", _toggle(host.paper.dof)]
		Option.PIXEL_FONT:
			return ["开启像素字体", "是" if field.pixel else "否"]
		Option.FULLSCREEN:
			return ["全屏", _toggle(field.is_fullscreen())]
		Option.ENCOUNTERS:
			return ["随机遇敌", _toggle(field.encounters)]
		Option.NOCLIP:
			return ["穿墙", _toggle(host.noclip)]
		Option.FAST_MARCH:
			return ["行军加速", _toggle(field.fast_march)]
		Option.ENEMY_AI:
			return ["敌方AI", "强化" if field.enhanced_ai else "原版"]
		Option.EXPERIENCE:
			return ["经验倍率", "×%d" % field.xp_mult]
		Option.GOLD:
			return ["金钱倍率", "×%d" % field.gold_mult]
		Option.TOUCH_STYLE:
			return ["虚拟摇杆样式", TOUCH_LABELS[field.touch_style]]
		Option.SWAP_TOUCH:
			return ["交换 A/B", _toggle(field.swap_touch_ab)]
		Option.TOUCH_LAYOUT:
			return ["虚拟按键布局", "位置和大小"]
		Option.CRT:
			return ["CRT 滤镜", field.crt.LABELS[field.crt.mode]]
	return []


static func _next_multiplier(current: int, direction: int) -> int:
	return MULTIPLIERS[wrapi(MULTIPLIERS.find(current) + direction, 0, MULTIPLIERS.size())]


static func _adjust_audio(host, option: int, delta: int) -> void:
	var music = host.bgm
	match option:
		Option.MUSIC:
			music.set_versions(not music.orchestral, host.sfx.stereo)
		Option.EFFECTS:
			music.set_versions(music.orchestral, not host.sfx.stereo)
		Option.MUSIC_VOLUME:
			music.set_levels(clampi(music.music_level + delta * 5, 0, 100), music.effects_level)
		Option.EFFECT_VOLUME:
			music.set_levels(music.music_level, clampi(music.effects_level + delta * 5, 0, 100))
	music.save_settings()
	host.audio_panel.sync_modes()
	host.audio_panel.music_volume.set_value_no_signal(music.music_level)
	host.audio_panel.effect_volume.set_value_no_signal(music.effects_level)


static func adjust(field, option: int, delta: int) -> void:
	var host = field.host
	if option == Option.TOUCH_LAYOUT:
		field.ui.touch.edit_layout(field)
		return
	if option == Option.PERSPECTIVE and host.on_mountain():
		return
	if option in [Option.MUSIC, Option.EFFECTS, Option.MUSIC_VOLUME, Option.EFFECT_VOLUME]:
		_adjust_audio(host, option, delta)
	else:
		_adjust_preference(field, option, delta)
		field.save_prefs()
	if option in [Option.PERSPECTIVE, Option.OUTLINE, Option.DEPTH] and host.grid and not field.home_load:
		host.refresh()
	host.sfx.play(0x1a)
	field.queue_redraw()


static func _adjust_preference(field, option: int, delta: int) -> void:
	var host = field.host
	match option:
		Option.LANGUAGE:
			field.chinese.toggle()
			field.ui.refresh_language()
		Option.TEXT_SPEED:
			field.fast_text = not field.fast_text
		Option.BATTLE_SPEED:
			field.fast = not field.fast
		Option.TOUCH_STYLE:
			field.touch_style = wrapi(field.touch_style + delta, 0, TOUCH_LABELS.size())
			field.ui.refresh_touch()
		Option.SWAP_TOUCH:
			field.swap_touch_ab = not field.swap_touch_ab
			field.ui.refresh_touch()
		Option.REMEMBER:
			field.remember = not field.remember
		Option.PERSPECTIVE:
			host.tilted = not host.tilted
			host.paper.reset_camera()
			host.manual_zoom = false
		Option.CRT:
			field.crt.cycle(delta)
		Option.OUTLINE:
			host.paper.set_outline(not host.paper.outlined)
		Option.DEPTH:
			host.paper.dof = not host.paper.dof
		Option.PIXEL_FONT:
			field.pixel = not field.pixel
			field.ui.refresh_language()
		Option.FULLSCREEN:
			field.fullscreen_pref = not field.is_fullscreen()
			field.get_window().mode = (
				Window.MODE_FULLSCREEN if field.fullscreen_pref else Window.MODE_WINDOWED
			)
		Option.ENCOUNTERS:
			field.encounters = not field.encounters
		Option.NOCLIP:
			host.noclip = not host.noclip
		Option.FAST_MARCH:
			field.fast_march = not field.fast_march
		Option.ENEMY_AI:
			field.enhanced_ai = not field.enhanced_ai
			field.fight.enhanced_ai = field.enhanced_ai
		Option.EXPERIENCE:
			field.xp_mult = _next_multiplier(field.xp_mult, delta)
		Option.GOLD:
			field.gold_mult = _next_multiplier(field.gold_mult, delta)
