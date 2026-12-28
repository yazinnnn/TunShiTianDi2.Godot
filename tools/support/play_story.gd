extends SceneTree
## 主线连续走图测试。默认从标题开档，途中不设坐标、阶段、队伍、兵力、等级、钱、道具或战果。
## --max-flow 仅用于独立的流程测试档。首段满级、补足军费并关闭随机遭遇，仍按游戏规则过关。
## 每段结束只写普通记录。开发时可用 -- --from=2 从前一段的记录复测，整体验收不传参数。
# 并行验证时只分开测试记录和日志，所有路径使用当前工程。
var flow_root := (
	OS.get_environment("FC2_TEST_OUTPUT") if OS.has_environment("FC2_TEST_OUTPUT") else "res://build/fc2-run"
)
var DIR := flow_root.path_join("play/")
const U := Vector2i.UP
const D := Vector2i.DOWN
const L := Vector2i.LEFT
const R := Vector2i.RIGHT
const DIRS := [D, U, R, L]
const TICK := 1. / 60.
var app
var ui
var f
var c
var army
var pathlog: FileAccess
var steps := 0
var turns := 0
var battles := []
var randoms := 0
var sections := 0
var stop := false
var checks := 0
var talks := 0
var maps := {}
var seq := 0
var active_battle := -2
var segment := 1
var detail := false
var opts := OS.get_cmdline_user_args()
var captures := []
var last_scene := ""
var min_hp := 1.
var cast_smoke := true
var wei_retry := false
var offset := 0


func _initialize():
	call_deferred("run")


func cell() -> Vector2i:
	return Vector2i(app.pos / 16.)


func stage() -> String:
	return "%d/%d %s %s %s" % [f.s.chapter, c.step, c.code, cell(), c.goal()]


func stat() -> String:
	return (
		"Lv%d XP%d 金%d TP%d/%d " % [f.s.level, f.s.xp, f.s.gold, f.s.spent, f.s.tp]
		+ " ".join(f.s.order.map(func(id): return army.who(id) + str(army.member(id).hp)))
	)


func info() -> String:
	return (
		str(ui.mode)
		+ " "
		+ str(f.current.get("id", ""))
		+ " "
		+ str(f.current.get("title", ""))
		+ " "
		+ str(f.current.get("rows", []))
	)


func check(match_value: bool, label: String):
	if stop:
		return
	checks += 1
	if match_value:
		return
	stop = true
	printerr("FAIL ", label, " @ ", stage(), " ", info(), " ", stat())
	printerr(
		"NPC ", app.people.active.map(func(a): return str(a.id) + a.data.name + str(Vector2i(a.at / 16)))
	)
	printerr(
		"LAST ",
		battles.slice(-7),
		" steps ",
		steps,
		" F ",
		f.fight.ended,
		" ",
		f.fight.message,
		" ",
		ui.words.text
	)
	trace("fail", label, true)
	for e in get_stack().slice(1, 6):
		printerr(e.function, " ", e.line)


func key(k := KEY_Z):
	if stop:
		return
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = k
	app._input(ev)


func dir(v: Vector2) -> int:
	return app.DOOR_FACING.find(v)


func trace(event: String, note: Variant = "", actors := false):
	if not pathlog:
		return
	var x := {
		ev = event,
		at = steps,
		ch = f.s.chapter,
		stage = c.step,
		m = c.code,
		p = [app.pos.x, app.pos.y],
		d = dir(app.facing[0]),
		note = note
	}
	if actors:
		x.cue = app.people.cue
		x.actors = []
		x.team = []
		var ids: Array = army.marching()
		x.marching = ids
		if event in ["door", "talk", "arrival", "fight", "goal", "fork", "choice"] and detail:
			# 对照入场表时记录分屏所有槽位，包括镜头外的人。区分临时演出站位。
			var site := int(app.maps[app.index].source)
			x.load_cast = c.resident_dialogue.placement.room(c, site)
			x.live_cast = {}
			for a in app.people.active:
				x.live_cast[str(a.id)] = [
					int(a.home.x / 16) + app.maps[app.index].origin[0],
					int(a.home.y / 16) + app.maps[app.index].origin[1]
				]
		if event == "fight":
			x.front = f.fight.sides[0].map(func(u): return [u.slot, u.id, u.hp])
		if event == "talk":
			x.page = ui.page
			x.pages = ui.pages.size()
		if event in ["talk", "arrival", "fight", "goal", "fork"]:
			x.order = f.s.order
			x.hp = f.s.order.map(func(id): return [id, army.member(id).hp, army.maximum(id)])
		for i in 3:
			if not app.party_member_visible(i):
				continue
			x.team.append(
				[ids[i] if i < ids.size() else 0, app.spots[i].x, app.spots[i].y, dir(app.facing[i])]
			)
		for a in app.people.active:
			if a.at.distance_to(app.pos) > 640.:
				continue
			var shown: Vector2 = app.people.display_point(app, a)
			x.actors.append(
				[a.id, a.data.id, a.data.name, a.at.x, a.at.y, dir(a.face), int(a.resting), shown.x, shown.y]
			)
	pathlog.store_line(JSON.stringify(x))


func here(label: String):
	if stop:
		return
	print("GO ", label, " ", stage(), " ", stat(), " 步", steps)
	trace("goal", label, true)


func select(i: int):
	if stop:
		return
	check(i >= 0 and i < f.current.get("rows", []).size(), "menu choice " + str(i))
	if stop:
		return
	if f.current.id == "confirm":
		trace("choice", [f.current.title, i], true)
	if i != f.current.pos:
		f.move_cursor(i - f.current.pos)
	key()


func opt_number(prefix: String, normal: int) -> int:
	for option in opts:
		if option.begins_with(prefix):
			return option.trim_prefix(prefix).to_int()
	return normal


func busy() -> bool:
	return ui.busy()


func act_scene():
	if stop:
		return
	seq += 1
	var n := 0
	var last := ""
	while ui.mode == ui.Mode.APPROACH and not stop and n < 5000:
		var w = c.walk_scene
		if detail and w.active and w.ticks == 0:
			var paths := []
			for order in w.paths:
				var a = order[0]
				var look := 0
				if a.data.sheet >= 0 and not a.resting and not a.bed_costume:
					var actual = a.sheet.plain
					if a.id == c.Four.Changban.Xu.GUEST:
						look = c.Four.Changban.Xu.ID
					elif actual == app.people.frame_set(int(app.people.row_for(a.id).sheet)).plain:
						look = -1
					else:
						for k in (
							[2, 3, 8, 11, 52, 67, 74, 87, 107, 135, 171, 172, 175, 252]
							+ f.s.order
							+ f.s.reserve
						):
							if actual == army.sheet(k).plain:
								look = k
								break
				paths.append(
					[
						a.id,
						a.data.id,
						a.data.name,
						look,
						int(a.at.x / 16),
						int(a.at.y / 16),
						dir(a.face),
						order[1],
						order[2],
						order[3],
						order[4]
					]
				)
			trace("script", [seq, n, w.party, w.delay, w.end_tick, w.transition, paths], true)
		var at: String = str(app.pos) + str(app.facing) + app.people.cue
		for a in app.people.active:
			at += str(a.id) + str(a.at) + str(a.face)
		if at != last:
			last = at
			trace("move", [seq, n], true)
		ui.advance(TICK)
		n += 1
	trace("end_move", [seq, n], true)
	check(n < 5000, "scene timeout")


func pages():
	if stop:
		return
	for n in 180:
		if ui.mode == ui.Mode.APPROACH:
			act_scene()
		if ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == 16:
			ui.advance(135 * TICK)
		if f.inn.active and f.inn.line == f.inn.LODGING:
			for tick in 500:
				if not f.inn.active:
					break
				ui.advance(TICK)
			continue
		if stop or ui.mode != ui.Mode.TALK:
			return
		if ui.page_delay > 0:
			trace("wait", [ui.page + 1, ui.page_delay])
			ui.advance(ui.page_delay * TICK)
			continue
		talks += 1
		trace("talk", ui.pages[ui.page], true)
		check(ui.words.get_line_count() <= 3, "dialogue overflow " + ui.pages[ui.page])
		if detail:
			print("T ", ui.pages[ui.page].replace("\n", " "))
		key()
	check(false, "dialogue timeout")


func yes():
	if stop:
		return
	pages()
	check(f.current.get("id") == "confirm", "expected yes/no")
	select(0)
	pages()


func respond():
	for i in 12:
		pages()
		if stop or f.current.get("id") != "confirm":
			return
		if detail:
			print("Y ", info())
		yes()
	check(false, "confirm timeout")


func check_field():
	if stop:
		return
	check(not busy(), "field expected")
	check(not app.noclip and not app.fly, "walk only")


func equip():
	if stop:
		return
	check_field()
	for id in f.s.order:
		if id != army.LADY:
			army.equip_set(id, true)
	f.update_walk()


func order_story_item(group: int) -> bool:
	var k: int = {28: 0x71, 42: 0x77, 112: 0x6a}.get(group, 0)
	if not k:
		return false
	if f.fight.story_item_allowed(f.chosen, k):
		var id: int = f.chosen.id
		var j: int = army.bag_index(id, k)
		select(4 if f.current.id == "battle" else 3)
		check(
			(
				f.current.id == "consume"
				and f.current.rows[j] == army.item(k).name
				and f.current.extra.items == army.bag(id)
			),
			"carried battle item"
		)
		if not stop:
			trace("battle_item", [group, id, k])
			select(j)
		return true
	if group != 42:
		return false
	check(f.fight.live(0).any(func(u): return army.bag_index(u.id, k) >= 0), "deploy the bag carrier")
	if not stop:
		select(0 if f.current.id == "battle" else 4)
	return true


func use_tactics_in_replay(group: int) -> bool:
	# 日版指令下的吕旷、吕翔会击溃只用总攻的前排。让徐庶带队施计。
	return (
		group in [6, 7, 17, 24, 25, 26, 35, 37, 44, 45, 46]
		or group >= 51
		or (group == 47 and f.s.level < 99)
		or (group == 22 and f.fight.jp_orders)
	)


func combat_turn(group: int):
	if stop:
		return
	match f.current.id:
		"siege", "retreat":
			ui.advance(TICK)
		"battle_text":
			trace("fight_say", [group, f.fight.actor.get("id", 0), f.fight.message])
			key()
		"battle":
			turns += 1
			if (
				group in [4, 5, 41, 60, 61, 77]
				or (group >= 101 and group <= 105)
				or (
					group == -1
					and (
						(c.chapter == 2 and c.view == "guan")
						or (c.chapter >= 4 and f.fight.sides[1][0].id < 251)
						or (c.chapter >= 6 and f.s.order.size() < 5)
						or army.Deployment.ambush(f.s)
					)
				)
			):
				select(5)
			elif group in [11, 12] and f.s.advisor == 2 and f.fight.available_tp() >= 5:
				var hurt: bool = f.chosen.hp * 2 < f.chosen.max_hp
				select(2)
				select(3 if hurt else (1 if f.fight.near_water else 0))
				if f.current.id == "target":
					select(f.current.rows.size() - 1)
			elif order_story_item(group):
				return
			elif f.fight.duel() or group == 31:
				select(0)
			elif group == 95:
				select(1)
			elif use_tactics_in_replay(group):
				order_tactics()
			else:
				select(1)
		"confirm":
			check(group != 42, "no opening prompt for stratagem bag")
			select(0)
		"action":
			if order_story_item(group):
				return
			if use_tactics_in_replay(group) and not f.fight.duel():
				order_tactics()
			else:
				select(0)
		"target":
			select(f.current.rows.size() - 1 if group == 31 else 0)
		"play":
			if detail and (group in [12, 26, 28, 29, 30, 31] or group >= 60):
				print(
					"A ",
					f.fight.round_no,
					" ",
					f.fight.message,
					" M ",
					f.fight.live(0).map(func(u): return [u.id, u.hp]),
					" E ",
					f.fight.live(1).map(func(u): return [u.id, u.hp])
				)
			if f.fight.story_page:
				trace("fight_say", [group, f.fight.actor.get("id", 0), f.fight.message])
				key()
			ui.advance(3.)
		"result":
			trace("result", [group, f.fight.ended, stat()])
			if group == 95:
				check(f.fight.ended == "lose", "ambush")
			elif group not in [109, 110, 111, 112, 114, 118, 123, 124]:
				check(f.fight.ended != "lose", "defeat " + str(group))
			key()
		_:
			check(false, "combat " + str(group))


func fight(expected: int):
	if stop:
		return
	pages()
	for t in 1200:
		if ui.mode != ui.Mode.SIEGE:
			break
		ui.advance(TICK)
	if ui.mode == ui.Mode.ENCOUNTER:
		ui.advance(66 * TICK)
	check(f.combat and f.fight.fixed == expected, "battle " + str(expected))
	if stop:
		return
	var group: int = f.fight.fixed
	if group >= 0:
		battles.append(group)
		print("B ", group, " ", stage(), " ", stat())
		trace("fight", [group, stat(), f.fight.sides[1].map(func(u): return u.id)], true)
	else:
		randoms += 1
	for n in 14000:
		if stop or not f.combat or f.fight.fixed != group:
			break
		if ui.mode == ui.Mode.SIEGE:
			ui.advance(TICK)
		else:
			combat_turn(group)
	check(not f.combat or f.fight.fixed != group, "battle timeout " + str(group))
	pages()


