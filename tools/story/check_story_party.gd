extends "res://tools/check_chapter_two.gd"
## 独立档验证调遣、编成菜单和战阵。博望坡保持敌军存活，独立检查五个回合的援军。
const Rules = preload("res://game/state/deployment.gd")
const Six = Rules.Six
const Five = Rules.Five
const Four = Rules.Four


func setup_party(ch: int, stage: int, ids: Array):
	army.reset(true)
	f.s.chapter = ch
	f.s.level = 30
	f.s.flags[["", "", "", "chapter_three", "chapter_four", "chapter_five", "chapter_six"][ch]] = stage
	for id in ids:
		c.roster.join(id)
	for id in f.s.order + f.s.reserve:
		army.member(id).hp = army.maximum(id)
	c.roster.sync_story()
	f.update_walk()


func appoint(id: int):
	f.open_commands()
	f.dispatch(1)
	f.team(1)
	f.current.pos = f.s.order.find(id)
	key(KEY_Z)
	f.close()


func front(group: int) -> Array:
	f.fight.start(army, group, 0)
	return f.fight.sides[0].map(func(u): return u.id)


func boundary():
	# 火攻按阵位结算后，仍在同一个回合末，需继续推进到援军或转轮。
	var before: int = f.fight.round_no
	for i in 12:
		if not f.fight.step() or f.fight.ended != "":
			break
		if f.fight.reinforcement_page:
			if f.fight.fixed == 23 and f.fight.round_no == 4:
				check(
					f.fight.step() and f.fight.reinforcement_page and f.fight.message == "奉军师将令，前来接应！",
					"second page from Guan Ping"
				)
			if f.fight.fixed == 67:
				check(f.fight.step() and f.fight.actor.id == 8, "Kongming speaks after relief announcement")
				check(f.fight.step() and f.fight.actor.id == army.leader(), "field leader replies")
			check(not f.fight.step(), "yield to orders after the last reinforcement page")
			break
		if f.fight.round_no != before:
			break


func office(k: int):
	f.start()
	f.go("shop", "编成所", ["查看", "加入", "离队"], f.office)
	f.office(k)


func reply(body: String, expected := ""):
	if expected:
		print("WITNESS ", JSON.stringify([expected, ui.pages]))
	check(
		ui.mode == ui.Mode.TALK and "\f".join(ui.pages) == body, "office reply " + body + " " + str(ui.pages)
	)
	pages()
	check(ui.mode == ui.Mode.FIELD, "office back to field")


func choose_officer(id: int):
	var i: int = f.current.extra.ids.find(id)
	check(i >= 0, "office selectable %d" % id)
	if i >= 0:
		f.current.ok.call(i)


func verify_office(blocked: Array, required: Array):
	var before: Array = f.s.order.duplicate()
	# 满员时“编入队伍”只提示人数上限。“查看部将”应列出所有可调回的人，顺序也要一致。
	var expected: Array = f.s.reserve.filter(func(id): return id not in blocked)
	office(0)
	if f.current.get("id") == "members":
		check(f.current.extra.ids == expected, "office roster " + str(expected))
		f.close()
	else:
		check(expected.is_empty(), "missing reserve " + str(expected))
		reply(c.text_for("58"))
	for id in required:
		office(2)
		check(f.current.extra.ids == before, "complete column")
		choose_officer(id)
		reply(c.text_for("456") if id == 15 else army.who(id) + "将军不能离队。", "456" if id == 15 else "")
		check(f.s.order == before and id not in f.s.reserve, "locked %d" % id)


