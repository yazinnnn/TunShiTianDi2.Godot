extends RefCounted
const MemoryMode = preload("res://game/state/memory_mode.gd")
## 原始 grid 只读。floor_grid 负责补地，立面按素材库中的脚线合并。
const UNIT := 16
const MASK := 16
const BANK_ROWS := 8
# 民居、洞窟、林地水道、陵墓和山道共用 00/01 闭箱与开箱编号。
const CHEST_KINDS := [3, 4, 5, 8, 12]
const TREE_TILES := [
	7,
	0x27,
	0x34,
	0x38,
	0x39,
	0x3c,
	0x3d,
	0x40,
	0x41,
	0x42,
	0x49,
	0x4a,
	0x4b,
	0x4c,
	0x4d,
	0x8e,
	0x93,
	0x94,
	0x95,
	0x96,
	0xab,
	0xac,
	0xad,
	0xae,
	0xaf,
	0xb3,
	0xb4,
	0xb5,
	0xb6,
	0xb7,
	0xba,
]
const SEPARATE_OBJECTS := [
	"throne", "column", "lamp", "censer", "brazier", "jar", "stool", "table", "tray", "chair", "chest"
]
const Walls = preload("sides.gd")
const Textures = preload("res://game/rendering/map_textures.gd")
const Footprints = preload("footprints.gd")
const WildfireFrames = preload("wildfire_frames.gd")
const Images = preload("res://game/world/map_images.gd")
var footprints := Footprints.new()
var fire_frames: WildfireFrames
var _uploaded := false
const Fences = preload("fences.gd")
var grid: Image
var floor_grid: Image
var wall_plan: Image
const SLOPE_SCALE := 8
var slopes: Image
var platforms := false
var tomb_steps := PackedVector4Array()
var cliffs := false
var atlas: Image
var layers: Image
var board: Image
var bank: int
var kind: int
var indoor: bool
var cave: bool
var court := false
var center := 0.
var temple := false
var gold_roof := false
var pieces: Array[Dictionary] = []
var lamps := PackedVector2Array()
# ±1 为上楼，±2 为下楼，负号表示右侧较高。
var stairs: Dictionary[Vector2i,int] = {}
const STAIR_UP := 3.5
const STAIR_DOWN := 2.1
# 木台的左右边界、梯口左缘和顶阶所在行。右侧隔间仍在地面。
var loft := Vector4.ZERO
var shade_map: Image
var mirror: Image
var surfaces := {}
var signs := {}
var anim: Image
var anim_count := 0
var animated := {}
var streamed := false
var terrain_cover := false
var wall_ground := 0
var exterior_floor := 0x18
var roof_count := 0
var rows := PackedByteArray()


func _init(shared_heights := PackedByteArray()) -> void:
	# 山崖会把本图的部分高度归零，必须保留一份可写的局部副本。
	rows = shared_heights.duplicate()


# 只修当前地图内存中的图集。原图把地面和最亮的瓦面存为同一色，按瓦脊轮廓裁掉外部像素。
func fix_roofs():
	var soil := [
		[0x10, 0, 8, 16],
		[0x12, 0, 0, 8],
		[0x13, 0, 11, 16],
		[0x15, 0, 0, 5],
		[0x21, 0, 0, 1],
		[0x21, 1, 3, 5],
		[0x21, 2, 5, 7],
		[0x21, 3, 5, 9],
		[0x22, 0, 14, 16],
		[0x22, 1, 15, 16],
		[0x22, 2, 15, 16],
		[0x22, 3, 15, 16],
		[0x22, 4, 15, 16],
		[0x22, 3, 7, 10],
		[0x30, 0, 7, 8],
		[0x30, 2, 8, 9],
	]
	for section in soil:
		var point := pos(section[0]) + Vector2i(section[2], section[1])
		var area := Rect2i(point, Vector2i(section[3] - section[2], 1))
		atlas.fill_rect(area, Color.TRANSPARENT)
	# 2A 左五列是上一扇窗的后半段，柱子实际位于第 9 至 13 列。
	# 这两段在 29 号瓦片中有相同的 FC 像素，直接复用上色。
	atlas.blit_rect(atlas, Rect2i(pos(0x29) + Vector2i(8, 0), Vector2i(5, 16)), pos(0x2a))
	atlas.blit_rect(atlas, Rect2i(pos(0x29), Vector2i(5, 15)), pos(0x2a) + Vector2i(9, 0))
	atlas.blit_rect(atlas, Rect2i(pos(0x29) + Vector2i(0, 14), Vector2i(5, 1)), pos(0x2a) + Vector2i(9, 15))
	# 右侧翘角尖顶原先只剩一格褐色背景。补回原白、黑两个像素。
	atlas.blit_rect(atlas, Rect2i(pos(0x21) + Vector2i(2, 0), Vector2i.ONE), pos(0x22) + Vector2i(11, 0))
	atlas.blit_rect(atlas, Rect2i(pos(0x21) + Vector2i(0, 1), Vector2i.ONE), pos(0x22) + Vector2i(12, 0))


func inside(p: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, grid.get_size()).has_point(p)


static func pos(tile: int) -> Vector2i:
	return Vector2i(tile % 16, tile >> 4) * 16


func image_layer(src: Image, depth: float, sign := false) -> Dictionary:
	# 边缘采样只扩充透明像素的 RGB，不改可见像素。
	var tex := src.duplicate() as Image
	tex.fix_alpha_edges()
	tex.generate_mipmaps()
	return {"tex": tex, "depth": depth, "sign": sign}


# 同一编号在不同图集中可能是桥、柱脚或草地。只有对应图集的桥面保留在地面。
func bridge(t: int) -> bool:
	match kind:
		0:
			return t in [0x40, 0x41]
		1:
			return t in [0x60, 0x61, 0x68, 0x69]
	return (
		(bank == 8 and t in [0x8a, 0xc9])
		or (bank == 15 and t in [0x1d, 0x1e])
		or (bank == 17 and t in [0x3e, 0x3f])
	)


func water(at: Vector2) -> float:
	var cell := Vector2i(at.floor())
	if not inside(cell):
		return 0.
	var tile := grid.get_pixelv(cell)
	if bridge(tile.r8):
		return 0.
	var is_water := (
		tile.g8 == 10
		or (kind == 0 and tile.r8 == 0x64)
		or (kind == 5 and tile.r8 >= 96 and tile.r8 <= 101)
		or (kind == 4 and bank in [9, 16] and tile.r8 >= 176 and tile.r8 <= 182)
	)
	return float(is_water)


func stair_type(id: int) -> int:
	if indoor:
		if bank == 10:
			return 1 if id == 0x19 else (2 if id == 0x1a else 0)
		if bank == 3:
			return 1 if id == 0x6a else (2 if id == 0x6b else 0)
	if cave:
		match id:
			0x4c, 0x62, 0x66, 0x68, 0x6c:
				return 1
			0x49, 0x4d, 0x63:
				return -1
			0x4a, 0x64:
				return 2
			0x4b, 0x65:
				return -2
	return 0


# 上楼梯的踏步与地面分开，露出的角落沿用本房间的底色。下楼梯保留原图井口。
func collect_stairs():
	if not (indoor or cave):
		return
	for y in grid.get_height():
		for x in grid.get_width():
			var tile := grid.get_pixel(x, y)
			if tile.g8 != 9:
				continue
			var shape := stair_type(tile.r8)
			if shape == 0:
				continue
			var cell := Vector2i(x, y)
			stairs[cell] = shape
			cut(Rect2i(cell, Vector2i.ONE), "stair", {cell: true})
			if abs(shape) == 1:
				var floor_tile := floor_at(x, y)
				if cave:
					for dir in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP]:
						var q: Vector2i = cell + dir
						if not inside(q):
							continue
						var nearby := grid.get_pixelv(q)
						if nearby.g8 > 5:
							continue
						var fill := layers.get_pixelv(pos(nearby.r8) + Vector2i(8, 8)).g8
						floor_tile = fill if fill else nearby.r8
						break
				floor_grid.set_pixelv(cell, Color8(floor_tile, 2, 0))