func facing(d: Vector2i):
	if stop:
		return
	# 与行军一样朝向所选目标。试走遇到 NPC 时只转身。
	app.facing[0] = Vector2(d)


func march_messages():
	# 只确认日版 $F572 在走格途中插入的消息。最后一页可能直接触发传送或演出。
	for i in 24:
		if stop or ui.mode != ui.Mode.TALK or not c.actions or c.actions[0][0] not in ["land", "sail"]:
			return
		check(ui.words.get_line_count() <= 3, "march notice overflow")
		talks += 1
		trace("talk", ui.pages[ui.page], true)
		key()
	check(false, "march message timeout")


func walk(d: Vector2i):
	if stop:
		return
	check_field()
	if stop:
		return
	if (
		cast_smoke
		and f.s.chapter in [4, 5, 6]
		and (
			app.index < 2
			or (c.chapter == 6 and int(army.db.rules.encounters[app.maps[app.index].source]) & 128)
		)
		and f.s.smoke == 0
		and f.s.advisor
		and 50 in army.skills(f.s.advisor, true)
		and army.available() >= army.spell(50).cost
	):
		magic(50, 0)
	if (
		f.s.chapter == 1
		and c.step >= c.Step.LETTER
		and f.s.smoke == 0
		and c.code in ["00", "04"]
		and army.standing(7)
		and bag_index(7, 94) >= 0
	):
		use_pack(7, 94)
	var old: String = c.code
	var p := cell()
	if app.gate_delay > 0:
		app.walk(Vector2.ZERO, app.gate_delay + TICK, 1)
	for i in 8:
		app.elapsed += TICK
		app.people.advance(app, TICK)
		app.walk(Vector2(d), TICK, 1)
		if ui.busy():
			break
	march_messages()
	# 百姓在按键中途移开时，队首可能晚几帧起步。松开方向键让当前这一步走完。
	if old == c.code and old != "56" and app.pos != app.dest and not ui.busy():
		for t in 7:
			if app.pos == app.dest or ui.busy() or c.code != old:
				break
			app.elapsed += TICK
			app.people.advance(app, TICK)
			app.walk(Vector2.ZERO, TICK, 1)
		march_messages()
	if old == "56" and app.pos != app.dest and not ui.busy():
		check(app.tomb.turns.has(Vector2i(app.dest / 16)), "arrow ahead")
		for i in 7:
			app.elapsed += TICK
			app.people.advance(app, TICK)
			app.walk(Vector2.ZERO, TICK, 1)
		march_messages()
		if app.gate_delay > 0:
			app.walk(Vector2.ZERO, app.gate_delay + TICK, 1)
		check(app.tomb.turns.has(cell()), "redirect source")
		trace("turn", [cell().x, cell().y, dir(app.facing[0])])
		for i in 16:
			app.elapsed += TICK
			app.people.advance(app, TICK)
			app.walk(Vector2.ZERO, TICK, 1)
		steps += 1
		march_messages()
	if c.ferry.canal.gathering:
		for i in 20:
			if not c.ferry.canal.gathering:
				break
			ui.advance(TICK)
		check(c.ferry.canal.riding, "crew embarked")
	steps += 1
	if old != c.code:
		maps[c.code] = true
		trace("door", [old, p.x, p.y], true)
		if detail:
			print("M ", stage())
	if ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == -1:
		fight(-1)
		if c.chapter == 2 and c.view == "guan":
			recover()
		if c.chapter >= 4:
			revive()
			recover(.78)
	if app.pos != app.dest and not busy():
		check(false, "partial step")


func route_order() -> Array:
	return DIRS


func route(to: Vector2i, beside: bool) -> Array:
	var directions := route_order()
	var origin := Vector2i(app.people.origin)
	var start := cell()
	var queue := [start]
	var prev := {start: start}
	var keys := {}
	var turning: bool = c.code == "56"
	var head := 0
	while head < queue.size():
		var p: Vector2i = queue[head]
		head += 1
		if (p == to and not beside) or (beside and p.distance_squared_to(to) == 1):
			var out := []
			while p != start:
				out.push_front(keys.get(p, p - prev[p]))
				p = prev[p]
			return out
		for d: Vector2i in directions:
			var q := p + d
			if turning and app.tomb.turns.has(q):
				q += Vector2i(app.DOOR_FACING[app.DOOR_FACING.find(Vector2(d)) ^ app.tomb.turns[q]])
				if not prev.has(q):
					keys[q] = d
			if prev.has(q):
				continue
			if q != to or beside:
				var point := Vector2(q) * 16 + Vector2(8, 8)
				if c.ferry.canal.riding:
					if not app.in_bounds(point) or app.grid.get_pixelv(q).g8 != 10:
						continue
				else:
					if not app.valid(point) or app.people.occupied(point):
						continue
					if app.grid.get_pixelv(q).g8 >= 8 or app.doors.has(q + origin):
						continue
			prev[q] = p
			queue.append(q)
	return []


func go(x: int, y: int, beside := false):
	if stop:
		return
	check_field()
	var dest := Vector2i(x, y)
	var code: String = c.code
	for attempt in 8:
		if stop or busy() or code != c.code:
			return
		if (not beside and cell() == dest) or (beside and cell().distance_squared_to(dest) == 1):
			if beside:
				facing(dest - cell())
			return
		var path := route(dest, beside)
		if path.is_empty():
			for t in 80:
				app.people.advance(app, TICK)
			continue
		for d in path:
			var p := cell()
			walk(d)
			if stop or busy() or code != c.code:
				return
			if p == cell() or (p + d != cell() and code != "56"):
				break
	check(false, "route to " + str(dest))


func city(code: String):
	if not stop:
		check(c.code == code, "map " + code)


func talk(x: int, y: int):
	go(x, y, true)
	if stop:
		return
	check_field()
	var a = app.people.look(app, app.pos, app.facing[0])
	check(a != null, "missing speaker " + str(Vector2i(x, y)))
	key()
	pages()


func meet(x: int, y: int):
	talk(x, y)
	respond()


func offer_after_talk(x: int, y: int, item: int):
	talk(x, y)
	check_field()
	check(c.actions.is_empty() and c.roster.carries(item), "ordinary talk keeps item " + str(item))
	talk(x, y)
	check(f.current.get("extra", {}).get("items", []) == [item], "item offered on next talk " + str(item))
	respond()


func action():
	if stop:
		return
	key()
	pages()


func inspect(x: int, y: int):
	go(x, y)
	action()
	respond()


func ferry(d: Vector2i):
	if stop:
		return
	walk(d)
	check(ui.mode == ui.Mode.SAIL, "boarding")
	if stop:
		return
	var path := []
	var last := Vector2.ZERO
	for t in 12000:
		if ui.mode != ui.Mode.SAIL:
			break
		if last != app.pos and cell() != Vector2i(last / 16.):
			path.append([cell().x, cell().y])
		last = app.pos
		c.advance_ferry(TICK, c.ferry.ashore if c.ferry.waiting or c.ferry.walking_off else Vector2.ZERO)
		march_messages()
	trace("boat", [c.ferry.number, path], true)
	if c.ferry.chibi:
		check(
			c.ferry.aboard() and ui.mode == ui.Mode.APPROACH and not app.party_member_visible(0),
			"arrival at Red Cliffs"
		)
		act_scene()
		check(
			(
				c.code == "0C"
				and cell() == Vector2i(8, 15)
				and ui.mode == ui.Mode.TALK
				and not app.party_member_visible(0)
			),
			"prayer in formation"
		)
	else:
		check(not c.ferry.aboard() and ui.mode != ui.Mode.SAIL, "disembark")
	pages()


func inn(x := 10, y := 5):
	go(x, y)
	facing(U)
	action()
	if stop:
		return
	check(f.current.get("id") == "inn", "inn offer")
	if stop:
		return
	select(0)
	for n in 1000:
		if not f.inn.active:
			break
		ui.advance(TICK)
		if n % 30 == 0 and f.inn.active:
			key()
	pages()
	check(not f.inn.active, "rest done")


func checkpoint(slot: int):
	if stop:
		return
	check_field()
	f.records.folder = "user://isolated_playthrough" + (str(int((slot - 1) / 15)) if slot > 15 else "")
	check(f.records.write(1 + (slot - 1) % 15), "save " + str(slot) + " " + f.records.save_error)
	var row := {rng = str(army.rng.state), stage = stage(), stats = stat(), encounters = f.encounters}
	var log_file := FileAccess.open(DIR + "cp%d.json" % slot, FileAccess.WRITE)
	log_file.store_string(JSON.stringify(row))
	log_file.close()
	here("记录" + str(slot))
	pathlog.flush()


func launch():
	AudioServer.set_bus_mute(0, true)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	app = load("res://game/main.tscn").instantiate()
	app.get_node("Music").settings_path = ""
	root.add_child(app)
	app.set_process(false)
	app.set_process_input(false)
	ui = app.front
	f = ui.field
	c = ui.campaign
	army = f.army
	f.fast_text = true
	f.fast = true
	f.xp_mult = 8
	f.gold_mult = 1
	f.encounters = true
	f.records.folder = "user://isolated_playthrough"
	detail = "--trace" in opts
	if "--hant" in opts:
		f.chinese.select(f.chinese.TRADITIONAL)
		ui.refresh_language()
	army.rng.seed = opt_number("--seed=", 20261224)
	for n in 2:
		key(KEY_ENTER)
	preload("res://tools/support/dialogue_steps.gd").opening(ui)
	check(c.code == "0D" and f.s.chapter == 1 and f.s.order == [1], "fresh game")
	check(
		ui.mode == ui.Mode.TALK and ui.page == 0 and ui.portrait.accessibility_name == "皇帝",
		"automatic audience"
	)
	check(f.xp_mult == 8 and f.gold_mult == 1, "8x XP, normal gold")


func load_game(slot: int):
	if stop:
		return
	if ui.mode == ui.Mode.TALK and c.step == c.Step.AUDIENCE and c.chapter == 1:
		pages()
	f.records.folder = "user://isolated_playthrough" + (str(int((slot - 1) / 15)) if slot > 15 else "")
	check(f.records.restore(1 + (slot - 1) % 15), "resume checkpoint " + str(slot))
	if stop:
		return
	var row: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DIR + "cp%d.json" % slot))
	army.rng.state = int(row.rng)
	f.encounters = row.encounters
	check(
		row.stage.get_slice(")", 0) == stage().get_slice(")", 0) and row.stats == stat(),
		"checkpoint mismatch " + str(row)
	)


func run():
	launch()
	var first := opt_number("--from=", 1)
	var last := opt_number("--to=", 99)
	if first > 1:
		load_game(first - 1)
	elif "--max-flow" in opts:
		f.encounters = false
		army.gain_exp(army.db.xp[98])
		f.s.gold = 550000
		for id in f.s.order:
			army.replenish(id)
		check(f.s.level == 99, "max level flow test")
	for part in range(first, last + 1):
		if stop or not has_method("part%d" % part):
			break
		segment = part
		pathlog = FileAccess.open(DIR + "part%d.jsonl" % part, FileAccess.WRITE)
		here("出发" + str(part))
		call("part%d" % part)
		checkpoint(part)
		pathlog.close()
		pathlog = null
		if not stop:
			sections += 1
	print(
		"CAMPAIGN start=",
		first,
		" finished=",
		sections,
		" checks=",
		checks,
		" steps=",
		steps,
		" talks=",
		talks,
		" scenes=",
		seq,
		" maps=",
		maps.size(),
		" random=",
		randoms,
		" battles=",
		battles,
		" status=",
		"FAIL" if stop else "PASS"
	)
	quit(int(stop))


func xu_inn():
	go(25, 24)
	city("S41-6")
	inn()
	go(10, 10)
	if c.code == "S41-6":
		walk(D)
	city("02")


func part1():
	xuzhou()
	north_to_jizhou()


func xuzhou(escorts := true):
	pages()
	if escorts:
		meet(8, 5)
	else:
		talk(8, 5)
		select(1)
		pages()
		check(f.s.order == [1] and c.step == c.Step.AUDIENCE, "decline both escorts")
	if not escorts:
		go(7, 27)  # 从宫门左侧触发 $852D，与带护卫的右侧入口交叉验证
	go(7, 28)
	respond()
	go(7, 29)
	walk(D)
	city("02")
	go(10, 19)
	respond()
	meet(22, 12)
	check(f.s.order == ([1, 201, 240, 2, 3] if escorts else [1, 2, 3]), "party after accepting Zhang Fei")
	equip()
	go(21, 29)
	city("00")
	for i in 3100:
		if f.s.level >= 15 or stop:
			break
		# 升级只扩兵力上限。练兵时按真实余兵回徐州住店，仍走地图和扣款流程。
		if f.s.order.any(func(id): return army.standing(id) and army.member(id).hp * 2 < army.maximum(id)):
			go(321, 118)
			xu_inn()
			go(21, 29)
		walk(D if cell().y <= 119 else U)
	# 满级开档跳过练兵时，先离开落脚的城池格，再踩回城门。
	if cell() == Vector2i(321, 118):
		walk(D)
	here("徐州练兵")
	go(321, 118)
	xu_inn()
	go(21, 29)
	go(348, 89)
	city("03")
	for where in [
		Vector2i(19, 2),
		Vector2i(16, 9),
		Vector2i(25, 7),
		Vector2i(27, 7),
		Vector2i(23, 2),
		Vector2i(25, 2),
		Vector2i(29, 2),
		Vector2i(27, 2)
	]:
		inspect(where.x, where.y)
	equip()
	check(c.has_map(), "map acquired")
	go(0, 7)
	walk(L)
	go(321, 118)
	xu_inn()
	go(21, 29)
	talk(340, 143)
	fight(0)
	talk(356, 101)
	fight(1)
	go(356, 93)
	city("04")
	talk(16, 18)
	fight(2)
	go(13, 89)
	walk(D)
	go(321, 118)
	pages()
	city("02")
	check(f.s.order == [1, 2, 3], "farewell")
	xu_inn()
	meet(20, 27)
	talk(22, 10)
	fight(3)
	meet(20, 27)
	check(f.s.order == [1, 2, 3, 7], "Chen Deng")
	equip()
	shop(25, 5, [[94, 7, 4]])
	go(21, 29)
	fight(4)
	check(f.s.order == [1, 7], "split")
	here("兄弟离散")