func office_gear_checks():
	setup_party(3, c.Three.Step.XINYE, [7, 9])
	warp("1D", 15, 27)
	army.equip_set(7, false)
	army.bag(7).clear()
	f.s.armory.assign([[36, 1, false], [army.RED_HARE, 1, false], [84, 4, false]])
	army.equip_set(7, true)
	army.bag(7).assign([[84, 9, false], [84, 2, false], [37, 1, false], [0x71, 1, false]])
	army.bag(9).assign([[42, 1, false]])
	var other: Dictionary = army.member(9).duplicate(true)
	check(army.worn(7, 1) == 36 and army.RED_HARE in army.gear(7), "start with armor and mount")
	office_change(7, false)
	check(army.loadout(7).is_empty() and army.bag(7).is_empty(), "return all carried and worn items")
	check(f.s.armory.has([84, 15, false]) and f.s.armory.has([0x71, 1, false]), "stack pills and keep book")
	for k in [36, 37, army.RED_HARE]:
		check(f.s.armory.has([k, 1, false]), "return gear %d" % k)
	record(10)
	army.stash(38)
	office_change(7, true)
	check(army.worn(7, 1) == 38 and army.RED_HARE in army.gear(7), "equip best available on return")
	check(army.bag(7).is_empty() and f.s.armory.has([84, 15, false]), "leave supplies in stock")
	check(army.member(9) == other, "never take from a teammate")
	var stock: Array = f.s.armory.duplicate(true)
	var gear: Array = army.gear(7)
	office_change(7, false)
	office_change(7, true)
	check(f.s.armory == stock and army.gear(7) == gear, "repeat visit conserves gear")


func transfer_checks():
	setup_party(3, c.Three.Step.XINYE, [7, 9])
	for k in [0, 1]:
		office(k)
		reply("还没有登记在册的武将。")
	army.member(7).hp = 1
	army.member(9).hp = 0
	office(2)
	choose_officer(7)
	reply("遵命。\f陈登离开了队伍。")
	office(2)
	choose_officer(9)
	reply("没有" + army.who(9) + "将军，\n就无法继续上路了。")
	check(9 in f.s.order, "last soldier check before removing fallen")
	office(0)
	check(f.current.extra.ids == [7], "view only delegates")
	f.back()
	reply(c.text_for("48"))
	office(1)
	choose_officer(7)
	reply("遵命。\f陈登加入了队伍。")
	check(army.member(7).hp == army.maximum(7), "living officer returns at full strength")
	office(2)
	choose_officer(9)
	reply("遵命。\f" + army.who(9) + "离开了队伍。")
	office(1)
	choose_officer(9)
	reply("遵命。\f" + army.who(9) + "加入了队伍。")
	check(army.member(9).hp == 0, "fallen officer stays fallen")


func order_party(ids: Array):
	f.open_commands()
	f.current.pos = 1
	key(KEY_Z)
	f.current.pos = 0
	key(KEY_Z)
	check(f.current.id == "order", "open reorder menu")
	for id in ids:
		var index: int = f.current.extra.waiting.find(id)
		check(index >= 0, "reorder candidate " + str(id))
		if index < 0:
			return
		f.current.pos = index
		key(KEY_Z)
	key(KEY_Z)
	check(ui.mode == ui.Mode.FIELD and f.s.order == ids, "accept chosen order")


func office_change(id: int, joining: bool):
	office(1 if joining else 2)
	choose_officer(id)
	reply("遵命。\f" + army.who(id) + ("加入了队伍。" if joining else "离开了队伍。"))


