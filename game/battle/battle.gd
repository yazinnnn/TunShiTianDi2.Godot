extends RefCounted
## 队列 0..4 和 5..9 分属两军，结算直接写回行军时的武将，战斗状态不写入存档。
const Formation = preload("res://game/battle/formation_rules.gd")
const Army = preload("res://game/state/army.gd")
const Six = preload("res://game/story/chapter_six.gd")
const Items = preload("res://game/battle/combat_items.gd")
var playback := preload("res://game/battle/battle_playback.gd").new()
var showing_expiry := false
const Stratagems = preload("res://game/battle/stratagems.gd")
var spell_gate := Stratagems.Gate.INVALID
var spell_success := false
var spell_target := {}
var spell_reflections := 0
var group_spell: Stratagems.Group
const Names = preload("res://game/state/officer_names.gd")
const EnemyAI = preload("res://game/battle/enemy_ai.gd")
const JPCommands = preload("res://game/battle/jp_commands.gd")
const FCRandom = preload("res://game/battle/fc_random.gd")
const Patrol = preload("res://game/battle/field_patrol.gd")
const Progress = preload("res://game/story/story_progress.gd")
const RANDOM_ENCOUNTER := -1
var patrol_area: Dictionary = {}
const CITY_TERRAIN := 6
# 原有核对开关只影响战报时序与北伐附加掉落。
var jp_orders := (
	OS.has_feature("fc2_jp_rev1")
	or "--jp-rev1" in OS.get_cmdline_user_args()
	or OS.get_environment("FC2_BATTLE_RULES") == "jp-rev1"
)
# 敌军 AI：默认按 FC 日版指令，显式开启强化 AI 后非巡逻战改用评分式决策。
var enhanced_ai := (
	OS.has_feature("fc2_enhanced_ai")
	or "--ai-enhanced" in OS.get_cmdline_user_args()
	or OS.get_environment("FC2_ENEMY_AI") == "enhanced"
)
var enemy_squad: EnemyAI.Squad
var army: Army
var rules: Dictionary
var jp: Dictionary = Army.integers(preload("res://data/battle/jp_battle.json").data.duplicate(true))
var sides := [[], []]
var buffs := [{}, {}]
var plans := {}
var queue := []
var fixed := RANDOM_ENCOUNTER
var round_no := 1
enum Opening { NORMAL, ALLIES, ENEMIES, RUSH, PURSUIT }
var initiative_bonus := false
var jieting_steps := 0
var terrain := 0
var city_siege := false
var ended := ""
var changes := {}
# 策略动画的受击脚位快照：paint 每帧写入，供演出核验读取。
var tactics_feet := PackedVector2Array()
var actor := {}
var victim := {}
var cue := 0
# 一次指令可能连击两次。保留每次的命中类型和实际损失，演出不再掷骰。
var strikes: Array[Vector2i] = []
var large_fire := false
var tactic := 0
# $E5D0 切换的是战场背景。独立于本次命中、火计大小和数值计算的地形。
var field_fire := false
# 扩展战役可单独借用一条原版火攻规则，编组、增援和胜负条件仍按本战处理。
var rain_summoned := false
# 仅供战场演出读取。对白换了说话人后，施术光仍留在原先用书的阵位。
var book_slot := -1
var scenery_page := {}
var fire_round := 0
var fire_slot := 0
# $7A 在行动时更新，回合末的火攻只改 $78、$79，减策和天水伤害仍读 $7A。
var last_action_side := 0
var story_page := false
var ambush_slot := -1
var opening_name := ""
var reinforcement_page := false
const Dialogue = preload("res://game/battle/battle_dialogue.gd")
var reinforcement_lines := []
var timed_exit := ""
var message := ""
var result := ""
const FieldDialogue = preload("res://game/story/field_dialogue.gd")
var result_codes := PackedInt32Array()
var on_world_map := true
var near_water := false
# $6791 沿用旧字段名。大地图的 3、12 是丘陵和山岩，城中部分建筑也标为 12。
var near_trees := false
## 经验金钱倍率，由大地图设置注入；rewards() 保持原卡纯计算，只在结算时相乘。
var xp_mult := 1
var gold_mult := 1
var done := false


func rand(n: int) -> int:
	return army.rng.randi() % n


const Changban = preload("res://game/state/changban_party.gd")


func encounter(party: Army, host) -> bool:
	var s := party.state
	if Changban.active(s) or s.smoke or party.active().is_empty():
		return false
	# $630F.7 洛阳终幕住宿后至觐见期间停止随机遇敌。
	if s.flags.get("luoyang_rest", false) and not s.flags.get("end_done", false):
		return false
	var tile: int = host.tile_flag(Vector2i(host.pos / 16))
	var site: int = host.maps[host.index].source
	var limit := Patrol.threshold(party.db.rules, site, tile, s.steps)
	return limit > 0 and Patrol.hit(limit, party.rng.randi())


# $9616 将当时的 $6010 复制到 $6011。独立预览可直接指定兵力档。
func combat_chapter() -> int:
	if fixed in Changban.FOES or Progress.stage(army.state) < 0:
		return int(army.state.chapter)
	return Progress.cartridge_chapter(army.state)


func soldier_chapter(slot_index: int) -> int:
	if fixed in Changban.FOES and Changban.active(army.state):
		return Changban.soldier_chapter(army.state, fixed, slot_index)
	return combat_chapter()


func patrol() -> Array:
	return Patrol.choose(
		army.db,
		combat_chapter(),
		int(patrol_area.get("site", 0)),
		patrol_area.get("cell", Vector2i.ZERO),
		int(patrol_area.get("land", terrain)),
		int(patrol_area.get("tile", 0)),
		army.rng.randi(),
		army.state.flags.get("done_40", false)
	)


func unit(id: int, side: int, slot_index: int) -> Dictionary:
	var raw := army.officer(id)
	var fighter: Dictionary = army.stats(id) if side == 0 else raw.duplicate()
	fighter.merge(
		{"id": id, "side": side, "slot": slot_index, "status": {}, "guard": false, "crit": 0, "weaponId": 0}
	)
	if side == 0:
		fighter.max_hp = army.maximum(id)
		fighter.hp = army.member(id).hp
		if not fighter.hp and army.standing(id):
			fighter.zero_active = true
		fighter.weaponId = army.gear(id)[0]
		Changban.lend_weapon(army, fighter, fixed)
	elif id >= 251:
		var line: Dictionary = army.db.troops[soldier_chapter(slot_index)]
		fighter.max_hp = line.hp[rand(4)]
		fighter.hp = fighter.max_hp
		fighter.strength = line.base[0] * (256 + rules.roll[rand(16)]) / 256
		fighter.iq = line.base[1] * (256 + rules.roll[rand(16)]) / 256
		fighter.speed = line.base[2]
	else:
		fighter.max_hp = army.db.soldiers[raw.enemy & 127]
		fighter.hp = fighter.max_hp
	if side == 1:
		var chapter := soldier_chapter(slot_index) if id >= 251 else combat_chapter()
		fighter.gear = Army.EnemyGear.slots(id, chapter)
		fighter.weaponId = fighter.gear[0]
		# 蛇和大蛇没有武器类别，保留生物本身的攻防。
		if raw.weapon:
			# 敌军表已给出六个槽位，直接按槽位结算，包括第五格的项羽护手。
			fighter.merge(army.equipped_stats(fighter, fighter.gear), true)
	fighter.title = army.who(id)
	# 白马坡伏将的日版战位名为空，报到和攻击文字仍使用完整姓名。
	fighter.battle_label = "" if raw.get("blankLabel", false) else fighter.title
	return fighter


func start(party: Army, group: int, land: int, area: Dictionary = {}) -> void:
	patrol_area = area if group == RANDOM_ENCOUNTER else {}
	# 固定战可以换背景。提示按开战地图区分。
	on_world_map = area.get("site", 0) == 0
	_reset_battle(party, group, land)
	_deploy_allies(group)
	_deploy_enemies(group)
	Changban.resume_fight(self)
	_restore_pursuit_troops(group)
	# 赤壁、追击回合末还有剧情，残兵为零也要让过场继续。
	if live(1).is_empty() and group != 29:
		ended = "win"
	army.state.steps = 0


