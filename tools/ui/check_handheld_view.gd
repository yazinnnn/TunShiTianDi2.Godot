extends "res://tools/ui/check_fc_commands.gd"
## 实窗核对。第 0 战采用日版卡带实测的五人排列和兵力，另测满格与出列。
## -- --phone-view 走手机渲染路径。--output=目录 保存原尺寸画面。
const Boot = preload("res://game/launcher/start.gd")
const SIZES := [
	Vector2i(720, 720),
	Vector2i(480, 480),
	Vector2i(1080, 1080),
	Vector2i(640, 480),
	Vector2i(1024, 768),
	Vector2i(480, 320),
	Vector2i(720, 480),
	Vector2i(960, 640),
	Vector2i(1280, 800),
	Vector2i(1280, 720)
]
var measured := {}
var stage


class Meter:
	extends "res://game/ui/field_paint.gd"
	var gauges: Array[Rect2] = []
	var fractions: Array[float] = []
	var panels: Array[Rect2] = []

	func render(control):
		gauges.clear()
		fractions.clear()
		panels.clear()
		super.render(control)

	func gauge(area: Rect2, fraction: float, ink: Color, enemy := false, edge := 0., marks := 0):
		if marks == GAUGE_MARKS:
			gauges.append(ui.get_global_transform() * area)
			fractions.append(fraction)
		super.gauge(area, fraction, ink, enemy, edge, marks)

	func frame(x: float, y: float, w: float, h: float, portrait := false):
		if ui.combat and p.id != "inspect":
			panels.append(ui.get_global_transform() * Rect2(x, y, w, h))
		super.frame(x, y, w, h, portrait)


func render_at(dim: Vector2i, tag := ""):
	await process_frame
	root.size = dim
	await process_frame
	await process_frame
	field.queue_redraw()
	for i in 3:
		await RenderingServer.frame_post_draw
	check(root.size == dim and root.get_texture().get_size() == Vector2(dim), "native " + str(dim))
	var area := Rect2(Vector2.ZERO, Vector2(dim)).grow(1.)
	if field.visible:
		for hit in field.touch_options:
			check(area.encloses(field.get_global_transform() * hit[0]), "hit area " + tag + str(dim))
	if ui.box.visible:
		var box: Rect2 = ui.box.get_global_rect()
		check(area.encloses(box) and absf(box.end.y - dim.y) <= dim.y * .025, "bottom dialogue")
		if ui.portrait.visible:
			var face: Rect2 = ui.portrait.get_global_rect()
			check(area.encloses(face) and not face.intersects(box), "portrait clear of dialogue")
		if dim.x == dim.y:
			check(box.size.x / dim.x >= .62 and box.size.x / dim.x < .66, "FC dialogue width")
			var font_px: float = (
				ui.words.get_theme_font_size("font_size") * ui.words.get_global_transform().get_scale().x
			)
			check(font_px >= dim.x / 25. - .1, "legible square text")
	if shots and not tag.is_empty():
		var file := "%dx%d_%s.png" % [dim.x, dim.y, tag]
		check(root.get_texture().get_image().save_png(out_folder.path_join(file)) == OK, file)
	await process_frame


func check_desktop():
	var base := Vector2i(1280, 720)
	check(not Boot.desktop_bounds(base, Rect2i(0, 0, 1920, 1032)).has_area(), "regular desktop intact")
	# 客户区刚好放下，但加上标题栏和边框后超出工作区。
	var area := Rect2i(-1280, 16, 1280, 720)
	var frame := Vector2i(16, 39)
	var inset := Vector2i(8, 31)
	var client: Rect2i = Boot.desktop_bounds(base, area, frame, inset)
	check(client.position - inset == area.position and client.size + frame == area.size, "framed desktop")
	check(not Boot.desktop_bounds(base, Rect2i(0, 0, 1296, 759), frame, inset).has_area(), "exact fit")
	for dim: Vector2i in SIZES:
		var work := Rect2i(Vector2i(-1024, 16), dim - Vector2i(0, 40))
		var fit: Rect2i = Boot.desktop_bounds(base, work)
		if dim.x < base.x or work.size.y < base.y:
			check(fit.size == work.size and fit.position == work.position, "usable desktop " + str(dim))


func measure_leader(dim: Vector2i):
	var leader: Sprite2D = app.paper.actors[0]
	var pitch := leader.get_global_transform_with_canvas().get_scale()
	check(leader.visible and pitch.is_equal_approx(Vector2.ONE * 4. * dim.y / 1080.), "field scale")
	check(leader.global_position.distance_to(Vector2(dim) * .5) < 1., "field center")
	measured[dim] = pitch * 16.


