extends RefCounted
## 章节脚本输出 [指令名, 参数…]。每个处理器只认领自己的一组指令。
## WAIT 把控制权交给对白、走位、战斗等外部流程，NEXT 立即处理队头。
enum Flow { NEXT, WAIT, UNHANDLED }
const MAP_FLAGS := ["dam_open", "powder_used", "pass_burned", "north_done", "lu_audience", "cao_done"]
const PARTY_FLAGS := [
	"sword_seal", "death_done", "north_done", "mother_done", "jiangwei_done", "bo_done", "lu_audience"
]

const FieldDialogue = preload("res://game/story/field_dialogue.gd")
const Two = preload("res://game/story/chapter_two.gd")
const Three = preload("res://game/story/chapter_three.gd")
const Four = preload("res://game/story/chapter_four.gd")
const Five = preload("res://game/story/chapter_five.gd")
const Six = preload("res://game/story/chapter_six.gd")
const Choices = preload("res://game/story/story_choices.gd")
const Rift = preload("res://game/story/time_rift.gd")
const Gifts = preload("res://game/story/story_gifts.gd")
const FieldEvents = preload("res://game/story/field_events.gd")

static var _groups: Array[Callable] = [
	_dialogue,
	_progress,
	_inventory,
	_movement,
	_actors,
	_travel,
	_jingzhou,
	_southern_campaign,
	_western_campaign,
]


static func execute(story, command: Array) -> Flow:
	for handler in _groups:
		var result: Flow = handler.call(story, command)
		if result != Flow.UNHANDLED:
			return result
	# 旧脚本可能含有本版本不执行的指令，按原规则跳过。
	return Flow.NEXT


# 对白、选择和结局等待界面交还控制权。
static func _dialogue(story, command: Array) -> Flow:
	var ui = story.ui
	var field = story.field
	var host = story.host
	match command[0]:
		"say":
			# $9629–$9685 四次招募均在成功对白末页触发 $ECD7。
			story.say(
				story.text_for(command[1]),
				(command[1] in ["104", "10b", "108", "11d"]) or (command.size() > 2 and command[2]),
				FieldDialogue.waits(command[1])
			)
			return Flow.WAIT
		"line", "rift_line":
			story.say(command[1], command.size() > 2 and command[2])
			return Flow.WAIT
		"rift_reply":
			var officer: int = command[1]
			host.people.letter_writer(officer)
			story.say(Rift.LETTERS[officer][command[2]])
			return Flow.WAIT
		"rift_report":
			var who: String = field.army.who(command[1])
			story.say(who + ("已前往编成所。" if command[1] in field.s.reserve else "加入了队伍！"), true)
			return Flow.WAIT
		"ask":
			field.story_question(command[1], func(i): story.run(Choices.answer(command, i)), [], true)
			return Flow.WAIT
		"title":
			story.say(story.text_for(command[1]))
			ui.black.show()
			return Flow.WAIT
		"celebrate":
			host.bgm.celebrate()
		"rift_visit":
			Rift.visit(story)
		"final_audience":
			# 洛阳 #7B0 → $BE00。按日版执行顺序保留两次欢呼。
			for i in range(ui.ending.data.speech.size() - 1, -1, -1):
				story.actions.push_front(["say", ui.ending.data.speech[i]])
		"ending":
			ui.ending.start()
			return Flow.WAIT
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


# 同一旗标有时既换分屏又改队伍，刷新顺序与事件脚本一致。
static func _set_flag(story, flag: String) -> void:
	var field = story.field
	var flags: Dictionary = field.s.flags
	flags[flag] = true
	match flag:
		"lv_rebel":
			if Rift.recruited(flags, 67):
				story.roster.sync_story()
				field.update_walk()
				story.actions.push_front(["rift_line", "林克斯：两个吕布碰面可要坏事。\n等平了叛乱，再去编成所\n请他归队吧。"])
		"heard_island":
			flags.recovery = 10
		"mother_counsel":
			flags.recovery = 25
	if flag in MAP_FLAGS:
		story.host.update_story_pages()
	if flag in PARTY_FLAGS:
		story.roster.sync_story()
		field.update_walk()