func _reset_battle(party: Army, group: int, land: int) -> void:
	_clear_action()
	showing_expiry = false
	army = party
	fixed = group
	# 默认全部按原卡下令；开启强化 AI 后只有非巡逻队的战斗使用协同决策。
	enemy_squad = (
		EnemyAI.Squad.new(army.rng.state)
		if enhanced_ai and not jp_orders and group != RANDOM_ENCOUNTER
		else null
	)
	# $9535 → $C1B0 把当时可行动的队首写入 $4C，$F6 在整场战斗中一直读取同一人。
	opening_name = army.speaker_name()
	army.state.flags.erase("fushui_lead")
	rules = army.db.rules
	timed_exit = ""
	reinforcement_lines.clear()
	reinforcement_page = false
	large_fire = false
	terrain = (rules.flags[group] & 31) if group >= 0 else land
	# 按固定战地形区分城池和关隘。黄忠单挑也在城下，但有自己的选人规则。
	city_siege = group >= 0 and terrain == CITY_TERRAIN and not duel()
	# $E2A1 葫芦谷等战斗装载时已执行火场切换。
	field_fire = terrain == 5 or group in [0x5f, 0x70, 0x75]
	rain_summoned = false
	book_slot = -1
	scenery_page = {}
	sides = [[], []]
	plans = {}
	queue = []
	buffs = [{"form": army.state.form}, {"form": 0}]
	ended = ""
	message = ""
	result = ""
	result_codes.clear()
	done = false
	round_no = 1
	initiative_bonus = false
	jieting_steps = 0
	fire_round = 0
	fire_slot = 0
	last_action_side = 0
	near_water = false
	near_trees = false


func _deploy_allies(group: int) -> void:
	# 护送者没有兵力，不占战斗位置，也不进入复活目标列表。
	var order := Army.Deployment.battle_ids(army.state, group)
	ambush_slot = -1
	for i in order.size():
		# $E1F0 在布阵完成后隐去关羽。$A414 从原位出击，首轮其他人不向上挪。
		if group == int(Army.Deployment.entry.lure) and order[i] == 2:
			ambush_slot = i
			continue
		sides[0].append(unit(order[i], 0, i))
	# $A3EC/$A429 长沙单挑仅借用关羽的战位。鸣金收兵后原先为零则留一兵。
	if group == 50 and sides[0].size() == 1 and sides[0][0].id == 2:
		sides[0][0].max_hp = 100
		sides[0][0].hp = 100
	# 日版 $9722 不按战号解阵。吕布五人仍用原阵，两场单挑各只有一人。
	if buffs[0].form >= 7:
		buffs[0].form = 0
	check_formation(0)
	if live(0).is_empty():
		ended = "lose"


func _deploy_enemies(group: int) -> void:
	var enemies: Array
	if group in Changban.FOES and Changban.active(army.state):
		enemies = Changban.FOES[group]
	else:
		enemies = patrol() if group < 0 else army.db.battles[group]
	for id in enemies:
		if not id:
			continue
		var enemy := unit(id, 1, sides[1].size())
		# 保留原战位顺序，追击战按槽位交接残兵。古城 16 号事件由地图对白处理。
		sides[1].append(enemy)
		# $28:970C 清空五个敌军谋略槽。神将、追击、樊城、诱敌和赵范伏击皆如此。
		enemy.sp = 0 if group in [14, 29, 30, 31, 40, 44, 48] else enemy.enemyTP


func _restore_pursuit_troops(group: int) -> void:
	if group not in [29, 30, 31]:
		return
	# $BFA3 → $E0E9 追击战沿用曹军残兵，乌林、葫芦口分别改写指定阵位。
	var chase: Dictionary = army.state.flags.get("pursuit", {})
	if group == 29:
		var remaining: Array = chase.get("enemy_hp", [])
		for i in mini(remaining.size(), sides[1].size()):
			sides[1][i].hp = int(remaining[i])
	elif group == 30:
		sides[1][0].hp = 0x38f
		sides[1][1].hp = 0x1a4
	elif group == 31:
		var remaining: Array = chase.get("enemy_hp", [])
		sides[1][0].hp = int(remaining[0]) if remaining else 0x38f
		sides[1][1].hp = 0x7d
		sides[1][2].hp = 0xb6
	# $E0F5 先交接残兵，$E11F 再为每个出场槽写 $80。零兵仍站立并可选作
	# 目标。$9AC1 只查出场位，实际命中并执行退场后才从这场战斗移除。
	for enemy in sides[1]:
		if enemy.hp == 0:
			enemy.zero_active = true


func fielded(fighter: Dictionary) -> bool:
	return fighter.hp > 0 or fighter.get("zero_active", false)


func live(side: int) -> Array:
	return sides[side].filter(fielded)


# $9742–$97E1。按敌方队首查日版先攻、偷袭阈值，剧情战有指定的开局。
static var initial: Dictionary = Army.integers(Dialogue.source.muster.initiative.duplicate(true))


func opening(roll: int) -> Opening:
	if fixed in initial.surprise:
		return Opening.ENEMIES
	if fixed == initial.rush:
		return Opening.RUSH
	if fixed == initial.chase:
		return Opening.PURSUIT
	var leader: int = sides[1][0].id
	var kind := 3 if fixed >= 0 else (2 if leader < 251 else (1 if leader >= 252 else 0))
	if roll < initial.left[kind]:
		return Opening.ALLIES
	if roll >= initial.right[kind] and fixed not in initial.protect:
		return Opening.ENEMIES
	return Opening.NORMAL


func duel() -> bool:
	# $9690、$A3F5。单挑设置 $67F1，限制右栏指令和谋略。
	return fixed in [50, 82]


# $28:9AAE–9B21。野外敌军与我方总攻按存活顺序查原版十六项权重表。
func automatic_target(side: int) -> Dictionary:
	var targets := live(side)
	return JPCommands.target_at(jp, targets, rand(16) if targets.size() > 1 else 0)


func pending() -> Dictionary:
	for fighter in live(0):
		if not plans.has(fighter.slot) and not controlled(fighter):
			return fighter
	return {}


# $28:9939 先从上到下找健在者。$99B9 方向键跳过敌军阵亡位，我军只跳过空槽。
# 是否能选全体按出场人数判断。选人和出手时的有效性检查是两步。
func targets(side: int, action: String, action_id: int) -> Dictionary:
	var active := live(side)
	if active.is_empty():
		return {"units": [], "start": 0}
	var options: Array = active.duplicate() if side else sides[0].duplicate()
	var first := options.find(active[0])
	if action == "spell" and action_id >= 1 and action_id <= 20 and active.size() > 1:
		options.append({"all": true, "title": "全体", "side": side, "hp": 1, "max_hp": 1})
	return {"units": options, "start": first}


func choice(action: String, target: Dictionary = {}, action_id := 0) -> Dictionary:
	return {"action": action, "target": target, "k": action_id}


# 按本回合的指令判断是否已有人布同一阵，撤销指令后即可重选。
func formation_notice(k: int) -> String:
	if k < 21 or k > 30:
		return ""
	if Army.same_formation(k, buffs[0].form):
		return "已经是" + army.spell(k).name
	for order in plans.values():
		if order.action == "spell" and order.k == k:
			return "本回合已下令布此阵"
	return ""


func available_tp() -> int:
	var remaining := army.available()
	for plan in plans.values():
		if plan.action == "spell":
			remaining -= army.spell(plan.k).cost
	return remaining


func tactics() -> Array:
	# 日版 $96E0 找到军师槽再执行 $F308。只有学习表共用，施计者仍是当前武将。
	var advisor: int = army.state.advisor
	if not advisor or not army.standing(advisor):
		return []
	# $AA1D 的战斗计策表包括烟遁计。
	return army.skills(advisor).filter(func(k): return k <= 30 or k in jp.battleSkills)


func set_hp(fighter: Dictionary, hp: int, damage := false):
	var old: int = fighter.hp
	fighter.hp = clampi(hp, 0, fighter.max_hp)
	var was_active: bool = fighter.erase("zero_active")
	if old != fighter.hp or was_active:
		var key: int = fighter.side * 5 + fighter.slot
		changes[key] = changes.get(key, 0) + fighter.hp - old
	if fighter.side == 0 and fixed != 50:
		army.set_troops(fighter.id, fighter.hp)
	if fighter.hp == 0:
		# $AA84 兵力非零直接返回。$AB14 仅在我方受击退场时清疑心和离间。
		if damage and fighter.side == 0:
			playback.feedback.remember(fighter)
			fighter.status.erase(36)
			fighter.status.erase(37)
		check_formation(fighter.side)


func set_form(side: int, form: int, gate := 0, expiry := false, caster := -1):
	var state: Dictionary = buffs[side]
	playback.formation(side, state.form, form, expiry, caster)
	state.form = form
	state.erase("gate")
	state.erase("until")
	if form == 9:
		state.gate = gate
	if form == 8:
		state.until = round_no + jp.veil[rand(16)] - 1
	if side == 0:
		army.state.form = form
		if enemy_squad:
			enemy_squad.reset_probes()