func measure_battle(dim: Vector2i):
	var painter: Meter = field.paint
	var scale_ui: float = ui.screen.scale.x
	var area := Rect2(Vector2.ZERO, Vector2(dim)).grow(1.)
	check(
		stage.formation.get_global_transform_with_canvas().is_equal_approx(field.get_global_transform()),
		"layers"
	)
	check(painter.gauges.size() == 10 and painter.panels.size() == 2, "formation and command")
	if painter.gauges.size() != 10 or painter.panels.size() != 2:
		return
	var dock := painter.panels[1]
	check(area.encloses(dock) and area.encloses(painter.panels[0]), "dock in viewport")
	check(not dock.intersects(painter.panels[0]) and dim.y - dock.end.y <= dim.y * .03, "bottom command")
	if dim.x == dim.y:
		check(absf(dock.size.x - dim.x * .5) < 1., "FC command width 128/256")
	var first := 0.
	var pitch := 0.
	for i in 10:
		var unit: ColorRect = stage.units[i]
		var tr := unit.get_global_transform_with_canvas()
		var foot := tr * unit.pivot_offset
		var pixel := tr.get_scale() * 3.
		check(unit.visible and (pixel * 16.).is_equal_approx(measured[dim]), "field and battle size")
		var bar := painter.gauges[i]
		if dim.x * 2 <= dim.y * 3:
			check(absf(bar.size.x - dim.x * .25) < 1., "FC gauge width 64/256 " + str(dim))
			check(bar.position.y - foot.y > 7. * scale_ui, "gap under feet")
		if dim == Vector2i(1280, 720):
			check(
				is_equal_approx(bar.size.x, 256.) and is_equal_approx(foot.y, 165. + 84 * (i % 5)),
				"16:9 baseline"
			)
		check(painter.fractions[i] == 1., "all 64 marks")
		check(area.encloses(bar) and bar.end.y < dock.position.y, "gauge clear of dock")
		if i < 5:
			check(bar.end.x + 6. * scale_ui <= painter.gauges[i + 5].position.x, "separate sides")
		if i == 0:
			first = foot.y
		elif i == 1:
			pitch = foot.y - first
		if i % 5:
			check(
				painter.gauges[i - 1].end.y + 3. * scale_ui < foot.y - 17. * pixel.y, "bar clear of next head"
			)
		check(absf(foot.y - first - pitch * (i % 5)) < 4. * scale_ui, "even rows")
	print(
		"HANDHELD ",
		dim,
		" field=battle ",
		measured[dim].x,
		"px  bar ",
		painter.gauges[0].size.x,
		"px  row ",
		pitch,
		"px  dock ",
		dock
	)


func match_art():
	var sheet: Image = app.paper.frames[0].plain.get_image()
	var costume: Image = stage.units[0].material.get_shader_parameter("silhouette").get_image()
	for pose in 6:
		var region := Rect2i(18 * pose + 1, 1, 16, 16)
		var raw: Image = party.figures.get_region(Rect2i(pose * 16, 16, 16, 16))
		check(sheet.get_region(region).get_data() == raw.get_data(), "field frame " + str(pose))
		check(costume.get_region(region).get_data() == raw.get_data(), "battle frame " + str(pose))


