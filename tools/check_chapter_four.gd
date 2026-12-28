extends SceneTree
## 第四章「当阳与赤壁」规则层回归：荆州病榻、新野归队、江夏让印、柴桑三难、
## 渡海过场、水寨三战、赤壁四连追战、华容放行、军法收束与复归表。
const ChapterOne = preload("res://game/story/chapter_one.gd")
const Two = preload("res://game/story/chapter_two.gd")
const Three = preload("res://game/story/chapter_three.gd")
const Four = preload("res://game/story/chapter_four.gd")
const Step = Four.Step
const DIRS = [Vector2i.DOWN, Vector2i.UP, Vector2i.RIGHT, Vector2i.LEFT]
var app
var ui
var c
var f
var army
var failures := 0
var checks := 0


func _initialize():
	call_deferred("run")


func check(value: bool, label: String):
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL ", label, " ", c.code, " ", cell(), " stage=", c.step, " mode=", ui.mode)


func cell() -> Vector2i:
	return Vector2i(app.pos / 16)


func key(code: Key):
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	app._input(ev)


func warp(map_code: String, x: int, y: int):
	app.open_map(app.by_code[map_code])
	app.pos = Vector2(x, y) * 16 + Vector2(8, 8)
	app.form_up(Vector2.UP)
	c.arrived("", false)


func walk(d: Vector2i):
	app.gate_delay = 0.
	app.walk(Vector2(d), app.step_seconds(), 1)


func route(to: Vector2i, beside := false) -> Array:
	var start := cell()
	var queue := [start]
	var prev := {start: start}
	var head := 0
	var origin := Vector2i(app.people.origin)
	while head < queue.size():
		var p: Vector2i = queue[head]
		head += 1
		if (p == to and not beside) or (beside and p.distance_squared_to(to) == 1):
			var out := []
			while p != start:
				out.push_front(p - prev[p])
				p = prev[p]
			return out
		for d: Vector2i in DIRS:
			var q := p + d
			if prev.has(q):
				continue
			if q != to or beside:
				var point := Vector2(q) * 16 + Vector2(8, 8)
				if not app.valid(point) or app.people.occupied(point):
					continue
				if app.grid.get_pixelv(q).g8 >= 8 or app.doors.has(q + origin):
					continue
			prev[q] = p
			queue.append(q)
	check(false, "no route " + str(to))
	return []


func go(x: int, y: int, beside := false):
	if failures:
		return
	var dest := Vector2i(x, y)
	var code: String = c.code
	for d in route(dest, beside):
		if ui.busy():
			break
		var before := cell()
		walk(d)
		if code != c.code or ui.busy():
			break
		if before == cell():
			check(false, "blocked " + str(d) + " toward " + str(dest))
			break
	if beside and not ui.busy():
		check(cell().distance_squared_to(dest) == 1, "stand beside " + str(dest))
		app.facing[0] = Vector2(dest - cell())


func talk(x: int, y: int):
	if failures:
		return
	var target := Vector2i(x, y)
	var placed := false
	for d in DIRS:
		var q: Vector2i = target + Vector2i(d)
		var point := Vector2(q) * 16 + Vector2(8, 8)
		if app.valid(point) and not app.people.occupied(point):
			app.pos = point
			app.form_up(-Vector2(d), true)
			app.facing[0] = -Vector2(d)
			placed = true
			break
	check(placed, "stand beside npc " + str(target))
	if failures:
		return
	key(KEY_Z)
	check(ui.mode in [ui.Mode.TALK, ui.Mode.COMMAND], "talk " + c.code + " " + str(Vector2i(x, y)))
	if ui.mode == ui.Mode.TALK:
		pages()


func approach():
	for tick in 900:
		if ui.mode != ui.Mode.APPROACH:
			return
		ui.advance(1. / 60.)
	check(false, "actor approached")


func topup():
	f.s.level = 99
	for id in f.s.order:
		f.army.member(id).hp = f.army.maximum(id)


func pages():
	approach()
	for i in 200:
		if ui.mode == ui.Mode.APPROACH:
			approach()
		if ui.mode != ui.Mode.TALK:
			return
		if ui.pages[ui.page].begins_with("张昭："):
			check(
				(
					not ui.portrait.visible
					and not ui.box.portrait_frame.visible
					and ui.words.text == ui.pages[ui.page]
				),
				"Zhang Zhao keeps his name inline"
			)
		key(KEY_Z)
		ui.advance(1. / 60.)
	if ui.mode == ui.Mode.TALK:
		print(
			"DBG stall id=",
			f.current.get("id", "?"),
			" page=",
			f.current.get("page", -1),
			" pages=",
			f.pages.size(),
			" steps=",
			f.s.flags.get("chapter_four", -1)
		)
	check(false, "dialogue loop")