func north_to_jizhou():
	go(346, 83)
	city("0A")
	go(21, 21)
	from_teacher()


func from_teacher():
	meet(8, 3)
	check(c.roster.carries(c.Chapter.LETTER), "letter")
	go(8, 14)
	walk(D)
	go(25, 30)
	go(356, 93)
	go(22, 18)
	go(358, 78)
	ferry(U)
	check(cell() == Vector2i(286, 72), "Hebei")
	go(320, 29)
	go(5, 15)
	go(319, 20)
	city("10")


func shop(x: int, y: int, items: Array, arms := false):
	if stop:
		return
	go(x, y)
	city("V08-12-41" if arms else "S41-10")
	var px := 8 if arms else 6
	go(px, 7)
	facing(U)
	action()
	if stop:
		return
	check(f.current.get("id") == "offers" and f.pages[0].pos == 0, "shop")
	for req in items:
		if stop:
			return
		var k := int(req[0])
		var id := 0 if arms else int(req[1])
		var count := int(req[2]) if req.size() > 2 else 1
		# 额外的铠甲和盾牌按结余购买，保证固定的开荒装备和旅费。
		if arms and k in [40, 41, 42, 47, 52, 53, 75]:
			count = clampi((f.s.gold - 2000) / maxi(army.item(k).price, 1), 0, count)
		var old: int = f.s.gold
		for i in count:
			if stop:
				return
			var j: int = f.current.extra.goods.find(k)
			check(j >= 0, "goods " + str(k))
			select(j)
			check(f.current.get("id") == "members", "shop recipient " + str(k) + " " + f.info)
			if stop:
				return
			# 军械需先交给有空位的武将，药品仍优先交给指定队员。
			if arms or not army.can_carry(id, k):
				for other in f.s.order:
					if other != army.LADY and army.can_carry(other, k):
						id = other
						break
			check(id in f.current.extra.ids, "available pack for " + army.item(k).name)
			if stop:
				return
			select(f.current.extra.ids.find(id))
			check(f.current.get("id") == "confirm", "purchase confirmation " + str(k) + " " + f.info)
			if stop:
				return
			if arms:
				check(
					f.current.extra.get("equipment", false) and f.current.rows == ["是", "否"],
					"equipment question"
				)
				if stop:
					return
				select(1)
				var received: Array = army.bag(id)
				check(not received.is_empty() and received.back()[0] == k, "weapon delivered to buyer")
				if stop:
					return
				# 用道具栏的“放入辎重”处理这件新购装备，随后全队按原顺序统一换装。
				check(army.move_item(received, received.size() - 1, 0).ends_with("已放入辎重"), "store purchase")
			else:
				key(KEY_Z)
				if f.current.extra.get("bought", 0) > 0:
					key(KEY_X)
			check(f.current.get("id") == "offers", "return to offers " + str(k) + " " + f.info)
		check(f.s.gold == old - int(army.item(k).price) * count, "buy " + army.item(k).name + " " + f.info)
	key(KEY_X)
	go(px, 14)
	walk(D)
	equip()


func bag_index(id: int, k: int) -> int:
	return army.bag_index(id, k)


func use_pack(id: int, k: int, target := 0):
	if stop:
		return
	check_field()
	var j := bag_index(id, k)
	check(j >= 0, "missing " + str(k))
	if not stop:
		trace("item", army.use_item(id, j, target if target else id, app.index < 2))


func ji_inn():
	go(15, 22)
	inn()
	go(10, 10)
	if c.code == "S41-6":
		walk(D)
	city("10")


func baima():
	go(16, 8)
	city("16")
	offer_after_talk(7, 5, 0x64)
	check(f.s.order == [1, 7, 32], "Yan Liang after Chen Deng")
	for id in [32, 33]:
		if stop:
			return
		go(7, 30)
		ji_inn()
		if id == 32 and f.s.gold >= 1000:
			shop(23, 18, [[19], [9, 0, 2], [45, 0, 2]], true)
		equip()
		go(15, 29)
		go(320, 29)
		go(7, 30)
		go(286, 72)
		ferry(D)
		if id == 32:
			advise(7)
			go(306, 95)
			fight(6)
			revive()
			if not stop and army.standing(7):
				advise(7)
			recover()
			go(304, 106)
			fight(7)
		# 白马坡的剧情以颜良或文丑在本战倒下为条件。前哨战已阵亡就先用随身招魂丹。
		if not stop and not army.standing(id):
			revive()
		go(304, 114)
		fight(8)
		check(cell() == Vector2i(319, 21) and f.s.order == [1, 7], "scripted retreat")
		go(319, 20)
		go(16, 8)
		meet(7, 5)
		if id == 32:
			meet(9, 5)
	city("19")
	check(c.view == "guan" and f.s.order == [2], "Guan Yu")
	meet(3, 3)
	equip()
	advise(2)
	if detail:
		print("GUAN ", army.stats(2), " ", army.bag(2), " ", f.s.armory)
	go(9, 15)
	meet(15, 27)
	go(15, 29)


func hu_hua(letter := true):
	go(258, 86)
	go(23, 19)
	meet(6, 3)
	if letter:
		meet(6, 3)
	check(c.roster.carries(0x70) == letter, "Hu family letter")
	go(9, 15)
	go(24, 30)


func passes():
	go(255, 103)
	fight(9)
	recover()
	go(257, 118)
	fight(10)
	recover()
	go(274, 123)
	pages()
	city("1A")


func leave_temple():
	fight(11)
	recover()
	go(7, 15)
	go(23, 29)
	go(279, 108)
	pages()
	check_field()
	check(cell() == Vector2i(5, 5) and app.facing[0] == Vector2.UP, "Hu Ban finishes the welcome")


func visit_zhou():
	talk(22, 24)
	yes()


func part2():
	baima()
	hu_hua()
	passes()
	select(1)
	leave_temple()
	meet(6, 5)
	check(
		(
			not c.roster.carries(0x70)
			and f.s.flags.get("hu_letter_used", false)
			and c.step == c.Two.Step.XINGYANG
		),
		"Hu Ban received letter"
	)
	go(5, 23)
	check(c.step == c.Two.Step.QIN_QI and not c.Two.won(f.s.flags, 12), "left without staying")
	go(280, 93)
	fight(13)
	recover()
	go(280, 91)
	ferry(U)
	go(296, 48)
	fight(14)
	recover()
	go(296, 48)
	fight(15)
	if not f.s.members.has("12"):
		go(296, 48)
		visit_zhou()
	check(f.s.members.has("12"), "Zhou Cang")
	if c.code == "06":
		go(23, 26)
	go(353, 35)
	pages()
	check(app.people.by_role(248) != null, "Cai Yang")
	talk(350, 36)
	fight(17)
	go(353, 35)
	meet(26, 13)
	meet(27, 13)
	equip()
	go(26, 21)
	go(320, 29)
	go(7, 21)
	meet(3, 2)
	city("20")
	check(f.s.order == [1, 7, 9], "Guan Ping delivered message")
	trace("arrival", "关平送信", true)
	go(5, 10)
	go(16, 8)
	meet(7, 5)
	go(7, 30)
	meet(15, 27)
	go(15, 29)
	fight(18)
	go(320, 29)
	go(7, 21)
	meet(3, 2)
	go(6, 2)
	meet(11, 8)
	trace("arrival", "关周归队", true)
	meet(13, 8)
	trace("arrival", "张赵归队", true)
	go(14, 10)
	meet(3, 2)
	check(f.s.flags.get("guan_ping_adopted", false), "adoption")
	equip()
	go(8, 14)
	go(7, 30)
	pages()
	city("21")


func advise(id: int):
	if stop or f.s.advisor == id:
		return
	check_field()
	f.open_commands()
	select(1)
	select(1)
	select(f.s.order.find(id))
	check(f.s.advisor == id, "appoint " + str(id))
	f.close()


func magic(k: int, target: int):
	if stop:
		return
	check_field()
	f.open_commands()
	select(4)
	select(1 if k in range(21, 31) else 0)
	if stop:
		return
	check(f.current.id == "magic" and k in f.current.extra.spells, "spell " + str(k))
	if stop:
		return
	select(f.current.extra.spells.find(k))
	if stop:
		return
	if f.current.get("id", "") == "members":
		select(f.current.extra.ids.find(target))
	if detail:
		print("SPELL ", f.info)
	f.close()


func recover(ratio := .98):
	if stop or ui.busy() or not f.s.advisor:
		return
	var advisor: int = f.s.advisor
	for k in army.skills(advisor, true):
		if k < 16 or k > 20:
			continue
		for id in f.s.order:
			if id == army.LADY:
				continue
			for t in 15:
				var old: int = army.member(id).hp
				if (
					stop
					or not old
					or army.available() < army.spell(k).cost
					or old >= army.maximum(id) * ratio
				):
					break
				magic(k, id)
				check(army.member(id).hp > old, "restore troops")


func outside_hall():
	go(23, 29)
	if c.code == "21":
		walk(D)


func leave_jing():
	city("1C")
	go(31, 29)


func enter_jing():
	go(237, 159)
	city("1C")
	go(32, 7)
	city("21")


func cottage():
	go(287, 151)
	city("0F")
	go(29, 23)
	city("S45-6")


func leave_cottage():
	go(4, 14)
	city("0F")
	go(31, 59)
	if c.code == "0F":
		walk(D)


func old_xinye():
	go(233, 140)
	city("1D")
	if c.step == c.Three.Step.SHAN_FU:
		var guest: Vector2i = c.Three.Xu.STREET
		check(not busy() and app.people.by_role(256) != null, "Shan Fu awaits a conversation in the street")
		talk(guest.x, guest.y)
		check(f.current.get("title", "") == c.Three.Xu.HORSE_QUESTION, "only the horse decision")
		select(1)
		pages()
		check(
			f.s.order.count(256) == 1 and f.s.flags.get("yiji_report", false),
			"Xu Shu joins after refusing to give away Dilu"
		)
	else:
		go(14, 9)
		city("22")
		talk(8, 6)
		check(f.s.flags.get("xu_recommended", false), "Xu Shu recommends Kongming")
		go(7, 14)
		if c.code == "22":
			walk(D)
	check(not busy() and not app.people.by_role(256), "no extra guest or prompt")
	go(15, 29)


func march_to_vanguard():
	outside_hall()
	shop(35, 24, [[19, 0, 3], [29], [38, 0, 2], [46, 0, 3]], true)
	advise(1)
	leave_jing()
	for row in [[252, 167, 19, 21, 30], [268, 173, 20, 21, 45], [280, 179, 21, 23, 30]]:
		if stop:
			return
		go(row[0], row[1])
		fight(row[2])
		recover(.7)
		go(row[3], row[4])
	enter_jing()
	meet(23, 5)
	outside_hall()
	xu_inn_jing()
	leave_jing()
	go(233, 140)
	pages()
	city("1D")
	go(15, 29)
	enter_jing()
	meet(10, 4)
	go(23, 18)
	pages()
	check(f.s.flags.get("raid_warned", false), "Yi Ji arrives")
	go(5, 3)
	walk(L)
	walk(L)
	city("11")
	go(49, 17)
	go(24, 19)
	go(1, 17)
	city("00")
	check(ui.mode == ui.Mode.APPROACH, "Tanxi starts outside the tunnel")
	pages()
	check(c.step == c.Three.Step.SIMA1 and cell() == c.Three.TANXI_LANDING, "land west of Tanxi")
	go(226, 160)
	go(9, 21)
	meet(12, 3)
	meet(12, 3)
	go(8, 14)
	go(16, 22)
	# 提前探访也不应见到诸葛均、触发荐贤或消耗一次拜访。
	cottage()
	check(
		not app.people.by_role(269) and not app.people.by_role(8) and not busy(),
		"no early introduction at Longzhong"
	)
	leave_cottage()
	check(
		not f.s.flags.get("kongming_first", false) and c.step == c.Three.Step.SHAN_FU,
		"passing the cottage does not count as a visit"
	)
	old_xinye()
	recover(.8)
	go(217, 161)
	city("05")
	talk(11, 44)
	fight(22)