func profile(tile_id: int) -> String:
	if tile_id in [0, 1] and kind in CHEST_KINDS and rows[0] == 1:
		return "chest"
	if kind == 1:
		if tile_id == 0x1f:
			return "lamp"
		if tile_id in [0x0a, 0x43, 0x44, 0x45, 0x47, 0x4b, 0x4c, 0x4d, 0x4e, 0x5f]:
			return "tree"
		return "house"
	if indoor:
		var furniture := _furniture_profile(tile_id)
		if not furniture.is_empty():
			return furniture
	if bank == 3:
		match tile_id:
			0x46, 0x47:
				return "throne"
			0x68, 0x69:
				return "column"
			0x6c, 0x6d, 0x6e:
				return "screen"
			0x58:
				return "censer"
			0x4e, 0x4f, 0x56, 0x57:
				return "statue"
	if (
		bank == 4
		and ((kind == 4 and tile_id in [0x20, 0x28, 0x29]) or (kind == 8 and tile_id in [0x47, 0x4e, 0x4f]))
	):
		return "brazier"
	if bank == 14 and tile_id in [0xae, 0xaf]:
		return "lamp"
	if bank == 6 and tile_id >= 0x20 and tile_id <= 0x2b and tile_id != 0x27:
		return "tent"
	if (
		bank in [7, 8, 11]
		and (
			(tile_id >= 0x4f and tile_id <= 0x5d)
			or (tile_id >= 0x90 and tile_id <= 0x92)
			or tile_id in [0x98, 0x99, 0x9a, 0x9e, 0x9f]
		)
	):
		return "house"
	if kind == 0 and tile_id in [0x10, 0x11, 0x12, 0x18, 0x19, 0x1a, 0x30, 0x31]:
		return "town"
	# 邪马台村 B5 是茅屋左半脊；其它图集中的同号图块才是树冠。
	if bank == 15 and tile_id in [0xb5, 0xbf]:
		return "prop"
	if kind in [6, 9] and tile_id in TREE_TILES:
		return "tree"
	return "prop"


func _furniture_profile(tile_id: int) -> String:
	match bank:
		10:
			match tile_id:
				0x20, 0x21, 0x22:
					return "jar"
				0x1e, 0x1f, 0xb6, 0xb7:
					return "stool"
				0x4b:
					return "chair"
				0x10, 0x18, 0x28:
					return "table"
				0x2c, 0x2d, 0x2e:
					return "tray"
				0x1b, 0x1c, 0x1d:
					return "screen"
		2:
			match tile_id:
				0x16:
					return "jar"
				0x1f, 0xda:
					return "stool"
				0x14, 0x1e:
					return "table"
				0x2f:
					return "tray"
				0x1b, 0x1c, 0x1d:
					return "desk"
		3:
			match tile_id:
				0x59, 0x5a:
					return "stool"
				0x1b, 0x1d, 0x50, 0x52, 0x6f:
					return "desk"
		14:
			match tile_id:
				0x16:
					return "jar"
				0x5a, 0x90:
					return "stool"
				0x58:
					return "chair"
				0x83, 0x84, 0x85, 0x8b, 0x8c, 0x8d:
					return "desk"
				0x9c, 0x9d, 0x9e, 0xd6, 0xd7, 0xdf:
					return "screen"
	return ""


# 多格屋檐、帐篷和长桌要整件取样。相邻物件即使共用包围盒，也只拿属于本脚线的格子。
func cut(region: Rect2i, kind_name: String, members: Dictionary, sign := -1, column := 1):
	var ids := PackedInt32Array()
	var moving := false
	for j in region.size.y:
		for i in region.size.x:
			var at := region.position + Vector2i(i, j)
			var t := grid.get_pixelv(at).r8 if members.has(at) else -1
			if kind_name == "palace" and t == 0x14 and gold_roof:
				t = 0xfe
			if animated.has(t):
				moving = true
			ids.append(t)
	var foot := Vector2(region.position.x + region.size.x * .5, region.end.y)
	assemble(ids, region.size, foot, kind_name, sign, column, moving)


