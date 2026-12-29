extends RefCounted
const MemoryMode = preload("res://game/state/memory_mode.gd")
## 剧情状态只随军队存入十五个存档位。对话、选择、战斗、渡船期间不开放存档。
## 各章负责生成指令。这里管理队伍、剧情阶段与场景之间的衔接。
const Progress = preload("res://game/story/story_progress.gd")
const Commands = preload("res://game/story/story_commands.gd")
const Arrivals = preload("res://game/story/arrival_events.gd")
const Outcome = preload("res://game/story/battle_outcome.gd")
const Goals = preload("res://game/story/campaign_goals.gd")
const FieldDialogue = preload("res://game/story/field_dialogue.gd")
const Chapter = preload("res://game/story/chapter_one.gd")
const Step = Chapter.Step
const Two = preload("res://game/story/chapter_two.gd")
const Three = preload("res://game/story/chapter_three.gd")
const Four = preload("res://game/story/chapter_four.gd")
const Five = preload("res://game/story/chapter_five.gd")
const Six = preload("res://game/story/chapter_six.gd")
const Residents = preload("res://game/story/resident_rules.gd")
const Choices = preload("res://game/story/story_choices.gd")
const Rift = preload("res://game/story/time_rift.gd")
const FieldEvents = preload("res://game/story/field_events.gd")
const Roster = preload("res://game/state/party_roster.gd")
const Names = preload("res://game/state/officer_names.gd")
var motion := preload("res://game/world/npc_motion.gd").new()
var ferry := preload("res://game/world/ferry.gd").new()
var chibi_fleet := preload("res://game/world/chibi_fleet.gd").new()
var gates_four: Dictionary = {}
var walk_scene := preload("res://game/world/story_walk.gd").new()
var recovery := preload("res://game/story/recovery.gd").new()
var resident_dialogue := preload("res://game/story/resident_dialogue.gd").new()
var ui
var host
var field
var roster
var data: Dictionary
var text_all: Dictionary
const BattleDialogue = preload("res://game/battle/battle_dialogue.gd")
var battle_dialogue: Dictionary = BattleDialogue.pages
var actions: Array = []
var dialogue := false
var celebrate_on_last_page := false
var chapter: int:
	get:
		return field.s.chapter if field else 1
var view: String:
	get:
		return field.s.flags.get("chapter_two_view", "guan")
var step: int:
	get:
		return Progress.stage(field.s) if field else -1
var code: String:
	get:
		return host.maps[host.index].code


func setup(front):
	ui = front
	host = ui.host
	field = ui.field
	roster = Roster.new(field.army)
	data = host.game_data.table("chapter_one")
	for group in FieldEvents.Tables.data.order["3"]:
		gates_four[FieldEvents.Tables.at(int(group))] = int(group)
	text_all = FieldDialogue.system
	host.add_world(ferry)
	ferry.setup(data)


func new_game():
	MemoryMode.log_memory("P:campaign.new_game")
	actions.clear()
	dialogue = false
	celebrate_on_last_page = false
	ferry.setup(data)
	field.army.reset(true)
	field.s.flags.chapter_one = Step.AUDIENCE
	field.s.flags.recovery = 0
	field.home_load = false
	host.bgm.late_chapter = false
	host.manual_zoom = false
	host.paper.reset_camera()
	host.people.alternate_id = -1
	MemoryMode.log_memory("P:campaign.before_update_walk")
	field.update_walk()
	MemoryMode.log_memory("P:campaign.before_xuzhou")
	ui.xuzhou()
	ui.change(ui.Mode.FIELD)
	MemoryMode.log_memory("P:campaign.end")


func has_map() -> bool:
	if chapter != 1:
		return false
	# $A9FE 用 $6500 位 1（地图洞第七箱）。兼容只有开箱位的旧档。
	return field.s.found.has(data.map_key) or roster.carries(Chapter.MAP)


func goal() -> String:
	return Goals.current(self)


func set_stage(next: int):
	if chapter == 1 and next == Step.LETTER:
		field.s.flags.recovery = 1
	if chapter == 3 and next == Three.Step.BOWANG:
		field.s.flags.recovery = 8
	field.s.flags[Progress.stage_key(chapter)] = next
	if chapter == 3 and next == Three.Step.SIMA1:
		host.update_story_pages()
	if chapter >= 3:
		roster.sync_story()
	# 同一场景内只增减出场人物，保留其余人物的交谈朝向、位置与步态。
	host.people.sync_story(host, code)
	field.update_walk()
	host.refresh()


func visible(step_now: int, map_code: String, id: int, escorts: bool, rom := 0) -> bool:
	if step_now < 0:
		return true
	var fl: Dictionary = field.s.flags
	if Rift.left_hall(fl, map_code, id):
		return false
	var has_shu_map: bool = map_code == "P125-18" and roster.carries(0x6f)
	if not Residents.allowed(chapter, step_now, map_code, id, rom, fl, field.s.members, has_shu_map):
		return false
	if chapter == 2:
		return Two.visible(step_now, view, map_code, id, fl, rom)
	if chapter == 1:
		return Chapter.visible(step_now, map_code, id, escorts)
	return true


func has_escorts() -> bool:
	return field != null and field.s.members.has("201")


func talk(slot: int) -> bool:
	if step < 0 or slot < 0:
		return false
	if code == "9A" and ui.wu.messenger(slot):
		return true
	if Four.Changban.Party.active(field.s):
		var commands := Four.Changban.talk(self, slot)
		if not commands.is_empty():
			run(commands)
			return true
	if slot == Rift.LIN:
		if not Rift.visiting(self, code):
			return false
		run(Rift.greeting(self))
		return true
	if slot == Three.Xu.GUEST and Three.street_guest(self, code):
		run(Three.Xu.meeting(field.army) + [["stage", Three.Step.VISIT]])
		return true
	if slot >= host.people.cast.size():
		return false
	var row: Dictionary = host.people.cast[slot]
	if slot == 139 and chapter == 4 and code == "21" and host.people.cue in ["cai", "cai_right"]:
		run(Four.cai_leaves(Vector2i(host.pos / 16), host.people.cue == "cai_right"))
		return true
	if slot == 508 and code == "S45-26" and host.people.cue == "pang_yi":
		run([["say", "468"]])
		return true
	if not visible(step, code, int(row.id), has_escorts(), int(row.rom)):
		return false
	if Rift.offer(self, int(row.id)):
		return true
	if chapter == 5 and code == "R47-10" and int(row.id) == 70:
		return meet_huang()
	# 五丈原另一个同造型行人只说石阵线索，不出售药物。
	if chapter == 6 and code == "85" and int(row.rom) == 0x6a215:
		return false
	var commands := _conversation(slot, row)
	commands = resident_dialogue.commands_for(self, slot, commands)
	# 不计索要地图、交信问答、翻页或胡华的同号居民。读完一次复谈才计数。
	if (
		code == "1E"
		and int(row.id) == 0x104
		and (chapter > 1 or step >= Step.FERRY)
		and not Rift.present(self)
	):
		if commands.is_empty():
			commands = [["say", "124"]]
		commands = commands + [["rift_visit"]]
	if commands.is_empty():
		return false
	run(commands)
	return true