func before_bowang():
	march_to_vanguard()
	go(64, 9)
	old_xinye()
	cottage()
	for visit in 2:
		meet(12, 4)
		go(4, 14)
		city("0F")
		go(29, 24)
		go(29, 23)
		city("S45-6")
	talk(3, 4)
	select(1)
	pages()
	city("3F")
	check(f.s.flags.get("sword_seal", false), "orders")
	talk(7, 6)
	check(not busy() and "".join(ui.pages).contains("博望坡"), "Liu Bei prior to battle")
	go(7, 14)
	go(15, 29)
	equip()
	recover(.85)
	go(217, 161)
	city("05")


func to_bowang():
	before_bowang()
	talk(39, 9)
	fight(23)
	city("05")
	check(f.s.order == [8, 11, 2, 3, 9, 12] and not app.people.by_role(138), "Bowang remains on field")


func return_to_xinye():
	go(64, 9)
	city("00")
	go(233, 140)
	city("3B")
	go(14, 9)
	city("3F")
	check(
		not busy() and app.people.by_role(1) != null and not app.people.by_role(272), "Liu Bei awaits report"
	)


func part3():
	to_bowang()
	return_to_xinye()
	talk(7, 6)
	check(c.step == c.Three.Step.COMPLETE and f.s.order == [11, 2, 3, 9, 12, 1], "Bowang over")


func xu_inn_jing():
	go(25, 24)
	inn()
	go(10, 10)
	if c.code == "S41-6":
		walk(D)
	city("1C")


func revive():
	if stop or busy():
		return
	for unit in f.s.order:
		if unit == army.LADY or army.standing(unit):
			continue
		var donor := 0
		var fallen := 0
		var receiver := 0
		for id in f.s.order:
			if id == army.LADY:
				continue
			if not army.standing(id):
				if bag_index(id, 98) >= 0:
					fallen = id
			elif bag_index(id, 98) >= 0:
				donor = id
				break
			elif not receiver and army.can_carry(id, 98):
				receiver = id
		if not donor and fallen and receiver:
			# 只有阵亡者带药时，从随身菜单转交一颗。不能让阵亡者自己下令。
			f.open_commands()
			select(f.current.rows.find("道具"))
			select(f.s.order.find(fallen))
			select(f.current.rows.find(army.item(98).name))
			select(f.current.rows.find("转交"))
			select(f.current.extra.ids.find(receiver))
			if f.current.id == "item_count":
				select(0)
			check(bag_index(receiver, 98) >= 0, "transfer pill from fallen officer")
			f.close()
			if stop:
				return
			donor = receiver
		if donor:
			use_pack(donor, 98, unit)
			check(army.standing(unit), "revive by living donor")
			f.update_walk()


func stay(x: int, y: int):
	go(x, y)
	city("S41-6")
	inn()
	go(10, 10)
	if c.code == "S41-6":
		walk(D)


func enter_jiangxia():
	go(247, 202)
	go(14, 14)
	city("50")


func exit_jiangxia():
	go(23, 30)
	city("38")
	go(15, 29)


func enter_chai():
	go(311, 228)
	city("37")
	go(22, 8)
	city("3A")


func leave_chai():
	go(7, 30)
	city("37")
	go(24, 44)


func reach_changban():
	go(7, 14)
	go(15, 29)
	revive()
	advise(1)
	recover(.8)
	go(237, 159)
	if army.member(2).hp == 0:
		shop(41, 7, [[98, 1]])
		revive()
	stay(25, 24)
	go(32, 7)
	meet(10, 4)
	meet(14, 5)
	outside_hall()
	leave_jing()
	go(233, 140)
	go(14, 9)
	talk(6, 6)
	check(not busy() and not app.people.by_role(256), "Xu Shu comes straight to the party")
	city("3B")


func part4(ask_first := true):
	reach_changban()
	talk(8, 23)
	fight(-2)
	talk(c.Four.Changban.MI_AT.x, c.Four.Changban.MI_AT.y)
	fight(-3)
	go(15, 29)
	talk(240, 140)
	check(f.s.order == [11, 3] and ui.mode == ui.Mode.ENCOUNTER, "Zhao and Zhang meet Wen Ping")
	fight(-4)
	check(f.s.order == [11, 3] and not busy() and f.s.flags.changban.crossed, "bridge falls after victory")
	go(247, 202)
	city("38")
	check(not busy() and not app.people.by_role(2), "no extra Guan Yu at Jiangxia gate")
	talk(15, 23)  # 城南复命
	check(not busy() and not f.s.flags.has("changban"), "rejoin directly after reporting to Liu Bei")
	advise(8)
	recover(.8)
	go(14, 14)
	city("50")
	meet(10, 4)
	meet(23, 5)
	go(23, 30)
	city("38")
	equip()
	advise(8)
	shop(25, 16, [[98, 2, 6]])
	var shields: int = clampi((f.s.gold - 1600) / 1000, 0, 3)
	shop(3, 11, [[14], [52, 0, shields], [38, 0, 2]], true)
	revive()
	stay(19, 22)
	go(15, 29)
	go(233, 140)
	fight(24)
	revive()
	go(233, 140)
	go(14, 9)
	meet(8, 6)
	go(7, 14)
	go(15, 29)
	enter_jiangxia()
	meet(24, 5)
	go(23, 30)
	revive()
	stay(19, 22)
	go(15, 29)
	recover(.8)
	go(237, 159)
	fight(25)
	revive()
	enter_jiangxia()
	meet(24, 5)
	check(238 in f.s.order + f.s.reserve, "Lu Su")
	meet(23, 5)
	meet(23, 5)
	exit_jiangxia()
	recover(.87)
	go(245, 209)
	ferry(D)
	if ask_first:
		enter_chai()
		for a in [[7, 5], [9, 7], [5, 9], [5, 7]]:
			meet(a[0], a[1])
		go(7, 30)
	else:
		go(311, 228)
	check(f.s.flags.get("arrows_heard", false) == ask_first, "only actual talk with Zhang Zhao counts")
	revive()
	stay(29, 37)
	go(24, 44)
	go(360, 222)
	go(35, 4)
	meet(8, 4)
	go(7, 10)
	go(15, 7)
	check(f.s.flags.get("heard_island", false), "hear of island")
	go(304, 218)
	ferry(U)
	go(58, 325)
	go(40, 59)
	go(73, 298)
	go(144, 13)
	recover(.82)
	go(76, 294)
	fight(27)
	meet(76, 287)
	check(c.roster.carries(0x71), "book")
	go(76, 298)
	go(17, 15)
	go(58, 330)
	ferry(D)
	go(311, 228)
	if ask_first:
		talk(20, 22)
		check_field()
		check(
			f.s.flags.get("powder_heard", false) and c.actions.is_empty(),
			"first ask the resident how to make gunpowder"
		)
	inspect(20, 21)
	revive()
	stay(29, 37)
	go(24, 44)
	go(374, 186)
	city("2A")
	inspect(102, 42)
	check(c.roster.carries(0x72), "saltpeter")
	go(0, 9)
	walk(L)
	go(311, 228)
	check(f.s.flags.get("powder_heard", false) == ask_first, "walking past the tree is not a conversation")
	if not ask_first:
		talk(20, 22)
		check_field()
		check(
			(
				c.actions.is_empty()
				and "\f".join(ui.pages) == c.text_for("258")
				and c.roster.carries(0x72)
				and c.roster.carries(0x73)
			),
			"both ingredients, first meeting ends at #258"
		)
	talk(20, 22)
	check(f.current.get("extra", {}).get("items", []) == [0x72, 0x73], "both ingredients on return")
	respond()
	check(c.roster.carries(0x74), "gunpowder")
	revive()
	stay(29, 37)
	go(24, 44)


func face_obstacle(d: Vector2i, item: int):
	if stop:
		return
	var at := cell()
	walk(d)
	check_field()
	check(cell() == at and c.roster.carries(item), "blocked tile without item prompt " + str(item))
	action()
	check(f.current.get("extra", {}).get("items", []) == [item], "use after examining " + str(item))


func defeat_cai_mao():
	go(304, 218)
	ferry(U)
	go(217, 161)
	go(5, 60)
	go(215, 164)
	recover()
	face_obstacle(D, 0x74)
	yes()
	go(203, 168)
	fight(26)


func enter_xiangyang_after_fight():
	go(203, 168)
	revive()
	stay(23, 13)
	shop(21, 20, [[10], [20, 0, 3], [30], [15], [39, 0, 4], [52, 0, 2]], true)


func collect_arrows():
	go(8, 20)
	go(7, 3)
	inspect(10, 8)
	check(c.roster.carries(0x75), "arrows")
	go(7, 3)
	go(23, 30)


func return_from_xiangyang():
	go(31, 14)
	go(217, 162)
	go(64, 9)
	go(245, 209)
	ferry(D)
	enter_chai()
	check_field()


func part5(ask_first := true):
	defeat_cai_mao()
	enter_xiangyang_after_fight()
	collect_arrows()
	return_from_xiangyang()
	check(f.s.flags.get("arrows_heard", false) == ask_first, "no implicit request for arrows")
	if not ask_first:
		talk(9, 7)
		check_field()
		check(
			c.actions.is_empty() and "\f".join(ui.pages) == c.text_for("23b") and c.roster.carries(0x75),
			"first meeting ends at Zhang Zhao's #23B"
		)
	talk(9, 7)
	check(f.current.get("extra", {}).get("items", []) == [0x75], "offer arrows on revisit")
	respond()
	meet(7, 5)
	leave_chai()
	go(304, 218)
	ferry(U)
	go(226, 160)
	go(9, 21)
	meet(12, 3)
	go(8, 14)
	go(16, 22)
	go(245, 209)
	ferry(D)
	go(343, 268)
	city("27")
	go(10, 4)
	go(42, 46)
	walk(D)
	inspect(42, 48)
	go(42, 46)
	go(58, 58)
	walk(D)
	walk(D)
	city("00")
	go(332, 272)
	go(27, 7)
	meet(11, 3)
	go(4, 14)
	go(24, 15)
	go(345, 270)
	city("27")
	walk(U)
	go(10, 4)
	walk(U)
	go(10, 0)
	walk(U)
	city("00")
	enter_chai()
	meet(7, 5)
	check(c.step == c.Four.Step.RED, "Chibi prepared")
	go(7, 30)
	revive()
	stay(29, 37)
	go(24, 44)
	check(113 not in f.s.key_items and bag_index(8, 113) >= 0, "Kongming carries the secret book")


func ready_chibi():
	# $96A2 不会把第六位的军师调到首席。登船前从实际菜单换军师并排队。
	first(8)
	advise(11)
	check(
		f.s.order[0] == 8 and f.s.advisor == 11 and bag_index(8, 113) >= 0,
		"Kongming leads with the secret book available"
	)
	go(304, 218)


func part6():
	ready_chibi()
	ferry(U)
	fight(28)
	fight(29)
	fight(30)
	fight(31)
	var before := [f.s.xp, f.s.gold]
	fight(32)
	check(before == [f.s.xp, f.s.gold], "no rewards for Hua Rong dialogue")
	check(c.code == "50" and f.s.chapter == 5, "Huarong trial")
	check(not f.s.advisor and not f.s.form, "Huarong remuster does not appoint an adviser")
	if 8 in f.s.order:
		advise(8)


func greet(slot: int, answer := true):
	if stop:
		return
	for attempt in 12:
		var a = app.people.active.filter(func(i): return i.id == slot)
		check(not a.is_empty(), "speaker " + str(slot))
		if stop:
			return
		var to := Vector2i(a[0].cell / 16)
		go(to.x, to.y, true)
		if stop:
			return
		# 走到对方面前的途中可能有读档，场景实例会重建。
		var speaker = app.people.look(app, app.pos, app.facing[0])
		if speaker and speaker.id == slot:
			action()
			if answer:
				respond()
			return
	check(false, "moving speaker " + str(slot))


func sail(n: int):
	if stop:
		return
	var a: Vector2i = c.ferry.source(n)
	go(a.x, a.y)
	check(cell() == a, "port " + str(n))
	if not stop:
		ferry(Vector2i(c.ferry.outward[a]))


func approach_fan():
	go(23, 30)
	greet(220)
	stay(19, 22)
	advise(8)
	equip()
	go(15, 29)
	go(233, 140)
	greet(243)
	go(15, 29)
	go(237, 159)
	fight(37)
	revive()
	recover(.88)
	go(237, 159)
	go(32, 7)
	inspect(23, 6)
	go(23, 30)
	stay(25, 24)
	go(31, 29)
	go(217, 161)
	go(5, 60)
	go(203, 168)
	check(c.roster.carries(0x76) and f.s.flags.get("tally_shown", false), "兵符在手，正常入城")
	fight(35)
	revive()
	recover()
	go(31, 14)
	sail(14)
	go(189, 262)
	fight(36)
	revive()
	stay(7, 24)
	go(9, 29)
	go(247, 247)
	fight(38)
	fight(40)
	go(247, 247)
	go(17, 0)
	go(241, 230)


func to_fan():
	approach_fan()
	fight(41)
	go(247, 247)


func fetch_stratagem():
	go(25, 11)
	facing(U)
	action()
	go(25, 5)
	greet(79)
	go(5, 14)
	check(
		0x77 not in f.s.key_items and f.s.order.any(func(id): return bag_index(id, 0x77) >= 0),
		"one party member carries the bag"
	)