func yes():
	if failures:
		return
	pages()
	check(f.current.get("id", "") == "confirm", "yes/no")
	key(KEY_Z)
	pages()


func no():
	if failures:
		return
	pages()
	check(f.current.get("id", "") == "confirm", "yes/no")
	key(KEY_DOWN)
	key(KEY_Z)
	pages()


## 赤壁连战 28→29→30→31。新野与荆州两役独立。
func battle(group: int):
	if failures:
		return
	army.rng.seed = 0xFC200 + group
	pages()
	check(ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == group, "encounter " + str(group))
	if failures:
		return
	key(KEY_Z)
	for i in 400:
		if f.combat and not ui.wipe.visible and f.current.get("id", "") in ["battle", "battle_text"]:
			break
		ui.advance(1. / 60.)
	check(f.combat and f.fight.fixed == group, "battle " + str(group))
	check(ui.battlefield.deck.visible == (group == 0x1c), "exclusive Chibi deck " + str(group))
	if failures:
		return
	var expected: Array = (
		Four.Changban.Party.FOES[group]
		if group < 0
		else army.db.battles[group].filter(func(id): return id != 0)
	)
	if group < 0:
		check(
			f.fight.forced_critical(11, 0) and not f.fight.forced_critical(11, 1),
			"rescue critical scoped to the allied Zhao Yun"
		)
		check(f.s.order == ([11, 3] if group == -4 else [11]), "Changban battle team")
		var saved: Array = f.s.flags.changban.get("remnants", {}).get(str(group), [])
		if saved:
			check(f.fight.sides[1].map(func(u): return [u.max_hp, u.hp]) == saved, "pursuers keep casualties")
	check(f.fight.sides[1].map(func(u): return u.id) == expected, "enemy formation " + str(group))
	print("BATTLE ", group, " at ", c.code, cell(), " allies ", f.s.order, " enemy ", expected)
	if group in [29, 30, 31]:
		for u in f.fight.sides[1]:
			check(u.sp == 0, "ROM pursuit has zero enemy TP")
	if group == 28:
		for i in 500:
			if f.current.id == "battle":
				break
			if f.current.id == "battle_text":
				key(KEY_Z)
			f.advance(1. / 60.)
		check(f.current.id == "battle" and f.chosen.id == 8, "Kongming leads at Chibi")
		if failures:
			return
		f.combat_command(4)
		check(f.current.id == "consume", "open item menu")
		if failures:
			return
		f.current.pos = f.current.rows.find(army.item(0x71).name)
		check(
			f.current.pos == army.bag_index(8, 0x71) and f.current.extra.items[f.current.pos][0] == 0x71,
			"Chibi carried book visible"
		)
		if failures:
			return
		key(KEY_Z)
		for i in 4:
			if f.current.id != "action":
				break
			f.combat_command(6)
		for i in 200:
			if not f.combat:
				break
			if f.fight.story_page:
				key(KEY_Z)
			f.advance(3.)
		check(
			not f.combat and f.fight.ended == "pursuit" and f.fight.field_fire, "Chibi fire leads to pursuit"
		)
		pages()
		return
	f.current.pos = 1
	key(KEY_Z)
	for tick in 900:
		if f.current.id != "battle_text":
			break
		key(KEY_Z)
		f.advance(1. / 60.)
	f.current.pos = 1
	key(KEY_Z)
	if group not in [29, 30, 31]:
		for u in f.fight.live(1):
			u.hp = 1
	var retreat := []
	for i in 8000:
		if not f.combat or f.current.id == "result":
			break
		# 友军锁血：赤壁连战只验流程与编成，胜负交给敌方一击倒。
		for u in f.fight.sides[0]:
			u.hp = f.army.maximum(u.id)
		if f.current.get("id", "") == "battle":
			f.current.pos = 0 if f.fight.duel() else 1
			key(KEY_Z)
			if f.current.id == "target":
				key(KEY_Z)
		if f.fight.reinforcement_page:
			key(KEY_Z)
		f.advance(3.)
		# 四章战报有胜败表文（229 等），battle_text 需逐页按键。
		if f.combat and f.current.id == "battle_text":
			if f.fight.timed_exit == "pursuit":
				retreat.append(f.fight.actor.get("id", 0))
			key(KEY_Z)
	if f.fight.ended != "win":
		print(
			"Combat result ",
			f.fight.ended,
			" msg=",
			f.fight.message,
			" round=",
			f.fight.round_no,
			" allies=",
			f.fight.sides[0].map(func(u): return [u.id, u.max_hp, u.hp, u.ac]),
			" state=",
			f.current.id
		)
	if group in [29, 30, 31] and f.fight.timed_exit == "pursuit":
		check(
			(
				not f.combat
				and f.fight.ended == "win"
				and retreat == {29: [135], 30: [135, 135], 31: [3, 175]}[group]
			),
			"JP retreat " + str(group) + " " + str(retreat)
		)
	else:
		check(f.current.get("id", "") == "result" and f.fight.ended == "win", "fight victory " + str(group))
		if f.current.get("id", "") == "result":
			preload("res://tools/support/result_pages.gd").read_all(f, key, check)
	pages()