# 推进章节与队伍状态。
static func _progress(story, command: Array) -> Flow:
	var field = story.field
	var host = story.host
	var roster = story.roster
	match command[0]:
		"stage":
			story.set_stage(command[1])
		"flag":
			_set_flag(story, command[1])
		"join":
			roster.join(command[1], command[2] if command.size() > 2 else 0)
			if story.chapter >= 3:
				roster.sync_story()
			field.update_walk()
		"leave":
			roster.leave(command[1])
			field.update_walk()
		"deploy":
			roster.arrange(command[1], command.size() < 3 or command[2])
			field.update_walk()
		"deploy_lu":
			roster.deploy_lu()
			field.update_walk()
		"chen_return":
			field.s.flags.chen_returned = true
			roster.return_from_post(7)
			field.update_walk()
		"recall_lu":
			roster.recall_lu()
			field.update_walk()
		"rejoin":
			roster.reunite_at_manor(command[1] == 2)
			field.update_walk()
		"swap":
			story.swap_parties()
		"escort":
			roster.join(Two.LADY)
			field.army.grant_red_hare()
			host.bgm.celebrate()
		"handover":
			# 关平接过夫人的行囊，避免护送结束时遗失物品。
			if field.s.members.has(str(Two.LADY)):
				roster.leave([Two.LADY])
		"city_party":
			story.set_stage(Two.reunion_stage(field.s.members))
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


# 赠物和满格入辎重共用一条后续剧情，只执行一次。
static func _inventory(story, command: Array) -> Flow:
	var field = story.field
	var host = story.host
	var roster = story.roster
	match command[0]:
		"use":
			story.offer_item_use(command)
			return Flow.WAIT
		"search":
			field.reveal_treasure(command[1], command[2])
			return Flow.WAIT
		"recover_dropped":
			field.recover_dropped()
			return Flow.WAIT
		"receive":
			field.receive_treasure(command[1], command[2])
			return Flow.WAIT
		"take":
			roster.remove_item(command[1])
		"pay":
			if field.s.gold < command[1]:
				story.actions.clear()
				story.say(story.text_for(command[2]) if command[2] else "金钱不足。")
				return Flow.WAIT
			field.s.gold -= command[1]
		"gift":
			story.actions = Gifts.prepare(command[1], command[2]) + story.actions
		"give_item":
			var k: int = command[1]
			var received: int = field.army.receive_item(k)
			story.actions = command[2] + story.actions
			if received == field.army.Receipt.STOCK and field.army.slot(k) < 0:
				field.announce_pickup("得到了" + field.army.item(k).name + "，已放入辎重", k, true)
				return Flow.WAIT
			host.bgm.celebrate()
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