func assemble(
	ids: PackedInt32Array,
	span: Vector2i,
	foot: Vector2,
	kind_name: String,
	sign := -1,
	column := 1,
	moving := false,
	grove := -1
):
	var key := "%s/%d/%d/%d/%d/" % [kind_name, sign, column, span.x, grove] + str(ids)
	if not surfaces.has(key):
		var size := span * UNIT
		var pad := 4 if grove >= 0 else (3 if sign >= 0 else 0)
		size.y += pad
		var stamp := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		var parts := []
		var split := 2 if kind_name == "palace" else 0
		for plane in 2 if split else 1:
			var art := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
			for j in span.y:
				if split and (j < split) != (plane == 1):
					continue
				for i in span.x:
					var t := ids[j * span.x + i]
					if t < 0:
						continue
					var source := Rect2i(pos(t), Vector2i(16, 16))
					var dest := Vector2i(i * 16, j * 16 + pad)
					if grove >= 0 and span.x > 1:
						# 稳定的整像素错位，树冠保留透明余量，不随帧变化，不缩放原图。
						dest.y += int(hash(Vector2i(grove, i)) % 3) - 1
					art.blit_rect(atlas, source, dest)
					# 大地图城楼左侧和关墙右侧的草地散点留在地面，不随立面抬高。
					if kind == 0 and t in [0x10, 0x18, 0x37]:
						for y in UNIT:
							for x in UNIT:
								var point := dest + Vector2i(x, y)
								if art.get_pixelv(point).to_rgba32() == 0x69974cff:
									art.set_pixelv(point, Color.TRANSPARENT)
			# 2B 的右下六行中，翘角属于下层，镜头移动时仍要接住 33 号瓦。
			if kind_name == "palace":
				var eave := Rect2i(3, 10, 5, 6)
				var target := Vector2i(83, 26)
				if plane == 0:
					art.blit_rect(atlas, Rect2i(pos(0x2b) + eave.position, eave.size), target)
				else:
					art.fill_rect(Rect2i(target, eave.size), Color.TRANSPARENT)
			if kind_name == "counter":
				# 去除脚间的烘焙阴影。11 左脚比 18 右移一个像素，1A 的脚靠右侧。
				var leg := 2 if ids[0] == 0x11 else 1
				art.fill_rect(Rect2i(0, 12, leg, 4), Color.TRANSPARENT)
				art.fill_rect(Rect2i(leg + 3, 12, size.x - leg - 8, 4), Color.TRANSPARENT)
				art.fill_rect(Rect2i(size.x - 2, 12, 2, 4), Color.TRANSPARENT)
			if kind_name == "throne":
				# 靠背金边外与地毯同色的原始底色。镂空后保留两边细黑轮廓和扶手。
				for x in [0, 15]:
					art.fill_rect(Rect2i(0 if x == 0 else 14, 0, 2, 1), Color.TRANSPARENT)
					art.set_pixel(x, 5, Color.TRANSPARENT)
					art.fill_rect(Rect2i(x, 10, 1, 4), Color.TRANSPARENT)
			stamp.blend_rect(art, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
			var goods := kind_name == "counter" and (ids.has(0x10) or ids.has(0x12) or ids.has(0x13))
			var material := counter_layer(ids, art) if goods else image_layer(art, plane * 1.45)
			if moving:
				# 洞窟火盆只取发生换色的原像素坐标，和地面共用调色表。
				var points: Array[Vector4i] = []
				for idx in ids.size():
					if not animated.has(ids[idx]):
						continue
					var origin := pos(ids[idx])
					var dest := Vector2i(idx % span.x, idx / span.x) * 16 + Vector2i(0, pad)
					for y in UNIT:
						for x in UNIT:
							var p := origin + Vector2i(x, y)
							if anim.get_pixelv(p).a8 != 255:
								points.append(Vector4i(p.x, p.y, dest.x + x, dest.y + y))
				material.motion = points
				material.phase = -1
			parts.append(material)
		if sign >= 0:
			var glyph := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
			var source := Rect2i(sign * 16, 0, 16, 16)
			glyph.blit_rect(board, source, Vector2i(column * 16, 0))
			stamp.blend_rect(glyph, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
			parts.append(image_layer(glyph, .28, true))
		surfaces[key] = {
			"layers": parts,
			"size": Vector2(size) / UNIT,
			"stamp": stamp,
			"art_rows": stamp.get_used_rect().end.y
		}
		if kind_name == "fence":
			surfaces[key].post = Fences.post(bank, ids[1])
		if bank == 15 and ids.has(0xb5):
			surfaces[key].foundation = footprints.foundation(stamp)
		if grove >= 0:
			surfaces[key].foundation = footprints.foundation(stamp, true)
		if kind_name in ["house", "palace"] and not streamed:
			var reflected := stamp.duplicate() as Image
			reflected.flip_y()
			surfaces[key]["reflected"] = reflected
	place(foot, key, kind_name)


# 把原图留白换算成一次性的地面距离。烘焙和画立面使用同一世界落点，变焦时也不分离。
static func shadow_inset(pad: int) -> int:
	return roundi(pad / .66)


func place(at: Vector2, key: String, type: String):
	var sprite: Dictionary = surfaces[key]
	# 椅脚与同格武将的地面落脚线一致。座椅和地毯上的接触阴影一起移位。
	if type == "throne" and court:
		at.y -= .375
	# 原图允许屏风的一翼压在隔墙正面格上。立体墙脚比墙顶靠前一行，
	# 将整个屏风安在墙脚前，原来同一格里的投影、遮挡和折页一起移动。
	if type == "screen" and not court and wall_plan != null:
		var left := int(at.x - sprite.size.x * .5)
		var row := int(at.y) - 2
		for x in range(left, left + int(sprite.size.x)):
			if row >= 0 and wall_plan.get_pixel(x, row).r8 != 0:
				at.y += float(Footprints.SCREEN_CLEARANCE) / UNIT
				break
	var pad := 0
	if (
		not streamed
		and sprite.art_rows > 0
		and type in ["prop", "column", "tree", "statue", "lamp", "house", "palace"]
	):
		pad = sprite.stamp.get_height() - sprite.art_rows
	pieces.append(
		{
			"art_rows": sprite.art_rows,
			"pad": pad,
			"at": at,
			"size": sprite.size,
			"layers": sprite.layers,
			"kind": type
		}
	)
	# 屏风靠墙摆放，阴影并入原有帷幕底部的接触阴影。
	if (type == "screen" and court) or type == "stair":
		return
	if type in ["lamp", "censer", "brazier"]:
		lamps.append(at - Vector2(0, .88 if type == "brazier" else 0.))
	if streamed:
		return
	var img: Image = sprite.stamp
	var w := img.get_width()
	var h := img.get_height()
	var anchor := Vector2i((at * MASK).round())
	var rear := type in ["house", "palace"]
	if rear and not indoor:
		mirror.blit_rect_mask(
			sprite.reflected, sprite.reflected, Rect2i(0, 0, w, h), anchor - Vector2i(w / 2, 0)
		)
	if rear or type == "tent" or sprite.has("foundation"):
		if not sprite.has("foundation"):
			sprite.foundation = footprints.foundation(img)
		pieces.back()["foundation"] = sprite.foundation
		return
	var direction := 1
	if type == "fence":
		pieces.back().post = sprite.post
	if not sprite.has(direction):
		sprite[direction] = (
			Fences.shadow(img, sprite.post, bank) if type == "fence" else project_shadow(img, type, direction)
		)
	var stamp: PackedInt32Array = sprite[direction]
	var stride := shade_map.get_width()
	for i in range(0, stamp.size(), 3):
		var x := anchor.x + stamp[i]
		var y := anchor.y + stamp[i + 1]
		if x < 0 or y < 0 or x >= stride or y >= shade_map.get_height():
			continue
		var at_byte := (x + y * stride) * 3
		var value := stamp[i + 2]
		if value < 0:
			shade_bytes[at_byte] = maxi(shade_bytes[at_byte], -value)
		else:
			shade_bytes[at_byte + 1] = maxi(shade_bytes[at_byte + 1], value & 255)
			shade_bytes[at_byte + 2] = maxi(shade_bytes[at_byte + 2], value >> 8)


var shade_bytes: PackedByteArray


func project_shadow(img: Image, type: String, direction: int) -> PackedInt32Array:
	if (
		type
		in ["jar", "stool", "table", "desk", "tray", "screen", "chair", "counter", "cabinet", "draped", "bed"]
	):
		return Footprints.make(img, type, bank, direction, indoor)
	var stamp := PackedInt32Array()
	var w := img.get_width()
	var h := img.get_height()
	var lit := type in ["lamp", "censer"]
	var visible := img.get_used_rect()
	if not visible.has_area():
		return stamp
	var pad := h - visible.end.y
	var anchor := shadow_inset(pad)
	var lateral := .36 if not indoor else (.105 if type == "throne" else .31 * direction)
	var forward := .173 if not indoor else (.135 if type == "throne" else .195)
	if indoor:
		lateral = .47 if type == "throne" else .64
		forward = .32 if type == "throne" else .42
	var shift := anchor + 2
	var spots := {}
	for j in h:
		var height := h - pad - j
		var dx := roundi(lateral * height) - w / 2
		var dy := roundi(forward * height) - shift
		for i in w:
			if img.get_pixel(i, j).a > .48:
				spots[Vector2i(i + dx, dy)] = true
	for q: Vector2i in spots:
		stamp.append(q.x)
		stamp.append(q.y)
		stamp.append(-255)
	# 门架的两个柱脚分别落地，中间保持通透。横梁只投射上面的轮廓影。
	var posts := bank == 15 and w == 64 and h == 48 and type == "prop"
	var radius := visible.size.x * .36
	var middle := visible.get_center().x - w / 2
	var rx := 2 * MASK if lit else int(radius + 7.)
	var ry := 2 * MASK if lit else 10
	for y in range(-ry - anchor, ry + 1):
		for x in range(-rx, rx + 1):
			var dx := maxf(0., absf(x - middle) - radius * .81)
			if posts:
				dx = maxf(0., absf(absf(x + .5) - 24.) - 3.5)
			var d := roundi(255. * exp(-dx * dx / 18. - pow(y + anchor + 1., 2.) / 14.))
			var glow := roundi(255. * exp(-float(x * x + y * y) / 344.)) if lit else 0
			if d + glow == 0:
				continue
			stamp.append(x)
			stamp.append(y)
			stamp.append(d + (glow << 8))
	return stamp


# 南墙脚 A0–A5 是带旧影的黄土。只取原图干净底纹，不延伸旧影、墙身或城门。
static func city_backdrop(raw: Image, atlas_bank: int) -> int:
	if atlas_bank == 1:
		var south := raw.get_height() - 1
		for x in raw.get_width():
			var id := raw.get_pixel(x, south).r8
			if id >= 0xa0 and id <= 0xa5:
				return 0x26
	return 0x2f


func floor_at(x: int, y: int) -> int:
	if not indoor:
		return exterior_floor
	if bank == 3 and court:
		var dx := absf(x + .5 - center)
		if dx < 2.5:
			return 0x48 if dx == 2. and y < 28 else 0x31
		return 0x34
	# 后墙外沿不铺地毯。房间内的墙后取相邻房间实际材质。
	for d: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		var q := Vector2i(x, y) + d
		if not inside(q):
			continue
		var t := grid.get_pixelv(q)
		if t.g8 > 7 or t.r8 == 8:
			continue
		var under := layers.get_pixelv(pos(t.r8) + Vector2i(8, 8)).g8
		return under if under else t.r8
	if bank == 3:
		return 0x31
	if bank == 14:
		return 0x78
	if bank == 10 and wall_ground == 0x3a:
		return 9
	return 0x11 if bank == 10 else 9


# 林缘原图的草色与叶片共用色号。按 FC 外轮廓逐行剔除叶簇外的草点与旧暗边。
# 数值是原 16 像素行的透明宽度。中间的 02/03、04/05 全部保留。0E/0F 只去掉顶端三行叶缘外的暗边。
const LEAF_TOP := {
	0x06: [3, 2, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1, 2, 2, 4, 6],
	0x07: [6, 4, 2, 2, 3, 4, 2, 1, 1, 0, 0, 0, 1, 1, 3, 3],
	0x12: [9, 7, 5, 3, 2, 1, 1, 0, 0, 0, 0, 1, 2, 3, 5, 6],
	0x13: [7, 5, 4, 3, 2, 2, 0, 0, 1, 0, 0, 0, 1, 1, 3, 3],
	0x14: [3, 2, 1, 1, 1, 0, 0, 0, 0, 1, 1, 1, 2, 4, 7, 8],
	0x15: [6, 4, 2, 2, 3, 4, 2, 1, 2, 2, 4, 4, 6, 7, 8, 9],
}
const LEAF_LEFT := {
	0x0a: [2, 2, 1, 0, 0, 0, 1, 1, 0, 0, 1, 2, 1, 1, 0, 0],
	0x0b: [2, 1, 1, 0, 0, 0, 0, 1, 2, 1, 0, 0, 0, 0, 0, 1],
	0x18: [2, 2, 1, 0, 0, 0, 1, 1, 1, 0, 0, 1, 1, 2, 3, 3],
	0x0e: [4, 3, 3],
	0x19: [2, 1, 1, 0, 0, 0, 0, 1, 0, 1, 2, 2, 2, 2, 3, 4],
}
const LEAF_RIGHT := {
	0x10: [1, 2, 1, 0, 1, 0, 2, 1, 1, 2, 1, 1, 0, 0, 0, 1],
	0x11: [2, 1, 1, 0, 1, 2, 3, 1, 1, 0, 1, 0, 1, 0, 2, 2],
	0x1a: [1, 2, 1, 0, 1, 0, 2, 1, 1, 1, 0, 1, 1, 2, 3, 4],
	0x0f: [4, 3, 3],
	0x1b: [2, 1, 1, 0, 1, 2, 3, 1, 1, 0, 0, 1, 1, 2, 3, 3],
}


# 只改本次载入的图层。前景高度、地面替换、投影和人物遮挡共用一次裁切。
static func trim_canopy(mask: Image):
	var grass := Color8(0, 0x20, 0)
	for t: int in LEAF_TOP:
		var span: Array = LEAF_TOP[t]
		for x in span.size():
			if span[x] > 0:
				mask.fill_rect(Rect2i(pos(t) + Vector2i(x, 0), Vector2i(1, span[x])), grass)
	# 12–15 的下半边与侧边相同，26/27 的右侧沿用 10/11。连接两侧的内部格不裁。
	const SIDE := {0x12: 0x0a, 0x13: 0x0b, 0x14: 0x10, 0x15: 0x11, 0x26: 0x10, 0x27: 0x11}
	for t: int in LEAF_LEFT.keys() + LEAF_RIGHT.keys() + SIDE.keys():
		var edge: int = SIDE.get(t, t)
		var left := LEAF_LEFT.has(edge)
		var span: Array = LEAF_LEFT[edge] if left else LEAF_RIGHT[edge]
		for y in span.size():
			var width: int = span[y]
			if width == 0:
				continue
			var start := pos(t) + Vector2i(0 if left else UNIT - width, y)
			mask.fill_rect(Rect2i(start, Vector2i(width, 1)), grass)


# 从 FC 图集取叶簇明暗，避免重上色影响光照。整片拼好后再缩小生成模糊层。
func prepare_canopy(original: Image):
	const GREEN := [0, 24, 74, 82, 84, 114, 140, 180, 226, 227, 248]
	const PATCH := 4
	var leaves := Image.create_empty(256, 256, false, Image.FORMAT_RGBA8)
	for t in range(2, 0x52):
		if rows[t] != 8:
			continue
		var base := pos(t)
		var root := t in [0x0c, 0x0d, 0x0e, 0x0f, 0x50, 0x51]
		for y in UNIT:
			var foot := smoothstep(.25, .66, (y + .5) / UNIT) if root else 0.
			for x in UNIT:
				var at := base + Vector2i(x, y)
				if layers.get_pixelv(at).r8 != 8:
					continue
				# R 为叶片，G 为原图绿色亮度，B 是接近地面的根须，A 为整体覆盖。
				leaves.set_pixelv(
					at, Color(0. if root else 1., GREEN[original.get_pixelv(at).r8 >> 2] / 255., foot, 1.)
				)
	leaves.shrink_x2()
	leaves.shrink_x2()
	var size := floor_grid.get_size() * PATCH
	shade_map = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	for y in floor_grid.get_height():
		for x in floor_grid.get_width():
			var t := floor_grid.get_pixel(x, y).r8
			if rows[t] != 8 or t >= 0x59:
				continue
			var src := Rect2i(pos(t) * PATCH / UNIT, Vector2i.ONE * PATCH)
			shade_map.blit_rect(leaves, src, Vector2i(x, y) * PATCH)
	shade_map.generate_mipmaps()


# 景帝陵的 8D..8E 前沿、8C/8F 侧阶和 84..87 后墙围成四级石台。
# 以原图右下角反查范围，二层西边界只保留右半幅，不能在地图外补出左阶。
func collect_tomb_steps():
	var cells := grid.get_data()
	var w := grid.get_width()
	for i in w * grid.get_height():
		if cells[i * 3] != 0x8e:
			continue
		var x := i % w
		var y := i / w
		var left := x
		while left > 0 and cells[(y * w + left - 1) * 3] == 0x86:
			left -= 1
		if left > 0:
			if cells[(y * w + left - 1) * 3] != 0x8d:
				continue
			left -= 1
		var back := y - 1
		while back >= 0 and cells[(back * w + x) * 3] == 0x8f:
			back -= 1
		if back < 0 or cells[(back * w + x) * 3] != 0x87:
			continue
		tomb_steps.append(Vector4(left, back + .5, x + 1, y + 1))


# 与着色器中的踏面共用四像素一阶的进深。后墙最下八行是石台面。
func tomb_depth(at: Vector2) -> float:
	for box in tomb_steps:
		if at.y < box.y or at.y >= box.w or at.x < box.x or at.x >= box.z:
			continue
		var d := minf(box.z - at.x, box.w - at.y)
		return minf(d, at.x - box.x) if box.x > 0. else d
	return -1.


func prepare_slopes(key: String, images: Images):
	var file := key + ".slope"
	if not FileAccess.file_exists(Images.DATA + file):
		return
	var format := Image.FORMAT_RGB8 if cave else Image.FORMAT_RG8
	slopes = images.terrain(file, grid.get_size() * SLOPE_SCALE, format)
	if slopes == null:
		return
	platforms = cave
	if not platforms:
		return
	for y in grid.get_height():
		for x in grid.get_width():
			var id := slopes.get_pixelv(Vector2i(x, y) * SLOPE_SCALE + Vector2i.ONE * (SLOPE_SCALE / 2)).g8
			if id != 0 and id not in [0x6c, 0x6d, 0xa3, 0xa4]:
				floor_grid.set_pixel(x, y, Color8(0x78, 2, 0))


# 与 GPU 的线性采样都落在像素中心，行走时不按整格跳高。
func slope_sample(at: Vector2) -> Color:
	var last := slopes.get_size() - Vector2i.ONE
	var uv := (at * SLOPE_SCALE - Vector2(.5, .5)).clamp(Vector2.ZERO, Vector2(last))
	var q := Vector2i(uv)
	var other := (q + Vector2i.ONE).min(last)
	var f := uv - Vector2(q)
	var a := slopes.get_pixelv(q).lerp(slopes.get_pixel(other.x, q.y), f.x)
	var b := slopes.get_pixel(q.x, other.y).lerp(slopes.get_pixelv(other), f.x)
	return a.lerp(b, f.y)


# R 是上层坡度，B 是从中层向下的沟深，分别为 1.5 格和 0.54 格。
const TRENCH_RATIO := .54 / 1.5


func platform_level(at: Vector2) -> float:
	if not inside(Vector2i(at.floor())):
		return 0.
	var profile := slope_sample(at)
	return profile.r - profile.b * TRENCH_RATIO


# 关外的草地与山寨土路共用崖壁投影。岩层、拐角和两排崖面都在原地形内，
# 不参与物件切片。原有的黑绿阴影格还原成草地，再让崖脚和城墙投影。
const PASS_CLIFF_TILES := [0xd4, 0xd5, 0xd6, 0xd7, 0xdb, 0xdc, 0xdd, 0xde, 0xdf, 0xf0, 0xf1]


func prepare_cliffs():
	if bank not in [6, 7, 11]:
		return
	var pass_bank := bank == 11
	var rocks := (
		PASS_CLIFF_TILES
		if pass_bank
		else [2, 3, 4, 5, 6, 9, 10, 11, 12, 13, 14, 15, 17, 18, 19, 20, 21, 22, 23, 0xd6, 0xd7]
	)
	var bounds := Rect2i(Vector2i.ZERO, shade_map.get_size())
	for y in grid.get_height():
		for x in grid.get_width():
			var id := grid.get_pixel(x, y).r8
			if pass_bank and id in [0xe5, 0xe6, 0xe7, 0xed, 0xee, 0xef, 0xf3]:
				floor_grid.set_pixel(x, y, Color8(0xf2 if id == 0xf3 else 0xc8, 0, 0))
			if id not in rocks:
				continue
			if wall_plan != null and wall_plan.get_pixel(x, y).b8 != 0:
				continue
			cliffs = true
			rows[id] = 0
			var foot := Rect2i(Vector2i(x, y) * MASK + Vector2i(8, 6), Vector2i(MASK, MASK)).intersection(
				bounds
			)
			if foot.has_area():
				shade_map.fill_rect(foot, Color8(184, 0, 0))


# 12/52 的右下角已是侧墙，FC 中和青瓦暗面共用棕色。按原图每行
# 最后一粒瓦沿分界，取 1D/5A 同一面墙的木色与墨色，不改透明度。
const GABLE_LEFT := {
	1: [11, 10, 10, 10, 9, 9, 9, 8, 8, 7, 7],
	7: [16, 16, 16, 10, 9, 9, 8, 8, 8, 7, 7],
	8: [16, 16, 16, 9, 9, 8, 8, 8, 7, 7, 7],
}


static func fix_house_colors(paint: Image, source_bank: int):
	# 城镇双窗 95 的左右半幅与 6F 右八列逐像素相同。共用既有木纹、窗格和高光，
	# 仅修真彩，俯视动画与倾斜视图共用此入口。新野施工库的编号单独保留。
	if source_bank == 1:
		var window := Rect2i(pos(0x6f) + Vector2i(8, 0), Vector2i(8, 16))
		for dx in [0, 8]:
			paint.blit_rect(paint, window, pos(0x95) + Vector2i(dx, 0))
	if not GABLE_LEFT.has(source_bank):
		return
	var edge: Array = GABLE_LEFT[source_bank]
	var tile := pos(0x12 if source_bank == 1 else 0x52)
	var origin := tile
	var wall := pos(0x1d if source_bank == 1 else 0x5a)
	var wood := paint.get_pixelv(wall + Vector2i(8, 0))
	var ink := paint.get_pixelv(wall + Vector2i(10, 0))
	for y in range(5, 16):
		for x in range(edge[y - 5], mini(14, y + 7)):
			var dest := origin + Vector2i(x, y)
			var c := paint.get_pixelv(dest)
			if c.a8 == 0 or c.b8 <= c.r8 or c.b8 > 112:
				continue
			# 保留这粒像素相对青瓦底色（暗线 0x31、瓦阴 0x5D）的烘焙明暗。
			var dark := c.b8 < 64
			var shade := (ink if dark else wood) * (c.b8 / (49. if dark else 93.))
			shade.a = c.a
			paint.set_pixelv(dest, shade)


# 黄瓦民宅 98/9E、9A 的 3..7 列是通高的木柱。墙灰的蓝绿横线不能穿过柱子。
# 用同一柱身下半段的木色，保留原始明暗、轮廓和位置。
func fix_pass_posts():
	for t in [0x98, 0x9e, 0x9a]:
		var offset := pos(t)
		var top := 1 if t == 0x9a else 2
		for y in range(top, 8):
			var source := 15 if y == top else y + 6
			for x in range(3, 8):
				var dest := offset + Vector2i(x, y)
				var color := atlas.get_pixelv(dest)
				if color.b > color.r and color.g > color.r:
					atlas.set_pixelv(dest, atlas.get_pixel(offset.x + x, offset.y + source))


# 与 wall_trace 的半格检测一致。单独起头的纵墙仍然保留全部顶面。
func shallow_cap(x: int, y: int) -> bool:
	if y > 0 and wall_plan.get_pixel(x, y - 1).r8 == 6:
		return false
	if wall_plan.get_pixel(x, y).r8 != 6:
		return true
	if y > 0 and wall_plan.get_pixel(x, y - 1).r8 != 0:
		return false
	for col in [x - 1, x + 1]:
		if col >= 0 and col < wall_plan.get_width() and wall_plan.get_pixel(col, y).r8 not in [0, 6]:
			return true
	return false


# 民居的两格木梯和竖板共同确定二层范围，先于墙脚、投影和家具计算。
func collect_loft():
	for y in grid.get_height() - 1:
		for x in grid.get_width():
			var tile := grid.get_pixel(x, y)
			if tile.r8 == 0x32 and grid.get_pixel(x, y + 1).r8 == 0x32:
				var left := x
				var right := x + 1
				while left > 0 and grid.get_pixel(left - 1, y).r8 in [0x33, 0x35]:
					left -= 1
				while right < grid.get_width() and grid.get_pixel(right, y).r8 in [0x33, 0x34]:
					right += 1
				loft = Vector4(left, right, x, y)
				return


func prepare_walls():
	wall_plan = Walls.wall_plan(grid, bank)
	if wall_plan == null:
		return
	if bank == 10:
		collect_loft()
		if loft != Vector4.ZERO:
			Walls.prepare_loft(wall_plan, grid)
	wall_ground = wall_plan.get_pixel(0, 0).a8
	for y in grid.get_height():
		for x in grid.get_width():
			var plan := wall_plan.get_pixel(x, y)
			if not plan.b8:
				continue
			var tile := (
				0xc8
				if bank == 11 and plan.b8 in [0xe0, 0xe1, 0x46, 0xe8, 0xe9, 0xe4, 0xec]
				else floor_at(x, y)
			)
			# 靠外墙处将足迹以内补平，外侧只保留纯黑。
			if (
				indoor
				and (
					y == 0
					or (
						(x == 0 or grid.get_pixel(x - 1, y).r8 == 8)
						or (x == grid.get_width() - 1 or grid.get_pixel(x + 1, y).r8 == 8)
					)
					or (y > 0 and grid.get_pixel(x, y - 1).r8 == 8)
				)
			):
				tile = 8
			floor_grid.set_pixel(x, y, Color8(tile, 0, 0))
			if plan.r8 and not streamed:
				# 每个墙顶对应下一行的墙脚。向右下投影，与立面的高度共用一个基准。
				var base := Vector2i(x, y + 1) * UNIT
				var offset := Vector2i(0, 9) if indoor else Vector2i(9, 5)
				if indoor:
					offset = Vector2i(6, 11)
				var footprint := Vector2i(16, 16)
				if bank in [1, 13] and shallow_cap(x, y):
					base.y += 8
					footprint.y = 8
				var rect := Rect2i(base + offset, footprint).intersection(
					Rect2i(Vector2i.ZERO, shade_map.get_size())
				)
				if rect.has_area():
					shade_map.fill_rect(rect, Color.RED)
				if kind == 1:
					# 日光把长影移向右下。紧贴墙脚的短影仍从基座起算，墙段的左端和门洞不能漏光。
					var toe := Rect2i(base + Vector2i(0, footprint.y), Vector2i(footprint.x, 3))
					toe = toe.intersection(Rect2i(Vector2i.ZERO, shade_map.get_size()))
					if toe.has_area():
						shade_map.fill_rect(toe, Color.RED)


# 民居、仓库共用的横轴跨过墙口。只认整组图块，避免误拆其它图集中的同号地板。
func prepare_winch(origin: Vector2i):
	if bank != 10:
		return
	for y in range(1, grid.get_height() - 1):
		for x in range(grid.get_width() - 3):
			if grid.get_pixel(x, y).r8 != 0x40:
				continue
			var ids := [
				grid.get_pixel(x, y - 1).r8,
				grid.get_pixel(x, y + 1).r8,
				grid.get_pixel(x + 1, y).r8,
				grid.get_pixel(x + 2, y).r8,
				grid.get_pixel(x + 3, y - 1).r8,
				grid.get_pixel(x + 3, y).r8,
				grid.get_pixel(x + 3, y + 1).r8
			]
			if ids != [0x38, 0x48, 0x41, 0x41, 0x42, 0x4a, 0x43]:
				continue
			var first := y - 1
			while first > 0 and grid.get_pixel(x + 3, first - 1).r8 == 0x49:
				first -= 1
			# 原图 (30,44) 分屏 $1865 的末列第 8..14 行全是 49，接下屏的同一根杆。
			# 邻屏只参与绘制，不扩充可走范围。
			var extra := 7 if first == 0 and origin == Vector2i(480, 675) else 0
			var rows_high := y + 2 - first + extra
			var size := Vector2i(4, rows_high) * UNIT
			var art := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
			for row in range(first - extra, y + 2):
				for col in 4:
					if col != 3 and row != y and not (col == 0 and row >= y - 1):
						continue
					var id := grid.get_pixel(x + col, row).r8 if row >= 0 else 0x49
					var src := Rect2i(pos(id), Vector2i(UNIT, UNIT))
					var dest := Vector2i(col, row - first + extra) * UNIT
					art.blit_rect(atlas, src, dest)
					if row >= 0:
						floor_grid.set_pixel(x + col, row, Color8(0x11 if col == 0 else 8, 0, 0))
			# 轮缘外的花地毯和黑底均留在地面层。范围取自 38、40、48 的原像素。
			var middle := size.y - 24
			for j in size.y:
				var dy := j - middle
				for i in size.x:
					var keep: bool
					if i < 4 or (i >= 10 and i < 13):
						keep = dy >= -2 and dy < 2
					elif i < 6:
						keep = dy >= -11 and dy < 10
					elif i < 10:
						keep = dy >= -16 and dy < 15
					elif i < 48:
						keep = dy >= -3 and dy < 4
					else:
						keep = (i < 56 and dy >= -13 and dy < 13) or (i >= 51 and i < 54 and dy < 0)
					if not keep:
						art.set_pixel(i, j, Color.TRANSPARENT)
					else:
						# 原调色板用同一绿色表示地毯和金属暗部，只给抠出的金属换色。
						var tint := art.get_pixel(i, j)
						if tint.g > tint.r * 1.25:
							art.set_pixel(i, j, Color(tint.g * .72, tint.g * .91, tint.g * 1.07))
			var foot := Vector2(x + 2., y + 1.5)
			pieces.append(
				{
					"art_rows": size.y,
					"pad": 0,
					"at": foot,
					"size": Vector2(4, rows_high),
					"layers": [image_layer(art, 0.)],
					"kind": "winch"
				}
			)
			# 轮下的接触影与杆的侧投影共用室内阴影贴图，墙外仍是黑色。
			for v in range(-15, 20):
				for u in range(-10, 17):
					var point := Vector2i(x * UNIT + 7 + u, y * UNIT + 8 + v)
					if point.x < 0 or point.x >= (x + 1) * UNIT:
						continue
					var contact := exp(-.10 * u * u - .026 * v * v)
					var cast := exp(-.027 * (u + 4) * (u + 4) - .008 * (v - 2) * (v - 2))
					var old := shade_map.get_pixelv(point)
					old.r = maxf(old.r, cast)
					old.g = maxf(old.g, contact)
					shade_map.set_pixelv(point, old)


# 原图门架的下沿和右边画着一像素的外投影。保留梁柱自身的深色接缝，
# 把柱外和两柱之间的阴影留给场景投射。地面 17/1A 换回同组未压暗的路面。
func clean_torii():
	for t: int in [0x14, 0x15, 0x11]:
		var y := 10 if t == 0x11 else 0
		atlas.fill_rect(Rect2i(pos(t) + Vector2i(12, y), Vector2i(1, 16 - y)), Color.TRANSPARENT)
	atlas.fill_rect(Rect2i(pos(0x09) + Vector2i(0, 15), Vector2i(16, 1)), Color.TRANSPARENT)
	atlas.fill_rect(Rect2i(pos(0x10) + Vector2i(12, 15), Vector2i(4, 1)), Color.TRANSPARENT)
	atlas.fill_rect(Rect2i(pos(0x11) + Vector2i(0, 15), Vector2i(3, 1)), Color.TRANSPARENT)
	atlas.fill_rect(Rect2i(pos(0x15) + Vector2i(0, 14), Vector2i(16, 2)), Color.TRANSPARENT)
	for y in grid.get_height():
		for x in grid.get_width():
			var t := grid.get_pixel(x, y).r8
			if t == 0x09 and x > 0:
				# 横梁下方两格也须接回左右路面，不能透出原来的整格泥土。
				var side := 0x72 if grid.get_pixel(x - 1, y).r8 == 0x10 else 0x73
				floor_grid.set_pixel(x, y, Color8(side, 0, 0))
			if t in [0x17, 0x1a]:
				floor_grid.set_pixel(x, y, Color8(0x72 if t == 0x17 else 0x73, 0, 0))


# 赤壁也在店铺库中，依照海面识别，洞窟继续使用自己的光源。
static func is_room(art: Dictionary, raw: Image) -> bool:
	return int(art.kind) in [2, 3] and not (int(art.bank) == 2 and raw.get_pixel(0, 0).r8 == 0xc9)


# 宫殿和庙宇共用图集。两种视角都以原卡 46 号御座图块识别大殿。
static func throne_column(art: Dictionary, raw: Image) -> int:
	if int(art.bank) == 3:
		for y in raw.get_height():
			for x in raw.get_width():
				if raw.get_pixel(x, y).r8 == 0x46:
					return x
	return -1


# 光源以地图格为单位，固定在实际香炉、灯具和御座。零号是房间的漫射主光。
class RoomLights:
	var sources := PackedVector4Array()
	var count := 0

	func collect(raw: Image, tiles: int, hall: bool):
		sources.resize(9)
		count = 1
		var middle := Vector2.ZERO
		var floor_tiles := 0
		for y in raw.get_height():
			for x in raw.get_width():
				var cell := raw.get_pixel(x, y)
				var id := cell.r8
				if id == 8:
					continue
				if hall and id == 0x46:
					middle = Vector2(x + .5, y + 1.5)
				elif not hall and cell.g8 != 9:
					middle += Vector2(x + .5, y + .5)
					floor_tiles += 1
				if (tiles == 3 and id == 0x58) or (tiles == 14 and id in [0xae, 0xaf]):
					if count < sources.size():
						sources[count] = Vector4(x + .5, y + .5, .34, .44)
						count += 1
		if not hall:
			middle = middle / floor_tiles if floor_tiles else Vector2(raw.get_size()) * .5
			middle += Vector2(-1.3, -1.1)
		sources[0] = Vector4(middle.x, middle.y, .041 if hall else .054, .23 if hall else .21)

	func bind(material: ShaderMaterial, active: bool):
		material.set_shader_parameter("room_count", count if active else 0)
		if active:
			material.set_shader_parameter("room_sources", sources)


# 同一建筑可能摆放多次，收集阶段的图章、投影坐标和倒影副本可以一起释放。
# 只合并已定稿的像素，格网、门、宝箱状态和对象位置仍随各自的地图保存。
func _finish_images(images: Images):
	surfaces.clear()
	footprints = null
	atlas = images.share(atlas)
	var seen: Dictionary[Image, Image] = {}
	for piece in pieces:
		for layer in piece.layers:
			if layer.has("motion"):
				continue
			var src: Image = layer.tex
			if seen.has(src):
				layer.tex = seen[src]
				continue
			layer.tex = images.share(src)
			seen[src] = layer.tex
			seen[layer.tex] = layer.tex
		if piece.has("foundation"):
			var shadow: Image = piece.foundation
			if not seen.has(shadow):
				seen[shadow] = images.share(shadow)
			piece.foundation = seen[shadow]


# 立面可以在后台逐像素处理。纹理只在主线程、首次显示该布局时上传。
func upload(textures: Textures = Textures.new()):
	if _uploaded:
		return
	if fire_frames != null:
		fire_frames.upload()
	for piece in pieces:
		for layer in piece.layers:
			if layer.tex is Texture2D:
				continue
			if layer.has("motion"):
				layer.surface = layer.tex
				layer.tex = ImageTexture.create_from_image(layer.surface)
			else:
				layer.tex = textures.detail(layer.tex)
		if piece.has("foundation"):
			piece.foundation = textures.detail(piece.foundation)
	_uploaded = true


# 立面按原图生成缩图，防止半透明边缘在换色时跳动。同类火盆共享一张当前贴图。
func update_motion(layer: Dictionary, phase: int) -> void:
	if layer.phase == phase:
		return
	layer.phase = phase
	var surface: Image = layer.surface
	surface.clear_mipmaps()
	for point: Vector4i in layer.motion:
		var color := Images.sample(anim, Vector2i(point.x, point.y), phase)
		color.a = surface.get_pixel(point.z, point.w).a
		surface.set_pixel(point.z, point.w, color)
	surface.fix_alpha_edges()
	surface.generate_mipmaps()
	layer.tex.update(surface)


func build(
	entry: Dictionary,
	art: Dictionary,
	raw: Image,
	visual: Image,
	mask: Image,
	signs_at: Dictionary,
	images: Images = null,
	animation: Image = null
) -> void:
	var standalone := images == null
	if standalone:
		images = Images.new()
	# 补景的山林、投影和地面共用一份布局，船阵等特殊场景仍从原格提取物件。
	grid = visual if entry.key in ["00", "05"] else raw
	floor_grid = visual.duplicate()
	kind = int(art.kind)
	bank = int(art.bank)
	exterior_floor = city_backdrop(grid, bank) if kind == 1 else 0x18
	signs = signs_at
	_prepare_atlas(entry, art, mask, images, animation)
	_prepare_surfaces(art)
	if rows.is_empty():
		rows = layer_heights(layers)
	_index_animated_tiles()
	MemoryMode.log_memory("layout build pre_floor %s" % entry.key)
	_prepare_floor(art)
	_collect_scenery(entry, art, images)
	_finish_images(images)
	MemoryMode.log_memory("layout build post_scenery %s" % entry.key)
	if standalone:
		upload()


func _prepare_atlas(
	entry: Dictionary, art: Dictionary, mask: Image, images: Images, animation: Image
) -> void:
	var custom := Images.override_path(entry.key)
	var custom_paint := ResourceLoader.exists(Images.ROOT + custom, "Image")
	atlas = images.image(custom if custom_paint else art.tiles)
	# 只有会修透明边、屋顶或柱子的图集需要私有副本。
	if (
		bank in [8, 15]
		or (kind == 1 and not custom_paint)
		or (not custom_paint and bank in GABLE_LEFT)
		or atlas.get_format() != Image.FORMAT_RGBA8
	):
		atlas = atlas.duplicate()
	if atlas.get_format() != Image.FORMAT_RGBA8:
		atlas.convert(Image.FORMAT_RGBA8)
	layers = mask
	if bank == 8:
		Fences.river_alpha(atlas, layers)
	if not signs.is_empty():
		board = preload("res://assets/world/shop.png")
	if not custom_paint:
		fix_house_colors(atlas, bank)
		if bank == 8:
			fix_pass_posts()
	if bank == 15:
		clean_torii()
	if kind == 1 and not custom_paint:
		fix_roofs()
		gold_roof = true
		_copy_gold_roof_alpha()
	if art.has("well_layers"):
		preload("res://game/world/xinye_well.gd").copy_into(atlas, images.image("tiles/0f.png"))
	if art.cycle.size() > 0 and not custom_paint:
		anim_count = int(art.cycle[1])
		anim = animation
		if anim == null:
			anim = images.motion(art)
			fix_house_colors(anim, bank)
	if bank == 11 and anim_count == 7:
		fire_frames = WildfireFrames.new(grid, anim, anim_count)


# 真彩图集的 FE 沿用原版 14 的边沿，只复制透明度。
func _copy_gold_roof_alpha() -> void:
	var source := pos(0x14)
	var target := pos(0xfe)
	for y in UNIT:
		for x in UNIT:
			var offset := Vector2i(x, y)
			var tile_color := atlas.get_pixelv(target + offset)
			tile_color.a = atlas.get_pixelv(source + offset).a
			atlas.set_pixelv(target + offset, tile_color)


func _prepare_surfaces(art: Dictionary) -> void:
	cave = kind in [4, 8]
	indoor = is_room(art, grid)
	streamed = kind in [0, 4, 5, 8, 12]
	terrain_cover = cave or kind in [5, 12]
	center = grid.get_width() * .5
	var size := grid.get_size() * MASK if not streamed else Vector2i(1, 1)
	shade_map = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	mirror = (
		Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		if not indoor and not streamed
		else Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	)


# 每个 16 × 16 图块按行找到第一个非零红通道。相同遮罩只需扫描一次。
static func layer_heights(mask: Image) -> PackedByteArray:
	var pixels := mask.get_data()
	var heights := PackedByteArray()
	heights.resize(256)
	const STRIDE := 3
	var width := mask.get_width()
	for tile in heights.size():
		var offset := pos(tile)
		for row in UNIT:
			var start := (offset.x + (offset.y + row) * width) * STRIDE
			for pixel in range(start, start + UNIT * STRIDE, STRIDE):
				if pixels[pixel] != 0:
					heights[tile] = pixels[pixel]
					break
			if heights[tile] != 0:
				break
	return heights


func _index_animated_tiles() -> void:
	if anim_count <= 1:
		return
	for tile in rows.size():
		if rows[tile] not in [1, 2, 3, 4]:
			continue
		var region := Rect2i(pos(tile), Vector2i(UNIT, UNIT))
		var data := anim.get_region(region).get_data()
		for pos_a in range(3, data.size(), 4):
			if data[pos_a] > 0 and data[pos_a] < 255:
				animated[tile] = true
				break


func _prepare_floor(art: Dictionary) -> void:
	if bank == 3:
		var throne := throne_column(art, grid)
		court = throne >= 0
		if court:
			center = throne + .5
		for y in grid.get_height():
			for x in grid.get_width():
				if grid.get_pixel(x, y).r8 == 0x4e:
					temple = true
	if not indoor or bank not in [2, 10]:
		return
	var openings := [0x44, 0x45, 0x46, 0x4c, 0x4d, 0x4e] if bank == 10 else [0xc5, 0xc6, 0xcc, 0xcd, 0xcf]
	for y in grid.get_height():
		for x in grid.get_width():
			var tile := grid.get_pixel(x, y)
			if tile.g8 == 9 and tile.r8 in openings:
				floor_grid.set_pixel(x, y, Color8(8, 9, 0))


func _collect_scenery(entry: Dictionary, art: Dictionary, images: Images) -> void:
	if bank == 19:
		collect_tomb_steps()
	if kind == 0 or (cave and bank == 16):
		prepare_slopes(entry.get("slope_key", entry.key), images)
	if bank == 2 and indoor:
		shop_art = images.tags(art.key)
	prepare_walls()
	prepare_winch(Vector2i(entry.origin[0], entry.origin[1]))
	prepare_cliffs()
	shade_bytes = shade_map.get_data()
	collect_stairs()
	collect()
	if kind == 5:
		prepare_canopy(images.tags(art.key))
	if not streamed:
		var size := shade_map.get_size()
		shade_map.set_data(size.x, size.y, false, Image.FORMAT_RGB8, shade_bytes)
		shade_bytes = PackedByteArray()
		shade_map.generate_mipmaps()
		if not indoor:
			mirror.fix_alpha_edges()
			mirror.generate_mipmaps()


# 独立山峰的两行瓦片须共用脚点。先确认山脊两端闭合、下行完整，避免拆散相邻山脉与洞口。
func collect_peak(at: Vector2i):
	if at.y + 1 >= grid.get_height():
		return
	var end := at.x + 1
	while end < grid.get_width() and grid.get_pixel(end, at.y).r8 == 0x05:
		end += 1
	if end >= grid.get_width() or grid.get_pixel(end, at.y).r8 != 0x06:
		return
	var members := {}
	for x in range(at.x, end + 1):
		if grid.get_pixel(x, at.y + 1).r8 != grid.get_pixel(x, at.y).r8 + 6:
			return
		members[Vector2i(x, at.y)] = true
		members[Vector2i(x, at.y + 1)] = true
	cut(Rect2i(at, Vector2i(end - at.x + 1, 2)), "prop", members)
	for pos_xy: Vector2i in members:
		floor_grid.set_pixelv(pos_xy, Color8(1, 1, 0))


# 连片树素材四角借用了相邻树冠的一部分。用同一图集同一配色的单株，
# 恢复整格主树与四格交界的半格错行树，避免把截断的 8x8 片段立起。
func crown_source(t: int) -> int:
	if kind == 1:
		if t == 0x5f:
			return t
		return 0x43 if t in [0x43, 0x44, 0x45, 0x47, 0x4b, 0x4c, 0x4d, 0x4e] else -1
	if kind not in [6, 9]:
		return -1
	if bank in [6, 7] and t in [0xab, 0xac, 0xad, 0xae, 0xaf, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xba]:
		return 0xba
	if bank in [8, 11]:
		if t in [0x8e, 0x93, 0x94]:
			return t
		if t in [0x95, 0x96]:
			return 0x8e
	if bank == 15 and t in [0x69, 0x6a]:
		return 7
	return 7 if t in [7, 0x27, 0x34, 0x38, 0x39, 0x3c, 0x3d, 0x40, 0x41, 0x42, 0x4a, 0x4b, 0x4c, 0x4d] else -1


func collect_crowns(crowns: Dictionary[Vector2i,int]):
	# 两个相邻的上半冠下方还要有衔接的叶片，墙边或地图边缘的零片不单独成树。
	var full := Vector2i(2, 0)
	for a in crowns.keys():
		var b: Vector2i = a + full
		if not crowns.has(b):
			continue
		var cell: Vector2i = a / 2
		if cell.y + 1 >= grid.get_height():
			continue
		var left := grid.get_pixelv(cell).r8
		var right := grid.get_pixelv(cell + Vector2i.RIGHT).r8
		if (
			layers.get_pixelv(pos(left) + Vector2i(15, 15)).r8 != 1
			or layers.get_pixelv(pos(right) + Vector2i(0, 15)).r8 != 1
		):
			continue
		var down: Vector2i = a + Vector2i(0, 2)
		var from_left := (
			crowns.has(down)
			and layers.get_pixelv(pos(grid.get_pixelv(cell + Vector2i.DOWN).r8) + Vector2i(15, 0)).r8 == 1
		)
		var from_right := (
			crowns.has(down + full)
			and layers.get_pixelv(pos(grid.get_pixelv(cell + Vector2i.ONE).r8)).r8 == 1
		)
		if from_left or from_right:
			crowns[a + Vector2i.ONE] = crowns[a]
	# 同一深度的整株共用一次绘制，脚线按半格排序，避免超长树篱逐株创建节点。
	for start: Vector2i in crowns:
		if crowns.has(start - full):
			continue
		var ids := PackedInt32Array()
		var at := start
		while crowns.has(at):
			ids.append(crowns[at])
			at += full
		var foot := Vector2(start) * .5 + Vector2(ids.size() * .5, 1.)
		var variant := (hash(start) & 7) if ids.size() > 1 else 0
		assemble(ids, Vector2i(ids.size(), 1), foot, "tree", -1, 1, false, variant)


# 陈列品和台板原本共用一个图块。按未上色图与普通 19 号台板逐行比较，保留轮廓内的所有原像素。
# 贴图上半为台板，下半为物品，合用一次材质绘制，避免书卷折进前沿。
var shop_art: Image


func counter_layer(ids: PackedInt32Array, wood: Image) -> Dictionary:
	var size := wood.get_size()
	var art := Image.create_empty(size.x, 2 * UNIT, false, Image.FORMAT_RGBA8)
	art.blit_rect(wood, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
	var plain := pos(0x19)
	for i in ids.size():
		if ids[i] not in [0x10, 0x12, 0x13]:
			continue
		var src := pos(ids[i])
		var at := Vector2i(i * UNIT, 0)
		art.blit_rect(atlas, Rect2i(plain, Vector2i(16, 12)), at)
		for y in UNIT:
			var lo := UNIT
			var hi := -1
			for x in UNIT:
				var q := Vector2i(x, y)
				if (shop_art.get_pixelv(src + q).r8 & 32) == 0:
					continue
				lo = mini(lo, x)
				hi = x
			if hi < lo:
				continue
			var row := Rect2i(src + Vector2i(lo, y), Vector2i(hi - lo + 1, 1))
			var dest := at + Vector2i(lo, UNIT + y + (4 if ids[i] == 0x10 else 0))
			art.blit_rect(atlas, row, dest)
	return image_layer(art, 0.)


# 店铺的长台以左右端头界定。10、12、13 是带陈列品的台面，要和邻块用同一套投影。
func collect_counters():
	if bank != 2 or not indoor:
		return
	for y in grid.get_height():
		for x in grid.get_width() - 1:
			var left := grid.get_pixel(x, y).r8
			if left not in [0x11, 0x18, 0x27, 0x60]:
				continue
			# 道具店后墙的一排书架本来就在立面上，只分离落地的柜子。
			if wall_plan.get_pixel(x, y).b8 != 0:
				continue
			var style := "cabinet" if left == 0x27 else ("draped" if left == 0x60 else "counter")
			var end := 0x29 if left == 0x27 else (0x61 if left == 0x60 else 0x1a)
			var body := [0x28] if left == 0x27 else ([] if left == 0x60 else [0x10, 0x12, 0x13, 0x19])
			var ids := PackedInt32Array([left])
			for i in range(x + 1, grid.get_width()):
				var tile := grid.get_pixel(i, y).r8
				if wall_plan.get_pixel(i, y).b8 != 0:
					break
				if tile != end and not body.has(tile):
					break
				ids.append(tile)
				if tile == end:
					break
			if ids[-1] != end:
				continue
			for i in ids.size():
				floor_grid.set_pixel(x + i, y, Color8(0x20, 0, 0))
			# 嵌在隔墙之间的柜台略向前出檐，保持柜台前一行可站人。
			var inset := .1875 if y > 0 and grid.get_pixel(x, y - 1).g8 < 8 else 0.
			var at := Vector2(x + ids.size() * .5, y + 1. + inset)
			assemble(ids, Vector2i(ids.size(), 1), at, style)


# 营帐和邪马台的床按上下两块拼，店铺、民居、大殿按左右两块拼。
# 同一行可以摆几张床，必须按完整的床头与床尾配对，不能按道具脚线合并。
var bed_tiles: Dictionary[Vector2i,Rect2] = {}
const BED_HEIGHT := 5.6


func collect_beds():
	if not indoor or bank not in [2, 3, 10, 14]:
		return
	var head := 0xa6 if bank == 14 else (0x70 if bank == 3 else 0x2a)
	var dir := Vector2i.DOWN if bank == 14 else Vector2i.RIGHT
	var span := Vector2i.ONE + dir
	for y in grid.get_height() - dir.y:
		for x in grid.get_width() - dir.x:
			var start := Vector2i(x, y)
			if grid.get_pixelv(start).r8 != head or grid.get_pixelv(start + dir).r8 != head + 1:
				continue
			var bed := Rect2i(start, span)
			cut(bed, "bed", {start: true, start + dir: true})
			for cell in [start, start + dir]:
				bed_tiles[cell] = Rect2(bed)
				# 邪马台用席面而非营帐青毯，取同一片席子相邻的原图块。
				if bank == 14 and wall_ground == 0xba and cell.x > 0:
					var cloth := grid.get_pixel(cell.x - 1, cell.y).r8
					if cloth in [0xb3, 0xb5, 0xb7]:
						floor_grid.set_pixelv(cell, Color8(cloth, 0, 0))


# 原图里纵向床铺允许通行。只调整显示脚点，队员踩上或离开床沿时和脚下的影子一起移动。
func bed_height(at: Vector2) -> float:
	var cell := Vector2i(at.floor())
	if not bed_tiles.has(cell):
		return 0.
	var bed := bed_tiles[cell]
	var side := minf(at.x - bed.position.x, bed.end.x - at.x)
	var end := minf(at.y - bed.position.y, bed.end.y - at.y)
	return BED_HEIGHT * smoothstep(.015, .25, minf(side, end)) / UNIT


func collect():
	collect_counters()
	collect_beds()
	# 只在本次收集内复用分类。同号图块在另一张图或另一套图集里可能含义不同。
	var labels: Dictionary[int, String] = {}
	var groups := {}
	var crowns: Dictionary[Vector2i,int] = {}
	var cells := grid.get_data()
	var width := grid.get_width()
	var has_fences := bank in [6, 7, 8]
	for index in width * grid.get_height():
		var t := cells[index * 3]
		if kind == 0 and t == 0x04:
			collect_peak(Vector2i(index % width, index / width))
			continue
		if has_fences and Fences.post(bank, t) >= 0:
			var cell := Vector2i(index % width, index / width)
			var parts := PackedInt32Array([Fences.front(bank), t])
			var foot := Vector2(cell) + Vector2(.5, 1.)
			assemble(parts, Vector2i(1, 2), foot, "fence")
			# 角桩的正面交给原横排，纵栅补到该格的后侧，不能中途断开。
			if cell.y + 1 < grid.get_height() and Fences.corner(bank, cells[(index + width) * 3]):
				assemble(parts, Vector2i(1, 2), foot + Vector2.DOWN, "fence")
			continue
		var steps := rows[t]
		if steps == 0 or steps > 4 or bridge(t):
			continue
		var at := Vector2i(index % width, index / width)
		if wall_plan != null and wall_plan.get_pixelv(at).b8 != 0:
			continue
		if bed_tiles.has(at):
			continue
		var crown := crown_source(t)
		if crown >= 0 and steps == 1 and rows[crown] == 1:
			crowns[at * 2] = crown
			continue
		if not labels.has(t):
			labels[t] = profile(t)
		var label: String = labels[t]
		# 同行独立的柱、灯、坐具各自遮挡。
		if label in SEPARATE_OBJECTS or t == 0:
			if steps == 1:
				var scope := {at: true}
				if (
					label in ["throne", "column", "brazier"]
					and at.y > 0
					and rows[cells[(index - width) * 3]] == 2
				):
					scope[at + Vector2i.UP] = true
				cut(Rect2i(at + Vector2i.UP * (scope.size() - 1), Vector2i(1, scope.size())), label, scope)
			continue
		var base := at.y + steps
		var key := label + str(base)
		if not groups.has(key):
			groups[key] = {"label": label, "base": base, "columns": {}}
		var columns: Dictionary = groups[key].columns
		if not columns.has(at.x):
			columns[at.x] = []
		columns[at.x].append(at)
	if not crowns.is_empty():
		collect_crowns(crowns)
	for group in groups.values():
		var columns: Dictionary = group.columns
		var keys := columns.keys()
		keys.sort()
		var members := {}
		var top: int = group.base
		var first := 0
		var mark := -1
		var glyph_x := 0
		for x: int in keys:
			if members.is_empty():
				first = x
			for at: Vector2i in columns[x]:
				members[at] = true
				top = mini(top, at.y)
				if signs.has(at):
					mark = signs[at]
					glyph_x = x - first
			if columns.has(x + 1):
				continue
			var rect := Rect2i(first, top, x - first + 1, group.base - top)
			var label: String = group.label
			if (
				label == "house"
				and kind == 1
				and rect.size == Vector2i(6, 4)
				and grid.get_pixelv(rect.position).r8 == 0x20
			):
				label = "palace"
				roof_count += 1
			cut(rect, label, members, mark, glyph_x)
			top = group.base
			mark = -1
			members = {}