func run():
	if DisplayServer.get_name() == "headless":
		printerr("Use a rendered window to check handheld layout.")
		quit(2)
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="):
			shots = true
			out_folder = arg.trim_prefix("--output=")
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_folder))
	check(
		ProjectSettings.get_setting("display/window/handheld/orientation") == DisplayServer.SCREEN_SENSOR_LANDSCAPE,
		"allow both landscape orientations without switching to portrait"
	)
	check_desktop()
	AudioServer.set_bus_mute(0, true)
	load_game()
	field.paint = Meter.new()
	field.paint.setup(field)
	field.virtual_buttons = false
	ui.refresh_touch()
	app.hidden_hud = true
	app.capture_time = 3.
	stage = ui.battlefield
	await process_frame
	key(KEY_ENTER)
	for dim in SIZES:
		await render_at(dim, "title")
	key(KEY_ENTER)
	var intro = ui.title_screen.opening
	for i in 2500:
		if not intro.moving and intro.image >= 0:
			break
		if not intro.moving:
			intro.confirm()
		intro.advance(1. / 60.)
	intro.revealed = intro.body.length()
	for dim in SIZES:
		await render_at(dim, "intro")
	preload("res://tools/support/dialogue_steps.gd").opening(ui, true)
	party.reset()
	field.update_walk()
	ui.campaign.step = -1
	ui.xuzhou()
	ui.change(ui.Mode.FIELD)
	app.place_test(8, 6)
	app.refresh()
	ui.talk()
	ui.reveal()
	for dim in SIZES:
		await render_at(dim, "talk")
		measure_leader(dim)
	ui.end_talk()
	ui.box.present("军师请留步", "关羽", party.face(2))
	ui.box.show()
	for dim in SIZES:
		await render_at(dim)
		var choice: Rect2 = ui.screen.get_global_transform() * ui.box.choice_bounds()
		check(
			(
				not ui.box.get_global_rect().intersects(choice)
				and Rect2(Vector2.ZERO, Vector2(dim)).encloses(choice)
			),
			"choice"
		)
	ui.box.hide()
	app.open_map(app.by_code["02"])
	app.place_test(10, 17)
	app.form_up(Vector2.RIGHT)
	app.refresh()
	for dim in SIZES:
		await render_at(dim, "city")
		measure_leader(dim)
	# ANGLE 与手机使用按地图分开的俯视材质。实际绘制室内、世界、山道和城镇。
	app.tilted = false
	for place in [["0D", 8, 6], ["00", 347, 89], ["65", 22, 28], ["02", 10, 17]]:
		app.open_map(app.by_code[place[0]])
		app.place_test(place[1], place[2])
		app.form_up(Vector2.RIGHT)
		app.refresh()
		await render_at(SIZES[0], "flat_" + place[0])
		var flat := root.get_texture().get_image()
		var inks := {}
		for y in range(80, 640, 12):
			for x in range(80, 640, 12):
				inks[flat.get_pixel(x, y).to_rgba32()] = true
		check(inks.size() > 25, "flat terrain visible " + place[0])
		check(
			(app.party[0].get_global_transform_with_canvas().get_scale() * 16.).is_equal_approx(
				measured[SIZES[0]]
			),
			"flat leader size"
		)
	app.tilted = true
	app.refresh()
	field.open_commands()
	for dim in SIZES:
		await render_at(dim, "menu")
	field.close()
	for id in [201, 240]:
		party.state.members[str(id)] = {
			"hp": party.maximum(id), "bag": party.db.bags[str(id)].duplicate(true)
		}
	party.state.order = [1, 201, 240, 2, 3]
	field.update_walk()
	b = field.fight
	field.begin_combat(0)
	b.start(party, 0, 1)
	field.battle_root()
	stage.present(app, 1)
	stage.light.set_shader_parameter("scenery_seconds", 2.)
	stage.light.set_shader_parameter("cloud_seconds", 2.)
	for u in b.sides[0]:
		u.hp = 344
		u.max_hp = 376
	for dim in SIZES:
		await render_at(dim, "muster")
	match_art()
	for team in b.sides:
		for u in team:
			u.hp = 25600
			u.max_hp = 25600
	for dim in SIZES:
		await render_at(dim, "full")
		measure_battle(dim)
	for team in b.sides:
		for u in team:
			u.hp = 12000
			u.max_hp = 12000
	b.buffs[0].form = 3
	b.buffs[1].form = 3
	stage.present(app, 8)
	choose(3)
	for dim in SIZES:
		field.current.pos = 5
		await render_at(dim, "target")
		var first: ColorRect = stage.units[0]
		var opposite: ColorRect = stage.units[5]
		var left: Vector2 = first.get_global_transform_with_canvas() * first.pivot_offset
		var right: Vector2 = opposite.get_global_transform_with_canvas() * opposite.pivot_offset
		check(right.x - left.x > measured[dim].x + 56. * ui.screen.scale.x, "space for cursor")
		for slot in [0, 4, 5, 8, 9]:
			var card: ColorRect = stage.units[slot]
			var pos: int = field.current.pos
			var tap := InputEventScreenTouch.new()
			tap.position = card.get_global_transform_with_canvas() * (card.pivot_offset - Vector2(0, 24))
			for down in [true, false]:
				tap.pressed = down
				app._input(tap)
			check(field.current.id == "target" and field.current.pos == pos, "ignore direct target " + str(slot))
			ui.touch_key(KEY_LEFT if slot < 5 else KEY_RIGHT, false)
			for step in wrapi(slot % 5 - field.current.pos % 5, 0, 5):
				ui.touch_key(KEY_DOWN, false)
			ui.touch_key(KEY_ENTER, false)
			check(field.current.id == "inspect" and field.current.pos == slot % 5 and field.current.extra.units[0].side == slot / 5, "pad target " + str(slot))
			if field.current.id == "inspect":
				if slot == 5:
					await render_at(dim, "inspect")
				key(KEY_X)
			await render_at(dim)
	app.queue_free()
	await process_frame
	await process_frame
	print("HANDHELD VIEW ", checks, " checks, ", failed, " failures")
	quit(int(failed > 0))