# 先生成本章对白，再由 talk 统一应用居民状态和复谈计数。
func _conversation(slot: int, row: Dictionary) -> Array:
	var speaker := int(row.id)
	var address := int(row.rom)
	var flags: Dictionary = field.s.flags
	if chapter >= 5 and code == "3C" and speaker == 7:
		# $B17C 陈登在新野建成后单独复命，拒绝后仍留在原处。
		return [["say", "7d5"], ["ask", "让陈登归队吗", [["chen_return"], ["say", "7d6", true]], "7d5"]]
	match chapter:
		2:
			var line := Two.city_line(address, flags) if code == "10" else ""
			if not line.is_empty():
				return [["say", line]]
			return Two.speak(step, view, code, speaker, roster, address)
		3:
			return Three.speak(step, code, speaker, flags, Vector2i(host.pos / 16), field.s.advisor)
		4:
			return _chibi_conversation(speaker, address, flags)
		5:
			return _jingzhou_conversation(speaker, slot, flags)
		6:
			return _shu_conversation(speaker, address, flags)
	return Chapter.speak(step, code, speaker, flags, speaker == 0x104 and has_map(), has_escorts())


func _chibi_conversation(speaker: int, address: int, flags: Dictionary) -> Array:
	if step in [Four.Step.TASKS, Four.Step.WIND] and address == 0x69662:
		return [["say", "24a"], ["flag", "heard_island"], ["stage", Four.Step.WIND]]
	if step == Four.Step.WIND and address == 0x68fd0 and not flags.get("fire_book", false):
		# $254 → $760A0。$71 入袋成功后才结算对白和旗位，满包取消可以再谈。
		return [["say", "254"], ["gift", "254", [["flag", "fire_book"], ["flag", "witch_done"]]]]
	if code == "37" and speaker == 322:
		# $9F5A 只挂在老树下的居民身上，旁边的同造型行人只提示东村的线索。
		if address != 0x697d1:
			return []
	return Four.speak(step, code, speaker, roster, Vector2i(host.pos / 16))


func _jingzhou_conversation(speaker: int, slot: int, flags: Dictionary) -> Array:
	if code == "R47-8" and slot in [80, 81] and host.people.cue == "ma_open":
		return [["say", "589" if step >= Five.Step.REBEL else "2f8"]]
	if code == "42" and slot == 267 and host.people.cue == "pang_open":
		return [["say", "2f8"]]
	return Five.speak(
		step, code, speaker, flags, slot, field.army.active(), host.facing[0], int(host.pos.x / 16)
	)


func _shu_conversation(speaker: int, address: int, flags: Dictionary) -> Array:
	if code == "30" and step == Six.Step.MIANZHU and address in [0x69761, 0x6976a, 0x69773, 0x6977c]:
		return [["say", "4c8"], ["battle", 79]]
	if code == "83" and address == 0x6a1a6:
		# $BAA7 先问是否取水，再检查水壶。只有把泉水交给黄石公才收走水壶。
		var draw_water := [["say", "703"]]
		if roster.carries(0x6c):
			draw_water = (
				[["say", "758"]]
				if flags.get("spring_water", false)
				else [["say", "757"], ["flag", "spring_water"]]
			)
		return [["say", "702"], ["ask", "取些泉水吗", draw_water, "702"]]
	return Six.speak(step, code, speaker, flags, roster, Vector2i(host.pos / 16))


func on_page_revealed():
	if celebrate_on_last_page and ui.page == ui.pages.size() - 1:
		celebrate_on_last_page = false
		host.bgm.celebrate()


func say(body: String, celebrate := false, waits: Dictionary = {}, item_id := 0):
	dialogue = true
	celebrate_on_last_page = celebrate
	ui.talking = -1
	ui.open_pages(body, waits, item_id)


# 日版所有章节共用 $D297。剧情事件按原编号分派，系统短语留用三位编号。
func text_for(key: String) -> String:
	# 等常驻 NPC 回调选定编号后再替换正文，保留孙权复谈位以及交箭、复命分支。
	if (
		chapter == 4
		and key in Four.CHAISANG_TALKS
		and code == "3A"
		and step >= Four.Step.TASKS
		and step < Four.Step.CHAIN
	):
		return "\f".join(Four.CHAISANG_TALKS[key])
	if FieldDialogue.has(key):
		return fill_placeholders(FieldDialogue.text(key))
	var n := key.hex_to_int()
	if n >= 0 and n < 256:
		return fill_placeholders(data.text.get("%03x" % n, text_all.get("%x" % n, "……")))
	return "……"


func has_field_line(key: String) -> bool:
	if FieldDialogue.has(key):
		return true
	if key.hex_to_int() >= 256 or not text_all.has(key):
		return false
	var line: String = text_all[key]
	return not line.is_empty() and not line.is_valid_int()


## $D277 控制码占位统一替换：{self}/{enemy}/{join}/{pXX}。
func fill_placeholders(line: String) -> String:
	var leader: String = field.army.speaker_name()
	line = FieldDialogue.with_leader(line, leader).replace("{?d6}", leader)
	line = line.replace("{enemy}", field.army.who(field.s.flags.get("battle_enemy", 0)))
	line = line.replace("{join}", field.army.who(field.s.flags.get("join_enemy", 0)))
	for k in ["01", "02", "03", "07", "08", "0b", "0c", "0f"]:
		var tok: String = "{p" + k + "}"
		if line.contains(tok):
			line = line.replace(tok, field.army.who(k.hex_to_int()))
	for v in ["{general}", "{?e9}", "{?a0}", "{?ee}"]:
		line = line.replace(v, "")
	return Names.dialogue(line)


func resume_dialogue():
	# 跳过对白时仍结算末页短曲，正常翻页已清掉标记。
	if celebrate_on_last_page:
		celebrate_on_last_page = false
		host.bgm.celebrate()
	dialogue = false
	run([])


func run(commands: Array):
	execute_commands(commands)
	# 交谈、入队、战果都可在同一个阶段改写出场条件；不重置仍在走动的居民。
	if chapter >= 2 and step >= 0:
		host.people.sync_story(host, code)


func middle_xinye() -> bool:
	return (
		chapter >= 4 or (chapter == 3 and step >= Three.Step.BOWANG and field.s.flags.get("done_22", false))
	)


func at_council(tile: Vector2i, direction := Vector2.UP, in_line := false):
	host.pos = Vector2(tile) * 16 + Vector2(8, 8)
	host.place_party(direction)
	if in_line:
		spread_party(direction)
	host.refresh()


# $88A4 新野门表。$33 由吕布阵亡对白 $598 写入，第五章前半仍用 3B。
func late_xinye() -> bool:
	return (
		chapter > 5 or (chapter == 5 and (field.s.flags.get("done_55", false) or step >= Five.Step.ALLIANCE))
	)