func part7():
	to_fan()
	fetch_stratagem()
	# 南郡和吕布夺城不发战果。樊城第一次交手后先救治持锦囊的部将。
	if not f.fight.jp_orders:
		revive()
		recover(.88)
	elif army.standing(2) and army.member(2).hp * 2 < army.maximum(2):
		# 锦囊可能由关羽自己保管。先补兵，以免首轮被击倒、无人能开锦囊。
		recover(.50)
	go(17, 0)
	go(241, 230)
	fight(42)
	# 抵达樊城时关羽可能已经在前一战阵亡。按原卡先检查锦囊无效的撤退出口，
	# 保留锦囊，通过行军菜单复活关羽，再重新进城。不能跳过关羽在阵这一条件。
	if not stop and f.fight.ended == "withdraw" and not army.standing(2):
		check(
			c.code in ["00", "01"] and c.roster.carries(0x77) and not f.s.flags.get("fan_taken", false),
			"bag retained for fallen Guan"
		)
		if f.s.advisor and 52 in army.skills(f.s.advisor, true) and army.available() >= army.spell(52).cost:
			magic(52, 2)
		else:
			revive()
		check(army.standing(2), "revive Guan before lure")
		recover(.85)
		go(241, 230)
		fight(42)
	fight(43)
	fight(44)


func cave(east := true):
	go(260 if east else 266, 233)
	city("51")
	go(47 if east else 0, 17)
	walk(R if east else L)


func ma_home(report := false):
	go(274, 229)
	go(23, 21)
	greet(81)
	go(8, 4)
	if not report:
		greet(82)
		greet(83)
	else:
		pages()
	go(9, 14)
	walk(D)
	go(23, 30)


func contact(x: int, y: int, group: int):
	go(x, y)
	fight(group)
	revive()
	recover(.93)


func guard(x: int, y: int, group: int):
	go(x, y, true)
	action()
	fight(group)
	revive()
	recover(.93)


func arrive_south():
	go(241, 230)
	city("44")
	shop(19, 24, [[98, 2, 7]])
	shop(3, 24, [[53, 0, 5], [47, 0, 4]], true)
	revive()
	stay(9, 24)
	go(15, 29)
	cave()
	ma_home()


func lingling():
	contact(291, 245, 45)
	revive()
	recover()
	contact(297, 256, 46)


func guiyang(rest_here := false):
	# 普通等级连打零陵、桂阳，进攻前从原有计策中补兵。
	if f.s.level < 99:
		if f.s.flags.get("done_46", false) and c.code in ["00", "01"] and army.available() < 32:
			go(297, 256)
			city("43")
			revive()
			stay(17, 22)
			go(11, 29)
		revive()
		recover()
	guard(297, 283, 47)
	var former: int = f.s.advisor
	go(297, 283)
	fight(48)
	check(
		f.s.advisor == (0 if former == 8 else former) and not f.s.form,
		"Guiyang relief follows the FC adviser slots"
	)
	# 玩家在会合后从队伍菜单重新任命，剧情本身不任命军师。
	if former == 8:
		advise(8)
	greet(505)
	revive()
	recover()
	go(7, 30)
	if rest_here:
		stay(25, 22)
	go(14, 29)


func wuling():
	go(240, 303)
	greet(251)
	go(32, 5)
	go(261, 294)
	go(13, 35)
	facing(U)
	action()
	fight(49)
	revive()
	recover()
	go(12, 22)
	# 先取武陵时第 49 战直接接对白，少买一把钢枪，给钢刀和住宿留钱。
	shop(17, 16, [[21, 0, 3 if f.s.gold >= 6500 else 2], [31], [40, 0, 5]], true)
	revive()
	stay(15, 20)
	go(13, 44)
	walk(D)


func changsha(rest_here := false):
	guard(217, 288, 50)
	contact(217, 288, 51)
	go(217, 288)
	greet(286)
	go(23, 22)
	greet(207)
	go(8, 14)
	go(7, 29)
	go(184, 281)
	go(4, 3)
	go(22, 2)
	inspect(18, 4)
	go(20, 3)
	go(2, 4)
	go(47, 3)
	walk(R)
	go(217, 288)
	go(23, 22)
	greet(207)
	go(8, 14)
	if rest_here:
		revive()
		stay(9, 22)
	go(7, 29)


func part8():
	arrive_south()
	lingling()
	guiyang()
	wuling()
	changsha()


func part9():
	# 长沙取弓归还后先住店，再回马家报信。
	if f.s.level < 99:
		if cell() == Vector2i(217, 288):
			walk(D)
		go(217, 288)
		city("45")
		revive()
		stay(9, 22)
		go(7, 29)
	ma_home(true)
	contact(297, 283, 52)
	if f.s.level < 99:
		go(297, 283)
		city("46")
		revive()
		stay(25, 22)
		go(14, 29)
	contact(291, 245, 53)
	contact(297, 256, 55)
	cave(false)
	go(247, 247)
	stay(11, 22)
	go(17, 29)
	sail(15)
	go(217, 162)
	go(64, 9)
	go(233, 140)
	go(23, 11)
	meet(7, 5)
	greet(454)
	greet(453)
	check(f.s.flags.get("alliance_done", false) and 8 not in f.s.order, "Jingzhou alliance")


func part10():
	go(7, 30)
	check(c.chapter == 6, "six")
	advise(13)
	if f.s.order.any(func(id): return not army.standing(id)):
		shop(17, 33, [[98, 2, 7]])
		revive()
	stay(17, 37)
	go(24, 44)
	go(226, 160)
	go(9, 21)
	meet(12, 3)
	go(8, 14)
	go(16, 22)
	go(217, 161)
	go(5, 60)
	go(203, 168)
	go(7, 7)
	meet(12, 3)
	go(8, 14)
	go(31, 14)
	go(169, 159)
	go(22, 14)
	meet(8, 11)
	fight(56)
	meet(8, 11)
	go(9, 30)
	go(5, 75)
	go(203, 168)
	go(7, 7)
	meet(12, 3)
	city("92")
	meet(8, 5)
	meet(8, 5)
	meet(7, 5)
	meet(8, 5)
	go(7, 30)
	advise(15 if 15 in f.s.order else 13)
	stay(17, 37)
	go(24, 44)
	go(217, 161)
	go(5, 60)
	go(150, 157)
	go(4, 25)
	go(12, 25)
	offer_after_talk(23, 7, 0x7a)
	inspect(24, 4)
	var guard = app.people.by_role(75)
	check(
		guard != null and guard.cell == Vector2(23.5, 7.5) * 16 and guard.face == Vector2.UP,
		"Meng Da returns to the passage"
	)
	meet(23, 7)
	go(14, 10)
	go(4, 25)
	go(41, 30)
	go(217, 162)
	go(64, 9)
	go(233, 140)
	go(23, 11)
	meet(7, 5)
	check(f.s.order == [15, 3] and not f.s.advisor, "two enter Shu without an adviser")
	advise(15)
	go(7, 30)
	shop(17, 33, [[98, 3, 7]])
	shop(29, 37, [[54, 0, 3], [11, 0, 2]], true)
	stay(17, 37)
	go(24, 44)
	go(217, 161)
	go(5, 60)
	meet(163, 179)
	equip()
	go(163, 180)
	sail(16)
	go(119, 161)
	go(14, 11)
	meet(7, 5)
	check(f.s.flags.get("liu_done", false), "Liu Zhang")


func to_wang():
	go(7, 30)
	go(15, 29)
	go(134, 145)
	go(25, 4)
	meet(13, 3)
	go(5, 14)
	go(25, 15)
	inspect(137, 125)
	city("54")
	go(14, 55)
	go(54, 38)
	go(54, 30)
	go(25, 23)
	go(59, 8)
	inspect(61, 2)
	check(c.roster.carries(0x7b), "blood letter")
	go(43, 8)
	go(25, 23)
	go(54, 24)
	go(54, 30)
	go(54, 38)
	go(30, 55)
	go(40, 53)
	go(134, 145)
	go(25, 4)
	meet(13, 3)
	go(5, 14)
	go(25, 15)
	if not f.fight.jp_orders or f.s.level < 99:
		# 过了景帝陵，先回涪水补足军师施计所需的谋略。
		go(119, 161)
		stay(9, 20)
		go(15, 29)
	go(119, 123)
	meet(7, 26)
	fight(57)
	meet(6, 26)
	meet(7, 26)
	equip()
	revive()
	advise(15)
	stay(9, 23)
	go(7, 29)
	contact(114, 112, 58)
	go(114, 112)
	if not f.s.advisor:
		revive()
		advise(15)
	stay(17, 6)
	go(13, 14)
	go(119, 110)
	go(79, 21)
	walk(R)
	revive()
	recover()
	contact(114, 99, 59)
	go(114, 99)


func part11():
	to_wang()
	go(7, 6)
	meet(6, 2)
	check(f.s.flags.get("wang_done", false), "Wang Ping")
	go(9, 15)
	stay(11, 19)
	go(7, 29)
	contact(119, 82, 62)
	go(15, 29)
	respond()
	check(f.s.flags.get("yang_invited", false), "invitation")


var focus_order := {}