# 重排、编成和存读档都不能把阵法当成临时展示状态。
func formation_checks():
	setup_party(3, c.Three.Step.XINYE, [2, 3, 9, 12, 7, 11, 13])
	warp("1D", 15, 27)
	f.s.tp = 160
	appoint(7)
	f.open_commands()
	f.current.pos = 4
	key(KEY_Z)
	f.current.pos = 1
	key(KEY_Z)
	var index: int = f.current.extra.spells.find(24)
	check(index >= 0, "Chen knows formation")
	if index < 0:
		return
	f.current.pos = index
	key(KEY_Z)
	f.close()
	var cost: int = army.spell(24).cost
	check(f.s.form == 3 and f.s.advisor == 7 and f.s.spent == cost, "form through the field menu")
	var slots: Array = army.March.slots(f.s).duplicate()
	for row in [[7, 1, 2, 3, 9, 12, 11], [2, 7, 1, 3, 9, 12, 11], [7, 1, 2, 3, 9, 12, 11]]:
		order_party(row)
		check(f.s.form == 3 and f.s.advisor == 7 and f.s.spent == cost, "keep both when moving the adviser")
		check(army.March.slots(f.s) == slots, "stable physical slots")
		check(
			Rules.battle_ids(f.s, 21) == row.filter(func(id): return id != 7).slice(0, 5),
			"new battle positions"
		)
	record(10)
	check(f.s.form == 3 and f.s.advisor == 7 and f.s.spent == cost, "reordered party reload")
	office(2)
	choose_officer(1)
	reply(army.who(1) + "将军不能离队。")
	office(1)
	reply(c.text_for("5a"))
	for id in [11, 12, 9]:
		office_change(id, false)
		check(f.s.form == 3 and f.s.advisor == 7 and f.s.spent == cost, "other officer removed")
	record(10)
	check(f.s.form == 3 and f.s.advisor == 7 and f.s.order.size() == 4, "four-person reload")
	check(
		front(21) == [1, 2, 3, 7] and f.fight.buffs[0].form == 3, "four enter with their existing formation"
	)
	office_change(13, true)
	check(f.s.form == 3 and f.s.advisor == 7 and f.s.spent == cost, "replacement keeps both")
	office_change(7, false)
	check(f.s.advisor == 0 and army.available() == 0 and f.s.form == 3, "remove only the appointment")
	office_change(13, false)
	record(10)
	check(f.s.order.size() == 3 and f.s.form == 3 and not f.s.advisor, "three between transfers")
	office_change(7, true)
	office_change(9, true)
	check(f.s.form == 3 and not f.s.advisor and f.s.spent == cost, "return does not automatically reappoint")
	appoint(7)
	check(f.s.form == 3 and f.s.advisor == 7 and f.s.spent == cost, "manual reappointment")
	appoint(7)
	check(f.s.form == 3 and not f.s.advisor, "manual dismissal leaves ranks in place")
	appoint(1)
	office_change(7, false)
	office_change(9, false)
	check(f.s.form == 3 and f.s.advisor == 1, "before short-handed battle")
	check(
		front(21) == [2, 3, 1] and f.s.form == 0 and f.fight.buffs[0].form == 0,
		"only three at battle entry disband"
	)
	print(
		"LINEUP keep through reorder, office, reload; actual adviser leaves vacant; field loss below four at battle"
	)


func check_reserve(id: int):
	var title: String = army.who(id)
	office(0)
	check(f.current.get("id") == "members" and f.current.extra.ids.count(id) == 1, title + " listed once")
	f.close()
	office(1)
	reply(c.text_for("5a"))
	office_change(9, false)
	var order: Array = f.s.order.duplicate()
	var saved: Dictionary = army.member(id).duplicate(true)
	record(9)
	check(f.s.order == order and f.s.reserve.count(id) == 1, title + " waits for recall after loading")
	check(army.member(id) == saved, title + " keeps troops and gear in reserve")
	office(1)
	check(f.current.get("id") == "members" and f.current.extra.ids.count(id) == 1, title + " can be recalled")
	f.close()


func full_party_checks():
	# 模拟汉中、鲁城招募时七个名额都已占满，军师仍在任。
	for id in [4, 6, 5]:
		var stage := Six.Step.WEI if id == 5 else Six.Step.BEIFA
		setup_party(6, stage, [8, 11, 9, 12, 13, 69, 70])
		office_change(70, true)
		f.s.flags.north_done = true
		if id == 5:
			f.s.flags.lu_audience = true
			f.s.flags.bo_done = true
		appoint(8)
		var before: Array = f.s.order.duplicate()
		check(before.size() == Rules.limit(f.s), "full party before recruitment")
		c.run(Six.guan_suo().back()[2] if id == 5 else Six.son_offer(id)[2])
		pages()
		check(f.s.order == before and f.s.advisor == 8, "full party keeps its officers " + str(id))
		if failures:
			return
		check_reserve(id)
		office_change(id, true)
		record(9)
		check(f.s.order.back() == id and id not in f.s.reserve, "recall once " + str(id))
		verify_office([1, 2, 3], [id])
	# $B1B3 招募庞统时已满员。等到 $B09F 正式入蜀，再从编成所调出。
	setup_party(6, Six.Step.PANGTONG, [2, 3, 11, 9, 12, 13, 70])
	office_change(70, true)
	var original: Array = f.s.order.duplicate()
	c.run([["join", 15], ["flag", "pang_done"], ["stage", Six.Step.XISHU]])
	check(f.s.order == original and 15 in f.s.reserve, "Pang Tong waits before the expedition")
	if failures:
		return
	check_reserve(15)
	c.run([["shu_dispatch"]])
	check(f.s.order == [15, 3] and 15 not in f.s.reserve, "dispatch Pang Tong from reserve")
	verify_office([1, 2, 11], [15, 3])
	# 兼容孔明留在天水期间已补满队伍的记录，两次交接都不能挤走现有队员。
	setup_party(6, Six.Step.BEIFA, [11, 9, 12, 13, 69, 70, 16])
	office_change(16, true)
	f.s.flags.north_done = true
	f.s.flags.mother_done = true
	c.roster.join(8)
	var guards: Array = f.s.order.duplicate()
	c.run(Six.jiangwei_offer()[2])
	pages()
	check(f.s.order == guards and 18 in f.s.reserve, "Jiang Wei joins a full roster")
	if failures:
		return
	verify_office([1, 8], [])
	f.s.flags.done_100 = true
	c.run([["jiang_stays"], ["return_from_tianshui"]])
	check(f.s.order == guards and f.s.reserve.count(18) == 1 and 8 in f.s.reserve, "full handover")
	if failures:
		return
	check_reserve(8)
	office_change(8, true)
	record(9)
	check(f.s.order.back() == 8 and f.s.reserve.count(18) == 1, "recall Kongming first")