func xinye_council():
	# $8186 第三项。原卡直接切到中期新野，回程仍要通过正确的城门。
	if code != "3F":
		host.history.clear()
		host.history.append([host.by_code["00"], Vector2(233.5, 140.5) * 16, Vector2.DOWN])
		host.history.append([host.by_code["3B"], Vector2(14.5, 9.5) * 16, Vector2.DOWN])
		host.open_map(host.by_code["3F"], true)
	# 日版 $9A6C → $811D 先编入诸葛亮、赵云，再在 (6,6) 面南叠队。
	# 不能等到 205 结束才换领队，否则会和同堂领命的武将重复。
	if chapter == 3 and step == Three.Step.BOWANG and not field.s.flags.get("done_23", false):
		# $9A44 撤去旧槽，$8013/$800F 都以 $80 重新入队，$811D 复制三字节兵力上限。
		roster.muster_story_pair([8, 11])
		field.update_walk()
		at_council(Vector2i(6, 6), Vector2.DOWN)
	else:
		at_council(Vector2i(6, 6))


# 道具在交谈或事件位置使用。独立保存“是”才执行的指令，出示凭证和消耗物品分别处理。
func offer_item_use(cmd: Array):
	var items: Array = cmd[1] if cmd[1] is Array else [cmd[1]]
	var names := PackedStringArray()
	for id in items:
		var item_name: String = field.army.item(id).name
		if not roster.carries(id):
			actions.clear()
			say("没有" + item_name + "。", false, {}, id)
			return
		names.append(item_name)
	var question := "是否使用" + "和".join(names) + "？"
	var answer := func(i: int):
		if i == 0:
			run(cmd[2])
		elif cmd.size() > 3:
			run(Choices.answer(cmd, i))
		else:
			run([])
	field.story_question(question, answer, items)
	host.refresh()


# 新事件先于未完成的旧指令执行。回调中 run([]) 从同一个队头继续。
func execute_commands(commands: Array) -> void:
	if not commands.is_empty():
		actions = commands + actions
	while not actions.is_empty():
		var command: Array = actions.pop_front()
		if Commands.execute(self, command) == Commands.Flow.WAIT:
			return


func disturb_sleep():
	if not walk_scene.active or not walk_scene.quiet:
		return
	walk_scene.active = false
	walk_scene.quiet = false
	actions.clear()
	ui.change(ui.Mode.FIELD)
	if code == "31":
		field.s.flags.pass_wait_skipped = true
		return
	run([["say", "1da"]])


func advance_approach(dt: float):
	if walk_scene.active:
		if walk_scene.advance(host, dt):
			walk_scene.quiet = false
			ui.change(ui.Mode.FIELD)
			# 东征的居民由东征剧本布置，不从主线的同号地图刷新。
			if ui.wu.active and ui.wu.road.chasing_lu:
				ui.wu.road.spring_ambush()
			elif not ui.wu.active:
				run([])
		return
	var meeting := not motion.looking and not motion.departing
	if motion.advance(host, dt):
		if meeting:
			host.people.begin(host)
		ui.change(ui.Mode.FIELD)
		run([])


# $B606 → $8186 记录 5。在成都客栈过夜，回程落到西侧客栈的街门。
func wake_in_chengdu():
	transfer_party(["07", Vector2i(2, 5), "4E", Vector2i(11, 37), Vector2i(55, 161)], true)
	field.s.flags.liu_surrender = true
	host.refresh()


# $E626 将跟队者依次排在队首身后，$E6A2 则全员叠在同一格。
# 特殊演出的起始队列只决定初始站位，之后仍用普通行军规则。
func spread_party(direction: Vector2):
	for i in range(1, 3):
		host.facing[i] = direction
		host.spots[i] = host.pos - direction * 16 * i
		host.goals[i] = host.spots[i]


func transfer_party(site: Array, keep_music := false, in_line := false):
	host.history.clear()
	host.history.append([host.by_code["00"], Vector2(site[4]) * 16 + Vector2(8, 8), Vector2.DOWN])
	host.history.append([host.by_code[site[2]], Vector2(site[3]) * 16 + Vector2(8, 8), Vector2.DOWN])
	host.open_map(host.by_code[site[0]], true, -1, keep_music)
	host.pos = Vector2(site[1]) * 16 + Vector2(8, 8)
	host.place_party(Vector2.UP if in_line else Vector2.DOWN)
	if in_line:
		spread_party(Vector2.UP)
	host.gate_delay = .16


## $EC42/$ECF1 视角换队：投书拆队（刘备留冀州），城南合队回刘备。
func swap_parties():
	var s = field.s
	if view == "liu":
		var ids: Array = s.order + s.reserve
		roster.leave(ids.filter(func(id): return id != 1))
		var snapshot: Dictionary = {"order": [1], "reserve": [], "members": {}}
		snapshot.members["1"] = s.members["1"]
		s.flags.chapter_two_liu = snapshot
		s.order = [2]
		s.erase("march_slots")
		s.reserve = []
		s.members = {}
		var bags: Dictionary = s.flags.get("left_gear", {})
		s.members["2"] = {"hp": field.army.maximum(2), "bag": (bags.get("2", []) as Array).duplicate(true)}
		field.army.split_gear(2, true)
		bags.erase("2")
		s.flags.chapter_two_view = "guan"
		s.flags.recovery = maxi(3, int(s.flags.get("recovery", 2)))
		s.flags.guan_room_started = true
		s.advisor = 0
		transfer_party(Two.GUAN_ROOM)
	else:
		# 城南合队：关羽队并入刘备队快照，陈登随后 join 归队。
		var snap: Dictionary = s.flags.get("chapter_two_liu", {"order": [1], "reserve": [], "members": {}})
		for id in snap.order + snap.reserve:
			if not s.members.has(str(id)):
				s.members[str(id)] = snap.members[str(id)]
		s.order = (snap.order as Array) + s.order
		for id in snap.order + snap.reserve:
			field.army.split_gear(id)
		s.flags.chapter_two_view = "liu"
		s.flags.guanding_wait = true
		# $98E4 刘备先作为队首归队。之后才是关平送信与陈登归队。
		field.army.replenish(1)
		roster.arrange([1], false)
		transfer_party(Two.LIU_ROOM)
	field.update_walk()
	host.refresh()