# $9E33、$9E71。五人才能布阵，维持已有阵形时另判。
func check_formation(side: int):
	var form: int = buffs[side].form
	if form and live(side).size() < (5 if form == 9 else 4):
		set_form(side, 0)


func eligible(spell_id: int, side := 0) -> bool:
	var kind: int = army.spell(spell_id).kind
	if kind == 0:
		return not near_water
	if kind == 1:
		return near_water
	if kind == 2:
		return near_trees
	if spell_id == 28:
		return near_water and buffs[1 - side].form != 7
	if spell_id == 21:
		return buffs[side].form != 0
	return true


func enough_members(spell_id: int, count: int) -> bool:
	return spell_id < 22 or spell_id > 30 or count == 5


# 白马坡的伏将优先攻击颜良、文丑，仍由 strike 判定命中、会心和伤害。
func opponent(enemy: Dictionary) -> Dictionary:
	if enemy_squad == null:
		return JPCommands.choose(self, enemy)
	if enemy.id == 14:
		var guest: Dictionary = {}
		for target in live(0):
			if target.id in [32, 33]:
				guest = target
		if not guest.is_empty():
			return choice("hit", guest)
	return EnemyAI.new().choose(self, enemy)


# $28:9669–9717。战役临时值覆盖的是结算用的工作区，装备和编成所的数值不回写。
func combat_attack(attacker: Dictionary) -> int:
	if attacker.side:
		match fixed:
			14:
				return 10
			30, 31:
				return 5
			82:
				return (int(attacker.ap) - 100) & 255
	else:
		match fixed:
			29:
				return 100
			# 日版 $96A5 写 $66B1…$66B5，防御只写前两格。
			40:
				return 255
			48:
				if attacker.id == 67:
					return 255
	return attacker.ap


func combat_defense(defender: Dictionary) -> int:
	if fixed == 40 and defender.slot < 2:
		return 0 if defender.side else 255
	if fixed == 44 and not defender.side:
		return 200
	# $969B 还置 $66BD=255，赵云和张飞在 $6610 对应的实体槽是 3、4，不读槽 0。
	return defender.ac


# 赤壁 $968C 将孔明的战斗速度改为 255。排队和首次会心读取同一个值。
func combat_speed(fighter: Dictionary) -> int:
	return 255 if fixed == 28 and fighter.side == 0 and fighter.id == 8 else fighter.speed


func initiative(fighter: Dictionary, roll: int) -> int:
	var form: int = buffs[fighter.side].form
	var speed := Formation.turn_speed(rules, form, fighter.slot, combat_speed(fighter), terrain)
	return mini(255, mul(speed, rules.tempo[fighter.side][roll]))


func turn(enemy_only := false):
	playback.clear()
	showing_expiry = false
	queue = []
	var skip_enemy := initiative_bonus or fixed == 29
	initiative_bonus = false
	for side in 2:
		# $976E、$9C1A 东吴追击回合曹军只顾逃走。
		for fighter in live(side):
			# $ABD7 在新一轮清空双方的指令。单方行动时也不能继承上轮的防御。
			fighter.guard = false
			if (skip_enemy and side == 1) or (enemy_only and side == 0):
				continue
			var command: Dictionary
			# 原卡 $9A30 在排队时锁定指令并扣谋略。强化 AI 的敌军轮到自己时再选。
			if side == 1:
				command = choice("enemy") if enemy_squad else opponent(fighter)
			elif plans.has(fighter.slot):
				command = plans[fighter.slot]
			else:
				command = choice("hit", automatic_target(1))
			var speed := initiative(fighter, rand(16))
			queue.append({"unit": fighter, "cmd": command, "speed": speed})
	queue.sort_custom(_acts_before)
	plans.clear()


# 同速时按我方 0…4、敌方 5…9 的原始阵位排序。
static func _acts_before(left: Dictionary, right: Dictionary) -> bool:
	if left.speed != right.speed:
		return left.speed > right.speed
	return left.unit.slot + 5 * left.unit.side < right.unit.slot + 5 * right.unit.side


func mul(value: int, factor: int) -> int:
	# $C40C 的 INC $02 不向 $03 传进位。大兵力的金钱和攻击也要保留该溢出。
	if value * factor < 0x1000000:
		return (value * factor) >> 8
	var register_value := (value & 0xffffff) << 16
	for i in 24:
		var carry := register_value >> 39
		register_value = (register_value << 1) & 0xffffffffff
		if carry:
			register_value = (register_value & 0xffff000000) | ((register_value + factor) & 0xffffff)
	return (register_value >> 8) & 0xffffff


# FC2 bank $28 $A51C 和 $C40C，逐次乘法每步丢弃低八位，防御分母先取整。
func physical(attacker: Dictionary, defender: Dictionary, variation: int, critical: int) -> int:
	return physical_work(
		attacker, defender, variation, critical, combat_attack(attacker), combat_defense(defender)
	)


# $A525 的输入已由 $9669 修正。单独核对计算段时可以直接传入工作区里的数值。
func physical_work(
	attacker: Dictionary, defender: Dictionary, variation: int, critical: int, power: int, armor: int
) -> int:
	var enemy: bool = attacker.side == 1
	var divisor := (4 if armor == 0 else armor) + (int(army.state.level) if enemy else 0)
	var hit := mul(attacker.strength * maxi(1, power), 2560 / divisor)
	hit = mul(hit, attacker.hp & 65535)
	hit = mul(hit, 65)
	if not enemy and fixed >= 0 and not buffs[0].has(42) and not _taunted_slot(defender):
		hit = mul(hit, rules.siege[fixed])
	hit = mul(hit, rules.variance[variation])
	hit = mul(hit, rules.critical[critical])
	if not enemy:
		hit = mul(hit, 512 + mul(army.state.level - 1, 0x666))
	if defender.guard:
		hit >>= 1
	hit = formation_damage(hit, attacker.side, attacker.slot, defender.slot)
	# $A69F 指定剧情战第二轮起，敌方伤害的中间字节写入 $30。
	return final_loss(attacker.side, hit)


# $A5FC 以实际受击位查 $67A1 的敌军嘲骂位。八卦反弹和离间自击也只查敌方。
func _taunted_slot(defender: Dictionary) -> bool:
	if defender.get("side", 1) == 1:
		return defender.get("status", {}).has(41)
	for foe in sides[1]:
		if foe.slot == defender.slot:
			return foe.status.has(41)
	return false


# $A68E 物理和计策伤害从这里合流，最后才执行 24 位加一。
func final_loss(side: int, hit: int, after_turn := false) -> int:
	if side and (round_no > 1 or after_turn) and fixed in jp.forcedDamage:
		hit = (hit & 0xff00ff) | 0x3000
	return (hit + 1) & 0xffffff


# $28:AD80、$ADE6 的两段倍率各自取整。双方阵形、当前站位、地形分开处理。
func formation_damage(hit: int, side: int, own_slot: int, target_slot: int) -> int:
	var attack_form: int = buffs[side].form
	var defense_form: int = buffs[1 - side].form
	if attack_form != 3 or defense_form != 2:
		if terrain and attack_form in [1, 3, 4, 5, 6]:
			hit = mul(hit, 204)
		hit = mul(hit, rules.attack[5 * attack_form + own_slot])
	if not ((defense_form == 8 and attack_form == 8) or (defense_form == 3 and attack_form == 2)):
		if terrain and defense_form in [3, 4, 5, 6]:
			hit = mul(hit, 307)
		hit = mul(hit, rules.defense[5 * defense_form + target_slot])
	return hit


# 日版 Rev 1 PRG $79D97。先判命中，再决定是否直接写入第五档会心。
func forced_critical(id: int, side: int, in_battle := true) -> bool:
	if in_battle and side == 0 and id == Changban.ZHAO and army and Changban.active(army.state):
		return true
	if id == 0x0e:
		return true
	if not in_battle:
		return id == 0x20
	if fixed == 8:
		return false
	return id == 0x20 or (fixed == 0x5f and side == 1) or (fixed == 0x2c and id == 2)


# 日版 $9DD2–$9E03：会心枪或背水阵把随机数右移一位，等价于把通过的取值数翻倍。
# 以 256 为分母。连击中的续判另查 $A78C，不再套用速度和装备加成。
static func critical_rolls(speed: int, weapon: int, form: int) -> int:
	var count := (speed >> 3) + 1
	return count * 2 if form == 7 or weapon == 0x42 else count