# 带时长的行走、停顿和过场交给 StoryWalk 续接。
static func _movement(story, command: Array) -> Flow:
	var ui = story.ui
	var field = story.field
	var host = story.host
	var walk_scene = story.walk_scene
	var redraw := false
	match command[0]:
		"xu_approach":
			Three.Xu.approach(story, command.size() > 1 and command[1])
			redraw = true
		"walk_off":
			host.people.sync_story(host, story.code)
			walk_scene.start()
			walk_scene.passage(host, command[1])
			redraw = true
		"march", "march_out":
			# 同一批角色并行执行，等待最后一人走完才续接台词。
			host.people.sync_story(host, story.code)
			walk_scene.start()
			walk_scene.march(host, command[1], command[0] == "march_out")
			redraw = true
		"walk_party":
			walk_scene.auto_party(command[1])
		"tanxi":
			# 剧情镜头只跟随刘备，实际行军顺序及坐骑不变。切入 SIMA1 后恢复原队列。
			field.show_walkers([1])
			walk_scene.tanxi(command[1])
			redraw = true
		"cross_bridge":
			# 从桥西走到东岸，两个人都离开桥面才可拆桥。
			walk_scene.start()
			walk_scene.party = "R".repeat(maxi(0, Four.Changban.EAST_BANK.x - int(host.pos.x / 16)))
			walk_scene.end_tick = walk_scene.party.length() * walk_scene.party_frames
			host.sfx.play(0x2f)
		"break_bridge":
			host.sfx.play(host.sfx.STONE)
			host.sfx.drum_accent(true)
			walk_scene.start()
			walk_scene.shake = true
			walk_scene.end_tick = 18
		"caption":
			walk_scene.start()
			walk_scene.end_tick = command[2]
			if command.size() > 3:
				host.sfx.play(command[3])
				if command[3] == host.sfx.DRUM:
					host.sfx.drum_accent()
		"wait":
			walk_scene.start()
			walk_scene.end_tick = command[1]
			if command.size() > 2:
				walk_scene.blink_slot = command[2]
		"quiet":
			# $ADA9 等满 120 个逻辑帧。确认、取消键在等待期间会打断拜访。
			walk_scene.start()
			walk_scene.quiet = true
			walk_scene.end_tick = 120
		"watch_pass":
			field.s.flags.erase("pass_wait_skipped")
			walk_scene.start()
			walk_scene.quiet = true
			walk_scene.end_tick = 240
		"powder", "sluice":
			# $A6B2 命令 $3B。$FD 每隔两帧翻转第 2 位，共 64 次，最后才切换分屏。
			host.sfx.play(0x39 if command[0] == "sluice" else 0x3b)
			walk_scene.start()
			walk_scene.shake = true
			walk_scene.end_tick = 224 if command[0] == "sluice" else 128
		"lead", "guards", "messenger", "chen_arrive", "chen_leave", "fade", "south":
			match command[0]:
				"south":
					walk_scene.auto_party("6")
				"lead":
					walk_scene.lead(host, command[1])
				"guards":
					walk_scene.guards(host)
				"messenger":
					walk_scene.messenger(host)
				"chen_arrive", "chen_leave":
					walk_scene.chen(host, command[0] == "chen_arrive")
				"fade":
					walk_scene.fade(host, command[1], command[2] if command.size() > 2 else 0)
			redraw = true
		"temple":
			# $86EB 内外两段共用 $89=3。进门保留回村门格，再从内侧接着走。
			field.s.flags.temple_invited = true
			walk_scene.temple()
		"duel":
			walk_scene.duel(host)
		"chibi_sail":
			walk_scene.sail_to_battle(command[1])
		"withdraw":
			# $BDAB 清孔明的行军位，不改 HP 和存档队伍。司马懿在原关口等到 #768 读完。
			var walkers: Array = field.army.marching().duplicate()
			walkers.erase(8)
			field.show_walkers(walkers)
			host.form_up(Vector2.UP, true)
			host.people.sync_story(host, story.code)
			walk_scene.auto_party(FieldEvents.Tables.data.thunder.retreat)
		_:
			return Flow.UNHANDLED
	ui.change(ui.Mode.APPROACH)
	if command[0] == "caption":
		ui.show_caption(command[1])
	if redraw:
		host.refresh()
	return Flow.WAIT


# 转身、候场和人物靠近。
static func _actors(story, command: Array) -> Flow:
	var ui = story.ui
	var host = story.host
	match command[0]:
		"home", "turn":
			# 同一批命令可能刚刚换过候场人物，先按新场景装入，再设置朝向。
			host.people.sync_story(host, story.code)
			for actor in host.people.active:
				if actor.id != command[1]:
					continue
				if command[0] == "turn":
					actor.face = command[2]
				else:
					actor.at = actor.home
					actor.cell = actor.home
					actor.goal = actor.home
					actor.face = Vector2.DOWN
				break
			host.refresh()
		"face":
			host.facing[0] = command[1]
			host.refresh()
		"cue":
			host.people.cue = command[1]
		"face_hu":
			# $8765 只转 3 号人物槽。关羽和夫人保留来向。
			host.people.sync_story(host, story.code)
			var hu = host.people.by_role(270)
			if hu:
				hu.face = Vector2.LEFT
			host.refresh()
		"approach":
			if story.motion.approach(host, command[1]):
				ui.change(ui.Mode.APPROACH)
				return Flow.WAIT
			host.people.begin(host)
		"depart":
			if story.motion.depart(host, command[1]):
				ui.change(ui.Mode.APPROACH)
				return Flow.WAIT
		"look_around":
			story.motion.look_around(host)
			ui.change(ui.Mode.APPROACH)
			return Flow.WAIT
		"step_in":
			host.start_step(command[1])
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


