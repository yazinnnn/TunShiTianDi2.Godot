extends SceneTree
var out_folder := "res://build/system/"
var app
var field
var ui
var party
var failed := 0
var shots := false
var checks := 0


func _initialize():
	call_deferred("run")


func check(ok: bool, label: String):
	checks += 1
	if not ok:
		failed += 1
		printerr("FAILED ", label)


func key(code: Key):
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	app._input(ev)


func finish_text():
	for i in 10:
		if ui.mode != ui.Mode.TALK:
			break
		key(KEY_Z)


func choose(i: int):
	field.current.pos = i
	key(KEY_Z)


func wait_for_load():
	var start := Time.get_ticks_msec()
	while field.current.get("extra", {}).has("loading_slot"):
		if Time.get_ticks_msec() - start > 30000:
			check(false, "timeout waiting for selected map")
			return
		await process_frame


func snap(id: String):
	if not shots:
		return
	for i in 4:
		await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(out_folder.path_join(id + ".png")) == OK, id)


func load_game():
	app = load("res://game/main.tscn").instantiate()
	app.get_node("Music").settings_path = ""
	root.add_child(app)
	app.set_process(false)
	ui = app.front
	field = ui.field
	party = field.army
	field.records.folder = "user://system_test_" + str(OS.get_process_id())
	field.refresh_slots()
	party.rng.seed = 20261222