# $A946 的四个出招音效依次为我军、敌军、我军会心、敌军会心。
func is_critical(sound: int) -> bool:
	return sound in [0x21, 0x22]


# $9EBB。白马对冲方、连打剑、诸刃斧及装备了武器的弓将追加一次攻击。
func hit_count(attacker: Dictionary) -> int:
	if buffs[attacker.side].form == 2 and buffs[1 - attacker.side].form == 3:
		return 2
	if not attacker.side and attacker.weaponId in [0x3b, 0x3d]:
		return 2
	if attacker.get("weapon", army.officer(attacker.id).weapon) == 4 and (attacker.side or attacker.weaponId):
		return 2
	return 1


# 八卦阵 $A91A。选中的是可攻击位，下一位反弹，另外三位挡下。
func gate_result(defender: Dictionary) -> int:
	var state: Dictionary = buffs[defender.side]
	if state.form != 9 or defender.slot == state.gate:
		return 0
	return 1 if defender.slot == (state.gate + 1) % 5 else -1


func dodge_threshold(side: int) -> int:
	return (12 if side == 0 else 20) + (64 if buffs[1 - side].form == 8 or buffs[1 - side].has(50) else 0)


# $9DCE 开始新一轮会心时 X 取自 $7C，值为 0。双方向 $6768,X 查的都是我军阵形。
func first_critical_rolls(attacker: Dictionary) -> int:
	return critical_rolls(combat_speed(attacker), 0 if attacker.side else attacker.weaponId, buffs[0].form)


# $AB80 只在本方五个槽位内前移，越过最后一格就从第一格继续。
func next_target(previous_target: Dictionary) -> Dictionary:
	var team: Array = sides[previous_target.side]
	var origin := team.find(previous_target)
	for offset in range(1, team.size() + 1):
		var other: Dictionary = team[(origin + offset) % team.size()]
		if fielded(other):
			return other
	return {}


# 命中判定通过后才消耗会心随机数。连击沿用上一击的会心档位。
func _roll_critical(attacker: Dictionary) -> void:
	if forced_critical(attacker.id, attacker.side):
		attacker.crit = 5
	elif not attacker.crit:
		attacker.crit = int(rand(256) < first_critical_rolls(attacker))
	elif rand(8) < rules.critChance[attacker.crit]:
		attacker.crit = mini(5, attacker.crit + 1)
	else:
		attacker.crit = 0


func strike(
	attacker: Dictionary, defender: Dictionary, initial_critical := 0, follow_up := false
) -> String:
	var lines := []
	var redirected := false
	var attempts := []
	for hit_index in 1 if follow_up else hit_count(attacker):
		if not fielded(defender) or not fielded(attacker):
			break
		var hostile: bool = attacker.side != defender.side
		var dodge := dodge_threshold(attacker.side)
		# $A91A 始终查询出手方对面的八卦阵。离间打本方时没有可命中的对面阵眼。
		var gate := gate_result(defender) if hostile else (-1 if buffs[1 - attacker.side].form == 9 else 0)
		# $38:A403 → $F36C → $3C:9E18 会心丹和会心石只保证首击第一档。
		# 第一击直接进入攻击，免击与八卦仍有效。追加攻击由 $9F07 回到普通判定。
		var assured: bool = hit_index == 0 and initial_critical > 0
		if assured:
			attacker.crit = initial_critical
		if not assured and ((attacker.side and fixed == 0x30) or rand(256) < dodge):
			playback.mark_miss(defender)
			cue = 0x3d
			attempts.append(strikes.size())
			strikes.append(Vector2i(cue, 0))
			lines.append("避开了攻击")
			continue
		if not assured:
			_roll_critical(attacker)
		# $A8AB 在会心档数写回之后才挡下攻击。免击和闭门不会发出闪避音。
		if (hostile and buffs[defender.side].has(32)) or gate < 0:
			playback.feedback.blocked = "免击" if hostile and buffs[defender.side].has(32) else "八卦"
			lines.append("免击计挡下了攻击" if hostile and buffs[defender.side].has(32) else "八卦阵挡下了攻击")
			attempts.append(-1)
			if strikes.is_empty():
				cue = 0
			continue
		var target: Dictionary = attacker if gate == 1 else defender
		if gate == 1:
			victim = attacker
			redirected = true
		var loss := physical(attacker, target, rand(32), attacker.crit)
		cue = 0x1f + attacker.side + (2 if attacker.crit else 0)
		attempts.append(strikes.size())
		strikes.append(Vector2i(cue, mini(loss, target.hp)))
		lines.append(("会心一击  " if attacker.crit else "") + "损失 %d 兵" % mini(loss, target.hp))
		set_hp(target, target.hp - loss, true)
		if defeated(0) or defeated(1):
			break
		if hit_index == 0 and not follow_up:
			# $9E33 重新清点人数和阵形后才判追加。首击击退目标时，续击有自己的受击位置。
			if hit_count(attacker) < 2:
				break
			if not fielded(defender) and fielded(attacker):
				var next_defender := next_target(defender)
				if not next_defender.is_empty():
					queue.push_front({"unit": attacker, "cmd": choice("strike_next", next_defender)})
				break
	if not attempts.is_empty() and is_same(actor, attacker):
		playback.physical(self, attempts, initial_critical > 0, follow_up, redirected)
	return (
		"%s 攻击 %s　%s%s" % [attacker.title, defender.title, "八卦阵反击　" if redirected else "", "，".join(lines)]
	)


# 战役固定限制，选择计策时只提示。是否命中仍在实际出手时判定。
func battle_blocks_spell(spell_id: int) -> bool:
	return fixed in jp.noSpell or (spell_id in [38, 39, 41, 42] and fixed in jp.noControl)


# 日版 $B732–$B875。返回 16 个随机取值中的阈值，半数拦截和暗杀追加判定分开处理。
func hit_threshold(spell_id: int, iq: int, def_iq: int, attack_form: int, defense_form: int) -> int:
	if battle_blocks_spell(spell_id):
		return 0
	if spell_id == 47 and terrain in [6, 7, 11]:
		return 0
	if spell_id == 48 and not defense_form:
		return 0
	if spell_id == 43 and fixed >= 0:
		return 0
	if attack_form == 7 and (spell_id < 11 or spell_id == 43):
		return 0
	var iq_difference := iq - def_iq
	var tier := 3
	while tier and absi(iq_difference) < rules.hit[tier]:
		tier -= 1
	var rate: int = rules.hit[tier + (4 if iq_difference >= 0 else 12)]
	if defense_form in [4, 9] or (attack_form == 2 and army.spell(spell_id).kind == 1):
		rate >>= 1
	elif attack_form == 5 or (attack_form == 8 and defense_form != 8):
		rate += 3
	return rate


func hit_result(
	spell_id: int, rate: int, iq: int, target_id: int, coin: int, roll: int, kill_roll: int
) -> bool:
	if spell_id in rules.halfHit and coin:
		return false
	if roll >= rate:
		return false
	return spell_id != 35 or (kill_roll < iq and target_id not in jp.noKill)


func succeeds(caster: Dictionary, target: Dictionary, spell_id: int) -> bool:
	var rate := hit_threshold(
		spell_id, caster.iq, target.iq, buffs[caster.side].form, buffs[1 - caster.side].form
	)
	if not rate:
		return false
	var rolls := strategy_rolls(spell_id, rate)
	return hit_result(spell_id, rate, caster.iq, target.id, rolls.x, rolls.y, rolls.z)


func strategy_rolls(spell_id: int, _rate: int) -> Vector3i:
	return FCRandom.strategy(rand(1 << 32), spell_id in rules.halfHit)


func spell_variation() -> int:
	return FCRandom.spell_variation(rand(1 << 32))


# $A464。全体先分摊，再应用减策、白马阵、背水阵，最后加一。
func tactical_damage(
	spell_id: int,
	iq: int,
	roll: int,
	attack_form: int,
	defense_form: int,
	count := 1,
	shield := false,
	hp := 0
) -> int:
	var spell := army.spell(spell_id)
	var damage := mul(mul(spell.power, iq), rules.rate[roll]) / maxi(1, count - 1)
	if spell_id == 47:
		damage = hp >> 1
	if shield:
		damage >>= 1
	if attack_form == 2 and spell.kind == 1:
		damage >>= 1
	if defense_form == 7 and spell.kind == 1:
		damage *= 2
	return damage + 1