# 渡船、传送、战斗和恢复。
static func _travel(story, command: Array) -> Flow:
	var ui = story.ui
	var field = story.field
	var host = story.host
	match command[0]:
		"sail":
			ui.change(ui.Mode.SAIL)
			return Flow.WAIT
		"land":
			host.finish_landing()
			return Flow.WAIT
		"field_loss":
			story.return_after_defeat(command[1])
			return Flow.WAIT
		"battle":
			if command[1] == 117:
				field.update_walk()  # $B83C 追兵转向后，开战前恢复孔明。
			if story.battle_allowed(command[1]):
				ui.encounter(command[1])
			return Flow.WAIT
		"lodge":
			field.inn.lodge(field, command[1] if command.size() > 1 else "")
			return Flow.WAIT
		"enter_city":
			host.arrive()
			story.recovery.visit(story, story.code)
			ui.change(ui.Mode.FIELD)
		"field_pos":
			if story.code != "00":
				host.open_map(host.by_code["00"])
			host.history.clear()
			host.pos = Vector2(command[1] + .5, command[2] + .5) * 16
			host.form_up(command[3], true)
			if command.size() > 4 and command[4]:
				story.spread_party(command[3])
			host.refresh()
		"enter_tomb":
			# $8094..$80DD 站在出口本格，面朝东，走出该格后可从任一方向折返。
			var gate: Dictionary = host.tomb.data.entry
			host.pending = [
				int(gate.world[0]), int(gate.world[1]), gate.room, int(gate.at[0]), int(gate.at[1]), 1
			]
			host.step_from = host.pos
			host.arrive()
			host.facing.fill(host.DOOR_FACING[int(gate.direction)])
			host.refresh()
		"bed":
			host.pos = Vector2(3.5, 6.5) * 16
			host.form_up(Vector2.DOWN, true)
			host.people.sync_story(host, story.code)
		"audience":
			story.at_council(command[1], Vector2.UP, true)
		"bridge":
			field.s.flags.recovery = 17
			host.update_story_pages()
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


# 荆州、博望与赤壁。
static func _jingzhou(story, command: Array) -> Flow:
	var ui = story.ui
	var field = story.field
	var host = story.host
	var roster = story.roster
	var walk_scene = story.walk_scene
	match command[0]:
		"xu_join":
			Three.Xu.join_party(story)
		"xu_leave":
			Three.Xu.leave_party(story)
		"xu_face":
			Three.Xu.face_leader(story)
		"changban":
			Four.Changban.change(story, command[1])
		"jingzhou":
			field.s.chapter = 3
			field.s.flags.chapter_three = Three.Step.REBELS
			field.s.flags.recovery = 6
			roster.enter_jingzhou()
			field.update_walk()
			story.transfer_party(
				["21", Vector2i(23, 6), "1C", Vector2i(32, 7), Vector2i(237, 159)], false, true
			)
			story.actions = [["fade", "in"]] + Three.REPORT + story.actions
		"xinye":
			story.xinye_council()
		"report_bowang":
			# $9BF6 先撤孔明，$8003 再把刘备以满兵追加到现有队尾。来使留到离殿。
			roster.leave([8])
			field.army.replenish(1)
			story.set_stage(Three.Step.COMPLETE)
			host.bgm.celebrate()
		"drink":
			# $97E3 只右移关羽的当前兵力，不清 $661A 的出战、军师位。
			field.army.set_troops(2, int(field.army.member(2).hp) >> 1, field.army.standing(2))
		"chibi_squad":
			_place_chibi_fleet(host)
		"chibi_view":
			_chibi_camera(story, command[1], command[2])
		"pan":
			# $BE66 跟随画面中心滚动；海上船只由 $B9AD 的时序单独调度。
			host.people.cue = command[1]
			host.people.sync_story(host, story.code)
			walk_scene.start()
			walk_scene.party = command[2]
			walk_scene.end_tick = command[3] if command.size() > 3 else walk_scene.party.length() * 8
			if not command[1].begins_with("naval_"):
				walk_scene.move_slot(host, 56, command[2], false)
			ui.change(ui.Mode.APPROACH)
			host.refresh()
			return Flow.WAIT
		"chibi_recall":
			roster.recall_wu()
			field.update_walk()
		"chibi_trial":
			story.set_stage(Four.Step.LAW)
			# $74B3E → $8186(4) 江夏。门坐标用于返回，殿中留出会审通道。
			story.transfer_party(["50", Vector2i(23, 6), "38", Vector2i(14, 14), Vector2i(247, 202)])
			host.people.cue = "trial"
			host.people.sync_story(host, story.code)
			host.refresh()
		"chibi_end":
			host.people.cue = ""
			story.set_stage(Four.Step.COMPLETE)
			story.init_chapter_five(true)
			return Flow.WAIT
		"chain_repeat":
			story.actions = Four.chain_offer(int(host.pos.x / 16), true) + story.actions
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


