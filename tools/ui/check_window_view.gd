extends SceneTree
## 调整实际窗口大小，含暂停行军时的对话、菜单和两种镜头倍率。--output=目录 保存截图。
var app
var checks := 0
var failures := 0
var output := ""
var landmarks := {}
const HD := Vector2i(1280, 720)
const FULL := Vector2i(1920, 1080)
const WIDE := Vector2i(1680, 720)
const NARROW := Vector2i(960, 720)
const ODD := Vector2i(1031, 577)


func _initialize():
	call_deferred("run")


func check(ok: bool, what: String):
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", root.size, " ", what)


func check_window_frame():
	check(not root.borderless and not root.unresizable, "resizable desktop window")
	if OS.has_feature("windows"):
		var frame := root.get_size_with_decorations() - root.size
		check(frame.x > 0 and frame.y > 0, "native Windows frame")


func change_size(target: Vector2i, tag := "", relative := 1.):
	var saved: Array = app.spots.duplicate()
	if app.front.field.is_fullscreen():
		root.mode = Window.MODE_WINDOWED
	root.size = target
	for i in 4:
		await RenderingServer.frame_post_draw
	var size := Vector2(target)
	check(root.size == target and root.get_texture().get_size() == size, "native view")
	check_window_frame()
	check(app.spots == saved, "party changed on resize")
	var stage = app.paper
	var leader: Sprite2D = stage.actors[0] if app.tilted else app.party[0]
	var width: float = stage.zoom if app.tilted else 16. * app.zoom
	var expected := 64. * size.y / 1080. * relative
	check(leader.visible and leader.position.distance_to(size * .5) < .75, "leader center")
	check(leader.scale.is_equal_approx(Vector2.ONE * expected / 16.), "square pixels")
	check(is_equal_approx(width, expected), "grid scale")
	if app.tilted:
		check(stage.backdrop.size == size and stage.finish.size == size, "map fills viewport")
		# 每组以 1080p 实际投影为参照，包含大殿高台与台阶之间的高度差。
		for d: Vector2 in [Vector2(-6, -3), Vector2(7, 2)]:
			var projected: Vector2 = (stage.project(stage.eye + d) - size * .5) / size.y
			if target == FULL:
				landmarks[d] = projected
			check(projected.is_equal_approx(landmarks[d]), "perspective " + str(d))
	else:
		check(app.get_node("Landscape").size == size, "flat fills viewport")
	var ui = app.front
	if ui.box.visible:
		var rect: Rect2 = ui.box.get_global_rect()
		check(
			(
				rect.position.y > size.y * .7
				and rect.end.y <= size.y
				and absf(rect.get_center().x - size.x * .5) < 1.1
			),
			"lower dialogue"
		)
	print(tag, " ", target, " tile=", width, " across=", size.x / width)
	if not output.is_empty() and not tag.is_empty():
		var path := output.path_join("%s-%dx%d.png" % [tag, target.x, target.y])
		check(root.get_texture().get_image().save_png(path) == OK, path)


func run():
	for opt in OS.get_cmdline_user_args():
		if opt.begins_with("--output="):
			output = opt.trim_prefix("--output=")
	if not output.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	# 等系统完成窗口初始定位后再调整客户区大小。
	await RenderingServer.frame_post_draw
	check_window_frame()
	app = load("res://game/main.tscn").instantiate()
	app.get_node("Music").settings_path = ""
	root.add_child(app)
	app.set_process(false)
	app.hidden_hud = true
	app.capture_time = 3.
	var ui = app.front
	ui.xuzhou()
	ui.change(ui.Mode.FIELD)
	ui.field.encounters = false
	app.gate_delay = 0.
	app.place_test(8, 6)
	ui.talk()
	ui.reveal()
	check(ui.mode == ui.Mode.TALK and ui.portrait.visible, "palace talk")
	for res in [FULL, HD, NARROW, WIDE]:
		await change_size(res, "palace")
	ui.end_talk()
	app.open_map(app.by_code["02"])
	app.place_test(10, 17)
	app.fly = false
	app.form_up(Vector2.DOWN)
	app.refresh()
	for res in [FULL, HD, WIDE, NARROW, ODD, Vector2i(1600, 900), Vector2i(960, 540), HD]:
		await change_size(res, "city")
	ui.field.open_commands()
	check(ui.mode == ui.Mode.COMMAND, "field menu")
	await change_size(FULL, "menu")
	check(ui.field.option(11)[1] == ("开启" if root.mode in [3, 4] else "关闭"), "detect fullscreen")
	await change_size(ODD, "menu")
	ui.field.go("settings", "画面设置", [11], Callable())
	ui.field.adjust(0, 1)
	for i in 4:
		await RenderingServer.frame_post_draw
	check(ui.field.is_fullscreen() and ui.field.option(11)[1] == "开启", "enter fullscreen")
	ui.field.adjust(0, 1)
	for i in 4:
		await RenderingServer.frame_post_draw
	check(root.mode == Window.MODE_WINDOWED and root.size == ODD, "restore custom window size")
	check_window_frame()
	ui.field.close()
	for tilt in [true, false]:
		app.tilted = tilt
		if tilt:
			app.paper.distance *= 1.078
		else:
			app.paper.flat_zoom = 3.
		app.refresh()
		var ratio := 1. / 1.078 if tilt else 3. / 4.
		for res in [FULL, ODD, HD]:
			await change_size(res, "", ratio)
		var home := InputEventKey.new()
		home.pressed = true
		home.keycode = KEY_HOME
		app._input(home)
		app.refresh()
		await change_size(FULL)
		await change_size(HD)
	print("WINDOW ", checks, " checks, ", failures, " failures")
	app.queue_free()
	await process_frame
	await process_frame
	quit(int(failures > 0))