func order_tactics(heal := true):
	var b = f.fight
	var mp: int = b.available_tp()
	if (
		(b.fixed in [90, 92, 93, 112, 122, 123, 124] or (b.fixed == 114 and wei_retry))
		and bag_index(f.chosen.id, 98) >= 0
		and b.live(0).size() < b.sides[0].size()
		and not b.plans.values().any(func(p): return p.k == 98)
	):
		var j := bag_index(f.chosen.id, 98)
		select(4 if f.current.id == "battle" else 3)
		select(j)
		if stop:
			return
		check(f.current.id == "target", "revival menu")
		if stop:
			return
		select(f.current.extra.units.find_custom(func(u): return not b.fielded(u)))
		return
	if (
		b.fixed in [122, 123, 124]
		and mp < (56 if b.fixed == 123 else 130)
		and bag_index(f.chosen.id, 97) >= 0
	):
		var j := bag_index(f.chosen.id, 97)
		select(4 if f.current.id == "battle" else 3)
		select(j)
		check(f.current.id in ["action", "play"], "智复丹直接作用于全军谋略")
		return
	var skills: Array = b.tactics()
	var ally: Array = b.live(0)
	var injured: int = ally.filter(func(u): return u.hp * 5 < u.max_hp * 3).size()
	var done = b.plans.values().filter(func(row): return row.action == "spell").map(func(row): return row.k)
	var art := 0
	var which := -1
	var ma_chao: bool = b.fixed == 57 and not b.jp_orders
	# 襄阳有两位将领能用铜仙计，优先逐个击破，避免同时分摊法术和兵力。
	var focus := 0
	var targets_by_battle := {
		26: [42, 40, 41, 37, 46],
		51: [70, 69, 68, 72, 71],
		58: [126, 125, 128, 130, 252],
		59: [133, 127],
		62: [119, 120, 131],
		81: [81, 88, 90, 89, 91],
		83: [78, 90, 76, 89, 77],
		100: [186, 191, 179, 176, 252],
		90: [137, 192, 206, 207, 184],
		92: [197, 173, 200, 210],
		98: [152, 217, 203, 154, 155],
		107: [191, 179, 186, 176],
		108: [170, 215, 194, 146]
	}
	# 涪水首轮等孔明援军，绵竹次轮让火攻清残兵。主将出击，其余人防守。
	if b.fixed in [67, 80] and not b.jp_orders:
		targets_by_battle[b.fixed] = [76, 81, 96, 77] if b.fixed == 67 else [81, 89]
		if b.round_no == (1 if b.fixed == 67 else 2) and f.current.id == "action":
			select(4)
			return
	# 反落雷后优先处理司马懿和会施完复计的夏侯威。
	if b.fixed == 117 and not b.jp_orders:
		targets_by_battle[117] = [177, 223, 246, 247]
	# 吕凯等人可用叛离计，让满级队优先压制这些施计者。
	if b.fixed == 81 and (b.jp_orders or "--max-flow" in opts):
		targets_by_battle[81] = [89, 90, 88, 91, 81] if b.jp_orders else [91, 89, 90, 88, 81]
	targets_by_battle.merge(focus_order, true)
	if b.fixed in targets_by_battle:
		for id in targets_by_battle[b.fixed]:
			focus = b.live(1).find_custom(func(u): return u.id == id)
			if focus >= 0:
				break
		focus = maxi(0, focus)
	# 法正任军师时让高智武将分别牵制援军，其余人掩护和治疗。
	var ambush_targets := {114: [226, 223, 219, 193], 118: [153, 204, 222, 189, 171], 122: [226, 221, 252]}
	if not b.jp_orders or f.s.level < 99:
		ambush_targets[90] = [137, 192, 206, 207, 184]
		ambush_targets[98] = [152, 217, 203, 154, 155]
		ambush_targets[100] = [186, 191, 179, 176, 252]
		ambush_targets[108] = [146, 194, 170, 215]
		ambush_targets[119] = [193, 171, 252]
		ambush_targets[120] = [220, 219, 225, 252]
		ambush_targets[121] = [223, 161, 252]
		if b.fixed == 124:
			ambush_targets[124] = [219, 220, 252]
	if b.fixed in [109, 110] and f.s.level < 99:
		# 兵力不足时先牵制典韦、许褚，再集中兵力对付曹操和荀彧。
		ambush_targets[b.fixed] = [175, 151, 195, 140, 135]
	# 默认固定战中先解掉叛离、缚杀和敌人的免击，再压制施计者。只通过正常战斗菜单下令。
	if not b.jp_orders and b.fixed in [81, 90, 100, 123, 124] and f.chosen.iq >= 160 and 34 in skills:
		if (
			34 not in done
			and mp >= army.spell(34).cost
			and (ally.any(func(u): return b.controlled(u)) or b.buffs[1].has(32) or b.buffs[1].has(33))
		):
			art = 34
		elif 48 in skills and 48 not in done and mp >= army.spell(48).cost and b.buffs[1].form in [8, 9]:
			art = 48
		elif 33 in skills and 33 not in done and not b.buffs[0].has(33) and mp >= army.spell(33).cost:
			art = 33
	if art != 0:
		pass
	elif b.fixed in ambush_targets:
		if mp >= 16 and 35 in skills and f.chosen.iq >= 180:
			for tgt in ambush_targets[b.fixed]:
				var ix: int = b.live(1).find_custom(func(u): return u.id == tgt)
				if ix < 0 or b.plans.values().any(func(p): return p.k == 35 and p.target == b.live(1)[ix]):
					continue
				art = 35
				which = ix
				break
		if not art and 32 in skills and 32 not in done and mp >= 12 and not b.buffs[0].has(32):
			art = 32
		if not art and injured and 20 in skills and mp >= 4 and 20 not in done:
			art = 20
	# 洛阳连战。先断援军，集中攻击司马懿。
	elif b.fixed == 123:
		var shield: bool = 32 in skills and 32 not in done and mp >= 12 and not b.buffs[0].has(32)
		if shield and f.chosen.iq < 200:
			art = 32
		elif injured and f.chosen.iq >= 140 and 20 not in done and mp >= 4 and 20 in skills:
			art = 20
		elif f.chosen.iq >= 180 and 35 in skills and mp >= 16:
			for tgt in [226, 223, 191, 172] if b.jp_orders else [223, 191, 172, 226]:
				var ix: int = b.live(1).find_custom(func(u): return u.id == tgt)
				if ix < 0 or b.plans.values().any(func(p): return p.k == 35 and p.target == b.live(1)[ix]):
					continue
				art = 35
				which = ix
				break
		if art == 0 and shield:
			art = 32
	elif (
		(b.fixed >= 107 or b.fixed == 98)
		and b.buffs[0].form != 9
		and 30 in skills
		and mp >= 48
		and 30 not in done
		and ally.size() == 5
		and f.chosen.id in [11, 123]
	):
		art = 30
	elif (
		b.buffs[1].has(33)
		or (
			(b.fixed in [123, 124] or (b.fixed == 114 and wei_retry) or (b.fixed == 118 and changan_retry))
			and b.buffs[1].has(32)
			and not 34 in done
			and f.chosen.iq >= 185
		)
	):
		if 34 in skills and mp >= 8 and 34 not in done:
			art = 34
	elif skills.size():
		if heal and injured >= 1 and not done.any(func(k): return k in [16, 17, 18, 19, 20]):
			for k in skills:
				if k >= 16 and k <= 20 and army.spell(k).cost <= mp:
					art = k
		if (
			(b.fixed >= 93 or b.fixed == 90 or ma_chao)
			and art == 0
			and f.chosen.iq >= 180
			and mp >= 8
			and 37 not in done
			and 38 not in done
			and f.chosen.id not in [11, 4]
			and b.fixed not in [98, 107, 124]
		):
			var targets: Array = b.live(1)
			for j in targets.size():
				var victim = targets[j]
				if victim.iq >= 110 or b.controlled(victim):
					continue
				if b.plans.values().any(func(p): return p.k in [37, 38] and p.target == victim):
					continue
				art = 38 if b.fixed not in b.jp.noControl and 38 in skills and mp >= 16 else 37
				if b.fixed in [109, 110, 118, 122] and 35 in skills and mp >= 16:
					art = 35
				which = j
				break
		if (
			(b.fixed >= 66 or ma_chao)
			and b.fixed not in [92, 108, 112, 124]
			and art == 0
			and b.live(1).size() > 1
		):
			for ward in [32, 33]:
				if (
					ward in skills
					and not b.buffs[0].has(ward)
					and ward not in done
					and mp >= army.spell(ward).cost
					and f.chosen.iq >= 80
				):
					art = ward
					break
		if art == 0 and f.chosen.iq >= (230 if b.fixed >= 108 else 150):
			for k in skills:
				if (
					k <= 15
					and b.eligible(k)
					and army.spell(k).cost <= mp
					and army.spell(k).power >= army.spell(art).power
				):
					art = k
	if art == 0:
		select(0)
		if f.current.id == "target":
			var count: int = b.live(1).size()
			var target := focus
			if (
				b.fixed in [109, 110, 122, 123, 124]
				or (b.fixed == 114 and wei_retry)
				or (b.fixed == 118 and changan_retry)
			):
				var priority: Array = {
					109: [140, 195, 135, 175, 151],
					110: [140, 195, 135, 175, 151],
					114: [187, 223, 193, 226, 219],
					118: [189, 171, 153, 204, 222],
					122: [221, 246, 226, 252],
					123: [177, 223, 191, 172, 226],
					124: [246, 247, 219, 220, 252] if b.jp_orders else [247, 246, 219, 220, 252]
				}[b.fixed]
				for id in priority:
					target = b.live(1).find_custom(func(v): return v.id == id)
					if target >= 0:
						break
			select(
				(
					(f.chosen.slot + b.round_no) % count
					if b.buffs[1].form == 9 and b.fixed not in [123, 124]
					else target
				)
			)
		return
	select(2)
	if art <= 20:
		var slot: int = f.current.extra.spells.find(art)
		check(slot >= 0, "art " + str(art))
		select(slot)
	else:
		select(4 if art <= 30 else 5)
		for n in 6:
			if stop:
				return
			var j: int = f.current.extra.spells.find(art)
			if j >= 0:
				select(j)
				break
			select(5)
	if f.current.id == "target":
		if art == 30:
			which = 1 if b.fixed == 123 else (2 if b.fixed == 114 and wei_retry else 0)
		elif (b.fixed in targets_by_battle or b.fixed in [92, 93]) and b.fixed != 107 and art <= 15:
			which = focus
		elif (b.fixed >= 92 or b.fixed in targets_by_battle) and art in [16, 17, 18, 19, 20] and injured == 1:
			which = f.current.extra.units.find_custom(
				func(u): return not u.get("all", false) and b.fielded(u) and u.hp * 5 < u.max_hp * 3
			)
		select(which if which != -1 else f.current.rows.size() - 1)


func small_party(x: int, y: int, ids: Array):
	go(x, y)
	city("S41-2")
	go(8, 7)
	for id in ids:
		transfer_officer(2, id)
		check(id in f.s.reserve, "station " + str(id))
	go(8, 15)


func luofeng(unequip := false, keep_fazheng := false, detour := Callable(), supply := Callable()):
	go(114, 99)
	stay(11, 19)
	if 15 in f.s.order and army.standing(15):
		advise(15)
	go(7, 29)
	go(122, 110)
	go(0, 21)
	walk(L)
	go(114, 112)
	stay(17, 6)
	go(13, 14)
	go(119, 123)
	go(7, 29)
	guard(119, 161, 64)
	go(119, 161)
	meet(15, 21)
	if unequip:
		small_party(21, 11, [124, 123] if keep_fazheng else [124, 123, 87])
	if supply.is_valid():
		supply.call()
	equip()
	stay(9, 20)
	go(15, 29)
	if detour.is_valid():
		detour.call()
	go(100, 135)
	go(9, 4)
	meet(7, 3)
	go(7, 3)
	inspect(7, 9)
	go(6, 2)
	go(7, 14)
	go(11, 15)
	contact(102, 121, 65)
	go(102, 121)
	go(41, 21)
	face_obstacle(U, 0x7c)
	yes()
	go(41, 20)
	go(12, 6)
	yes()
	check(f.s.flags.get("dam_open", false), "floodgates")
	go(7, 12)
	go(21, 29)
	if unequip:
		check_field()
		for id in f.s.order:
			if id != 15:
				army.equip_set(id, false)
		# 落凤坡援军独胜分支。张飞只留甲，法正只带铜盾，撑到孔明出场。
		if keep_fazheng:
			army.equip_set(3, true)
			var wear: Array = army.loadout(3)
			for ix in range(wear.size() - 1, -1, -1):
				if army.slot(wear[ix][0]) != 1:
					army.equip(3, ix)
			army.equip_stock(87, 52)
	go(87, 135)
	fight(66)


func part12():
	luofeng()
	fight(67)
	if stop:
		return
	city("93")
	trace("arrival", "涪水殿", true)
	var arrived: Array = f.s.order.duplicate()
	meet(8, 5)
	check(f.s.order == arrived + [8, 11, 2] and 15 not in f.s.order + f.s.reserve, "rescue")
	for id in [8, 11, 2]:
		check(army.member(id).hp == army.maximum(id), "relief full strength " + str(id))
	check(not f.s.advisor, "no forced adviser at Fushui")
	advise(8)
	go(7, 30)
	equip()
	revive()
	stay(9, 20)


func to_ba():
	go(15, 29)
	sail(17)
	contact(165, 198, 68)
	go(165, 198)
	meet(14, 25)  # 义释
	meet(14, 25)  # 招募
	shop(3, 22, [[98, 2, 7]])
	shop(19, 9, [[12], [22, 0, 2], [41, 0, 2]], true)
	revive()
	stay(17, 24)
	go(13, 29)
	go(134, 204)
	go(7, 35)
	fight(69)


func part13():
	to_ba()
	go(7, 35)
	meet(31, 23)
	contact(31, 29, 70)
	go(31, 29)
	go(7, 45)
	go(91, 221)
	walk(U)
	check(
		cell() == Vector2i(91, 221) and ui.mode == ui.Mode.TALK and "\f".join(ui.pages) == c.text_for("49c"),
		"Jianning barrage before stepping forward"
	)
	pages()
	go(107, 200)
	go(30, -1)
	contact(110, 193, 74)
	go(110, 193)
	meet(12, 9)
	go(14, 15)
	go(109, 196)
	go(35, 45)
	contact(91, 219, 75)
	go(91, 219)
	meet(15, 10)
	go(15, 14)
	go(84, 201)
	go(17, 25)
	meet(8, 3)
	go(9, 15)
	go(7, 30)
	go(81, 204)
	go(3, 25)
	go(3, 8)
	go(-1, 5)
	go(68, 197)
	meet(7, 9)
	fight(76)
	revive()
	recover()
	go(7, 8)
	meet(9, 3)
	city("R47-14")
	check(
		cell() == Vector2i(8, 4) and app.people.by_role(325) != null and app.people.by_role(102) != null,
		"mother reunited at home"
	)
	meet(8, 3)
	go(9, 15)
	go(7, 30)
	check(f.s.flags.get("jiang_joined", false), "Jiang Wan joins")


func transfer_officer(selection: int, id: int):
	if stop:
		return
	facing(U)
	action()
	if stop:
		return
	check(f.current.get("title") == "编成所", "office")
	select(selection)
	if stop:
		return
	check(f.current.get("id") == "members", "office list " + str(id))
	if stop:
		return
	select(f.current.extra.ids.find(id))
	pages()
	check_field()


func exchange(x: int, y: int, old: int, new_id: int):
	go(x, y)
	city("S41-2")
	go(8, 7)
	transfer_officer(2, old)
	transfer_officer(1, new_id)
	check(new_id in f.s.order and old in f.s.reserve, "deploy " + str(new_id))
	go(8, 15)
	equip()


func first(id: int):
	if stop or f.s.order[0] == id:
		return
	check_field()
	f.open_commands()
	select(1)
	select(0)
	select(f.s.order.find(id))
	for n in f.s.order.size():
		select(0)
	check(army.leader() == id, "lead " + str(id))


func to_firepot(unequip := false):
	walk(D)
	go(84, 201)
	exchange(25, 23, 124, 102)
	stay(11, 27)
	go(7, 30)
	first(102)
	go(87, 185)
	pages()
	walk(U)
	pages()
	fight(78)
	meet(15, 12)
	if unequip:
		small_party(19, 18, [11, 102, 87, 123])
	revive()
	stay(11, 18)
	first(3)
	go(15, 0)
	go(81, 151)
	meet(5, 29)
	go(18, 22)
	inspect(13, 43)
	go(18, 22)
	go(0, 5)
	walk(L)


func to_mianzhu(unequip := false):
	to_firepot(unequip)
	go(72, 148)
	meet(10, 7)
	fight(79)
	if not unequip:
		revive()
		recover()
	go(7, 4)
	if unequip:
		check_field()
		for id in f.s.order:
			army.equip_set(id, false)
	face_obstacle(R, 0x7d)
	yes()


func part14():
	to_mianzhu()
	fight(80)
	revive()
	go(7, 28)
	walk(D)
	go(87, 185)
	stay(11, 18)
	go(15, 0)
	go(72, 148)
	go(7, 0)
	walk(U)
	var luo_order: Array = f.s.order.duplicate()
	if not f.fight.jp_orders and "--max-flow" in opts:
		# 吕凯会用叛离计，让高智力武将在前，避免张飞倒戈伤及同伴。
		arrange_line([11, 102, 87, 123, 8, 2, 3])
		magic(23, 0)
	contact(71, 123, 81)
	arrange_line(luo_order)
	go(71, 123)
	stay(9, 22)
	go(15, 29)
	go(54, 145)
	walk(D)
	yes()
	fight(82)
	revive()
	recover()
	contact(55, 161, 83)
	go(55, 161)
	go(15, 13)
	go(7, 30)
	stay(11, 37)
	go(15, 13)
	meet(7, 5)
	pages()
	trace("arrival", "成都客栈", true)
	go(10, 11)
	go(15, 13)
	meet(7, 5)
	check(f.s.flags.get("cao_done", false), "Chengdu court")