func battle_allowed(group: int) -> bool:
	if Four.Changban.Party.active(field.s):
		return group in Four.Changban.Party.FOES
	if group in FieldEvents.groups(chapter, step):
		return true
	if chapter == 2 and step == Two.Step.AUDIENCE:
		return group in Two.BAIMA.values()
	if chapter == 2 and step == Two.Step.FERRY:
		return group == 14
	if chapter == 2 and group == 17 and Two.gucheng_open(step):
		return view == "guan" and Two.won(field.s.flags, 16) and not Two.won(field.s.flags, 17)
	if chapter == 2:
		return Two.BATTLES.get(step, -1) == group or Two.AUTO.get(step, [0, []])[0] == group
	if chapter == 3:
		if group in [19, 20, 21]:
			return (
				step <= Three.Step.GONG_DU
				and not Three.cleared(step, Three.AUTO[group - 19][1][0], field.s.flags)
			)
		return (step == Three.Step.VISIT and group == 22) or (step == Three.Step.BOWANG and group in [22, 23])
	if chapter == 4:
		if step == Four.Step.SEEK:
			return group in [24, 25]
		if step == Four.Step.WIND:
			return group == 27
		if step == Four.Step.ARROWS:
			return group == 26
		if group == 32:
			return step == Four.Step.HUARONG
		return step in [Four.Step.RED, Four.Step.HUARONG] and group in [28, 29, 30, 31]
	if chapter == 5:
		# 城外坐标战由 FieldEvents 管理，以下为进城迎击、临时编队及交谈触发。
		if step <= Five.Step.NANJUN:
			return group in [35, 36]
		if step == Five.Step.FANCHENG:
			return group == 40
		if step == Five.Step.JINNANG:
			return group in [43, 44]
		return step >= Five.Step.LINGLING and step <= Five.Step.CHANGSHA and group in [47, 48, 49, 50]
	if chapter == 6:
		# 野外关口交给 FieldEvents，单独记录由对话、站位和战后回调启动的组。
		var six_groups: Dictionary = {
			Six.Step.PANGTONG: [56],
			Six.Step.SHU: [57, 62, 64],
			Six.Step.LUOFENG: [66, 67],
			Six.Step.YAN: [69, 70, 71, 72, 73, 76],
			Six.Step.MIANZHU: [76, 78, 79, 80, 82],
			Six.Step.HANZHONG: [83],
			Six.Step.BEIFA: [94, 96],
			Six.Step.JIETING: [99, 100, 111, 112],
			Six.Step.WEI: [113, 116, 117],
			Six.Step.LAST: [119, 123]
		}
		return group in six_groups.get(step, [])
	return Chapter.BATTLES.get(step, -1) == group


func at_city_gate(p: Vector2i) -> bool:
	if chapter != 1:
		return false
	return code == "00" and p == FieldEvents.Tables.at(5)


func has_sea_route() -> bool:
	if code not in ["00", "01"]:
		return false
	if ui.wu.active:
		return ui.wu.road.moored_port() >= 0
	if chapter == 2:
		return (
			step == Two.Step.AUDIENCE
			or (view == "guan" and step >= Two.Step.FERRY and not field.s.flags.get("mengjin_crossed", false))
		)
	return chapter >= 4


# $95E7 只放置一条船。$20–$23 区分柴桑的两线，$25/$26、$62/$63 和
# $76/$77 是同一条渡船在两岸间切换。出发不需要菜单或确认。
func ferry_route() -> int:
	var f: Dictionary = field.s.flags
	if chapter == 2:
		if step == Two.Step.AUDIENCE:
			return 2 if field.s.members.has("32") or field.s.members.has("33") else 0
		return 5 if has_sea_route() else 0
	if chapter == 4:
		if step < Four.Step.TASKS or step > Four.Step.RED:
			return 0
		if step == Four.Step.RED:
			return 12
		if step == Four.Step.WIND and f.get("witch_done", false):
			return 13
		if step <= Four.Step.WIND and (f.get("heard_island", false) or f.get("voyage_paid", false)):
			return 12
		if step == Four.Step.CHAIN and f.get("sun_referred", false) and not f.get("pangtong_done", false):
			return 11
		# $82C9 取箭才置 $1E。$AE20 在襄阳街上由柴桑出发改为江夏返航。
		# 提前回到柴桑（如战败复归）仍须能去襄阳取箭。
		if step == Four.Step.ARROWS and not roster.carries(0x75):
			return 11
		return 10
	if chapter == 5:
		return 15 if f.get("ferry_fan", false) else 14
	if chapter == 6:
		if f.get("luoyang_rest", false):
			return 0
		if f.get("halberd", false) and not f.get("ferry_east_off", false):
			return 33 if f.get("ferry_east", false) else 32
		if f.get("done_99", false):
			return 30 if f.get("ferry_jie", false) else 29
		if f.get("rein_done", false) or step >= Six.Step.YAN:
			return 17
		if step >= Six.Step.SHU:
			return 16 if f.get("sent_done", false) or f.get("liu_done", false) or step > Six.Step.SHU else 0
	return 0


func moored_port() -> int:
	if ui.wu.active:
		return ui.wu.road.moored_port()
	var n := ferry_route()
	if not n:
		return -1
	var f: Dictionary = field.s.flags
	if n == 2 and f.get("baima_south", false):
		return 2
	if n == 10 and f.get("wu_shore", false):
		return 5
	if n == 12 and f.get("island_shore", false) and step != Four.Step.RED:
		return 6
	if n == 11 and f.get("xia_shore", false):
		return 4
	if n == 16 and f.get("fu_shore", false):
		return 9
	if n == 17 and f.get("ba_shore", false):
		return 10
	return int(ferry.db.routes[str(n)].start)


func board_if_ready(d: Vector2) -> bool:
	if not has_sea_route():
		return false
	var port := Vector2i(host.pos / 16)
	if d != ferry.outward.get(port, Vector2.ZERO):
		return false
	var n := ferry_route()
	if not n or ferry.source(n) != port or moored_port() != int(ferry.db.routes[str(n)].start):
		return false
	ferry.sail(host, n, chapter == 4 and step == Four.Step.RED)
	ui.change(ui.Mode.SAIL)
	return true


# $8FEA–$92D0。司闸、巴关的两场战斗和越隽开门均检查脚下与正前方的格子。
# 日版 $A7BC 从道具指令进入。初次点火须主动调查，战败后重返北门则接续守军战。
func try_firepot(target: Vector2i) -> bool:
	if chapter != 6 or code != "30" or step != Six.Step.MIANZHU or field.s.flags.get("done_80", false):
		return false
	if target not in [Vector2i(8, 4), Vector2i(9, 4), Vector2i(8, 5)]:
		return false
	if field.s.flags.get("resume_fight", -1) == 80:
		ui.encounter(80)
	elif roster.carries(0x7d):
		run([["use", 0x7d, [["take", 0x7d], ["say", "4c9"], ["battle", 80]]]])
	else:
		return false
	return true