static func _place_chibi_fleet(host) -> void:
	var arrival: Dictionary = Four.Paths.direct.arrival
	host.open_map(host.by_code[arrival.room], true, -1, true)
	host.pos = (Vector2(arrival.point[0], arrival.point[1]) - host.people.origin) * 16 + Vector2(8, 8)
	host.form_up(Vector2.UP, true)
	# $B990 进入第一段卷屏时，主船比两条随行船的 $05A0 计数多一帧。
	host.gait = 0x81
	host.refresh()


static func _chibi_camera(story, scene: String, at) -> void:
	var host = story.host
	# 仅镜头，不能走到格事件或消耗步数。村落 24 使用自己的地图原点。
	var room := "24" if scene == "provisions" else "00"
	if story.code != room:
		host.open_map(host.by_code[room], true, -1, true)
	host.pos = Vector2(at) * 16 + Vector2(8, 8)
	host.form_up(Vector2.UP, true)
	host.people.cue = scene
	host.people.sync_story(host, story.code)
	for actor in host.people.active:
		if actor.id == 56:
			actor.face = Vector2.UP if scene == "provisions" else Vector2.DOWN
		if actor.id == 59:
			actor.face = Vector2.DOWN
		if actor.id == 15:
			actor.face = Vector2.UP
	host.refresh()


# 南征任务与宴会出场。
static func _southern_campaign(story, command: Array) -> Flow:
	var ui = story.ui
	var field = story.field
	var host = story.host
	var roster = story.roster
	var walk_scene = story.walk_scene
	match command[0]:
		"wuling_view":
			host.pos = Vector2(13.5, 28.5 if command[1] else 29.5) * 16
			host.form_up(Vector2.UP, true)
			if not command[1]:
				story.spread_party(Vector2.UP)
			host.refresh()
		"south_goal":
			story.set_stage(Five.south_goal(field.s.flags))
		"feast_hall":
			host.history.append([host.index, Vector2(14.5, 17.5) * 16, Vector2.DOWN])
			host.open_map(host.by_code["9E"], true)
			story.at_council(Vector2i(7, 29))
		"escort_feast":
			# $A74B 只抽走孔明。$BE9C–$BED4 还有两人或以上时，队伍留在城门格。
			host.people.sync_story(host, story.code)
			walk_scene.start()
			if host.people.cue == "invitation":
				var waiting: Array = field.army.active()
				waiting.erase(8)
				if field.s.order.size() >= 3 and waiting:
					field.show_walkers([waiting[0]])
				else:
					host.walk_count = 0
			walk_scene.party = "U".repeat(command[2])
			walk_scene.end_tick = 8 * command[2]
			walk_scene.move_slot(host, command[1], walk_scene.party, false)
			walk_scene.move_slot(host, 501, walk_scene.party, false)
			ui.change(ui.Mode.APPROACH)
			host.refresh()
			return Flow.WAIT
		"feast_party":
			roster.deploy_lu(true)
			field.update_walk()
		"feast_guests":
			_feast_guests(story)
		"feast_entry":
			host.people.guests_entered += 1
		_:
			return Flow.UNHANDLED
	return Flow.NEXT