# $3C:A96F 按计策编号选帧，不能按音效选。暗杀和陷井也会发出 32 号音效。
func effect_id() -> int:
	if story_page:
		return 0
	# 赤壁的三轮齐射覆盖五个阵位，前一波已经打空的位置也播放火帧。
	if cue == 0x30 and actor.is_empty() and not victim.is_empty():
		return 2
	if changes.is_empty() and not (playback.scripted and cue == 0x33):
		return 0
	if cue == 0x30:
		return 2 if large_fire else 1
	if cue in [0x31, 0x32] and tactic >= 6 and tactic <= 15:
		return [8, 8, 9, 9, 9, 3, 3, 6, 6, 6][tactic - 6]
	if cue == 0x37 and tactic in [52, 0x62]:
		return 7
	if cue == 0x33:
		# $38:A3D3、A4B1。战斗中使用丹药和仙石也经过相同入口。
		if tactic in [52, 0x62]:
			return 7
		if (tactic >= 16 and tactic <= 20) or tactic in [0x54, 0x55, 0x56, 0x57, 0x59, 0x5a]:
			return 5
	return 0


func spell_damage(caster: Dictionary, spell_id: int, roll: int, count: int, hp: int) -> int:
	var hit := tactical_damage(
		spell_id,
		caster.iq,
		roll,
		buffs[caster.side].form,
		buffs[1 - caster.side].form,
		count,
		buffs[1 - caster.side].has(31),
		hp
	)
	return final_loss(caster.side, hit - 1)


func heal_amount(spell_id: int, caster: Dictionary, count: int) -> int:
	if spell_id == 52:
		return 400
	return mul(army.spell(spell_id).power, maxi(caster.iq, caster.strength)) / maxi(1, count - 1)


func spell_loss(caster: Dictionary, target: Dictionary, spell_id: int, count: int) -> int:
	var recipient := target
	if target.status.has(46):
		playback.feedback.reflect(target)
		target.status.erase(46)
		spell_reflections += 1
		spell_target = target
		recipient = caster
		victim = caster
	var loss := spell_damage(caster, spell_id, spell_variation(), count, recipient.hp)
	loss = mini(recipient.hp, loss)
	var active := fielded(recipient)
	set_hp(recipient, recipient.hp - loss, true)
	if group_spell:
		group_spell.totals[recipient.side] += loss
		if active and not fielded(recipient):
			group_spell.fallen[recipient.side] += 1
			# 策返击倒施术者仍可继续，只有全灭或白马坡剧情会中断。
			_check_defeat()
	return loss


# $98ED 无选人光标时取指定一侧首位。首位退场时不可换成下一人。
func default_spell_target(spell_id: int) -> Dictionary:
	var team: Array = sides[int(jp.defaultSlot[spell_id]) / 5]
	return {} if team.is_empty() else team[0]


# 道具 $9A 只免除谋略消费。$9C 的智力 255 只由战场火攻事件开启。
# force 由独立演出测试直接指定命中，实际道具和正常施计都执行原命中判断。
func magic(
	caster: Dictionary,
	target: Dictionary,
	spell_id: int,
	force := false,
	prepaid := false,
	free_cast := false
) -> String:
	tactic = spell_id
	spell_success = false
	spell_gate = Stratagems.Gate.UNPAID
	spell_reflections = 0
	group_spell = null
	cue = 0
	var targets: Array = []
	if target.get("all", false):
		targets = live(target.side)
		if targets.is_empty():
			return "没有可选的目标"
		target = targets[0]
	victim = target
	spell_target = target
	var spell := army.spell(spell_id)
	var prefix: String = caster.title + " 施展" + spell.name + "　"
	large_fire = spell_id >= 3 and spell_id <= 5
	if not force and not free_cast:
		# 出手时只看实际阵型，避免重复扣点、刷新静寂阵或改写八卦阵眼。
		if caster.side == 0 and spell.kind == 4 and Army.same_formation(spell_id, buffs[0].form):
			return "已经是" + spell.name
		if not _pay_strategy(caster, spell_id, spell.cost, prepaid):
			return prefix + "谋略值不足"
	cue = 0x34
	# $BA64 布阵独立于免策。指令发出后，人数不足仍扣谋略值。
	if spell.kind == 4:
		return prefix + _cast_formation(caster, target, spell_id)

	var own: Dictionary = buffs[caster.side]
	var other: Dictionary = buffs[1 - caster.side]
	if target.is_empty():
		target = default_spell_target(spell_id)
		if target.is_empty():
			return prefix + "无效"
		spell_target = target
	var alive := fielded(target)
	spell_gate = Stratagems.gate(
		spell_id, alive, not force and other.has(33), 0 if force else own.form, other.form, rules.stop
	)
	if spell_gate == Stratagems.Gate.BLOCKED:
		cue = 0
		return prefix + "受免策计阻挡"
	if spell_gate == Stratagems.Gate.INVALID:
		cue = 0
		return (
			prefix + ("静寂阵中无法施展" if own.form == 8 and other.form != 8 and spell_id in rules.stop else "无效")
		)
	if targets.size() > 1:
		return prefix + _cast_on_army(caster, targets, spell_id, spell.kind, force)
	if spell.kind == 3 or spell_id == 52:
		if fielded(target) == (spell_id == 52):
			return prefix + "无效"
		var gain := _restore_troops(caster, target, spell_id, 1)
		spell_success = true
		cue = 0x37 if spell_id == 52 else 0x33
		return prefix + "%s 恢复 %d 兵力" % [target.title, gain]
	if not force and not succeeds(caster, target, spell_id):
		# 没有选人光标的全军计使用施计者的前方，避免误报到默认的首将。
		playback.mark_miss(target if spell.target else caster)
		return prefix + "计策未中"
	spell_success = true
	if spell_id <= 15 or spell_id == 47:
		var damage := spell_loss(caster, target, spell_id, 1)
		var reflected := spell_reflections > 0
		cue = 0x30 + mini(2, spell.kind)
		return (
			prefix
			+ ("策返　" if reflected else "")
			+ "%s 损失 %d 兵" % [caster.title if reflected else target.title, damage]
		)
	return prefix + _apply_strategy(caster, target, spell_id)


func _pay_strategy(caster: Dictionary, spell_id: int, cost: int, prepaid: bool) -> bool:
	if caster.side == 0:
		# $9A41 我方选令时预留，$B6D2 行动时扣除。心乱计不取消已选的指令。
		if not prepaid and army.available() < cost:
			return false
		army.state.spent = (army.state.spent + cost) & 255
	elif not prepaid:
		# 敌方可在排队时实际支付，已扣过的指令不能再扣。
		var enemy_cost: int = rules.enemySP[spell_id]
		if caster.sp < enemy_cost:
			return false
		caster.sp -= enemy_cost
	return true


func _cast_formation(caster: Dictionary, target: Dictionary, spell_id: int) -> String:
	var own: Dictionary = buffs[caster.side]
	cue = 0
	spell_gate = Stratagems.Gate.FORM
	if not enough_members(spell_id, live(caster.side).size()):
		if own.form == 8:
			set_form(caster.side, 0)
		return "人数不足"
	if spell_id == 30 and (target.is_empty() or target.side != caster.side or not fielded(target)):
		return "阵眼无效"
	set_form(caster.side, spell_id - 21, target.get("slot", 0), false, caster.slot)
	spell_success = true
	return "布阵完成"


# 同一次出手按日版槽序逐人判定，退场会改变后续伤害分母，演出只读最终记录。
func _cast_on_army(caster: Dictionary, targets: Array, spell_id: int, kind: int, force: bool) -> String:
	group_spell = Stratagems.Group.new()
	var side: int = targets[0].side
	for target in targets:
		group_spell.targets.append(side * 5 + target.slot)
		if kind != 3 and not force and not succeeds(caster, target, spell_id):
			playback.mark_miss(target)
			continue
		spell_success = true
		var count := live(side).size()
		if kind == 3:
			group_spell.totals[side] += _restore_troops(caster, target, spell_id, count)
			group_spell.full = group_spell.full and target.hp == target.max_hp
		else:
			spell_loss(caster, target, spell_id, count)
			if ended != "":
				break
	if not spell_success:
		return "计策未中"
	cue = 0x33 if kind == 3 else 0x30 + kind
	return group_spell.summary(kind == 3, side).replace("\n", "　")


func _restore_troops(caster: Dictionary, target: Dictionary, spell_id: int, count: int) -> int:
	var gain := mini(heal_amount(spell_id, caster, count), target.max_hp - target.hp)
	set_hp(target, target.hp + gain)
	return gain