# 日版 $8FEA 查闸房门锁，$901F 另查把手和退水记录。提前绕到坝上也不能穿门。
func try_sluice(target: Vector2i, investigate_lock: bool) -> bool:
	if code not in ["57", "V14-30-45"] or step < 0:
		return false
	var flags: Dictionary = field.s.flags
	if flags.get("dam_open", false):
		return false
	var ready := chapter == 6 and step == Six.Step.LUOFENG
	if code == "57":
		if target != Vector2i(41, 20) or flags.get("dam_key", false):
			return false
		if ready and roster.carries(0x7c):
			# $A776 才是使用钥匙的入口。按方向只挡门，不替玩家选择道具。
			if not investigate_lock:
				return true
			run([["use", 0x7c, [["take", 0x7c], ["say", "46d"], ["flag", "dam_key"]]]])
		else:
			run([["say", "46c"]])
		return true
	if target.x != 12 or target.y not in [5, 6]:
		return false
	# 旧档可能已在未解锁的闸房内。保留原路退出，不能跳过钥匙直接放水。
	if not ready or not flags.get("dam_key", false):
		run([["say", "46c"]])
		return true
	run(
		[
			["say", "46e"],
			["ask", "扳动把手吗", [["say", "46f"], ["sluice"], ["say", "470"], ["flag", "dam_open"]], "46e"]
		]
	)
	return true


func shu_step(cell: Vector2i, d: Vector2) -> bool:
	var f: Dictionary = field.s.flags
	var here := Vector2i(host.pos / 16)
	if step == Six.Step.MIANZHU:
		if f.get("resume_fight", -1) == 80 and try_firepot(cell):
			return true
		# $92D1。金雁桥前按下，张任和队首同时接近。拒绝仍停在桥边。
		if (
			code in ["00", "01"]
			and here == Vector2i(54, 145)
			and d == Vector2.DOWN
			and not f.get("done_82", false)
		):
			run([["say", "4d6"], ["ask", "应战吗", [["say", "4d7"], ["duel"], ["battle", 82]], "4d6"]])
			return true
	if step == Six.Step.LUOFENG:
		# $A109 即使追兵战全灭也置 $6348 的 $10，城门不再重战。
		# $92EC 直到 $B3A6 接受援军才开放大殿南门。
		if code == "93" and Six.relief_due(f) and cell.y >= 30:
			return true
	if code == "32" and here == Vector2i(7, 33) and d == Vector2.DOWN:
		run([["say", "490"]])
		return true
	if step == Six.Step.YAN:
		if code == "31" and cell == FieldEvents.Tables.at(69) and not f.get("pass_clear", false):
			var group: int = f.get("pass_retry_group", 0)
			if group == 0 and f.get("done_69", false):
				return false
			ui.encounter(group if group else 69)
			return true
		if code == "R56-12" and cell.y in [14, 29] and not f.get("pass_clear", false):
			if f.get("pass_warned", false):
				ui.encounter(70)
			else:
				run([["say", "48c"], ["battle", 71]])
			return true
		# 日版 $9225 在 $9244 指定的城南第二格按上时挡箭。攻下粮寨后，
		# 还要等守将在 $B603 退走并置事件 $45，才能踏进城门前一格。
		if (
			code in ["00", "01"]
			and here == Vector2i(91, 221)
			and d == Vector2.UP
			and not f.get("camp_retreat", false)
		):
			run([["say", "49c"]])
			return true
	if step in [Six.Step.YAN, Six.Step.MIANZHU] and code in ["00", "01"]:
		if here == Vector2i(87, 186) and d == Vector2.UP and not f.get("done_78", false):
			if not Six.jiang_leads(roster):
				f.erase("jiang_gate")
				ui.encounter(77)
				return true
			if not f.get("jiang_gate", false):
				run([["say", "4b4"], ["say", "4b5"], ["flag", "jiang_gate"], ["step_in", Vector2.UP]])
				return true
	return false


func before_step(cell: Vector2i, direction: Vector2, link: Array = []) -> bool:
	if Four.Changban.Party.active(field.s):
		return Four.Changban.before_step(self, cell, link)
	if step < 0 or (chapter == 1 and step == Step.COMPLETE):
		return false
	recovery.overrides(self)
	if board_if_ready(direction):
		return true
	if try_sluice(cell, false):
		return true
	# 登船和入蜀的特殊移动在固定战之前拦截。返回 true 表示本次按键已被事件接管。
	if chapter == 6 and shu_step(cell, direction):
		return true
	if chapter >= 5 and _before_fixed_encounter(cell):
		return true
	match chapter:
		2:
			return _before_guandu_step(cell)
		3:
			return _before_raid_step(cell, direction)
		4:
			return _before_chibi_step(cell)
		5, 6:
			return false
	return _before_xuzhou_step(cell, direction)


func _before_xuzhou_step(cell: Vector2i, direction: Vector2) -> bool:
	if step == Step.SIEGE and at_city_gate(Vector2i(host.pos / 16)):
		ui.encounter(4)
		return true
	# $F7DE 在走入下一格之前查固定战表。撤离徐州后，$B99B 解开第 5 号战的屏蔽。
	if (
		step in [Step.LETTER, Step.FERRY]
		and at_city_gate(cell)
		and not field.s.flags.get("retook_city", false)
	):
		ui.encounter(5)
		return true
	# $865A 从码头主动向北上船，发信后认事件位，信可存放在寄存所。
	if (
		step == Step.FERRY
		and code == "00"
		and direction == Vector2.UP
		and cell == Vector2i(data.boat[0], data.boat[1])
	):
		ferry.board(host)
		ui.change(ui.Mode.SAIL)
		return true
	return false


func _before_guandu_step(cell: Vector2i) -> bool:
	if code == "19" and step == Two.Step.GUAN_LEAVE and cell.y >= 15:
		say("关羽：先接夫人同行。")
		return true
	if code not in ["00", "01"]:
		return false
	if step == Two.Step.AUDIENCE and Two.BAIMA.has(cell):
		var group: int = Two.BAIMA[cell]
		if field.s.members.has("32") or field.s.members.has("33"):
			if Two.won(field.s.flags, group):
				# 旧档若是带健将打赢后没接加战，只补加战。缺席取胜后即使复活也放行。
				if group == 8 and not field.s.flags.get("baima_guest_down_at_win", false):
					return field.baima_challenge()
				return false
			ui.encounter(group)
			return true
		elif group == 8:
			say("刘备：先回冀州大殿见袁绍。")
			return true
	if Two.gucheng_open(step) and view == "guan" and cell == Two.GUCHENG and not Two.won(field.s.flags, 17):
		# $986A 只置追兵位。$987D 要等蔡阳战胜利，才能放行。
		ui.encounter(16)
		return true
	if Two.GATES.get(step) == cell:
		var group: int = Two.AUTO[step][0]
		if not Two.won(field.s.flags, group):
			ui.encounter(group)
			return true
	# $87CC 的 BCS 跳过南岸，过河进入北部页（$61 < $48）才追上。
	if (
		step == Two.Step.FERRY
		and field.s.flags.get("mengjin_crossed", false)
		and cell.y < 60
		and not Two.won(field.s.flags, 14)
	):
		ui.encounter(14)
		return true
	return false


func _before_raid_step(cell: Vector2i, direction: Vector2) -> bool:
	if step == Three.Step.RAID and code == "21":
		# $897E 出城前南门封锁。$8990 从左室面向西侧墙，下一格才是密道口。
		if cell.y >= 30 and not field.s.flags.get("raid_escaped", false):
			return true
		if field.s.flags.get("raid_warned", false) and cell == Vector2i(4, 3) and direction == Vector2.LEFT:
			host.begin_party_step(host.pos + Vector2.LEFT * 16)
			return true
	return false