func lose_battle(group: int):
	if failures:
		return
	pages()
	key(KEY_Z)
	for i in 400:
		if f.combat and not ui.wipe.visible and f.current.get("id", "") in ["battle", "battle_text"]:
			break
		ui.advance(1. / 60.)
	check(f.combat and f.fight.fixed == group, "battle " + str(group))
	f.current.pos = 1
	key(KEY_Z)
	for tick in 900:
		if f.current.id != "battle_text":
			break
		key(KEY_Z)
		f.advance(1. / 60.)
	f.current.pos = 1
	key(KEY_Z)
	for i in 8000:
		if f.current.get("id", "") == "battle":
			f.current.pos = 0 if f.fight.duel() else 1
			key(KEY_Z)
			if f.current.id == "target":
				key(KEY_Z)
		if f.current.id == "result":
			break
		f.advance(3.)
		if f.current.id == "battle_text":
			key(KEY_Z)
	check(f.fight.ended == "lose", "defeat " + str(group))
	if f.current.id == "result":
		key(KEY_Z)
	pages()


func inject(ids: Array, level: int):
	f.army.reset(true)
	f.s.level = level
	f.s.chapter = 3
	f.s.flags.chapter_one = ChapterOne.Step.COMPLETE
	f.s.flags.chapter_two = Two.Step.COMPLETE
	f.s.flags.chapter_two_view = "liu"
	f.s.flags.chapter_three = Three.Step.COMPLETE
	for id in ids:
		if id in f.s.order:
			continue
		f.s.order.append(id)
		f.s.members[str(id)] = {"hp": f.army.maximum(id), "bag": []}


func finish_crossing(target: Vector2i):
	if failures:
		return
	check(c.ferry.sailing, "board from " + str(cell()))
	for tick in 2100:
		if not c.ferry.sailing:
			break
		c.advance_ferry(1. / 60., c.ferry.ashore)
	check(cell() == target and not c.ferry.sailing, "land at " + str(target))
	check((app.bgm.current_track == 0x12) == c.ferry.chibi, "map or fleet track")


func check_chaisang_bank():
	# 从江夏到柴桑，靠岸后一直按住下，直到走完岸上第二格。
	var port: Vector2i = c.ferry.PORTS[0]
	var world: String = c.code
	var depth: int = app.history.size()
	check(c.ferry.sailing and c.ferry.number == 10, "board at Jiangxia")
	for tick in 2100:
		if c.ferry.waiting:
			break
		c.advance_ferry(1. / 60.)
	check(c.ferry.waiting and cell() == port + Vector2i.UP, "wait at Chaisang berth")
	if failures:
		return
	# 只在本场景模拟 1.0.1 的旧门表，不能改共享地图或依赖新版数据已删除入口。
	var original: Dictionary = app.doors
	app.doors = original.duplicate()
	for x in [304, 305]:
		app.doors[Vector2i(x, 1240)] = [x, 1240, "R103-14", 24, 29, 1]
	Input.action_press("ui_down")
	for tick in 60:
		if not c.ferry.sailing:
			break
		app._process(1. / 60.)
	check(c.code == world and cell() == port and not c.ferry.sailing, "land at Chaisang pier")
	check(app.bgm.current_track != 0x12, "leave ship music")
	for distance in [1, 2]:
		for tick in 8:
			app._process(1. / 60.)
		check(c.code == world and cell() == port + Vector2i.DOWN * distance, "hold down on bank")
	Input.action_release("ui_down")
	if not failures:
		walk(Vector2i.RIGHT)
		check(c.code == world and cell() == port + Vector2i(1, 2), "walk east past old entrance")
	app.doors = original
	check(app.history.size() == depth and app.pending.is_empty(), "no camp entrance on bank")
	var at := port + Vector2i(1, 2)
	var steps := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.UP]
	for d: Vector2i in steps:
		if failures:
			return
		walk(d)
		at += d
		check(c.code == world and cell() == at and not ui.busy(), "walk past Chaisang pier " + str(at))
		check(app.history.size() == depth and app.pending.is_empty(), "no camp entrance on bank")