func flow():
	c.new_game()
	transfer_checks()
	office_gear_checks()
	formation_checks()
	full_party_checks()
	if failures:
		return
	setup_party(3, c.Three.Step.BOWANG, [2, 3, 7, 9, 11, 12])
	c.roster.join(8)
	# 模拟旧版八人队，孔明位于第八格。
	f.s.order.append(f.s.reserve.pop_back())
	check(f.records.write(9) and f.records.restore(9), "read old eight-slot save")
	check(f.s.order.size() == 7 and 8 in f.s.order and f.s.reserve.size() == 1, "promote required officer")
	c.run([["flag", "sword_seal"]])
	check(f.s.order == [8, 11] and not f.s.advisor, "Bowang ambush")
	verify_office([1, 2, 3, 7, 9, 12], [8, 11])
	warp("3F", 7, 7)
	f.s.form = 3
	appoint(11)
	order_party([11, 8])
	record(9)
	check(
		f.s.order == [11, 8] and f.s.advisor == 11 and f.s.form == 3,
		"reordered Bowang column and adviser survive reload"
	)
	if failures:
		return
	appoint(11)
	order_party([8, 11])
	check(front(23) == [8, 11] and not f.s.form, "vanguard breaks formation on battle entry")
	for count in [3, 4, 5, 5, 5]:
		for unit in f.fight.sides[1]:
			unit.hp = 65535
		boundary()
		check(f.fight.field_fire and f.fight.sides[0].size() == count, "Bowang reinforcement")
	check(f.fight.sides[0].map(func(u): return u.id) == [8, 11, 2, 3, 9], "five seats")
	setup_party(4, Four.Step.RED, [2, 3, 9, 11, 12, 8, 238])
	f.s.advisor = 8
	f.s.form = 3
	check(front(28) == [2, 3, 9, 11, 12], "adviser stays off a full front line")
	army.member(3).hp = 0
	check(front(28) == [2, 9, 11, 12, 238], "reserve troops replace casualties")
	army.member(12).hp = 0
	check(front(28) == [2, 9, 11, 238, 8], "adviser takes final vacant slot")
	for id in [3, 12]:
		army.member(id).hp = army.maximum(id)
	f.s.form = 3
	var original: Array = f.s.order.duplicate()
	for end in [29, 30, 31]:
		c.roster.deploy_wu()
		check(not f.s.advisor and f.s.form == 3, "Wu generals keep the formation but not the office")
		check(
			(
				front(29) == [235, 229, 233, 228, 237]
				and f.fight.sides[0][0].ap == 0
				and f.fight.combat_attack(f.fight.sides[0][0]) == 100
			),
			"Wu contingent uses campaign attack"
		)
		boundary()
		check(f.fight.ended == "win", "Wu withdrawal")
		if end >= 30:
			army.member(11).hp = 0
			c.roster.temporary_party([11])
			check(not f.s.advisor and f.s.form == 3, "solo relief before battle entry")
			check(
				front(30) == [11] and not f.s.form and f.fight.sides[0][0].hp == army.maximum(11),
				"Zhao Yun rejoined at full strength"
			)
			check(f.fight.sides[1].map(func(u): return u.hp) == [911, 420], "Wulin strength")
			boundary()
			check(f.fight.ended == "win", "Ulin withdrawal")
		if end == 31:
			army.member(3).hp = 0
			c.roster.temporary_party([3])
			check(
				front(31) == [3] and f.fight.sides[0][0].hp == army.maximum(3),
				"Zhang Fei rejoined at full strength"
			)
			# 中文 $7BC10、日版 $7BC24 的暗杀免疫名单不含张飞。独自迎敌时仍按真实目标判定。
			check(
				3 not in f.fight.jp.noKill and f.fight.hit_result(35, 16, 255, 3, 0, 0, 0),
				"Zhang Fei can fall at Huarong"
			)
			for i in 64:
				var cmd: Dictionary = f.fight.opponent(f.fight.sides[1][0])
				if cmd.target.side == 0:
					check(cmd.target.get("id", 3) == 3, "only Zhang Fei on field")
			check(f.fight.sides[1].map(func(u): return u.hp) == [911, 125, 182], "Hulukou strength")
			boundary()
			check(f.fight.ended == "", "second round required")
			boundary()
			check(f.fight.ended == "win", "Huarong withdrawal")
		c.after_battle(end, "escape")
		check(f.s.order == original and f.s.advisor == 8 and f.s.form == 3, "cancel restores original party")
		check(not f.s.flags.has("pursuit") and not f.s.members.has("235"), "no guest leak")
		record(9)
	c.roster.deploy_wu()
	c.roster.temporary_party([11])
	check(front(30) == [11] and not f.s.form, "Wulin breaks formation")
	c.roster.temporary_party([3])
	c.roster.recall_wu()
	check(
		f.s.order == [2, 3, 11, 8, 12, 9, 238] and not f.s.advisor and not f.s.form,
		"Huarong remusters regular officers"
	)
	record(9)
	setup_party(5, Five.Step.FANCHENG, [2, 3, 8, 9, 11, 12, 13])
	original = f.s.order.duplicate()
	f.s.form = 3
	f.s.advisor = 8
	c.roster.deploy_lu()
	verify_office(f.s.reserve, Rules.LU)
	check(
		(
			front(40) == Rules.LU
			and f.fight.sides[0][0].ap == 0
			and f.fight.combat_attack(f.fight.sides[0][0]) == 255
		),
		"Lu Bu uses campaign attack"
	)
	check(
		not f.s.advisor and f.s.form == 3 and f.fight.buffs[0].form == 3,
		"Fan Castle retains formation for all five"
	)
	# 旧版可把夺樊城的临时队存到大地图。读回后只保留原队，重新挑战曹仁。
	f.s.flags.done_34 = true
	check(f.records.write(9), "save old Lu Bu field team")
	f.army.reset()
	check(f.records.restore(9), "load old Lu Bu field team")
	check(
		f.s.order == original and c.step == Five.Step.NANJUN and not f.s.flags.has("done_34"),
		"obsolete vanguard reverted"
	)
	c.set_stage(Five.Step.FANCHENG)
	c.roster.deploy_lu()
	f.s.flags.done_40 = true
	c.roster.recall_lu()
	check(
		f.s.order == original and 67 not in front(41) and f.s.advisor == 8 and f.s.form == 3, "Lu Bu deserts"
	)
	var place: int = Rules.battle_ids(f.s, 44).find(2)
	check(2 not in front(44) and f.fight.sides[0].size() == 4, "reserve one reinforcement slot")
	boundary()
	check(
		(
			f.fight.sides[0][place].id == 2
			and f.fight.sides[0].size() == 5
			and f.fight.sides[0].map(func(u): return u.slot) == range(5)
		),
		"Guan Yu reuses his reserved slot"
	)
	f.s.form = 3
	check(front(50) == [2] and not f.s.form and f.s.advisor == 8, "Changsha duel breaks formation only")
	boundary()
	boundary()
	check(f.fight.ended == "win", "Changsha withdrawal")
	c.roster.deploy_lu(true)
	check(front(48) == [8, 67] and not f.s.advisor, "banquet rescue")
	c.roster.recall_lu()
	check(not f.s.advisor and f.s.order.back() == 8, "Kongming rejoins as an ordinary officer")
	setup_party(6, Six.Step.SHU, [2, 3, 7, 9, 11, 12, 15, 13, 87, 123])
	c.roster.arrange([15, 3], false)
	verify_office([1, 2, 7, 11], [3, 15])
	check(not f.s.advisor and front(57) == [15, 3], "Shu deployment starts without an adviser")
	appoint(15)
	check(f.s.advisor == 15 and front(57) == [3, 15], "appoint Pang Tong")
	appoint(15)
	check(not f.s.advisor and front(57) == [15, 3], "dismiss Pang Tong")
	appoint(15)
	for id in [9, 12, 123]:
		office(1)
		choose_officer(id)
		reply("遵命。\f" + army.who(id) + "加入了队伍。")
	office(1)
	reply(c.text_for("457"), "457")
	check(f.s.order == [15, 3, 9, 12, 123], "Shu five slots")
	record(9)
	f.s.flags.chapter_six = Six.Step.LUOFENG
	f.s.flags.done_66 = true
	c.roster.leave([15])
	c.roster.join(8)
	check(
		army.Deployment.limit(f.s) == 5 and not f.s.advisor,
		"after arrow, wait for relief to restore seven slots"
	)
	check(8 not in front(67), "reinforcements arrive after round")
	boundary()
	check(f.fight.sides[0].back().id == 8, "Kongming reinforces")
	f.s.flags.rein_done = true
	c.roster.arrange([8, 2, 3, 11])
	c.set_stage(Six.Step.YAN)
	check(f.s.order.size() == 7 and 2 in f.s.order and 11 in f.s.order, "seven slots after relief")
	c.set_stage(Six.Step.BEIFA)
	check(not c.visible(c.step, "9A", 291, false), "no Guan Xing until handover")
	c.run([["flag", "north_done"], ["join", 4], ["join", 6]])
	check(4 in f.s.order and 6 in f.s.order and 2 in f.s.reserve and 3 in f.s.reserve, "northern deployment")
	verify_office([1, 2, 3, 7], [4, 6, 8])
	c.run([["flag", "mother_done"], ["join", 18], ["flag", "jiangwei_done"]])
	c.set_stage(Six.Step.JIETING)
	check(8 in f.s.reserve and 18 in f.s.order and not f.s.advisor, "Jiang Wei joins as a regular officer")
	appoint(18)
	check(f.s.advisor == 18, "Jiang Wei can be appointed")
	record(9)
	f.s.flags.done_100 = true
	c.roster.sync_story()
	check(8 in f.s.reserve and f.s.advisor == 18, "Jieting does not change adviser before returning")
	c.run([["jiang_stays"], ["return_from_tianshui"]])
	check(
		18 in f.s.reserve and not f.s.advisor and f.s.order.back() == 8,
		"Tianshui handover without automatic appointment"
	)
	check_reserve(18)
	if failures:
		return
	appoint(8)
	check(f.s.advisor == 8 and 8 not in front(112), "manual appointment after handover")
	c.set_stage(Six.Step.WEI)
	c.run([["join", 5]])
	check(4 in f.s.reserve and 5 in f.s.order, "Guan Suo replaces Guan Xing")
	verify_office([1, 2, 3, 4, 7], [5, 6, 8])
	record(9)
	office_change(18, true)
	check(f.s.order.back() == 18 and 18 not in f.s.reserve and f.s.advisor == 8, "recall Jiang Wei after Jieting")
	record(9)
	verify_office([1, 2, 3, 4, 7], [5, 6, 8, 18])
	for id in f.s.order:
		army.member(id).hp = 0
	army.member(f.s.order.back()).hp = 1
	check(f.s.order.back() in front(-1), "living backup")
	print("STORY PARTY ", checks, " checks, ", failures, " failures")


func defeat_flow():
	pass