func part15():
	go(7, 30)
	shop(19, 37, [[93, 11, 6], [98, 11, 7]])
	go(16, 44)
	go(71, 123)
	go(15, 29)
	go(102, 121)
	go(21, 29)
	go(119, 123)
	stay(9, 23)
	go(7, 29)
	contact(114, 112, 88)
	go(114, 112)
	stay(17, 6)
	go(13, 14)
	go(119, 110)
	go(79, 21)
	walk(R)
	camp()
	contact(114, 99, 89)
	go(114, 99)
	stay(11, 19)
	go(7, 29)
	camp()
	var march_order: Array = f.s.order.duplicate()
	if f.fight.jp_orders and f.s.level >= 99:
		arrange_line([3, 102, 87, 123, 11, 8, 2])
	else:
		advise(87 if f.fight.jp_orders else 8)
		arrange_line([8, 102, 3, 123, 11, 87, 2] if f.fight.jp_orders else [11, 87, 2, 102, 123, 8, 3])
		# 满级流程队以鱼鳞阵防叛离和暗杀。照常从菜单布阵、扣谋略，不切换敌军规则。
		magic(25 if "--max-flow" in opts and not f.fight.jp_orders else 23, 0)
	contact(119, 82, 90)
	arrange_line(march_order)
	go(119, 82)
	go(6, 8)
	check(not app.people.by_role(1), "Liu Bei before rest")
	go(7, 30)
	stay(19, 20)
	go(6, 8)
	meet(7, 5)
	check(f.s.flags.get("king_done", false) and f.s.flags.get("north_done", false), "king")
	go(7, 30)
	meet(6, 9)
	meet(7, 9)
	equip()
	revive()


func no():
	if stop:
		return
	pages()
	check(f.current.get("id") == "confirm", "answer no")
	select(1)
	pages()


func part16():
	shop(25, 13, [[98, 11, 8]])
	revive()
	stay(19, 20)
	advise(8)
	go(15, 29)
	contact(140, 106, 91)
	camp()
	var saved_line: Array = f.s.order.duplicate()
	arrange_line([123, 4, 6, 11, 102, 87, 8])
	contact(161, 138, 92)
	arrange_line(saved_line)
	go(161, 138)
	go(25, 18)
	meet(6, 3)
	go(9, 15)
	go(5, 29)
	anding_ambush()


func anding_ambush():
	contact(203, 144, 93)
	go(203, 144)
	go(7, 22)
	go(9, 15)
	go(7, 7)
	check(not app.people.by_role(293), "Ji Ping absent")
	go(5, 14)
	var prior_smoke := cast_smoke
	if not f.fight.jp_orders:
		# 安定客栈照常休息，无关荥阳的夜袭。留着谋略出城，走到天水才触发伏兵。
		var before := battles.size()
		stay(19, 22)
		check(battles.size() == before and not f.combat and f.s.spent == 0, "Anding inn before Tianshui")
		cast_smoke = false
	go(25, 29)
	go(193, 123)
	fight(95)
	cast_smoke = prior_smoke
	city("R47-28")
	check(
		cell() == Vector2i(13, 4) and f.s.order.all(func(id): return army.member(id).hp == army.maximum(id)),
		"Anding recovery"
	)
	yes()
	after_doctor()


func after_doctor():
	go(5, 14)
	go(25, 29)
	go(161, 138)
	talk(25, 19)
	no()
	fight(94)
	revive()
	recover()
	go(25, 18)
	offer_after_talk(6, 3, 0x7e)
	go(9, 15)
	go(5, 29)
	go(203, 144)
	go(7, 22)
	meet(2, 3)
	go(9, 15)
	# 提前攻下天水时，傅干一战可能把谋略用尽。先在安定休整再出城迎战姜维。
	if (
		army.available() < 20
		and f.s.order.any(func(id): return army.standing(id) and army.member(id).hp * 2 < army.maximum(id))
	):
		stay(19, 22)
	go(25, 29)
	# $B788 姜维以普通队员加入。只有原军师是留守的孔明时才空出军师位。
	var adviser: int = 0 if f.s.advisor == 8 else f.s.advisor
	fight(96)
	respond()
	check(18 in f.s.order and f.s.advisor == adviser, "Jiang Wei joins without replacing the adviser")
	advise(18)
	go(7, 30)
	go(25, 29)
	equip()
	revive()
	recover()


func ambush_outward():
	var prior_smoke := cast_smoke
	# 招到姜维后由城门直接回城，等离城行军时再用烟遁。
	if not f.fight.jp_orders:
		cast_smoke = false
	walk(D)
	go(203, 144)
	cast_smoke = prior_smoke
	shop(19, 18, [[98, 18, 7]])
	revive()
	stay(19, 22)
	go(25, 29)
	contact(193, 123, 97)
	go(193, 123)
	go(6, 7)
	go(7, 30)
	shop(19, 22, [[98, 11, 9]])
	shop(7, 22, [[56, 0, 2], [65], [58], [42]], true)
	stay(13, 22)
	go(6, 7)
	meet(8, 5)
	go(7, 30)
	go(17, 29)
	# 陈仓前全军重分装备，主力先选，布白马阵。
	for id in f.s.order:
		army.equip_set(id, false)
	for id in [11, 123, 4, 6, 18, 87, 102]:
		army.equip_set(id, true)
	arrange_line(
		(
			[11, 123, 4, 6, 18, 87, 102]
			if f.fight.jp_orders and f.s.level >= 99
			else [11, 123, 87, 102, 4, 18, 6]
		)
	)
	magic(23, 0)
	contact(213, 106, 98)
	go(213, 106)
	pages()
	go(5, 5)
	inspect(10, 8)
	go(9, 14)
	go(17, 29)
	offer_after_talk(182, 112, 0x7f)
	fight(99)
	revive()
	recover()
	go(182, 111)
	ferry(U)
	camp()
	contact(154, 80, 100)
	go(154, 80)
	go(15, 14)


func part17():
	ambush_outward()
	for group in range(101, 106):
		var target: Vector2i = c.FieldEvents.LOCATIONS[group]
		contact(target.x, target.y, group)
	go(175, 102)
	sail(30)
	go(193, 123)
	stay(13, 22)
	go(6, 7)
	var guard: Array = f.s.order.duplicate()
	guard.erase(18)
	meet(8, 5)
	check(
		f.s.order == guard + [8] and army.member(8).hp == army.maximum(8) and 18 in f.s.reserve,
		"Tianshui handover"
	)
	trace("arrival", "交接连弩", true)
	check(
		f.s.flags.get("bo_done", false) and not f.s.advisor and c.roster.carries(0x3f),
		"Zhuge returned with crossbow"
	)
	advise(8)
	equip()


func qishan(north: bool):
	go(169, 43)
	city("84")
	go(8, -1 if north else 29)


func weishui(north: bool):
	go(199, 61)
	city("9D")
	go(23 if north else 9, -1 if north else 14)


func xiegu(north: bool):
	go(185, 76)
	city("R103-26")
	go(40 if north else 31, 14 if north else 29)


func camp():
	if stop:
		return
	check_field()
	revive()
	for id in f.s.order:
		if not army.standing(id) or bag_index(id, 93) < 0:
			continue
		use_pack(id, 93)
		check(f.s.spent == 0, "camp restored")
		return
	check(false, "no tent")


func to_lu(book := true):
	# 交接结束后通过队列菜单换军师带队，出征鲁城。
	arrange_line([8, 102, 87, 123, 11, 4, 6])
	go(7, 30)
	shop(19, 22, [[93, 102, 8], [98, 4, 8]])
	go(17, 29)
	sail(29)
	contact(153, 93, 106)
	camp()
	var before_garrison: Array = f.s.order.duplicate()
	arrange_line([123, 4, 6, 11, 102, 87, 8])
	contact(154, 80, 107)
	arrange_line(before_garrison)
	camp()
	go(154, 80)
	go(25, -1)
	go(165, 77)
	go(48, 51)
	if book:
		go(203, 84)
		inspect(29, 26)
		go(5, 60)
	go(180, 81)
	revive()
	stay(11, 23)
	go(15, 29)
	if book:
		check(106 not in f.s.key_items and bag_index(8, 106) >= 0, "Kongming carries the rain book")
	for id in f.s.order:
		army.equip_set(id, false)
	for id in [11, 123, 4, 87, 102, 8, 6]:
		army.equip_set(id, true)
	arrange_line(
		[87, 102, 123, 11, 4, 8, 6] if f.fight.jp_orders and f.s.level >= 99 else [11, 123, 4, 6, 87, 8, 102]
	)
	if not f.fight.jp_orders or f.s.level < 99:
		magic(25 if "--max-flow" in opts and not f.fight.jp_orders else 23, 0)
	contact(185, 76, 108)
	arrange_line(before_garrison)
	xiegu(true)
	camp()


func valley_battle(formation := 27):
	var before_valley: Array = f.s.order.duplicate()
	for attempt in 5:
		arrange_line([8, 11, 123, 4, 6, 87, 102])
		advise(87)
		magic(formation, 0)
		go(200, 45)
		fight(112)
		if stop:
			return
		if f.fight.ended != "lose":
			arrange_line(before_valley)
			if not army.member(8).hp:
				revive()
			if army.member(8).hp:
				advise(8)
			return
		check(
			c.code == "99" and c.roster.carries(106) and not f.s.flags.get("done_112", false),
			"keep book at Lu after defeat"
		)
		here("葫芦谷战败，回鲁城重整")
		go(7, 30)
		shop(19, 20, [[98, 102, 6]])
		revive()
		stay(19, 24)
		go(15, 29)
		for id in f.s.order:
			army.equip_set(id, false)
		for id in [8, 11, 123, 87, 102, 4, 6]:
			army.equip_set(id, true)
		qishan(true)
	check(false, "Hulu valley retry limit")


func take_lu(retry := false):
	# 鲁城让法正任军师，孔明亲自上阵，用白马阵抢在魏军前面出手。
	for attempt in 5:
		advise(87)
		magic(23, 0)
		go(173, 63)
		fight(109 if attempt == 0 and not retry else 110)
		if stop:
			return
		if f.fight.ended != "lose":
			revive()
			advise(8)
			recover(.93)
			return
		check(
			c.code == "98" and cell() == Vector2i(7, 6) and f.s.flags.get("cao_retry", false), "routed at Lu"
		)
		here("鲁城败退，天水复归，再战曹操")
		go(7, 30)
		shop(19, 22, [[98, 102, 6]])
		revive()
		stay(13, 22)
		go(17, 29)
		sail(29)
		go(154, 80)
		go(25, -1)
		go(165, 77)
		go(48, 51)
		xiegu(true)
		camp()
	check(false, "Lu retry limit")


func qishan_gate():
	for attempt in 5:
		go(169, 43)
		fight(111)
		if stop:
			return
		if f.fight.ended != "lose":
			revive()
			recover(.93)
			return
		check(c.code == "99" and not f.s.flags.get("done_111", false), "back at Lu after Qishan")
		here("祁山兵败，从鲁城重整")
		go(7, 30)
		revive()
		stay(19, 24)
		go(15, 29)
	check(false, "Qishan retry limit")


func part18():
	to_lu()
	take_lu()
	go(173, 63)
	go(6, 7)
	check(not app.people.by_role(1), "Lu before")
	go(7, 30)
	stay(19, 24)
	go(15, 29)
	qishan_gate()
	qishan(true)
	camp()
	valley_battle()
	check(c.step == c.Six.Step.WEI and f.s.flags.get("lu_report", false), "Lu message")
	revive()
	recover()
	qishan(false)
	go(173, 63)
	go(6, 7)
	meet(7, 5)
	go(7, 30)
	check(c.code == "90" and cell() == Vector2i(6, 7) and ui.busy(), "Guan Suo on leaving Lu court")
	respond()
	check(5 in f.s.order + f.s.reserve, "Guan Suo")
	stay(19, 24)
	equip()


func visit_huang():
	go(214, 23)
	go(23, 8)
	city("6F")
	meet(12, 3)


func leave_huang():
	go(8, 14)
	go(23, 15)
	pages()
	city("00")


func thunder(group: int, counter := false, wrong := false):
	if stop:
		return
	check(ui.mode == ui.Mode.ENCOUNTER and ui.wipe.group == group, "lightning " + str(group))
	if stop:
		return
	var money: int = f.s.gold
	battles.append(group)
	trace("fight", [group, stat(), f.fight.sides[1].map(func(u): return u.id)], true)
	key()
	for i in 400:
		if f.combat and not ui.wipe.visible:
			break
		ui.advance(TICK)
	var chant := 0
	for i in 700:
		if not f.combat:
			break
		match f.thunder.phase:
			f.thunder.Phase.IDLE:
				if f.fight.message:
					trace("fight_say", [group, f.fight.actor.get("id", 0), f.fight.message])
				key()
				# 766 末页仍可见，窗口在这一页出现时开启，不等下一次确认。
				if group == 116 and f.thunder.phase in [f.thunder.Phase.CHANT, f.thunder.Phase.LIGHTNING]:
					trace("fight_say", [group, f.fight.actor.get("id", 0), f.fight.message])
				if f.thunder.phase == f.thunder.Phase.CHANT:
					continue
			f.thunder.Phase.CHANT:
				chant += 1
				if chant == 1 and (counter or wrong):
					for k in [
						KEY_UP,
						KEY_UP,
						KEY_DOWN,
						KEY_DOWN,
						KEY_LEFT,
						KEY_RIGHT,
						KEY_UP,
						KEY_UP if wrong else KEY_DOWN
					]:
						key(k)
		f.advance(TICK)
	check(
		not f.combat and f.s.gold == money and f.fight.ended == ("lure" if counter else "thunder"),
		"thunder outcome " + str(f.fight.ended)
	)
	if group == 116 and not counter:
		check(chant == 240, "counter timeout")
	trace("result", [group, f.fight.ended, stat(), chant], true)
	pages()