func _apply_strategy(caster: Dictionary, target: Dictionary, spell_id: int) -> String:
	var own: Dictionary = buffs[caster.side]
	var other: Dictionary = buffs[1 - caster.side]
	match spell_id:
		31, 32, 33, 50:
			playback.feedback.remember_team(caster.side, own)
			own[spell_id] = true
			return "全军响应"
		34:
			# $B8FF 清除本方所受的敌计，己方施加给敌军的状态保留。
			for ally in sides[caster.side]:
				playback.feedback.remember(ally)
				for tag in [36, 37, 38, 39, 41]:
					ally.status.erase(tag)
			for foe in sides[1 - caster.side]:
				if foe.status.has(46):
					playback.feedback.remember(foe)
					foe.status.erase(46)
			playback.feedback.remember_team(1 - caster.side, other)
			for tag in [31, 32, 33, 42, 50]:
				other.erase(tag)
			return "解除了计策"
		35:
			set_hp(target, 0)
			return target.title + " 阵亡"
		36, 37, 38, 39, 41, 46:
			playback.feedback.remember(target)
			target.status[spell_id] = true
			return target.title + (" 可以反弹计策" if spell_id == 46 else " 中计")
		42:
			playback.feedback.remember_team(caster.side, own)
			own[42] = true
			return "敌军失去城防"
		43:
			ended = "escape"
			return "全军撤离"
		44:
			var loss := 20
			if caster.side == 0:
				loss = mini(loss, target.sp)
				target.sp -= loss
			else:
				army.state.spent = (army.state.spent + 20) & 255
			return target.title + " 损失 %d 谋略值" % loss
		48:
			set_form(1 - caster.side, 0)
			return "敌阵瓦解"
	return "未奏效"


func story_item_allowed(caster: Dictionary, item_id: int) -> bool:
	if caster.side != 0 or army.bag_index(caster.id, item_id) < 0:
		return false
	if item_id == Items.STRATAGEM_BAG:
		return fixed == 42
	if caster.id != 8:
		return false
	return (
		(fixed == 0x1c and item_id == Items.SECRET_BOOK)
		or (fixed == 0x70 and item_id == Items.RAIN_BOOK and field_fire)
	)


func _use_story_item(caster: Dictionary, item_id: int, index: int) -> String:
	if not story_item_allowed(caster, item_id):
		return "战斗中无法使用"
	if item_id == Items.STRATAGEM_BAG:
		# 轮到携带者行动时才检查关羽及同伴。伏击成功前保留锦囊以便重试。
		timed_exit = Army.Deployment.stratagem(live(0))
		ended = "lure" if timed_exit == "307" else "withdraw"
		return caster.title + " 打开锦囊"
	book_slot = caster.slot
	var events := []
	# $F9 分隔解说和战斗，不把这些事件当成新的出手，也不提前结算伤害。
	if item_id == Items.SECRET_BOOK:
		# $38:A672 仅秘法书调用 $A87F。下达指令时不扣，轮到孔明实际使用才扣。
		army.take(army.bag(caster.id), index)
		add_pages(events, "273")
		add_wave(events, caster, 14)
		add_pages(events, "274")
		add_wave(events, caster, 15)
		add_wave(events, caster, 14)
		add_pages(events, "275")
	else:
		add_pages(events, "722")
	queue = events + queue
	cue = 0x34
	return caster.title + " 使用" + army.item(item_id).name


func add_pages(events: Array, code: String):
	for i in Dialogue.pages[code].size():
		events.append({"story": code, "page": i})


func add_wave(events: Array, caster: Dictionary, power: int):
	for target in sides[1]:
		events.append({"wave": power, "target": target, "caster": caster})


func show_page(code: String, page: int):
	story_page = true
	var entry := Dialogue.render(code, page, army, sides[1][0].id, false, 0, opening_name)
	scenery_page = entry
	message = entry.line
	actor = entry.actor
	# 第一页起云，第二页才解除火攻。战场光影的过渡不参与判定。
	if code == "722":
		rain_summoned = true
	if code == "722" and page >= 1:
		field_fire = false


func fire_event_hit(target: Dictionary, spell_id: int, roll: int, caster: Dictionary):
	# $AD58、$AD88 对应 14、15 两项。赤壁不置 $9C，读孔明的智力和曹军的减策。
	story_page = false
	if fixed == 0x1c and spell_id == 14:
		field_fire = true
	large_fire = spell_id != 15
	cue = 0x25 if spell_id == 15 else 0x30
	victim = target
	var loss := spell_damage(caster, spell_id, roll, 1, target.hp)
	set_hp(target, target.hp - loss, true)


func use_bag(user: Dictionary, selected: Dictionary, item_id: int) -> String:
	tactic = item_id
	var bag := army.bag(user.id)
	for index in bag.size():
		if bag[index][0] != item_id:
			continue
		if item_id in Items.STORY_ITEMS:
			return _use_story_item(user, item_id, index)
		if item_id in [0x58, 0x5b]:
			if Items.consume(item_id, army.rng):
				army.take(bag, index)
			return strike(user, selected, int(Items.data.critical))
		if Items.is_cast(item_id):
			if Items.consume(item_id, army.rng):
				army.take(bag, index)
			return Items.begin(self, user, item_id, rand(8) if item_id == Items.MANUAL else 0)
		if Items.target(item_id) < 0:
			return "战斗中无法使用"
		var target: Dictionary = user if selected.is_empty() else selected
		var valid: bool = fielded(target) != (item_id == 0x62)
		var spent: int = army.state.spent
		var text := army.use_item(user.id, index, target.id, false, true)
		if Items.target(item_id) == 1 and valid:
			set_hp(target, army.member(target.id).hp)
			cue = 0x37 if item_id == 0x62 else 0x33
		var label: String = user.title + " 使用" + army.item(item_id).name
		var result_text: String = label + "　" + text
		victim = target
		playback.supplies(self, item_id, spent, cue)
		return result_text
	return "物品已经用完"


# $9FE2 → $A37A，按战役表逐阵位结算回合末火攻。葫芦谷的降雨会终止火攻。
func round_fire() -> bool:
	if not jp.fire.has(str(fixed)):
		return false
	if fixed == 0x70 and not field_fire:
		return false
	if fire_round != round_no:
		fire_round = round_no
		fire_slot = 0
		# $9F8C 先检查免策、免击是否解除。播完解除提示仍在这一轮。
		_expire_protection()
		if not playback.lapses.is_empty():
			playback.expired(self)
			message = playback.pages.back()[1]
			return true
	var entry: Array = jp.fire[str(fixed)]
	var side: int = entry[1]
	var k: int = entry[2]
	# 两版 $8030 的八场火攻都逐阵位扫描，每击后先查胜负，再轮到下一人。
	for target in sides[side]:
		if target.slot < fire_slot or not fielded(target):
			continue
		fire_slot = target.slot + 1
		victim = target
		tactic = k
		cue = 0x30
		large_fire = true  # $A009 固定取 2 号大火，王植和刘巴也一样。
		# $9FE0 已经递增 $7D。$A37A 规定受击方，$A464 以智力 255 逐人取数。
		var source := last_action_side
		var defense: Dictionary = buffs[1 - source]
		var loss := tactical_damage(k, 255, rand(16), buffs[source].form, defense.form, 1, defense.has(31))
		set_hp(target, target.hp - final_loss(source, loss - 1, true), true)
		message = "%s 损失 %d 兵" % [victim.title, -changes[side * 5 + victim.slot]]
		_check_defeat()
		return true
	return false


# $9F8C、$A041。免击和免策各自有 3/8 概率解除，静寂按布阵时的期限消失。
func end_effects():
	_expire_protection()
	_expire_veil()


func _expire_protection():
	# $9F90 顺次扫描 $6794..$6797，先敌军和我军的免策，再敌军和我军的免击。
	for index in 4:
		var state: Dictionary = buffs[1 - index % 2]
		var k := 33 - index / 2
		if state.has(k) and not Stratagems.stays(rand(8)):
			state.erase(k)
			playback.lapse(1 - index % 2, k)


func _expire_veil():
	for side in 2:
		var state: Dictionary = buffs[side]
		if state.form == 8 and round_no >= state.get("until", 0):
			set_form(side, 0, 0, true)


func controlled(fighter: Dictionary) -> bool:
	return (
		fighter.status.has(36) or fighter.status.has(37) or fighter.status.has(38) or fighter.status.has(39)
	)


# $A216 叛离、缚杀的阵位不参与存活判定。疑心和离间仍有自行恢复机会。
func defeated(side: int) -> bool:
	for u in sides[side]:
		if fielded(u) and not u.status.has(38) and not u.status.has(39):
			return false
	return true