func flow():
	# —— 开局注入：第三章博望大捷、孔明留守 ——
	inject([2, 3, 7, 9, 11, 12], 99)
	# —— 博望殿急报入章（20B）——
	warp("05", 5, 59)
	check(f.s.chapter == 4, "chapter four begins")
	check(c.step == Step.DEATH, "stage DEATH")
	pages()
	# 刘表只在病榻接受交谈。刘备此时仍带队，不在进门时自动让位。
	warp("00", 237, 160)
	walk(Vector2i.UP)
	go(32, 7)
	check(c.code == "21" and not ui.busy(), "Jingzhou audience is not automatic")
	go(10, 4, true)
	key(KEY_Z)
	var funeral: Array[String] = []
	for n in 100:
		if ui.mode == ui.Mode.APPROACH:
			approach()
		if ui.mode != ui.Mode.TALK:
			break
		var line: String = ui.pages[ui.page]
		if "长逝" in line or "景升兄！" in line or "伏在榻前" in line:
			check(
				app.people.by_role(266) != null and not f.s.flags.has("death_done"),
				"Liu Biao stays for farewell"
			)
			funeral.append(line)
		if "停灵" in line:
			check(
				not app.people.by_role(266) and not f.curtain.visible and ui.box.visible,
				"funeral narration visible after fade-in"
			)
			funeral.append(line)
		key(KEY_Z)
	check(funeral.size() == 4 and not ui.busy() and not f.curtain.visible, "farewell and fade back")
	check(f.s.flags.get("death_done", false) and c.step == Step.YIELD and 1 in f.s.order, "Liu Biao")
	check(
		app.people.by_role(40) != null and Vector2i(app.people.by_role(40).at / 16) == Vector2i(14, 5),
		"Cai Mao enters"
	)
	record(6)
	check(app.people.cue == "cai" and not ui.busy(), "load Cai Mao before his exit")
	talk(14, 5)
	check(not app.people.by_role(40) and not ui.busy(), "Cai Mao withdraws")
	record(6)
	check(not app.people.by_role(40) and app.people.cue.is_empty(), "Cai Mao does not return after leaving")
	app.backtrack()
	app.backtrack()
	go(233, 140)
	go(14, 9)
	check(c.code == "3F" and not ui.busy() and app.people.by_role(272) != null, "Kongming at Xinye")
	talk(6, 6)
	check(not ui.busy() and not app.people.by_role(256), "warning leads directly to evacuation")
	check(
		c.code == "3B" and f.s.order == [11] and 8 in f.s.reserve and 1 in f.s.reserve,
		"Kongming rejoins before the rescue"
	)
	var previous: Dictionary = f.s.flags.changban.duplicate(true)
	go(8, 23, true)
	key(KEY_Z)
	check(ui.mode == ui.Mode.TALK and "甘夫人" in ui.pages[0], "Gan first speaks")
	battle(-2)
	check(f.s.flags.changban.gan and not f.s.flags.changban.child, "Gan rescued first")
	check(c.goal().contains("东南井边"), "east well indicated")
	record(7)
	go(Four.Changban.MI_AT.x, Four.Changban.MI_AT.y, true)
	key(KEY_Z)
	check(ui.mode == ui.Mode.TALK and "枯井" in ui.pages[0], "Mi first speaks at the well")
	battle(-3)
	go(15, 29)
	check(c.code == "00" and not ui.busy(), "leave Xinye without an exit battle")
	go(240, 140, true)
	army.Deployment.appoint(army, 11)
	check(f.s.advisor == 11, "Zhao Yun advises")
	key(KEY_Z)
	pages()
	check(
		f.s.order == [11, 3] and f.s.advisor == 11 and ui.mode == ui.Mode.ENCOUNTER,
		"Zhang joins without dismissing Zhao Yun or asking again"
	)
	battle(-4)
	check(
		f.s.order == [11, 3] and f.s.advisor == 11 and not ui.busy(),
		"uninterrupted bridge scene with both generals"
	)
	check(cell() == Vector2i(243, 140) and f.s.flags.changban.crossed, "party crosses east")
	check(
		app.grid.get_pixel(240, 140).g8 == 10 and app.grid.get_pixel(241, 140).g8 == 10,
		"both bridge tiles removed"
	)
	record(8)
	go(247, 202)
	check(not app.people.by_role(2) and not ui.busy(), "no extra Guan Yu beside Liu Bei")
	check(c.code == "38" and f.s.flags.has("changban") and not ui.busy(), "reunion is not automatic")
	go(15, 23, true)
	key(KEY_Z)
	pages()
	check(not ui.busy() and f.current.get("id", "") != "confirm", "report to Liu Bei without a choice")
	check(
		c.code == "38" and not f.s.flags.has("changban") and not f.fight.forced_critical(11, 0),
		"Jiangxia reunion ends the critical"
	)
	check(
		f.s.order == previous.order and f.s.reserve == previous.reserve and f.s.advisor == previous.advisor,
		"original lineup restored"
	)
	check(not f.s.flags.get("done_26", false), "Wen Ping later battle preserved")
	check(f.s.flags.recovery == 9 and not app.people.by_role(271), "Jiangxia gates open")
	go(14, 14)
	check(c.code == "50" and not ui.busy(), "no automatic audience")
	talk(10, 4)
	no()
	check(c.step == Step.YIELD and 1 in f.s.order, "decline retains Liu Bei")
	yes()
	check(c.step == Step.SEEK and 1 in f.s.reserve and cell() == Vector2i(23, 6), "Liu Bei takes office")
	check(not app.people.by_role(238), "no Lu Su before rescue")
	talk(23, 5)
	app.backtrack()
	app.backtrack()
	go(233, 140)
	battle(24)
	check(not ui.busy() and not f.s.flags.get("done_25", false), "independent city gates")
	go(233, 140)
	go(14, 9)
	talk(8, 6)
	check(f.s.flags.get("lu_su_found", false) and not app.people.by_role(320), "messenger departs")
	app.backtrack()
	app.backtrack()
	go(247, 202)
	go(14, 14)
	talk(24, 5)
	check(not f.s.members.has("238") and c.step == Step.SEEK and not c.ferry_route(), "no boat yet")
	app.backtrack()
	app.backtrack()
	go(237, 159)
	battle(25)
	go(247, 202)
	go(14, 14)
	talk(24, 5)
	check(f.s.members.has("238") and not app.people.by_role(238), "Lu Su in party")
	check(c.step == Step.TASKS, "Lu Su joins the cause")
	if failures:
		return
	app.backtrack()
	app.backtrack()
	go(245, 209)
	walk(Vector2i.DOWN)
	check_chaisang_bank()
	if failures:
		return
	# 与孙权、三位将领逐一对话，三问按玩家选择的次序回答。
	go(311, 228)
	check(c.code == "37", "enter Chaisang through its city gate")
	go(22, 8)
	check(c.code == "3A", "Chaisang court")
	talk(7, 5)
	check("孙权：" in "\n".join(ui.pages), "Sun Quan speaks after Lu Su introduces the party")
	talk(9, 7)
	check(
		f.s.flags.get("arrows_heard", false) and "\f".join(ui.pages) == c.text_for("23b"),
		"Zhang Zhao asks for arrows at court"
	)
	talk(5, 9)
	talk(5, 7)
	check(c.step == Step.TASKS and not ui.busy(), "three officers, no extra question")
	check(f.s.members.has("238"), "Lu Su keeps marching to the end")
	app.backtrack()
	app.backtrack()
	go(304, 218)
	check(not c.board_if_ready(Vector2.UP), "no island route before 24A")
	f.s.gold = 0
	# 从码头实际步行到柴桑东村，经民房门表找到原卡居民。
	go(360, 222)
	check(c.code == "26", "east village reachable on foot")
	go(35, 4)
	check(c.code == "V2B-12-45", "rumor house")
	go(8, 4, true)
	key(KEY_Z)
	pages()
	check(f.s.flags.get("heard_island", false) and not c.roster.carries(0x71), "24A eastern village rumor")
	app.backtrack()
	app.backtrack()
	go(304, 218)
	check(cell() == c.ferry.PORTS[0], "back to port")
	walk(Vector2i.UP)
	finish_crossing(c.ferry.PORTS[1])
	check(f.s.gold == 0, "no invented fare")
	# 邪马台村和圣山是两个场景。走过东西两个山口，再踩进 $F7DE 第27格。
	go(58, 325)
	check(c.code == "28" and not c.roster.carries(0x71), "village does not grant book")
	# 正殿右侧跨到下一张分屏。走过接缝，在右墙前存读档，再从原门出殿。
	go(39, 21)
	check(c.code == "R53-18" and cell() == Vector2i(11, 13), "Yamatai hall entrance")
	go(20, 8)
	check(c.code == "R53-18" and cell() == Vector2i(20, 8), "Yamatai hall east floor")
	if failures:
		return
	walk(Vector2i.RIGHT)
	check(cell() == Vector2i(20, 8) and c.code == "R53-18", "Yamatai hall east wall")
	record(5)
	go(11, 14)
	check(c.code == "28" and cell() == Vector2i(39, 21), "Yamatai hall return")
	if failures:
		return
	app.backtrack()
	go(73, 298)
	check(c.code == "36", "west mountain gate")
	go(144, 13)
	check(c.code in ["00", "01"] and cell() == Vector2i(76, 298), "east mountain gate")
	go(76, 294)
	battle(27)
	check(f.s.flags.get("done_27", false), "serpent cleared")
	go(76, 287, true)
	var original: Dictionary = {}
	for id in f.s.order:
		original[id] = f.army.bag(id).duplicate(true)
		while f.army.used_slots(id) < 6:
			f.army.bag(id).append([0x54, 9, false])
	var full: Dictionary = f.s.members.duplicate(true)
	key(KEY_Z)
	pages()
	check(
		not ui.busy() and f.s.members == full and f.s.armory.has([0x71, 1, false]),
		"book stored when everyone is full"
	)
	check(f.s.flags.get("fire_book", false) and f.s.flags.get("witch_done", false), "fire book")
	for id in f.s.order:
		f.army.bag(id).assign(original[id])
	go(76, 298)
	check(c.code == "36", "return mountain")
	go(17, 15)
	go(58, 330)
	check(cell() == c.ferry.PORTS[1], "walk back to island ferry")
	walk(Vector2i.DOWN)
	finish_crossing(c.ferry.PORTS[0])
	check(c.step == Step.POWDER, "stage POWDER")
	if failures:
		return
	warp("37", 24, 43)
	check(f.records.write(7), "save before asking the crafter")
	talk(20, 22)
	check(
		(
			c.step == Step.POWDER
			and not ui.busy()
			and c.actions.is_empty()
			and f.s.flags.get("powder_heard", false)
		),
		"missing ingredients"
	)
	check(
		f.records.restore(7) and not f.s.flags.get("powder_heard", false),
		"return to before asking the crafter"
	)
	warp("2A", 102, 42)
	f.investigate()
	pages()
	warp("37", 20, 21)
	f.investigate()
	pages()
	check(c.roster.carries(0x72) and c.roster.carries(0x73), "ingredients")
	check(
		c._conversation(213, app.people.cast[213]).is_empty(),
		"the other resident with the same sprite cannot make gunpowder"
	)
	talk(20, 22)
	check(
		not ui.busy() and c.actions.is_empty() and "\f".join(ui.pages) == c.text_for("258"),
		"first talk with both ingredients ends at #258"
	)
	record(7)
	talk(20, 22)
	check(ui.words.text == "是否使用硝石和老树枝？", "both materials in one question")
	key(KEY_X)
	check(
		(
			c.roster.carries(0x72)
			and c.roster.carries(0x73)
			and not c.roster.carries(0x74)
			and c.step == Step.POWDER
		),
		"decline powder"
	)
	talk(20, 22)
	yes()
	check(f.s.flags.get("powder_done", false) and c.step == Step.ARROWS, "powder done")
	check(c.roster.carries(0x74) and not c.roster.carries(0x72), "powder inventory")
	warp("00", 304, 218)
	walk(Vector2i.UP)
	finish_crossing(c.ferry.JIANGXIA)
	go(217, 161)
	go(5, 60)
	go(215, 164)
	walk(Vector2i.DOWN)
	check(
		not ui.busy() and c.roster.carries(0x74) and cell() == Vector2i(215, 164),
		"bumping the rocks does not offer powder"
	)
	key(KEY_Z)
	check(ui.words.text == "是否使用火药？", "powder only in front of rocks")
	key(KEY_X)
	check(c.roster.carries(0x74) and app.grid.get_pixel(215, 165).g8 >= 10, "refused powder")
	f.investigate()
	yes()
	check(not c.roster.carries(0x74) and app.grid.get_pixel(215, 165).g8 == 2, "opened rocks")
	go(203, 168)
	battle(26)
	go(203, 168)
	go(8, 20)
	go(7, 3)
	check(c.code == "35", "real stairs for arrows")
	go(10, 8)
	f.investigate()
	pages()
	check(c.roster.carries(0x75), "arrows")
	app.backtrack()
	app.backtrack()
	app.backtrack()
	go(217, 162)
	go(64, 9)
	go(245, 209)
	walk(Vector2i.DOWN)
	finish_crossing(c.ferry.PORTS[0])
	go(311, 228)
	go(22, 8)
	check(
		not ui.busy() and c.actions.is_empty() and c.roster.carries(0x75),
		"entering the hall does not offer arrows"
	)
	record(7)
	talk(9, 7)
	check(ui.words.text == "是否使用百万支箭？", "confirm arrows")
	no()
	check(c.roster.carries(0x75) and c.step == Step.ARROWS and not ui.busy(), "keep arrows after refusal")
	talk(9, 7)
	yes()
	check(c.step == Step.CHAIN, "arrows delivered")
	if failures:
		return
	talk(7, 5)
	check(f.s.flags.get("sun_referred", false), "orders to seek Sima Hui")
	app.backtrack()
	app.backtrack()
	go(304, 218)
	walk(Vector2i.UP)
	finish_crossing(c.ferry.JIANGXIA)
	# —— 柴桑东南湖边村访庞统、连环计、水寨斩蔡瑁 ——
	warp("V1F-6-45", 7, 10)
	check(not app.people.by_role(15), "Pang Tong awaits introduction")
	warp("33", 8, 13)
	talk(12, 3)
	check(f.s.flags.get("pangtong_done", false), "Sima Hui introduces Pang Tong")
	warp("V0B-26-50", 27, 8)
	walk(Vector2i.UP)
	check(c.code == "V1F-6-45" and app.people.by_role(15) != null, "lake village house")
	talk(11, 3)
	yes()
	check(f.s.flags.get("chain_done", false), "chain stratagem")
	# 连环计成，回柴桑复命触发水寨斩蔡瑁战，胜后入赤壁阶段。
	warp("3A", 7, 29)
	talk(7, 5)
	check(f.s.flags.get("done_26", false), "Cai Mao slain")
	check(c.step == Step.RED, "Chibi stage")
	if "--rift" in OS.get_cmdline_user_args():
		f.s.flags.rift_letter = true
		for id in c.Rift.CHAISANG:
			talk(7, 5)
			yes()
			check(id in f.s.reserve and not app.people.by_role(id), "recruit at Chaisang " + str(id))
		record(4)
	# 从辎重交给孔明，再到赤壁手动使用。
	check(8 in f.s.order, "Kongming available for Chibi")
	if failures:
		return
	if f.s.advisor == 8:
		army.Deployment.appoint(army, 8)
	f.s.order.erase(8)
	f.s.order.push_front(8)
	army.move_item(f.s.armory, f.s.armory.find([0x71, 1, false]), 8)
	check(army.bag_index(8, 0x71) >= 0 and 0x71 not in f.s.key_items, "book transferred to strategist")
	# $8A5B 连环计后从柴桑北上，中途接赤壁。
	warp("00", 304, 218)
	walk(Vector2i.UP)
	finish_crossing(Vector2i(304, 180))
	app.refresh()
	check(c.ferry.aboard() and c.ferry.visible and ui.mode == ui.Mode.APPROACH, "$8A69 sea blackout")
	approach()
	check(
		ui.mode == ui.Mode.TALK and "\f".join(ui.pages) == Four.CHIBI_ODE, "Cao Cao recites before the prayer"
	)
	for page in ui.pages:
		check(ui.words.get_line_count() <= 3 and not app.party_member_visible(0), "three rows on the fleet")
		if page.begins_with("曹操："):
			check(
				ui.box.portrait_frame.visible and ui.portrait.accessibility_name == "曹操", "Cao Cao portrait"
			)
		if page.begins_with("刘馥："):
			check(not ui.portrait.visible and ui.words.text == page, "Liu Fu has no borrowed portrait")
		key(KEY_Z)
	check(
		f.s.flags.get("chibi_ode_seen", false) and "\f".join(ui.pages) == c.text_for("26d"),
		"original prayer follows the ode"
	)
	check(
		(
			c.code == "0C"
			and cell() == Vector2i(8, 15)
			and ui.mode == ui.Mode.TALK
			and app.fleet.wings.all(func(boat): return boat.visible)
		),
		"$26D in formation"
	)
	for i in app.walk_count:
		check(not app.party_member_visible(i), "$26D hide crew " + str(i))
	pages()
	check(f.s.flags.get("chibi_started", false), "east wind borrowed")
	topup()
	if f.s.advisor != 11:
		army.Deployment.appoint(army, 11)
	f.s.form = 3
	check(f.s.advisor == 11, "Zhao Yun advises before Chibi")
	battle(28)
	check(not c.ferry.aboard(), "transfer to pursuit fleet")
	check(f.s.order == c.roster.WU and not f.s.advisor and f.s.form == 3, "deploy Wu in original formation")
	check(f.s.reserve.has(238), "expedition veterans kept in reserve")
	check(not f.s.order.has(238), "line handed to the five Wu officers")
	topup()
	pages()
	battle(29)
	check(f.s.order == [11] and not f.s.advisor and f.s.form == 3, "Zhao Yun takes over the pursuit")
	topup()
	pages()
	battle(30)
	check(f.s.order == [3] and not f.s.form, "Zhang Fei takes over the pursuit")
	topup()
	check(c.step == Step.HUARONG and c.goal() != "", "huarong stage engaged")
	pages()
	battle(31)
	check(ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == 32, "interception enters battle window")
	var balance := [f.s.xp, f.s.gold]
	ui.advance(66. / 60.)
	ui.advance(69. / 60.)
	var cast_ids := []
	for i in 18:
		check(
			(
				f.combat
				and f.fight.fixed == 32
				and f.current.id == "battle_text"
				and f.fight.sides[1].is_empty()
			),
			"dialogue only"
		)
		cast_ids.append(f.fight.actor.get("id", 0))
		key(KEY_Z)
	check(
		(
			cast_ids == [2, 172, 172, 135, 175, 135, 2, 2, 2, 2, 135, 135, 135, 2, 2, 135, 135, 135]
			and not f.combat
			and balance == [f.s.xp, f.s.gold]
		),
		"speakers and no spoils"
	)
	pages()
	check(1 in f.s.reserve, "Liu Bei governs Jingzhou")
	check(f.s.order.slice(0, 6) == [2, 3, 11, 8, 12, 9], "BDF2 six restored in ROM order")
	check(not f.s.advisor and not f.s.form, "six return as ordinary officers")
	for wid in c.roster.WU:
		check(
			not f.s.members.has(str(wid)) and f.s.flags.get("left_gear", {}).has(str(wid)),
			"Wu officer %d sealed" % wid
		)
	check(
		c.code == "50" and f.s.chapter == 5 and f.s.flags.get("law_done", false),
		"automatic 288 -> 74B3E trial and chapter transition"
	)
	check(
		not f.s.members.has("238") and f.s.flags.get("left_gear", {}).has("238"),
		"Lu Su goes home, gear sealed"
	)
	if "--rift" in OS.get_cmdline_user_args():
		for id in c.Rift.CHAISANG:
			check(id in f.s.reserve, "three guests survive trial " + str(id))