func _before_chibi_step(cell: Vector2i) -> bool:
	# $F7DE 从本章固定战表依坐标查找，$8A2C 只在刘琦交印后放开两处城门。
	if code not in ["00", "01"]:
		return false
	var group: int = gates_four.get(cell, 0)
	if group and battle_allowed(group) and not field.s.flags.get("done_%d" % group, false):
		ui.encounter(group)
		return true
	return false


func _before_fixed_encounter(cell: Vector2i) -> bool:
	var fixed := FieldEvents.encounter(chapter, step, code, cell, field.s.flags)
	if fixed == 95 and field.s.flags.get("done_93", false):
		# 伏击对白 #69A 的 $B7D3。先攻下安定才有吉平救治。
		field.s.flags.recovery = 24
		field.s.flags.ji_done = true
	if chapter == 5 and code in ["00", "01"]:
		# 两名守将恰站在门的触发格上。未退场时不能从脚下直接进城。
		if cell == FieldEvents.Tables.at(52) and not field.s.flags.get("done_47", false):
			return true
		if cell == FieldEvents.Tables.at(51) and not field.s.flags.get("done_50", false):
			return true
	if fixed in [33, 39] and roster.carries(0x76):
		# 日版 $A22C 查兵符宝箱标志并同时撤去两城重兵，$A6E2 不处理主动使用。
		# 放行本次移动，保留兵符，不重复排队踏入同一格。
		field.s.flags.tally_shown = true
		return false
	if fixed >= 0:
		ui.encounter(fixed)
		return true
	return false


func try_powder(target: Vector2i) -> bool:
	if chapter != 4 or step != Four.Step.ARROWS or field.s.flags.get("powder_used", false):
		return false
	if code not in ["00", "01"] or target.y != 165 or target.x not in [214, 215] or not roster.carries(0x74):
		return false
	run([["use", 0x74, [["take", 0x74], ["powder"], ["flag", "powder_used"]]]])
	return true


func investigate() -> bool:
	var target := Vector2i(host.pos / 16) + Vector2i(host.facing[0])
	if try_sluice(target, true) or try_firepot(target):
		return true
	# $A696 在主动使用火药时检查前方两处岩石。方向键只负责转身。
	if try_powder(target):
		return true
	if Rift.offer(self, -1):
		return true
	if chapter != 6 or code not in ["00", "01"]:
		return false
	# $811F 检查李恢的标记和原版章节。成都 $645 之后 $6010=6，停止响应。
	var fl: Dictionary = field.s.flags
	var gate: Dictionary = host.tomb.data.entry
	if Vector2i(host.pos / 16) != Vector2i(gate.tile[0], gate.tile[1]) or not fl.get("tomb_mark", false):
		return false
	if fl.get("cao_done", false) or step >= Six.Step.BEIFA:
		return false
	run([["say", gate.text], ["enter_tomb"]])
	return true


func before_travel() -> bool:
	# $A658 只改出关落点。交信后走出荥阳关才转往孟津，进出馆驿仍在荥阳。
	if (
		chapter == 2
		and step == Two.Step.XINGYANG
		and code == "1B"
		and host.returning
		and not host.history.is_empty()
		and field.s.flags.get("hu_letter_used", false)
	):
		set_stage(Two.Step.QIN_QI)
	# $89CE 原卡在换图前检查 $13、$10 与新野门前的世界格。刘琦只来一次。
	if (
		chapter == 3
		and step == Three.Step.XINYE
		and code in ["00", "01"]
		and Vector2i(host.pos / 16) == Vector2i(233, 140)
		and not host.pending.is_empty()
		and host.pending[2] == "1D"
		and field.s.flags.get("xinye_given", false)
		and not field.s.flags.get("liu_qi_summon", false)
	):
		run(Three.SUMMON + [["enter_city"]])
		return true
	if chapter != 1:
		return false
	if (
		step == Step.SIEGE
		and code == "02"
		and host.returning
		and not host.history.is_empty()
		and host.maps[host.history.back()[0]].code == "00"
	):
		ui.siege.leave_city()
		return true
	# $F5DB 先执行 $85A2 到达事件，$F5E7 再按门表进城。
	if step != Step.RETURN or not at_city_gate(Vector2i(host.pos / 16)):
		return false
	if host.pending.is_empty() or host.pending[2] != "02":
		return false
	run(Chapter.return_to_city(has_escorts()) + [["enter_city"]])
	return true


func meet_huang() -> bool:
	var fl: Dictionary = field.s.flags
	if not fl.get("done_51", false) or fl.get("huangzhong_done", false):
		return false
	# $AC30 首次见面先交代旧主之事，预先取了弓也在下一次交谈时使用。
	if not fl.get("bow_requested", false):
		run(
			[
				["say", "57c"],
				["say", "57d"],
				["say", "57e"],
				["say", "57f"],
				["say", "580"],
				["flag", "bow_requested"]
			]
		)
		return true
	if not roster.carries(Five.OFFERING_BOW):
		run([["say", "581"]])
		return true
	# $AC6B..$ACD8 按交谈方向绕开队首，办完丧事后重新回到原位。
	var side: Vector2 = host.facing[0]
	var path := 0x76c8d if side == Vector2.LEFT else 0x76c85
	if side == Vector2.UP:
		path = 0x76c7d
	var receive := [
		["say", "583"],
		["march", [[207, path, false]]],
		["fade", "out", 16],
		["take", Five.OFFERING_BOW],
		["home", 207],
		["turn", 207, -side],
		["fade", "in", 10],
		["say", "584", true],
		["join", 70],
		["flag", "huangzhong_done"],
		["south_goal"]
	]
	run([["use", Five.OFFERING_BOW, receive]])
	return true


func lu_report():
	# $9483/$9494 使者从第 38 行走到 42 行传令，再原路退出。
	run(
		[
			["cue", "report"],
			["march", [[13, 0x75487, true]]],
			["say", "725"],
			["march_out", [[13, 0x75498, false]]],
			["cue", ""],
			["flag", "lu_report"]
		]
	)


# $8E67–$8ECB 关掉调查窗口后孟达向右走至宝箱左一列，朝上挡住通道。
# $05E0 改为 EB，只替换下次交谈，不自动开始招募。满包换入成功也要走到这里。
func map_guard(collected := false):
	if code != "P125-18" or chapter != 6 or not roster.carries(0x6f) or field.s.flags.get("meng_done", false):
		return
	host.people.sync_story(host, code)
	var guard = host.people.by_role(75)
	if not guard or guard.id != 371:
		return
	var stop := Vector2(23.5, 7.5) * 16
	if collected:
		var steps := int((stop.x - guard.cell.x) / 16)
		if steps > 0:
			actions = [["march", [[371, 0x74ebe, false]]], ["turn", 371, Vector2.UP]] + actions
		return
	# 重进和读档恢复挡路位置。旧版允许队首站在路口存档，留在邻格也要能对话。
	if host.pos == stop:
		stop = guard.home
	guard.at = stop
	guard.goal = stop
	guard.cell = stop
	guard.face = Vector2.RIGHT if host.pos.x > stop.x and host.pos.y == stop.y else Vector2.UP