func part19():
	shop(19, 20, [[98, 102, 8], [98, 87, 8]])
	go(15, 29)
	qishan(true)
	var before_wei: Array = f.s.order.duplicate()
	arrange_line([8, 102, 87, 123, 11, 5, 6])
	advise(102)
	magic(23, 0)
	contact(199, 49, 113)
	arrange_line(before_wei)
	revive()
	advise(8)
	camp()
	for attempt in 12:
		arrange_line([8, 11, 87, 102, 5, 123, 6])
		magic(22, 0)
		advise(87)
		go(199, 61)
		fight(114)
		arrange_line(before_wei)
		if stop:
			return
		if f.fight.ended == "win":
			break
		check(
			f.fight.ended == "lose" and c.code == "99" and cell() == Vector2i(7, 6),
			"defeat at Weishui returns to Lu"
		)
		check(
			f.s.flags.get("done_113", false) and not f.s.flags.get("done_114", false),
			"only second gate resets"
		)
		here("渭水复归重战")
		wei_retry = true
		go(7, 30)
		shop(19, 20, [[98, 102, 5]])
		revive()
		stay(19, 24)
		go(15, 29)
		qishan(true)
	check(f.s.flags.get("done_114", false), "Weishui secured")
	revive()
	recover(.93)
	weishui(false)
	go(209, 78)
	thunder(115)
	check(
		c.code == "6F" and cell() == Vector2i(2, 6) and f.s.flags.get("recovery", 0) == 28, "yellow stone bed"
	)
	meet(12, 3)
	check(f.s.flags.get("tea1", false), "requests tea")
	leave_huang()
	weishui(true)
	qishan(false)
	xiegu(false)
	go(168, 78)
	go(-1, 51)
	go(154, 80)
	go(15, 14)
	sail(30)
	go(193, 123)
	go(25, 22)
	meet(12, 2)
	check(c.roster.carries(0x6b), "tea")
	go(5, 14)
	stay(13, 22)
	go(17, 29)
	sail(29)
	go(154, 80)
	go(25, -1)
	go(165, 77)
	go(48, 51)
	xiegu(true)
	qishan(true)
	weishui(false)
	visit_huang()
	check(c.roster.carries(0x6c), "kettle")
	leave_huang()
	weishui(true)
	qishan(false)
	xiegu(false)
	go(180, 81)
	meet(16, 22)
	check(f.s.flags.get("spring_water", false), "kettle filled")
	meet(16, 22)
	check(f.s.flags.get("spring_water", false) and c.roster.carries(0x6c), "kettle stays full")
	stay(11, 23)
	go(15, 29)
	xiegu(true)
	qishan(true)
	weishui(false)
	visit_huang()
	leave_huang()
	weishui(true)
	qishan(false)
	go(173, 63)
	go(25, 20)
	meet(3, 2)
	check(c.roster.carries(0x6d), "tea pot")
	go(9, 15)
	shop(19, 20, [[98, 102, 9], [93, 102, 6]])
	revive()
	stay(19, 24)
	go(15, 29)
	qishan(true)
	weishui(false)
	visit_huang()
	check(f.s.flags.get("spell_done", false), "counter learned")
	leave_huang()
	check(f.s.flags.get("lure_planned", false), "lure planned")
	camp()


var changan_retry := false


func part20():
	go(209, 78)
	thunder(116)
	check(c.code == "6F" and cell() == Vector2i(2, 6), "counter timeout back in bed")
	leave_huang()
	arrange_line([8, 11, 123, 102, 5, 6, 87])
	magic(22, 0)
	go(209, 78)
	thunder(116, true)
	fight(117)
	check(c.step == c.Six.Step.LAST, "thunder stratagem broken")
	camp()
	go(209, 78)
	meet(13, 8)
	check(c.roster.carries(0x65), "medicine")
	go(14, 14)
	go(234, 68)
	go(19, 19)
	offer_after_talk(13, 3, 0x65)
	check(f.s.flags.get("bagua_done", false) and c.ferry_route() != 32, "stone array clue")
	go(5, 14)
	go(15, 22)
	var before_changan: Array = f.s.order.duplicate()
	for attempt in 6:
		stone_exit()
		arrange_line([8, 11, 123, 6, 5, 87, 102])
		advise(87)
		magic(23, 0)
		go(225, 91)
		fight(118)
		if stop:
			return
		arrange_line(before_changan)
		if f.fight.ended == "win":
			break
		check(
			c.code == "6F" and f.s.flags.get("bagua_done", false) and not f.s.flags.get("done_118", false),
			"Changan defeat retains exit"
		)
		here("长安城外失利，黄石公处复归")
		for id in f.s.order:
			army.equip_set(id, false)
		for id in [11, 123, 6, 8, 102, 87, 5]:
			army.equip_set(id, true)
		leave_huang()
		camp()
		advise(87)
		go(209, 78)
		city("85")
		go(14, 14)
		changan_retry = true
	check(f.s.flags.get("done_118", false), "Changan defeated")
	revive()
	advise(8)
	recover(.93)
	go(225, 91)
	check(c.code == "80" and f.s.flags.get("recovery", 0) == 29, "Changan palace")
	visit_role(322)
	check(c.roster.carries(0x43) and f.s.flags.get("halberd", false), "halberd")


func stone_exit():
	go(212, 85)
	check(c.code == "67" and cell() == Vector2i(53, 15), "maze entrance")
	for i in 19:
		walk(D)
	for i in 20:
		walk(R)
	check(cell() == Vector2i(73, 34), "twenty + twenty")
	walk(D)
	walk(D)
	check(c.code == "00" and cell() == Vector2i(215, 88), "stone exit")


func visit_role(id: int, accept := true):
	if stop:
		return
	for attempt in 12:
		var a = app.people.by_role(id)
		if not a:
			break
		var p := Vector2i(a.cell / 16.)
		go(p.x, p.y, true)
		if stop:
			return
		if app.people.look(app, app.pos, app.facing[0]) == a:
			action()
			if accept:
				respond()
			return
	check(false, "cannot approach resident " + str(id))


func restore_tp():
	if stop:
		return
	revive()
	for id in f.s.order:
		while not stop and army.standing(id) and f.s.spent >= 30 and bag_index(id, 97) >= 0:
			var was: int = f.s.spent
			use_pack(id, 97)
			check(f.s.spent == was - 30, "wisdom pill")
		if f.s.spent < 30:
			break
	recover(.97)


func part21():
	# 过河前要补给两次，战败重来可能只剩一顶野营帐。军师另带一组智复丹。
	var tents := 0
	for id in f.s.order:
		for row in army.bag(id):
			if row[0] == 93:
				tents += int(row[1])
	# 留出会心枪、雷神盾和旅费，法正保留一份终战用的智复丹。
	var supplies := [[97, 123, 6], [97, 5, 6], [97, 6, 3], [98, 6, 8], [87, 87, 4], [97, 87, 1]]
	if tents < 2:
		var purse: int = f.s.gold - army.item(66).price - 1200
		for row in supplies:
			purse -= int(army.item(row[0]).price) * int(row[2])
		var count := clampi(purse / int(army.item(97).price), 0, 9)
		if count:
			supplies.append([97, 8, count])
	# 长安西街与东街的隐藏装备。留足智复丹和招魂丹再东渡。
	for square in [[7, 6, "423,1386"], [6, 15, "422,1395"], [38, 16, "454,1396"]]:
		inspect(square[0], square[1])
		check(f.s.found.has(square[2]), "Changan cache " + str(square))
	shop(19, 22, supplies)
	shop(31, 16, [[66], [75]], true)
	for id in f.s.order:
		army.equip_set(id, false)
	for id in [11, 123, 6, 102, 87, 8, 5]:
		army.equip_set(id, true)
	stay(25, 22)
	go(23, 40)
	go(237, 102)
	city("66")
	for square in [[35, 15], [61, 10], [84, 25], [103, 4]]:
		inspect(square[0], square[1])
		check(f.s.found.has("%d,%d" % [square[0] + 128, square[1] + 2175]), "Tiemen chest " + str(square))
	equip()
	go(128, 34)
	if not f.fight.jp_orders:
		arrange_line([8, 11, 123, 5, 6, 102, 87])
		magic(23, 0)
	guard(242, 77, 119)
	check(not app.people.by_role(290), "Zhang Liao left the port")
	go(242, 76)
	sail(32)
	for group in [120, 121, 122]:
		if group == 122:
			restore_tp()
			arrange_line([8, 11, 123, 5, 6, 102, 87])
			advise(87)
			magic(23, 0)
		# 失守长安要多用一次野营帐。长安药铺不卖帐篷，渡河后用实际购买的智复丹补给。
		elif c.roster.carries(93):
			camp()
		else:
			restore_tp()
		var at: Vector2i = c.FieldEvents.LOCATIONS[group]
		contact(at.x, at.y, group)
	go(274, 123)
	go(23, 29)
	restore_tp()


func arrange_line(ids: Array):
	if stop or f.s.order == ids:
		return
	check_field()
	f.open_commands()
	select(1)
	select(0)
	for id in ids:
		if stop:
			return
		check(f.current.id == "order" and id in f.current.extra.waiting, "pick " + str(id))
		if not stop:
			select(f.current.extra.waiting.find(id))
	key()
	check(f.s.order == ids and not busy(), "field order")
	trace("order", ids, true)


func prepare_luoyang():
	arrange_line([8, 102, 11, 87, 123, 6, 5])
	# 渡河后的补给可能已经用过关索身上的智复丹，按实际剩余量交给法正。
	for i in 9:
		if stop:
			return
		var j := bag_index(5, 97)
		if j < 0:
			break
		army.transfer(army.bag(5), j, army.bag(87))
	check(bag_index(87, 97) >= 0, "spare pills")
	for k in f.s.order:
		army.equip_set(k, false)
	for k in [5, 6, 11, 123, 102, 8, 87]:
		army.equip_set(k, true)
	arrange_line([11, 123, 6, 87, 5, 8, 102] if f.fight.jp_orders else [11, 87, 123, 8, 5, 102, 6])
	advise(87 if f.fight.jp_orders else 8)
	magic(22 if f.fight.jp_orders else 23, 0)


func luoyang_rematch():
	check(c.code == "96" and cell() == Vector2i(7, 6) and f.s.flags.get("recovery") == 29, "Changan recovery")
	check(
		(
			not f.s.flags.get("done_124", false)
			and not f.s.flags.get("done_123", false)
			and f.s.flags.get("done_122", false)
		),
		"both Luoyang battles remain"
	)
	here("洛阳复归重战")
	go(7, 30)
	if f.s.gold >= 1800:
		shop(19, 22, [[98, 102, 5], [97, 5, clampi((f.s.gold - 1800) / 2500, 0, 1)]])
	revive()
	stay(25, 22)
	go(23, 40)
	go(237, 102)
	go(128, 34)
	go(242, 76)
	sail(32)
	go(274, 123)
	go(23, 29)
	restore_tp()


func part22():
	prepare_luoyang()
	for attempt in 8:
		go(287, 121)
		fight(124)
		if c.code != "96":
			fight(123)
		if stop:
			return
		if c.step == c.Six.Step.EPILOG:
			break
		luoyang_rematch()
	check(c.step == c.Six.Step.EPILOG, "Luoyang falls")
	go(287, 121)
	check(c.code == "8C" and not ui.busy(), "city entry")
	go(23, 9)
	check(
		not app.people.by_role(1) and not f.s.flags.get("luoyang_rest", false),
		"no ending before Luoyang stay"
	)
	go(7, 30)
	revive()
	stay(27, 35)
	go(23, 9)
	check(c.code == "9A" and app.people.by_role(1) != null and not ui.busy(), "audience")
	meet(7, 5)
	check(f.s.flags.get("end_done", false) and c.step == c.Six.Step.COMPLETE, "grand reunion")
	check(ui.mode == ui.Mode.ENDING, "ending starts")
	if stop:
		return
	var cards := []
	for n in 10000:
		if ui.mode != ui.Mode.ENDING:
			break
		ui.advance(TICK)
		if ui.ending.visible and not ui.ending.sequence in cards:
			cards.append(ui.ending.sequence)
			check(ui.ending.author.text == "林克斯", "staff")
			trace("staff", [ui.ending.sequence, ui.ending.role.text, ui.ending.author.text, ui.ending.frame])
	check(cards.size() == 11 and c.code == "9A" and not ui.busy(), "all credits return to court")
	check(c.Six.valid_party(f.s), "final party")
