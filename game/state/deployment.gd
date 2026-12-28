extends RefCounted
## $801D、$90B7 行军七人，入蜀至涪水会合前五人。出阵另算五席。
const Rift = preload("res://game/story/time_rift.gd")
const Six = preload("res://game/story/chapter_six.gd")
const Five = preload("res://game/story/chapter_five.gd")
const Three = preload("res://game/story/chapter_three.gd")
const Four = preload("res://game/story/chapter_four.gd")
const Tables = preload("res://game/story/field_tables.gd")
static var office: Dictionary = Tables.data.office
static var entry: Dictionary = Tables.data.deployment
static var fixed := PackedInt32Array(office.fixed)
const March = preload("res://game/state/march_effects.gd")
const FRONT := 5
const LADY := 0xfa
const WU := [235, 229, 233, 228, 237]
const LU := [67, 57, 58, 59, 61]
const BOWANG := [8, 11]


static func ambush(s: Dictionary) -> bool:
	return s.chapter == 3 and s.flags.get("sword_seal", false) and not s.flags.get("done_23", false)


static func expedition(s: Dictionary) -> bool:
	return (
		s.chapter == 6
		and s.flags.get("chapter_six", -1) in [Six.Step.SHU, Six.Step.LUOFENG]
		and not s.flags.get("rein_done", false)
	)


# 日版 $B484 移除庞统到 $B50E 追兵接战之间，保留同行空槽。
# 全队零兵仍有 $6078 队列，$6615 无一人显示。不能从编成所补人。
static func luofeng_retreat(s: Dictionary) -> bool:
	return (
		expedition(s)
		and s.flags.get("done_66", false)
		and not s.flags.get("done_67", false)
		and 3 in s.order
		and 15 not in s.order
		and not March.standing(s.members["3"])
	)


# $B0D9 移除临时援兵后若原队全倒，$B0F0 只写张飞的 $6619 出场位。
# 这个例外不为他增加兵力，也不把他算进战场上的健在者。
static func fushui_leader(s: Dictionary) -> bool:
	var fl: Dictionary = s.flags
	return (
		s.chapter == 6
		and fl.get("fushui_lead", false)
		and fl.get("done_67", false)
		and fl.get("chapter_six", -1) in [Six.Step.LUOFENG, Six.Step.YAN]
		and 3 in s.order
		and not March.standing(s.members["3"])
	)


static func limit(s: Dictionary) -> int:
	return int(office.front) if expedition(s) else int(office.maximum)


static func stationed(s: Dictionary, id: int) -> bool:
	var f: Dictionary = s.flags
	# 平叛期间保留彩蛋吕布的兵力和装备，避免他在 52～55 战同时出现在双方。
	if (
		id == 67
		and s.chapter == 5
		and Rift.recruited(f, id)
		and f.get("lv_rebel", false)
		and not f.get("done_55", false)
	):
		return true
	if s.chapter == 2 and f.get("guanding_wait", false):
		if id in [2, 12]:
			return not f.get("guan_returned", false)
		if id in [3, 11]:
			return not f.get("zhang_returned", false)
	if ambush(s):
		return id not in BOWANG
	if (
		id == 1
		and s.chapter == 3
		and f.get("chapter_three", -1) == Three.Step.BOWANG
		and f.get("done_23", false)
	):
		return true
	if f.has("pursuit") or f.has("vanguard") or f.has("changban"):
		return id not in s.order
	var stage: int = f.get("chapter_six", -1)
	if id == 7:
		return (
			(s.chapter >= 4 and not f.get("chen_returned", false))
			or (
				s.chapter == 3 and (f.has("xu_post") or f.get("xu_left", false) or f.get("sword_seal", false))
			)
		)
	if id == 1:
		return s.chapter >= 5 or (s.chapter == 4 and f.get("chapter_four", -1) >= Four.Step.SEEK)
	if s.chapter != 6:
		return false
	var north: bool = stage > Six.Step.BEIFA or (stage == Six.Step.BEIFA and f.get("north_done", false))
	if id in [2, 3] and north:
		return true
	if id in [2, 11] and stage in [Six.Step.SHU, Six.Step.LUOFENG] and not f.get("rein_done", false):
		return true
	# $BBD2 关兴在鲁城接令后才离队。兼容没有报讯步骤的旧档。
	if id == 4 and stage >= Six.Step.WEI:
		return stage > Six.Step.WEI or f.get("lu_audience", false) or not f.get("lu_dispatch", false)
	if id == 8:
		if stage == Six.Step.LUOFENG and not f.get("rein_done", false):
			return true
		return (
			expedition(s)
			or (f.get("mother_done", false) and stage <= Six.Step.JIETING and not f.get("bo_done", false))
		)
	return false