func arrived(previous: String, travel: bool) -> bool:
	if travel or previous != code:
		recovery.visit(self, code)
		if code == "P125-18":
			map_guard()
	if Four.Changban.Party.active(field.s):
		return false
	if chapter == 6 and code == "55":
		host.tomb.wall_event(self, Vector2i(host.pos / 16))
	if chapter == 2 and travel and previous == "17" and code != "17":
		field.s.flags.erase("guan_gate_open")
	if chapter == 2 and Arrivals.hebei_tile(self, previous, travel):
		return true
	if chapter == 3 and step == Three.Step.VISIT and previous == "S45-6" and code == "0F":
		Three.leave_cottage(field.s.flags)
	if chapter == 6 and Arrivals.northern_tile(self):
		return true
	# $8D78 马良兄弟家：四郡既定后的来报。只退吕布的接谈位，不提前结束平叛战。
	if (
		chapter == 5
		and step == Five.Step.REBEL
		and code == "R47-8"
		and Vector2i(host.pos / 16).y == 4
		and not field.s.flags.get("lv_rebel", false)
	):
		run(
			[
				["cue", "rebellion"],
				["march", [[78, 0x74da3, true]]],
				["say", "586"],
				["march_out", [[78, 0x74db4, false]]],
				["cue", "ma_open"],
				["flag", "lv_rebel"]
			]
		)
		return true
	# $8941–$897B 不要求重新进门。伊籍在主角经过大殿的第 18 行时从身后接近。
	if (
		chapter == 3
		and step == Three.Step.RAID
		and code == "21"
		and Vector2i(host.pos / 16).y == 18
		and not field.s.flags.get("raid_warned", false)
	):
		run(
			[
				["cue", "raid"],
				["march", [[138, 0x7496e, true]]],
				["say", "1c0"],
				["flag", "raid_warned"],
				["cue", ""]
			]
		)
		return true
	if (
		chapter == 3
		and step == Three.Step.RAID
		and travel
		and previous == "11"
		and code == "00"
		and Vector2i(host.pos / 16) == Three.TUNNEL_EXIT
		and field.s.flags.get("raid_warned", false)
	):
		# 出口一次接管全程。勿在大地图等玩家碰东岸的单个地格。
		host.history.clear()
		field.s.flags.raid_escaped = true
		var lines := Three.TANXI.split("\f")
		run(
			[
				["tanxi", false],
				["line", "\f".join(lines.slice(0, 6))],
				["tanxi", true],
				["line", "\f".join(lines.slice(6))],
				["stage", Three.Step.SIMA1]
			]
		)
		return true
	# 地图每走一格也会走到此处。入室事件只在真正换图时执行，拒绝后可正常离开。
	if chapter >= 2 and not travel and previous == code:
		return false
	return _enter_story_map()


func _enter_story_map() -> bool:
	# 一章末关张已失散，陈登仍在刘备队中。
	if (
		chapter == 1
		and step == Chapter.Step.COMPLETE
		and code == "16"
		and not field.s.flags.has("chapter_two")
	):
		init_chapter_two()
		return ui.busy()
	# 二章完结后进荆州开启第三章（原卡 4823 过渡旁白 194/198）。
	if (
		chapter == 2
		and step == Two.Step.COMPLETE
		and code in ["1C", "21"]
		and not field.s.flags.has("chapter_three")
	):
		if Two.awaiting(field.s.flags, 2) or Two.awaiting(field.s.flags, 3):
			say("刘备：先回关定庄里屋，与云长、翼德会合。")
			return true
		init_chapter_three()
		return ui.busy()
	# 三章完结后任何入房开启第四章（原卡曹操南下急报 20B）。
	if chapter == 3 and step == Three.Step.COMPLETE and not field.s.flags.has("chapter_four"):
		init_chapter_four()
		return ui.busy()
	# 四章完结后任何入房开启第五章（原卡 4B3E 域收束、2BE 借荆州旁白）。
	if chapter == 4 and step == Four.Step.COMPLETE and not field.s.flags.has("chapter_five"):
		init_chapter_five()
		return ui.busy()
	# 五章完结后入新野大殿开启第六章（原卡水镜荐凤雏 5AE/5B2 赐酒）。
	if chapter == 5 and step == Five.Step.COMPLETE and not field.s.flags.has("chapter_six"):
		init_chapter_six()
		return ui.busy()
	if step < 0 or (chapter == 1 and step == Step.COMPLETE):
		return false
	return Arrivals.on_enter(self)


## $AA4C 进殿只改复归点，$96A6 经 $800F 追加颜良。投书时才切到关羽队。
func init_chapter_two():
	field.s.flags.recovery = 2
	field.s.flags.chapter_two = Two.Step.AUDIENCE
	field.s.flags.chapter_two_view = "liu"
	field.s.chapter = 2
	var ids: Array = field.s.order + field.s.reserve
	roster.leave(ids.filter(func(id): return id not in [1, 7]))
	field.update_walk()
	host.people.sync_story(host, code)


## 4823 过渡：讨叛诏与荆州背景旁白（194 记录分四页显示为一页），入章。
func init_chapter_three():
	field.s.flags.recovery = 6
	field.s.chapter = 3
	field.s.flags.chapter_three = Three.Step.REBELS
	roster.enter_jingzhou()
	field.update_walk()
	host.bgm.celebrate()
	if code == "21":
		at_council(Vector2i(23, 6), Vector2.UP, true)
		run([["say", "194"], ["say", "198"]] + Three.REPORT)
	else:
		run([["say", "194"], ["say", "198"]])


## $9BDC 急报已经在新野演出。孔明留守，刘备见刘表后要回来找他。
func init_chapter_four():
	field.s.chapter = 4
	field.s.flags.chapter_four = Four.Step.DEATH
	roster.sync_story()
	field.update_walk()
	host.people.sync_story(host, code)


## 借荆州入第五章（原卡 2BD–2C1：曹军重兵守荆襄、孔明定取城之计）。
## $8C4D 取樊城前每步重设江夏复归点。
func init_chapter_five(from_trial := false):
	field.s.flags.recovery = 9
	field.s.chapter = 5
	field.s.flags.chapter_five = Five.Step.TALLY
	roster.sync_story()
	field.update_walk()
	host.bgm.celebrate()
	if from_trial:
		# $8BF9 会审结束，留在江夏的队伍面朝刘备，按新顺序重新列队。
		host.form_up(Vector2.UP, true)
		spread_party(Vector2.UP)
		host.refresh()
	else:
		run([["say", "2be"], ["say", "2bf"], ["say", "2c0"]])