func run():
	shots = "--shots" in OS.get_cmdline_user_args()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="):
			out_folder = arg.trim_prefix("--output=")
	if shots:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_folder))
	AudioServer.set_bus_mute(0, true)
	load_game()
	key(KEY_ENTER)
	key(KEY_ENTER)
	preload("res://tools/support/dialogue_steps.gd").opening(ui, true)
	check(party.state.order == [1] and app.walk_count == 1, "campaign starts solo")
	# 以下为三人队伍及自由挑战的回归用例。
	party.reset()
	field.update_walk()
	ui.xuzhou()
	# 新开局直接穿戴后写盘，确保装备不会在读档时再分配。
	party.equip_stock(1, 8)
	check(field.records.write(14) and field.records.restore(14), "equipped save")
	check(party.worn(1, 0) == 8 and party.bag(1) == [[98, 2, false]], "equipped weapon survives")
	check(party.state.armory.has([36, 3, false]), "shared armor")
	for i in 5:
		party.bag(2).append([84, 9, false])
	party.equip_set(2, true)
	check(party.worn(2, 1) == 36 and party.bag(2).size() == 6, "full bag equip")
	party.equip_set(2, false)
	check(party.state.armory.has([36, 3, false]), "return to stock")
	check(party.collect("test", 37).contains(party.item(37).name), "loot")
	party.equip_set(3, true)
	check(party.worn(3, 1) == 37, "teammate wears loot")
	check(field.records.write(14) and field.records.restore(14), "armory save")
	check(party.worn(3, 1) == 37 and party.state.armory.has([36, 3, false]), "stock preserved")
	field.records.erase(14)
	party.reset()
	field.update_walk()
	ui.xuzhou()
	var initial: Vector2 = app.pos
	check(
		(
			party.state.gold == 200
			and party.state.order == [1, 2, 3]
			and party.maximum(1) == 250
			and party.maximum(2) == 185
			and party.maximum(3) == 180
		),
		"initial"
	)
	key(KEY_X)
	check(field.current.rows == field.COMMANDS, "commands")
	await snap("menu")
	choose(0)
	choose(0)
	await snap("officer")
	key(KEY_X)
	key(KEY_X)
	choose(1)
	choose(1)
	choose(0)
	check(party.state.advisor == 1 and party.available() == 8, "advisor")
	choose(0)
	check(field.current.id == "order" and field.current.extra.waiting == [1, 2, 3], "start two-column order")
	party.state.form = 1
	choose(2)
	choose(1)
	check(field.current.extra.placed == [3, 2] and party.state.order == [1, 2, 3], "picks stay provisional")
	key(KEY_X)
	key(KEY_X)
	check(field.current.extra.waiting == [1, 2, 3] and field.current.pos == 0, "undo to original indices")
	key(KEY_X)
	check(ui.mode == ui.Mode.FIELD and party.state.form == 1, "cancel without changing formation")
	key(KEY_X)
	choose(1)
	choose(0)
	choose(1)
	await snap("order-pick")
	choose(0)
	choose(0)
	check(
		(
			party.state.order == [2, 1, 3]
			and (
				app.party[0].texture
				== (party.sheet(2).outlined if app.paper.outlined else party.sheet(2).plain)
			)
		),
		"march leader"
	)
	check(
		party.state.form == 1 and party.state.advisor == 1 and field.current.extra.waiting.is_empty(),
		"reorder preserves formation and adviser"
	)
	await snap("order-ready")
	key(KEY_X)
	check(ui.mode == ui.Mode.FIELD and app.spots.count(app.pos) == 3, "acknowledge back to map")
	key(KEY_X)
	await snap("party")
	choose(2)
	for m in 3:
		choose(m)
		choose(0)
		if m == 0:
			choose(1)
			check(
				party.stats(party.state.order[m]).ap == 0 and party.stats(party.state.order[m]).ac == 0,
				"remove equipment"
			)
			for j in 4:
				choose(j + 2)
				if not j:
					await snap("wear")
				choose(0)
		var id = party.state.order[m]
		check(party.stats(id).ap == 10 and party.stats(id).ac == 15, "equipment")
		if m == 1:
			await snap("equipment")
		key(KEY_X)
	key(KEY_X)
	choose(3)
	choose(0)
	await snap("items")
	check(field.current.rows.find("赤心丹") == 4, "wear before supplies")
	choose(field.current.rows.find("赤心丹"))
	choose(field.current.rows.find("转交"))
	choose(field.current.extra.ids.find(1))
	check(
		field.current.id == "item_count" and field.current.rows == [1, 2, 3] and field.current.pos == 2,
		"default full transfer"
	)
	choose(0)
	check(party.bag(1)[1][0] == 84 and party.bag(2)[0][1] == 2, "transfer")
	key(KEY_X)
	choose(1)
	party.member(2).hp = 1
	choose(field.current.rows.find("赤心丹"))
	choose(0)
	choose(0)
	check(party.member(2).hp == 101 and party.bag(1).size() == 1, "medicine")
	key(KEY_X)
	key(KEY_X)
	choose(4)
	check(field.current.rows.size() == 2, "tactics and formations")
	choose(1)
	check(field.current.rows.size() == 1, "learned")
	key(KEY_X)
	key(KEY_X)
	choose(7)
	await snap("settings")
	choose(1)
	check(
		(
			field.current.rows == [10, 19, 7, 8, 9, 11, 17, 18, 21]
			and app.tilted
			and app.hdr_enabled
			and not field.crt.visible
		),
		"low view, HDR on, CRT off, touch style, A/B swap and layout"
	)
	await snap("pixel-font")
	check(field.pixel and field.option(10) == ["开启像素字体", "是"], "pixel font by default")
	ui.box.layout()
	var run = field.chinese.pixel_run(
		ui.words.text.split("\n"),
		ui.box.Metrics.CONTENT_WIDTH,
		ui.box.get_global_transform().get_scale().x,
		32,
		root.size.x <= root.size.y * 1.6
	)
	check(
		(
			ui.words.get_theme_font("font") == run.font
			and ui.words.get_theme_font_size("font_size") == run.points
		),
		"pixel dialogue"
	)
	choose(0)
	await snap("system-font")
	ui.box.layout()
	check(
		(
			not field.pixel
			and field.option(10) == ["开启像素字体", "否"]
			and ui.words.get_theme_font("font") == ui.screen.theme.default_font
		),
		"switch to system dialogue"
	)
	choose(0)
	check(field.pixel, "restore pixel dialogue")
	key(KEY_X)
	choose(2)
	choose(0)
	check(not field.encounters, "toggle encounter")
	choose(0)
	key(KEY_X)
	choose(3)
	choose(4)
	key(KEY_U)
	check(field.mapping[4] == KEY_U and field.listening < 0, "capture input")
	field.current.pos = 6
	key(KEY_U)
	check(field.mapping[4] == KEY_Z, "reset input")
	key(KEY_X)
	choose(0)
	var old: int = app.bgm.music_level
	field.current.pos = field.current.rows.find(field.Options.Option.MUSIC_VOLUME)
	key(KEY_LEFT)
	check(app.bgm.music_level == old - 5, "music")
	key(KEY_RIGHT)
	key(KEY_X)
	key(KEY_X)
	choose(5)
	var records = field.records
	for n in range(1, 16):
		party.state.gold = 200 + n
		choose(n - 1)
		check(records.read(n).get("state", {}).get("gold") == 200 + n, "slot " + str(n))
	for n in range(1, 16):
		check(
			(
				records.restore(n)
				and app.pos == initial
				and app.history.size() == 2
				and party.state.gold == 200 + n
			),
			"restore " + str(n)
		)
	check(not records.write(16) and not records.write(0), "bounds")
	await snap("records")
	key(KEY_PAGEDOWN)
	check(field.current.pos == 2, "wrap page")
	key(KEY_PAGEUP)
	check(field.current.pos == 14, "last page")
	choose(14)
	check(field.current.id == "confirm", "overwrite dialog")
	key(KEY_X)
	party.state.gold = 780
	choose(14)
	choose(1)
	check(records.read(15).state.gold == 780 and records.read(14).state.gold == 214, "overwrite")
	key(KEY_X)
	key(KEY_X)
	var file := FileAccess.open(records.path(15), FileAccess.WRITE)
	file.store_string("incomplete")
	file.close()
	check(records.restore(15) and party.state.gold == 215, "recover prior")
	app.queue_free()
	await process_frame
	await process_frame
	load_game()
	key(KEY_ENTER)
	await snap("home_saved")
	key(KEY_DOWN)
	key(KEY_ENTER)
	check(field.current.id == "slots", "home load")
	choose(14)
	choose(1)
	await wait_for_load()
	check(
		(
			app.pos == initial
			and party.state.gold == 215
			and party.state.order == [2, 1, 3]
			and party.member(2).hp == 101
		),
		"load from title"
	)
	check(ui.campaign.text_for("002") == "关羽向四处张望", "restored leader investigates")
	for n in range(1, 16):
		check(field.records.erase(n), "remove test " + str(n))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(field.records.folder))
	print("PASS 15 slots, reload, backup, equipment, advisor, transfer")
	app.open_map(app.by_code["08"])
	app.place_test(8, 7)
	app.form_up(Vector2.UP)
	key(KEY_Z)
	key(KEY_Z)
	key(KEY_Z)
	check(
		field.current.title == "武器店" and field.current.id == "offers" and field.pages[0].pos == 0,
		"shop starts in buy"
	)
	await snap("shop")
	var bought: int = field.current.extra.goods[0]
	choose(0)
	check(field.current.id == "members" and field.current.extra.ids == party.state.order, "choose officer")
	choose(field.current.extra.ids.find(1))
	await snap("purchase")
	check(field.current.id == "confirm" and party.state.gold == 215, "buy feedback")
	check(field.current.rows == ["是", "否"] and field.current.pos == 0, "default equip")
	key(KEY_Z)
	check(
		(
			field.current.id == "offers"
			and party.state.gold == 115
			and party.worn(1, 0) == bought
			and party.bag(1).has([bought, 1, false])
		),
		"buy and keep old sword"
	)
	key(KEY_RIGHT)
	choose(field.current.rows.find("刘备"))
	choose(field.current.extra.items.find_custom(func(e): return e.k == bought and e.worn < 0))
	await snap("sell")
	choose(1)
	check(
		party.state.gold == 190 and party.state.armory.is_empty() and party.bag_index(1, bought) < 0, "sell"
	)
	check(field.current.id == "bag" and party.worn(1, 0) == bought, "selling spare leaves worn item")
	key(KEY_X)
	check(field.current.id == "packs", "back to merchant directory")
	key(KEY_X)
	check(ui.mode == ui.Mode.FIELD, "leave shop")
	field.service({"lines": [0x40]})
	field.advance(3.)
	choose(0)
	# 客栈先卷屏扣款，在黑场尾声恢复兵力，晨间对白收起后才恢复行军。
	field.advance(1.4)
	check(party.state.gold == 175, "inn payment")
	check(field.curtain.visible and field.curtain.color.a == 1., "inn blackout")
	await snap("inn_black")
	key(KEY_Z)
	key(KEY_X)
	check(ui.mode == ui.Mode.COMMAND and party.state.gold == 175, "inn ignores input during blackout")
	field.advance(5.)
	check(party.member(2).hp == 185, "inn recovery")
	check(not field.curtain.visible and field.visible and field.inn.ready, "inn return")
	await snap("inn_done")
	key(KEY_X)
	check(field.inn.ready and field.inn.line == field.inn.MORNING, "B keeps the morning dialogue")
	key(KEY_Z)
	field.advance(.5)
	check(ui.mode == ui.Mode.FIELD, "inn close")
	app.open_map(app.by_code["P41-20"])
	app.people.town = 2
	app.place_test(27, 5)
	app.form_up(Vector2.UP)
	key(KEY_Z)
	ui.advance(3.)
	choose(0)
	ui.advance(3.5)
	check(
		party.state.level == 1 and not field.curtain.visible and ui.words.text == "您的钱不够支付训练费用。\n下次有机会再来吧。",
		"insufficient"
	)
	key(KEY_Z)
	party.state.gold = 750
	key(KEY_Z)
	ui.advance(3.)
	choose(0)
	ui.advance(1.5)
	check(
		ui.words.text == "遵命。请进吧！" and party.state.gold == 250 and party.state.level == 1,
		"training accepted once"
	)
	key(KEY_Z)
	ui.advance(5.75)
	await snap("training_yard")
	ui.advance(3.)
	check(ui.black.visible and ui.words.text == "呀——\n嘿呀——\n嗬啊——", "training call")
	await snap("training_call")
	for i in 64:
		if field.training.line == 0:
			break
		key(KEY_Z)
		ui.advance(2.)
	check(
		(
			party.state.level == 5
			and party.state.xp == 180
			and party.state.gold == 250
			and party.maximum(1) == 490
			and party.member(1).hp == 250
		),
		"training"
	)
	ui.advance(8.)
	check(
		not ui.black.visible and not field.curtain.visible and field.visible and ui.words.text == "辛苦了！",
		"training return"
	)
	key(KEY_Z)
	var rates := ConfigFile.new()
	rates.set_value("ui", "xp_mult", 4)
	rates.set_value("ui", "gold_mult", 8)
	field.load_multipliers(rates)
	check(field.xp_mult == 4 and field.gold_mult == 8, "independent multipliers")
	field.load_multipliers(ConfigFile.new())
	key(KEY_X)
	choose(7)
	choose(2)
	check(field.current.rows == [12, 13, 14, 15, field.Options.Option.FAST_MARCH, field.Options.Option.ENEMY_AI], "assist rows")
	check(field.option(field.Options.Option.FAST_MARCH) == ["行军加速", "关闭"], "manual march defaults to normal")
	check(field.option(14) == ["经验倍率", "×1"] and field.option(15) == ["金钱倍率", "×1"], "mult default")
	for rate in [4, 8, 0, 1]:
		choose(2)
		check(field.xp_mult == rate and field.gold_mult == 1, "xp only " + str(rate))
	field.current.pos = 3
	key(KEY_LEFT)
	check(field.option(15) == ["金钱倍率", "×0"] and field.xp_mult == 1, "gold only")
	choose(2)
	await snap("rates")
	choose(3)
	for i in 3:
		choose(2)
	key(KEY_X)
	key(KEY_X)
	key(KEY_X)
	check(ui.mode == ui.Mode.FIELD, "settings closed")
	print("PASS shops, training, inn")
	app.open_map(0)
	app.noclip = false
	field.begin_combat(0)
	check(
		(
			field.fight.sides[1].size() == 5
			and field.fight.sides[1][0].id == 25
			and field.fight.sides[1][0].hp == 270
		),
		"fixed enemy"
	)
	await snap("battle")
	check(ui.battlefield.visible and ui.battlefield.kind == 1 and field.fight.terrain == 4, "scene")
	for terrain in 8:
		ui.battlefield.present(app, terrain)
		check(
			ui.battlefield.BACKGROUNDS[terrain].get_size() == Vector2(1024, 270), "panorama " + str(terrain)
		)
		await snap("battle_" + ui.battlefield.NAMES[terrain])
	ui.battlefield.present(app, ui.battlefield.scene_for(app.maps[app.index], field.fight))
	choose(4)
	await snap("battle_items")
	key(KEY_X)
	check(field.current.id == "battle" and field.current.pos == 4, "return to item command")
	key(KEY_DOWN)
	check(field.current.pos == 0, "wrap to attack")
	key(KEY_DOWN)
	check(field.current.pos == 2, "2-column down")
	key(KEY_RIGHT)
	check(field.current.pos == 3, "2-column right")
	key(KEY_Z)
	await snap("inspect")
	key(KEY_X)
	key(KEY_DOWN)
	key(KEY_DOWN)
	key(KEY_LEFT)
	check(field.current.pos == 0, "2-column wrap")
	var press := InputEventJoypadButton.new()
	press.pressed = true
	press.button_index = JOY_BUTTON_DPAD_DOWN
	app._input(press)
	check(field.current.pos == 2, "gamepad navigation")
	key(KEY_UP)
	choose(0)
	await snap("target")
	choose(0)
	var orders: Dictionary = field.fight.plans.duplicate()
	choose(1)
	key(KEY_DOWN)
	key(KEY_Z)
	check(field.current.id == "inspect" and field.current.pos == 1, "inspect from second officer")
	key(KEY_X)
	key(KEY_X)
	check(field.current.id == "action" and field.fight.plans == orders, "inspection preserves earlier order")
	choose(2)
	await snap("tactics")
	choose(1 if field.fight.near_water else 0)
	choose(0)
	choose(4)
	check(field.current.id == "play", "manual orders")
	field.advance(.34)
	field.advance(.26)
	await snap("action")
	# 按实际报招、出列和伤亡页所需时长走完一条行动，仍限定 16 条以内回到菜单。
	for i in 16:
		field.advance(maxf(1., field.timer))
		if field.current.id != "play":
			break
	check(field.current.id == "battle" and party.state.spent > 0, "manual results")
	choose(1)
	for i in 1600:
		field.advance(1.)
		if field.current.id == "result":
			break
	print("Battle ", field.fight.result)
	check(
		field.current.id == "result" and field.fight.ended == "win" and party.state.xp > 180, "auto victory"
	)
	field.advance(4.)  # 让正常速度的战果逐字显示完。
	await snap("win")
	var xp_before: int = party.state.xp
	field.fight.finish()
	check(party.state.xp == xp_before, "no duplicate rewards")
	preload("res://tools/support/result_pages.gd").read_all(field, key, check)
	check(ui.mode == ui.Mode.FIELD and not ui.battlefield.visible, "return")
	for id in party.state.order:
		party.member(id).hp = 1
	field.begin_combat(0)
	choose(1)
	for i in 400:
		field.advance(1.)
		if field.current.id == "result":
			break
	check(field.fight.ended == "lose", "defeat")
	field.advance(4.)
	key(KEY_Z)
	check(app.maps[app.index].code == "0D" and party.active().size() == 3, "recover")
	check(not party.state.advisor, "fallen adviser loses the assignment after recovery")
	field.open_commands()
	choose(1)
	choose(1)
	choose(party.state.order.find(1))
	check(party.state.advisor == 1, "appoint after rescue")
	field.close()
	app.open_map(0)
	var cell: Vector2i
	for i in 100:
		var pt := Vector2i(280 + i % 10, 115 + i / 10)
		if app.grid.get_pixelv(pt).g8 == 1:
			cell = pt
			break
	check(cell != Vector2i.ZERO, "walkable encounter ground")
	app.pos = Vector2(cell) * 16 + Vector2(8, 8)
	app.form_up()
	app.fly = false
	app.noclip = false
	party.state.smoke = 1
	check(field.step_effects() and ui.mode == ui.Mode.TALK, "smoke expiration line")
	finish_text()
	check(not field.combat and party.state.smoke == 0, "smoke")
	for i in 256:
		field.step_effects()
		field.field_step()
		if ui.mode == ui.Mode.ENCOUNTER:
			ui.advance(1.2)
		if field.combat:
			break
	check(field.combat and field.fight.fixed < 0, "encounter")
	if field.combat:
		# 进战后仍有敌军登场公告、先攻及奇袭。菜单可用后才送出撤退指令。
		for frame in 1200:
			if field.current.id == "battle":
				break
			if field.current.id == "battle_text":
				key(KEY_Z)
			else:
				field.advance(1. / 60.)
		check(field.current.id == "battle", "encounter is ready for orders")
		for i in 30:
			choose(5)
			while field.current.id == "play":
				field.advance(1.)
			if field.current.id in ["retreat", "result"]:
				break
		check(field.fight.ended == "escape", "retreat")
		check(field.current.id == "retreat", "field retreat animation")
		key(KEY_Z)
		field.advance(62. / 60.)
		var alive: Array = field.fight.live(0)
		check(not ui.siege.turned(alive[0].slot), "input cannot skip the turn")
		for i in alive.size():
			field.advance((1. if i == 0 else 6.) / 60.)
			for j in alive.size():
				check(ui.siege.turned(alive[j].slot) == (j <= i), "field turn order")
		field.advance(9. / 60.)
		check(not field.combat and ui.mode == ui.Mode.FIELD, "normal retreat returns to map")
	# 从四条实际对话打开原卡 00..03 编组，取消时不运行后面的剧本。
	var actual := 0
	for i in app.people.cast.size():
		var rec: Dictionary = app.people.cast[i]
		if int(rec.id) not in [0x19, 0x17, 0x13, 0xf1]:
			continue
		actual += 1
		ui.visit(i, false)
		for dialog in 30:
			if ui.mode != ui.Mode.TALK:
				break
			key(KEY_Z)
		check(ui.mode == ui.Mode.COMMAND and field.current.title == rec.name + "军", "captain " + rec.name)
		choose(0)
		check(ui.mode == ui.Mode.ENCOUNTER, "encounter " + rec.name)
		ui.advance(1.2)
		check(field.fight.sides[1][0].id == int(rec.id), "group " + rec.name)
		check(ui.battlefield.kind == {25: 1, 23: 1, 19: 7, 241: 4}[int(rec.id)], "terrain " + rec.name)
		await snap("route_" + rec.name)
		field.fight.ended = "escape"
		field.settle()
		field.advance(2.)
	check(actual == 4 and party.state.chapter == 1, "no script flags")
	field.service({"lines": [0x8c]})
	choose(0)
	choose(0)
	choose(0)
	check(party.state.store.size() == 1, "deposit")
	key(KEY_X)
	choose(1)
	choose(0)
	choose(0)
	check(party.state.store.is_empty(), "retrieve")
	key(KEY_X)
	app.open_map(app.by_code["03"])
	app.place_test(23, 3)
	app.form_up(Vector2.UP)
	key(KEY_Z)
	finish_text()
	check(party.state.found.has("55,272") and party.state.armory.has([37, 1, false]), "chest")
	key(KEY_Z)
	finish_text()
	check(ui.words.text.contains("什么也没有发现") and party.state.armory.has([37, 1, false]), "no duplicate chest")
	app.open_map(app.by_code["37"])
	app.place_test(20, 21)
	app.form_up(Vector2.UP)
	key(KEY_Z)
	finish_text()
	check(party.state.found.has("36,96"), "hidden")
	app.open_map(0)
	field.begin_combat(0)
	# 纪灵可能先发动突袭。等开场对白和敌军行动结束，拿到指令权再选全体计策。
	for tick in 180:
		if field.current.id == "play":
			field.advance(.25)
		elif field.current.id == "battle_text":
			key(KEY_Z)
		else:
			break
	check(field.current.id == "battle", "command available before group spell")
	choose(2)
	choose(1 if field.fight.near_water else 0)
	check(field.current.rows.back() == "全体", "group option")
	key(KEY_RIGHT)
	check(field.current.pos == 5, "sideways group selection")
	await snap("group_target")
	key(KEY_Z)
	choose(4)
	choose(4)
	for i in 26:
		if field.current.id != "play":
			break
		field.advance(1.)
	check(party.state.spent > 0, "group cost")
	# 结束当前战斗后实测倍率：结算经验与金钱恰为原卡值的 8/4/0/1 倍。
	field.fight.ended = "win"
	field.settle()
	check(field.current.id == "result", "mult warmup result")
	field.advance(4.)
	preload("res://tools/support/result_pages.gd").read_all(field, key, check)
	for mult in [[8, 0], [0, 4], [4, 8], [1, 1]]:
		field.xp_mult = mult[0]
		field.gold_mult = mult[1]
		field.begin_combat(0)
		check(
			field.fight.xp_mult == mult[0] and field.fight.gold_mult == mult[1],
			"battle inherits mult " + str(mult)
		)
		var base: Array = field.fight.rewards()
		var bx: int = party.state.xp
		var bg: int = party.state.gold
		field.fight.ended = "win"
		field.settle()
		check(field.current.id == "result", "mult result " + str(mult))
		field.advance(4.)
		preload("res://tools/support/result_pages.gd").read_all(field, key, check)
		check(party.state.xp == bx + base[0] * mult[0], "xp ×%d" % mult[0])
		check(party.state.gold == bg + base[1] * mult[1], "gold ×%d" % mult[1])
	for id in party.state.order:
		party.member(id).hp = party.maximum(id)
	print("PASS four officer routes, store, chest, hidden items, multi-target")
	print("SYSTEM checks=", checks, " failures=", failed)
	app.queue_free()
	await process_frame
	await process_frame
	quit(int(failed > 0))