static func locked(s: Dictionary, id: int) -> bool:
	# $918A / $9285 禁止手动离队的武将，另含当前剧情的同行者。
	if ambush(s) or s.flags.has("pursuit") or s.flags.has("vanguard") or s.flags.has("changban"):
		return true
	# 涪水会合后重新应邀的庞统不再占入蜀军师的固定席位。
	if id == int(office.special):
		return not Rift.recruited(s.flags, id)
	if id in fixed or id in [32, 33, 201, 240, 238, LADY]:
		return true
	if s.chapter == 5 and id in LU:
		return (
			s.flags.get("chapter_five", -1) == Five.Step.FANCHENG
			or (id == 67 and s.flags.get("resume_fight", 0) == 48)
		)
	return false


# $918A 只限制手动离队。$8095 满员时把新人送到编成所，$B7CC 也会单独
# 登记姜维。已经随队的固定武将仍要保留，候补只在剧情点将时归队。
static func must_march(s: Dictionary, id: int) -> bool:
	if id in LU or not locked(s, id) or stationed(s, id):
		return false
	if s.chapter != 6 or id in s.order:
		return true
	if id in [4, 5, 6, 18]:
		return false
	if id == int(office.special):
		return expedition(s)
	if id == 8:
		return not s.flags.get("bo_done", false)
	return true


# 日版 $8407 先查健在位，再判断卸任。任命看 $6681 装备后的智力。
static func appoint(army, id: int) -> String:
	var s: Dictionary = army.state
	if not id in s.order or not army.standing(id):
		return entry.advice.injured
	if s.advisor == id:
		s.advisor = 0
		return entry.advice.dismiss
	if id == LADY or army.stats(id).iq < int(entry.eligible):
		return entry.advice.ineligible
	s.advisor = id
	return entry.advice.appoint


# 日版 $96A2 从 $6078 按序找状态 $80 的健在者，跳过夫人、伤者和军师。
# 五席还未满才在末尾追加 $C0 的军师。表由同一段 6502 程序对所有状态组合生成。
static func battle_ids(s: Dictionary, group: int) -> Array:
	var ids: Array = s.order.slice(0, int(office.maximum))
	if group in [23, 29, 30, 31, 40, 48]:
		var team: Array = {23: BOWANG, 29: WU, 30: [11], 31: [3], 40: LU, 48: [8, 67]}[group]
		if team.all(func(id): return s.members.has(str(id))):
			if group == 23:
				ids = ids.filter(func(id): return id in BOWANG)
			else:
				ids = team
	if group == 67 and 3 in ids:
		ids.erase(8)
	if group == int(entry.single[0]) and s.members.has("2"):
		return [2]
	var mask := 0
	for i in ids.size():
		var id: int = ids[i]
		if id == LADY or not s.members.has(str(id)) or not March.standing(s.members[str(id)]):
			continue
		if group == int(entry.single[1]):
			return [id]
		mask |= 1 << i
	var places: Array = entry.order[mask][ids.find(s.advisor) + 1]
	var front := []
	for index in places:
		front.append(ids[int(index)])
	return front


static func stratagem(allies: Array) -> String:
	# $A6F5 查出阵的五个战位。关羽未参战和仅关羽一人是两个独立出口。
	var absent := not allies.any(func(u): return u.id == 2)
	return entry.stratagem[0 if absent else (1 if allies.size() < 2 else 2)]