## 司马徽在水镜庄等候。酒由本人交付，不在换图时添加。
func init_chapter_six():
	field.s.flags.recovery = 19
	field.s.chapter = 6
	field.s.flags.chapter_six = Six.Step.PANGTONG
	roster.sync_story()
	field.update_walk()
	host.people.sync_story(host, code)


func advance_ferry(dt: float, walk_direction := Vector2.ZERO):
	if ferry.canal.gathering:
		ferry.canal.advance(host, dt)
		return
	if not ferry.advance(host, dt, walk_direction):
		return
	ui.change(ui.Mode.FIELD)
	var f: Dictionary = field.s.flags
	if ferry.chibi:
		# $8A69 由大地图转入 $0C 船阵。祈祷在两段慢速行船之间。
		run(Four.approach_chibi(f.get("chibi_ode_seen", false)))
		return
	match ferry.number:
		1:
			set_stage(Step.COMPLETE)
		2:
			f.baima_south = true
		5:
			f.mengjin_crossed = true
		10:
			f.wu_shore = true
			f.erase("xia_shore")
		11:
			f.xia_shore = true
			f.erase("wu_shore")
		12:
			f.island_shore = true
		13:
			f.erase("island_shore")
			f.wu_shore = true
			if step == Four.Step.WIND and f.get("witch_done", false):
				set_stage(Four.Step.POWDER)
		14, 15:
			f.ferry_fan = ferry.number == 14
		16:
			f.fu_shore = true
		17:
			f.ba_shore = true
		29, 30:
			f.ferry_jie = ferry.number == 29
		32, 33:
			f.ferry_east = ferry.number == 32
	host.refresh()


func battle_keys(group: int, event: String) -> Array:
	if step < 0 or group < 0:
		return []
	if chapter == 1:
		if Chapter.BATTLES.get(step, -1) != group:
			return []
	elif not battle_allowed(group):
		return []
	return BattleDialogue.event_keys(field, group, event)


func battle_lines(group: int, event: String) -> Array:
	var records := battle_keys(group, event)
	if records.is_empty():
		return []
	var enemy: int = field.army.db.battles[group][0]
	field.s.flags.battle_enemy = enemy
	var lines := []
	for record in records:
		# $A3F9 通过 $6610 取战位，军师在七人队中可能没出阵。
		var first := 0
		if record == "2f4" and field.fight.fixed == group:
			var alive: Array = field.fight.live(0)
			if alive:
				first = alive[0].id
		elif record == "307" and field.fight.fixed == group:
			first = field.fight.actor.get("id", 0)
		var name_at_entry: String = field.fight.opening_name if field.fight.fixed == group else ""
		lines.append_array(
			BattleDialogue.record(
				record, field.army, enemy, event in ["recall", "round"], first, name_at_entry
			)
		)
	return lines


func battle_record(key: String, enemy: int) -> Array:
	return BattleDialogue.record(key, field.army, enemy)


func is_siege(group: int) -> bool:
	if chapter != 1:
		return false
	return group == 4 and step == Step.SIEGE


# 复归并非从城门走入。补回两层回程记录，否则出殿时没有可返回的城镇。
func return_after_defeat(group := -1):
	var f: Dictionary = field.s.flags
	var point := recovery.index(self, group)
	host.people.cue = ""
	if chapter == 1 and step == Step.COMPLETE and point == 1:
		set_stage(Step.FERRY)
	if chapter == 2 and view == "guan":
		if point in [3, 4]:
			f.erase("mengjin_crossed")
		if not Two.won(f, 11):
			f.erase("temple_invited")
		if not Two.won(f, 12):
			if not f.get("hu_letter_used", false):
				f.erase("hu_invited")
			f.erase("hu_warned")
	if chapter == 1 and point == 2:
		init_chapter_two()
	if chapter == 2 and point == 5:
		# $A1E9 与胜利后的 $87F4 都置事件 $0C，败北不记战功。
		f.guo_survived = true
		set_stage(Two.Step.COMPLETE)
	if chapter == 6 and point == 24:
		f.ji_done = true
	recovery.after_loss(self, group)
	recovery.revive(self, group)
	# $A1D8 使用纵队，即使当前只有一个可见成员也要保留身后两格。
	recovery.place(self, point, recovery.db.spread)
	if chapter == 2 and point == 5:
		run([["say", "192"]])
	if chapter == 6 and point == 24 and not f.get("doctor_letter", false):
		run(Six.doctor_offer())


# $78EC5..$78F04 紧跟客栈早安对白。$6015 是所在城，不能用共用的房间号判定。
func inn_morning(town: int):
	if chapter != 6:
		return
	var f: Dictionary = field.s.flags
	match town:
		0x4e:
			f.chengdu_rest = true  # $55。$56 另由入殿大赏三军的借宿演出开启。
		0x4c:
			if not Residents.before_north(chapter, step, f):
				f.hanzhong_returned = true  # $58
		0x8e:
			f.tianshui_entered = true  # $60
		0x8c:
			# 与汉中同查 $6010 == 6。关羽路过洛阳时不会写入终章旗位。
			if not Residents.before_north(chapter, step, f):
				f.luoyang_rest = true  # $78
				f.erase("ferry_east")


func inn_ambush() -> bool:
	return (
		code == "1F"
		and chapter == 2
		and step == Two.Step.XINGYANG
		and view == "guan"
		and not Two.won(field.s.flags, 12)
	)


func leave_burning_inn():
	# $8F2E..$8F5C。清掉馆驿和关口两层回程，战斗在荥阳关口外开始。
	field.s.flags.hu_invited = true
	field.s.flags.hu_warned = true
	host.open_map(host.by_code["00"], false, -1, true)
	host.pos = Vector2(279, 108) * 16 + Vector2(8, 8)
	host.form_up(Vector2.DOWN, true)
	host.refresh()


func baima_retreat():
	if not field.s.members.has("32") and not field.s.members.has("33"):
		return
	field.s.flags.erase("baima_south")
	field.s.flags.erase("baima_guest_down_at_win")
	# $7AAC2/$7AAD2 撤走战死的武将，$678A 指向冀州城南 (319,21)。
	var id := 32 if field.s.members.has("32") else 33
	if id == 32:
		# $AAE6 → $EBDF 只撤走本人，队伍槽 3 的行装留给文丑。
		roster.leave([id])
		field.s.flags.erase("done_8")
		field.s.flags.yan_fallen = true
	else:
		roster.return_guest(id)
		field.s.flags.wen_fallen = true
		field.s.flags.done_8 = true
	field.update_walk()
	host.open_map(host.by_code["00"])
	host.pos = Vector2(319, 21) * 16 + Vector2(8, 8)
	host.form_up(Vector2.UP)
	host.gate_delay = .16
	host.refresh()


func after_battle(group: int, outcome: String) -> void:
	if Four.Changban.Party.active(field.s) and group in Four.Changban.Party.FOES:
		Four.Changban.after_battle(self, group, outcome)
		return
	Outcome.resolve(self, group, outcome)