func confused_target(fighter: Dictionary) -> Dictionary:
	var slot := rand(4)
	for i in 5:
		var index := (slot + i) % 5
		for candidate in sides[fighter.side]:
			if candidate.slot == index and fielded(candidate):
				return candidate
	return fighter


# $A393、$A40B、$A4AC 在指定回合结束后调入伏兵，不让援兵在本轮重复行动。
func reinforce(id: int, counter: int) -> bool:
	if not army.state.members.has(str(id)):
		return false
	if sides[0].size() >= Army.Deployment.FRONT or sides[0].any(func(u): return u.id == id):
		return false
	if fixed == 23:
		army.replenish(id)
	if not army.standing(id):
		return false
	var position: int = ambush_slot if fixed == 44 else sides[0].size()
	if position < 0 or position > sides[0].size():
		return false
	actor = unit(id, 0, position)
	sides[0].insert(position, actor)
	var key: String = Dialogue.round_keys(fixed, counter)[0]
	reinforcement_lines = Dialogue.record(key, army, sides[1][0].id, true, 0, opening_name)
	message = reinforcement_lines.pop_front().line
	story_page = true
	reinforcement_page = true
	return true


## 一次调用最多产生一页演出。无效目标在本轮跳过，只有队列耗尽才执行轮末结算。
func step() -> bool:
	# $A02D 判定胜负后直接离开回合。即使连续请求下一步，也不能再烧到被缚的阵位。
	if ended != "":
		return false
	_clear_action()
	if showing_expiry:
		showing_expiry = false
		return round_arrivals()
	if reinforcement_page:
		return _next_reinforcement_page()
	while not queue.is_empty():
		var event: Dictionary = queue.pop_front()
		if event.has("story"):
			_show_story_event(event)
			return true
		if event.has("wave"):
			# $AD58 和 $AD88 固定扫五席。赤壁在 #275 后才转追击，零兵不截断齐射。
			fire_event_hit(event.target, event.wave, rand(16), event.caster)
			message = "乱箭齐发！" if event.wave == 15 else "火起！"
			return true
		if _execute_order(event):
			return true
	return _finish_round()


func _clear_action() -> void:
	playback.clear()
	group_spell = null
	spell_reflections = 0
	spell_target = {}
	story_page = false
	tactic = 0
	changes.clear()
	actor = {}
	victim = {}
	cue = 0
	strikes.clear()


func _next_reinforcement_page() -> bool:
	if not reinforcement_lines.is_empty():
		var continuation: Dictionary = reinforcement_lines.pop_front()
		actor = continuation.actor
		message = continuation.line
		story_page = true
		return true
	finish_reinforcement()
	return false


func finish_reinforcement():
	reinforcement_page = false
	# $A3DA → $E295、$E29E。博望坡和涪水先逐人结算，援军对白结束才重载火场。
	if fixed in [0x17, 0x43]:
		field_fire = true


func _show_story_event(event: Dictionary) -> void:
	show_page(event.story, event.page)
	if event.story == "275" and event.page + 1 == Dialogue.pages["275"].size():
		# $AD44 → 对白尾 F9 AD 79 → $B9AD 重置栈，原回合剩余行动不再执行。
		queue.clear()
		ended = "pursuit"


func _execute_order(event: Dictionary) -> bool:
	var fighter: Dictionary = event.unit
	var command: Dictionary = event.cmd
	last_action_side = fighter.side
	if not fielded(fighter):
		return false
	var target: Dictionary = command.target
	actor = fighter
	var continuing: bool = command.action == "strike_next"
	if continuing and not fielded(target):
		return false

	# 续击沿用第一次判定。额外取随机数会改变本回合其余武将的出手结果。
	var control := 0 if continuing else _control_result(fighter)
	if control < 0:
		playback.feedback.remember(fighter)
		fighter.status.erase(-control)
		playback.restrained(self, -control)
		message = fighter.title + " 解除了" + army.spell(-control).name
		return true
	elif control == 37:
		target = confused_target(fighter)
		command = choice("hit", target)
	elif control == 36:
		playback.restrained(self, 0)
		message = fighter.title + " 受计策影响，无法行动"
		return true
	elif command.action == "enemy":
		command = opponent(fighter)
		target = command.target
	var can_retarget: bool = (
		command.action == "hit" or (command.action == "item" and command.k in [0x58, 0x5b])
	)
	if can_retarget and not target.is_empty() and not fielded(target):
		target = next_target(target)
	victim = target
	_perform_action(fighter, target, command)
	if enemy_squad and not continuing:
		if fighter.side == 0:
			enemy_squad.observe_player(fighter, command, target, changes)
		elif target.get("side", -1) == 0 and not target.get("all", false):
			enemy_squad.observe(self, command, target)
	_check_defeat()
	return true


# $9C8A 离间解除当次不行动。叛离和缚杀只通过解策等途径解除。
func _control_result(fighter: Dictionary) -> int:
	if not controlled(fighter):
		return 0
	var status: Dictionary = fighter.status
	var can_recover := not status.has(38) and (status.has(37) or (not status.has(39) and status.has(36)))
	return Stratagems.control(status, rand(8) if can_recover else 0)


func _perform_action(fighter: Dictionary, target: Dictionary, command: Dictionary) -> void:
	match command.action:
		"guard":
			fighter.guard = true
			cue = 0x24
			message = fighter.title + " 正在防御"
		"spell":
			message = Stratagems.cast(self, fighter, target, command)
		"item":
			message = use_bag(fighter, target, command.k)
		_:
			if not target.is_empty():
				message = strike(fighter, target, 0, command.action == "strike_next")
			elif fixed == 67:
				message = fighter.title + " 发动攻击"


func _check_defeat() -> void:
	if defeated(0):
		ended = "lose"
	elif defeated(1):
		ended = "win"
	# $AAAD → $A216 先判全灭。白马坡也要按速度出招、判定命中，第五档会心仍可能落空。
	# $AAC4 仅在颜良或文丑在本次攻击中倒下，且仍有同伴可战时接撤退对白。
	elif fixed == 8 and army.state.chapter == 2:
		for guest in sides[0]:
			if guest.id in [32, 33] and guest.hp == 0 and changes.get(guest.slot, 0) < 0:
				ended = "baima"
				break
	if ended != "":
		queue.clear()


func _finish_round() -> bool:
	# $9F69 只有赵云追击和张飞第二轮在免策、免击失效前直接收兵。
	if fixed == 30 or (fixed == 31 and round_no >= 2):
		ended = "win"
		timed_exit = "pursuit"
		message = ""
		return true
	if round_fire():
		return true
	if fire_round == round_no:
		_expire_veil()
	else:
		end_effects()
	round_no += 1
	if playback.restoring or not playback.lapses.is_empty():
		showing_expiry = true
		playback.expired(self)
		message = playback.pages.back()[1]
		return true
	return round_arrivals()


func round_arrivals() -> bool:
	# $97FD、$A311 在轮末效果和失效提示之后执行。提前全灭不再走定时剧情。
	if army.state.chapter == 2 and round_no == 3 and fixed in [14, 15]:
		round_no -= 1  # 停在收兵的那一轮，不开启下一轮指令。
		ended = "passage" if fixed == 14 else "petition"
		timed_exit = ended
		message = ""
		return true
	if (fixed == 29 and round_no == 2) or (fixed == 50 and round_no == 3):
		round_no -= 1
		ended = "win"
		timed_exit = "recall" if fixed == 50 else "pursuit"
		message = ""
		return true
	# $9FE0 每轮加一，$A3E3 伏兵响应再加一。$A393 读取的 1、3、5 是连续三轮。
	if fixed == 0x17:
		match round_no - 1:
			1:
				return reinforce(2, 1)
			2:
				return reinforce(3, 3)
			3:
				if reinforce(9, 5):
					return true
				return reinforce(12, 5)
	if fixed == 44 and round_no == 2:
		return reinforce(2, 1)
	if fixed == 67 and round_no == 2:
		return reinforce(8, 1)
	return false


# $9B5D 街亭先递增返回行 $678A，逢 15 进位。五队都由武将领队，
# $9B74 从该行继续 INX 四次，实际读到 $A722..$A730，超过 31 即必退。
const JIETING_FLEE := [20, 36, 88, 70, 10, 36, 120, 70, 10, 36, 152, 70, 10, 36, 184]