static func _feast_guests(story) -> void:
	var host = story.host
	var field = story.field
	var walk_scene = story.walk_scene
	host.people.cue = "reunion"
	host.people.guests_entered = 0
	host.people.sync_story(host, story.code)
	var guests: Array = host.people.feast_guests(host)
	if guests.size() > 1:
		field.s.flags.battle_enemy = guests[1]
	# $A94B–$A976 每人载入六帧，走到位、转身，下一个人方可入场。
	var arrivals := [["turn", 500, Vector2.DOWN], ["turn", 504, Vector2.UP]]
	for i in guests.size():
		var entry_plan: Array = walk_scene.Paths.segments(
			0x76964, Vector2i(128, 219), Vector2i.ZERO, 0, 4 + i
		)
		if guests[i] == 8:
			# 孔明已在殿中。保留原槽、行走时长和后续对白判断，省去重复出现的第二个孔明。
			arrivals.append(["wait", 6 + int(entry_plan[0][2]) * 16 / int(entry_plan[0][1])])
			continue
		arrivals.append_array(
			[
				["wait", 6],
				["feast_entry"],
				["march", [[501 + i, {"callsite": 0x76964, "at": Vector2i(128, 219), "slot": 4 + i}, true]]]
			]
		)
		if i != 1:
			arrivals.append(["turn", 501 + i, Vector2.RIGHT if i == 0 else Vector2.LEFT])
	story.actions = arrivals + story.actions


# 入蜀、天水与北伐。
static func _western_campaign(story, command: Array) -> Flow:
	var field = story.field
	var host = story.host
	var roster = story.roster
	match command[0]:
		"fushui":
			field.s.flags.recovery = 20
			if field.army.active().is_empty() and 3 in field.s.order:
				field.s.flags.fushui_lead = true
				field.update_walk()
			story.recovery.place(story, 20, true)
		"fushui_relief":
			roster.fushui_relief()
			field.update_walk()
			host.bgm.celebrate()
		"jiang_stays":
			# $B7AA → $EBDF，姜维独自出殿时已经离队。
			if 18 in field.s.order:
				field.s.order.erase(18)
				field.s.reserve.append(18)
				if field.s.advisor == 18:
					field.s.advisor = 0
				field.update_walk()
		"return_from_tianshui":
			# $B7F8 → $8013，孔明归队时不自动担任军师。
			field.s.flags.bo_done = true
			roster.return_from_post(8)
			field.update_walk()
			host.bgm.celebrate()
		"jiang_home":
			# $B4F2 → $8186 记录 7。村外落点在东侧一格，普通进村才从原门格回去。
			story.transfer_party(
				["R47-14", Vector2i(8, 4), "P60-20", Vector2i(17, 25), Vector2i(85, 201)], false, true
			)
			host.refresh()
		"anding":
			# $8186 第 6 号记录。安定殿门和城门各保留实际踏入的门格。
			story.transfer_party(
				["97", Vector2i(7, 6), "8D", Vector2i(24, 7), Vector2i(203, 144)], false, true
			)
			host.refresh()
		"ma_joined":
			if field.s.members.has("123") and field.s.members.has("124"):
				field.s.flags.ma_done = true
		"pang_return":
			field.s.flags.recovery = 19
			story.recovery.place(story, 19, true)
		"shu_dispatch":
			# $B09F 清空旧战位，$8013 / $800B 以普通队员身份加入庞统、张飞。
			story.set_stage(Six.Step.SHU)
			roster.muster_story_pair([15, 3])
			field.update_walk()
			story.at_council(Vector2i(7, 7), Vector2.UP, true)
		"offer_son":
			story.actions.push_front(Six.son_offer(command[1]))
		_:
			return Flow.UNHANDLED
	return Flow.NEXT