func defeat_flow():
	if failures:
		return
	inject([2, 3, 8, 9, 11, 12], 3)
	f.s.chapter = 4
	f.s.flags.chapter_four = Step.SEEK
	warp("38", 15, 28)
	warp("00", 233, 141)
	walk(Vector2i.UP)
	lose_battle(24)
	check(
		c.code == "50" and cell() == Vector2i(23, 6) and not f.s.flags.get("done_24", false),
		"loss at Xinye returns to Jiangxia"
	)
	app.backtrack()
	app.backtrack()
	go(233, 140)
	check(ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == 24, "walk back to Xinye after loss")
	topup()
	battle(24)
	warp("38", 15, 28)
	f.s.flags.chapter_four = Step.WIND
	f.s.flags.heard_island = true
	f.s.flags.island_shore = true
	warp("37", 24, 43)
	warp("00", 76, 295)
	f.s.level = 3
	for id in f.s.order:
		f.army.member(id).hp = 1
	walk(Vector2i.UP)
	lose_battle(27)
	check(
		c.code == "3A" and c.moored_port() == 5 and c.ferry_route() == 12,
		"snake defeat returns ship and party to Chaisang"
	)
	app.backtrack()
	app.backtrack()
	go(304, 218)
	walk(Vector2i.UP)
	finish_crossing(c.ferry.PORTS[1])
	if failures:
		return
	for id in f.s.order:
		f.army.member(id).hp = 1
	f.s.flags.chapter_four = Step.RED
	f.s.flags.done_25 = true
	f.s.flags.done_26 = true
	f.s.flags.chain_done = true
	warp("37", 24, 43)
	warp("00", 304, 218)
	walk(Vector2i.UP)
	finish_crossing(Vector2i(304, 180))
	pages()
	lose_battle(28)
	check(not c.ferry.aboard(), "leave ship after Chibi loss")
	check(c.code == "3A" and c.step == Step.RED and c.moored_port() == 5, "Chibi loss back to Chaisang")
	check(not f.s.flags.get("chibi_started", false), "can reactivate after loss")
	record(4)
	check(f.s.flags.get("chibi_ode_seen", false), "remember the banquet after a loss and reload")
	warp("00", 304, 218)
	walk(Vector2i.UP)
	finish_crossing(Vector2i(304, 180))
	approach()
	check(
		ui.mode == ui.Mode.TALK and "\f".join(ui.pages) == c.text_for("26d"),
		"retry goes straight to the two prayer pages"
	)
	pages()
	check(ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == 28, "retry can fight again")
	lose_battle(28)


func record(slot: int):
	if failures:
		return
	var old: int = c.step
	var where := cell()
	var order: Array = f.s.order.duplicate()
	var code: String = c.code
	check(f.records.write(slot), "save " + str(slot))
	f.army.reset()
	check(f.records.restore(slot), "load " + str(slot))
	check(c.step == old and cell() == where and order == f.s.order and c.code == code, "restored state")


func run():
	AudioServer.set_bus_mute(0, true)
	app = load("res://game/main.tscn").instantiate()
	app.get_node("Music").settings_path = ""
	root.add_child(app)
	app.set_process(false)
	ui = app.front
	c = ui.campaign
	f = ui.field
	army = f.army
	f.fast_text = true
	f.encounters = false
	f.records.folder = "user://chapter4_test_" + str(Time.get_unix_time_from_system())
	await process_frame
	key(KEY_ENTER)
	await process_frame
	key(KEY_ENTER)
	await process_frame
	preload("res://tools/support/dialogue_steps.gd").opening(ui)
	await process_frame
	pages()
	flow()
	defeat_flow()
	record(4)
	print("CHAPTER FOUR ", checks, " checks, ", failures, " failures")
	quit(1 if failures > 0 else 0)