func escape(map_y := 0) -> bool:
	var success := initiative_bonus or fixed in [4, 5, 60, 61, 77] or (fixed == 41 and round_no > 1)
	if not success and fixed >= 101 and fixed <= 105:
		# 失败时也保留已经移动的返回行，再撤退从新位置继续。
		jieting_steps += 1
		success = rand(32) < JIETING_FLEE[(map_y + jieting_steps) % 15]
	elif not success and fixed < 0:
		var leader: int = sides[1][0].id
		var kind := 1 if leader == 253 else (2 if leader >= 254 else (3 if leader >= 251 else 4))
		success = rand(32) < rules.flee[kind]
	if success:
		ended = "escape"
		return true
	# $9BA7 只下达敌方行动，不重掷我方攻击或丢弃剧情事件。
	turn(true)
	return false


func rewards() -> Array:
	var xp := 0
	var gold := 0
	var ch := combat_chapter()
	for u in sides[1]:
		var i := 0
		while i < 12 and u.max_hp >= rules.xpLimit[i]:
			i += 1
		xp += mul((u.strength + u.iq) * rules.xpChapter[ch], rules.xpScale[i])
		gold += mul(mul(u.max_hp, maxi(u.strength, u.iq) << 8), rules.goldScale[ch]) / 1500
	if fixed >= 0:
		var rank: int = rules.flags[fixed] >> 6
		xp *= rules.bonus[rank]
		gold *= rules.goldBonus[rank]
	elif sides[1][0].id < 251:
		gold = mul(gold, 384)
	return [xp / 50, gold]


func finish(story_exit := false):
	if done:
		return
	done = true
	if army.state.form >= 7:
		army.state.form = 0
	if ended in ["passage", "petition"]:
		result = ""
		return
	if ended == "baima":
		result = ""
		return
	if ended == "escape":
		result = "撤退成功"
		return
	if ended == "lose":
		result = "全军败退"
		return
	if fixed == 50 and army.state.members.has("2"):
		army.set_troops(2, maxi(1, army.member(2).hp))
	if story_exit or fixed == 50 or timed_exit == "pursuit":
		result = "鸣金收兵" if fixed == 50 else ("曹军撤退" if timed_exit == "pursuit" else "")
		return
	# $9B5F 早胜同样接回应到的四人，赶在经验、掉落结算前。
	# 已投入战斗的伏兵保留实战损伤，周仓在第六位不占出阵席。
	if fixed == 23 and Army.Deployment.ambush(army.state):
		for id in [2, 3, 9, 12]:
			if not army.state.reserve.has(id):
				continue
			if not sides[0].any(func(u): return u.id == id):
				army.replenish(id)
			army.state.reserve.erase(id)
			army.state.order.append(id)
	var prize := rewards()
	prize[0] *= xp_mult
	prize[1] *= gold_mult
	var lines := FieldDialogue.system
	result = lines["3b"].replace("{target}", sides[1][0].title)
	result += "　" + lines["3d"].replace("{xp}", str(prize[0])).replace("{gold}", str(prize[1]))
	result_codes.append_array(PackedInt32Array([0x3b, 0x3d]))
	var levels := army.gain_exp(prize[0], _report_level)
	army.state.gold = mini(Army.GOLD_MAX, army.state.gold + prize[1])
	if levels:
		# 升级后的刻度使用新上限，受伤者、离队前的战位和阵亡者都不在此补兵。
		for u in sides[0]:
			u.max_hp = army.maximum(u.id)
	roll_drop()


# $B36F–$B426 每一级当场记录各自的总数。全角空格隔页，页内换行沿用原卡对白。
func _report_level(old_tp: int):
	for page in FieldDialogue.level_notices(army):
		result_codes.append(page[0])
		result += "　" + page[1]
	# $B3FE 取队伍的谋略点 $6072，不要求任命军师。已达 255 时不再出现本页。
	if old_tp < 255:
		result_codes.append(0x7d)
		result += "　" + FieldDialogue.system["7d"].replace("{value}", str(army.state.tp))


# 胜利对白的 F9 回调直接退场或切入下一战。训练和预览中同编组不执行剧情回调。
const STORY_EXITS := [34, 38, 40, 42, 44, 48, 49, 50, 66, 67, 69, 72, 124]
const DROP_RANGE := 256
const DROP_LIMIT := 21
const DROP_ROLL := 64
# 青铜剑、落雷斧、蛇戟、李广弓、胜宗刀、藤甲、天空盔、伏龙盾。
const LATE_GEAR := [33, 62, 67, 71, 60, 43, 73, 74]


func _late_drop_weight() -> int:
	if (
		jp_orders
		or fixed != RANDOM_ENCOUNTER
		or army.state.chapter != 6
		or sides[1].is_empty()
		or army.state.flags.get("chapter_six", -1) < Six.Step.BEIFA
	):
		return 0
	return 6 if sides[1][0].id < 251 else 1


func _drop_table(unit: Dictionary) -> Array:
	# 普通图鉴和预览只提供武将编号，战役与地方巡兵以实际出场队伍为准。
	return rules.drops[unit.loot if unit.has("loot") else army.officer(unit.id).loot]


class EnemyDrops:
	var items: Dictionary[int, float] = {}
	var base_hit := 0.


# 图鉴使用单将基础值。实战再乘本将能轮到判定的概率和玉玺倍率。
static func ordinary_drops(rules: Dictionary, table: Array, factor := 1.) -> EnemyDrops:
	var drops := EnemyDrops.new()
	var lower := 0
	for slot in table.size():
		var upper: int = rules.dropLimit[slot]
		var base := float(DROP_LIMIT * (upper - lower)) / (DROP_RANGE * DROP_ROLL)
		lower = upper
		var item: int = table[slot]
		if item:
			drops.base_hit += base
			drops.items[item] = drops.items.get(item, 0.) + factor * base
	return drops


class DropPreview:
	var by_slot: Array[EnemyDrops] = []
	var late_rate := 0.
	var seal_active := false

	# 每项占一段互斥区间。玉玺只扩大原有掉落的区间，剩余部分仍然落空。
	func pick(ticket: float, allow_late: bool) -> int:
		for drops in by_slot:
			for item in drops.items:
				ticket -= drops.items[item]
				if ticket < 0.:
					return item
		if allow_late and late_rate > 0.:
			for item in LATE_GEAR:
				ticket -= late_rate
				if ticket < 0.:
					return item
		return 0


## 按本场胜利计算。前排命中空栏仍会轮到后排，重名物品合并为一项。
func preview_drops() -> DropPreview:
	var preview := DropPreview.new()
	# $A12D 追击中全歼曹军照常结算。只有回合到期直接转入 $279、$27C、$284。
	if fixed == 50 or timed_exit == "pursuit":
		return preview
	preview.seal_active = army.has_imperial_seal()
	var multiplier := 2 if preview.seal_active else 1
	preview.late_rate = multiplier * _late_drop_weight() / float(DROP_RANGE)
	var reach := 1.
	for u in sides[1]:
		var drops := ordinary_drops(rules, _drop_table(u), multiplier * reach)
		var hit_rate := drops.base_hit
		reach *= 1. - hit_rate
		# 北伐补判已占用队首未命中的特定区间，只再乘后排全空的概率。
		if not preview.by_slot.is_empty():
			preview.late_rate *= 1. - hit_rate
		preview.by_slot.append(drops)
	return preview


func _roll_drop_item() -> int:
	if army.has_imperial_seal():
		# 五名敌人加北伐补判的总概率翻倍后仍小于 1。与部将页共用一份实际概率。
		const RANGE32 := 1 << 32
		return preview_drops().pick(rand(RANGE32) / float(RANGE32), ended == "win")
	# 未领玉玺时保留原来的判定顺序和随机数消耗。
	var lead_roll := -1
	for u in sides[1]:
		var chance := rand(DROP_RANGE)
		if lead_roll < 0:
			lead_roll = chance
		if chance >= DROP_LIMIT:
			continue
		var roll := rand(DROP_ROLL)
		var slot := 0
		while roll >= rules.dropLimit[slot]:
			slot += 1
		var item: int = _drop_table(u)[slot]
		if item:
			return item
	# 整队原表落空后才用队首未命中的区间，不多取随机数，也不挤掉后排战利品。
	if lead_roll < DROP_LIMIT or ended != "win":
		return 0
	var offset := lead_roll - DROP_LIMIT
	var weight := _late_drop_weight()
	if offset >= weight * LATE_GEAR.size():
		return 0
	return LATE_GEAR[offset % LATE_GEAR.size()]


func roll_drop():
	var item := _roll_drop_item()
	if not item:
		return
	var received := army.receive_item(item)
	result += "　获得" + army.item(item).name
	if received == Army.Receipt.STOCK and army.slot(item) < 0:
		result += "（辎重）"
