extends Node2D
## 正式地图渲染器。移动、传送、配乐、地图选择仍由 maps.gd 管理。
const HEROES := [
	preload("res://assets/characters/walk/hero1.png"),
	preload("res://assets/characters/walk/hero2.png"),
	preload("res://assets/characters/walk/hero3.png"),
]
const Layout = preload("layout.gd")
const MobileSurface = preload("res://game/rendering/mobile_surface.gd")
const Tomb = preload("res://game/world/tomb.gd")
const Outline = preload("actor_outline.gd")
const March = preload("res://game/world/field_march.gd")
const WallSet = preload("sides.gd")
var wildfire := preload("wildfire.gd").new()
const MATERIALS := {
	"palace": 1,
	"house": 2,
	"tree": 3,
	"lamp": 4,
	"actor": 5,
	"column": 7,
	"throne": 8,
	"screen": 9,
	"censer": 10,
	"chest": 12,
	"brazier": 13,
	"prop": 14,
	"statue": 7,
	"tent": 15,
	"town": 16
}
const SOLIDS := {
	"jar": 1,
	"stool": 2,
	"table": 3,
	"desk": 4,
	"screen": 5,
	"stair": 6,
	"tray": 7,
	"chair": 8,
	"winch": 9,
	"counter": 10,
	"cabinet": 11,
	"draped": 12,
	"bed": 13,
	"fence": 14
}
const WALL_RISE := 1.5
# 大殿在普通墙内还有 0.76 格王座高台。四周墙顶同高，上方给屏风整幅原画留出空间。
const MemoryMode = preload("res://game/state/memory_mode.gd")
const HALL_RISE := 2.04
const DAIS := .76
# 双层民居用两行木梯连通上下层。二层以上保留完整一层的净墙高。
const LOFT_RISE := 1.75
const BANK_HEIGHT := float(Layout.BANK_ROWS) / Layout.UNIT
var city: Layout
var interior_lights: Layout.RoomLights
const CaveLights = preload("res://game/rendering/cave_lights.gd")
var cave_lights: CaveLights
var walls: WallSet
var terrain := SubViewport.new()
var plan := ColorRect.new()
var backdrop := ColorRect.new()
var open_ground: ShaderMaterial
var room_ground: ShaderMaterial
var finish := ColorRect.new()
var elapsed := 0.
const DEFAULT_DISTANCE := 10.15
# 以 1080p 的四倍像素为基准。窗口高度决定倍率，宽度只决定左右能看到多远。
const REFERENCE_HEIGHT := 1080.
const FIELD_PIXEL_SCALE := 4.
var flat_zoom := FIELD_PIXEL_SCALE
const LOW_FALLOFF := .0124
var distance := DEFAULT_DISTANCE
const DEFAULT_PITCH := .66
var pitch := DEFAULT_PITCH
var tilt := 0.
var drop := 0.
var night := false
var evening := 0.
var dof := true
var mobile_view := MobileSurface.enabled()
var light := true
var depth_effects := true
var fly := false
var hdr := true
var key := ""
var phase := 0
var all_items: Array[Dictionary] = []
var lamps := PackedVector2Array()
var buildings := PackedVector4Array()
var actors: Array[Sprite2D] = []
var frames: Array[Dictionary] = []
var outlined := true
var feet: Array[Sprite2D] = []
var spots: Array[Vector2] = []
var goals: Array[Vector2] = []
var facing: Array[Vector2] = []
var gait := 0
var eye := Vector2.ZERO
var pivot := Vector2.ZERO
var zoom := Outline.SIZE * FIELD_PIXEL_SCALE
var angle := 0.
var k: float = 0.
var squash := .66


func _ready():
	terrain.disable_3d = true
	terrain.render_target_update_mode = SubViewport.UPDATE_DISABLED
	plan.material = ShaderMaterial.new()
	terrain.add_child(plan)
	add_child(terrain)
	open_ground = make_material(
		MobileSurface.PLAIN if MobileSurface.enabled() else preload("ground.gdshader")
	)
	room_ground = make_material(preload("room_ground.gdshader"))
	backdrop.material = open_ground
	backdrop.z_index = -3900
	add_child(backdrop)
	setup_party()
	setup_post()


static func field_scale(height: float, base := FIELD_PIXEL_SCALE) -> float:
	return base * height / REFERENCE_HEIGHT


func reset_camera():
	flat_zoom = FIELD_PIXEL_SCALE
	distance = DEFAULT_DISTANCE
	pitch = DEFAULT_PITCH
	tilt = 0.


func move_camera(delta: Vector2):
	tilt = clampf(tilt + delta.x, -.245, .245)
	pitch = clampf(pitch + delta.y, .54, .92)


func order(row: float) -> int:
	# 相对于镜头排序，448×360 的世界南部也不超过 CanvasItem 的排序范围。
	return clampi(roundi((row - eye.y) * 48.), -3000, 3000)


func make_material(shader: Shader, clouds := true) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	if clouds:
		m.set_shader_parameter("cloud_noise", preload("res://game/rendering/cloud_noise.tres"))
	return m


# 单独取大地图第 0 帧的 0x50 水格。RGB 保留原像素，A 存逐像素浪尖亮度，
# 让插值和缩小都在亮度换算之后进行，避免水纹移动时反复跨过亮度阈值。
static func _water_tile(sheet: Image) -> ImageTexture:
	var tile := sheet.get_region(Rect2i(0, 80, 16, 16))
	tile.convert(Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var color := tile.get_pixel(x, y)
			color.a = smoothstep(.38, .75, color.g)
			tile.set_pixel(x, y, color)
	tile.generate_mipmaps()
	return ImageTexture.create_from_image(tile)


func load_area(host: Node2D, entry: Dictionary, art: Dictionary, visual: Image):
	# 切图时中轴回正，保留俯角与距离。同图切换配色不打断手动调整。
	if key != entry.code:
		tilt = 0.
	for item in all_items:
		for node in item.sprites:
			node.free()
		if item.has("base_shadow"):
			item.base_shadow.free()
	if walls:
		for wall in walls.walls:
			wall.free()
	interior_lights = host.interior_lights
	var library = host.map_library
	MemoryMode.log_memory("stage_before_layout %s" % entry.code)
	city = library.layout_for(entry, art, host.grid, visual, host.shop_signs)
	MemoryMode.log_memory("stage_after_layout %s" % entry.code)
	var textures = library.textures
	# 分开编译室内外材质，让室外渲染完全绕过室内灯组与软影取样。
	if host.mobile_world and not city.indoor:
		var shader := MobileSurface.ground_shader(city)
		if open_ground.shader != shader:
			open_ground = make_material(shader)
	backdrop.material = room_ground if city.indoor else open_ground
	walls = WallSet.new()
	walls.build(self, city)
	MemoryMode.log_memory("P:stage after_walls %s" % entry.code)
	var mat: ShaderMaterial = backdrop.material
	if host.mobile_world and not city.indoor:
		var original: Image = library.images.tags(art.key)
		mat.set_shader_parameter("bank_insets", MobileSurface.bank_insets(original, city.kind, city.bank))
	# 地图压成一格一像素的计划图。避免每个水面片元反复解析边界。
	terrain.size = city.grid.get_size() + Vector2i(64, 64)
	plan.size = Vector2(terrain.size)
	# 只有城镇和第 7、8 图块库需要按邻格修正岸角，其余分屏可直接采样原格。
	var simple: bool = host.mobile_world != null and city.kind != 1 and city.bank not in [7, 8]
	plan.material.shader = MobileSurface.SIMPLE_PLAN if simple else preload("terrain_plan.gdshader")
	for id in ["finite_map", "map_rim", "empty_region", "backdrop_tile", "atlas"]:
		plan.material.set_shader_parameter(id, host.mat.get_shader_parameter(id))
	for id in ["layers", "atlas", "shadow_map", "fire_walls", "wall_fire_mask"]:
		mat.set_shader_parameter(id, host.mat.get_shader_parameter(id))
	var display: ImageTexture = textures.texture(city.floor_grid)
	plan.material.set_shader_parameter("grid", display)
	plan.material.set_shader_parameter("show_rim", host.pass_rim)
	var loop_columns: int = host.mat.get_shader_parameter("loop_columns")
	plan.material.set_shader_parameter("loop_columns", loop_columns)
	mat.set_shader_parameter("loop_columns", loop_columns)
	if city.indoor:
		plan.material.set_shader_parameter("backdrop_tile", -1)
	mat.set_shader_parameter("finite_map", host.finite_map)
	plan.material.set_shader_parameter("kind", city.kind)
	plan.material.set_shader_parameter("bank_id", city.bank)
	plan.material.set_shader_parameter("city", city.kind == 1)
	plan.material.set_shader_parameter("terraced", city.platforms)
	terrain.render_target_update_mode = SubViewport.UPDATE_ONCE
	MemoryMode.log_memory("stage_after_plan %s" % entry.code)
	MemoryMode.log_memory("P:stage after_plan_done %s" % entry.code)
	mat.set_shader_parameter("plan_grid", terrain.get_texture())
	mat.set_shader_parameter("slope_map", textures.texture(city.slopes))
	mat.set_shader_parameter("world_slopes", city.kind == 0 and city.slopes != null)
	var sheet := city.anim if city.anim_count else city.atlas
	mat.set_shader_parameter("art", textures.texture(sheet))
	mat.set_shader_parameter("shades", textures.texture(city.shade_map))
	if host.mobile_world and city.kind == 0:
		mat.set_shader_parameter("water_tile", _water_tile(sheet))
	else:
		mat.set_shader_parameter("reflection", textures.texture(city.mirror))
	mat.set_shader_parameter("kind", city.kind)
	mat.set_shader_parameter("bank_id", city.bank)
	mat.set_shader_parameter("tomb_count", city.tomb_steps.size())
	if not city.tomb_steps.is_empty():
		var stairs := city.tomb_steps.duplicate()
		stairs.resize(3)
		mat.set_shader_parameter("tomb_steps", stairs)
	mat.set_shader_parameter("city", city.kind == 1)
	mat.set_shader_parameter("court", city.court)
	mat.set_shader_parameter("temple", city.temple)
	mat.set_shader_parameter("loft", city.loft)
	mat.set_shader_parameter("streamed", city.streamed)
	mat.set_shader_parameter("world_size", Vector2(city.grid.get_size()))
	cave_lights = host.cave_lights
	var fires := cave_lights.centers.duplicate()
	mat.set_shader_parameter("fire_count", mini(fires.size(), 16))
	fires.resize(16)
	mat.set_shader_parameter("fire_centers", fires)
	# 俯视地面和低透视复用同一份投影纹理及遮挡数据。
	for id in [
		"shades",
		"reflection",
		"world_size",
		"slope_map",
		"world_slopes",
		"streamed",
		"fire_centers",
		"fire_count"
	]:
		if host.split_flat and id == "slope_map":
			continue
		var source: String = "slope_map" if host.split_flat and id == "reflection" and city.kind == 0 else id
		host.mat.set_shader_parameter(id, mat.get_shader_parameter(source))
	wildfire.build(self, art)
	finish.material.set_shader_parameter("burning", wildfire.count > 0)
	setup_items(city)
	key = entry.code


func create_piece(tex: Texture2D, type: String) -> Sprite2D:
	var part := Sprite2D.new()
	part.texture = tex
	part.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var program := preload("pieces.gdshader")
	if type == "throne":
		program = preload("throne.gdshader")
	elif SOLIDS.has(type):
		program = (
			MobileSurface.SCREEN
			if type == "screen" and MobileSurface.enabled()
			else preload("solids.gdshader")
		)
	elif type != "actor" and city != null and city.indoor:
		program = preload("room_pieces.gdshader")
	elif type != "actor" and walls.clip_walls and not city.terrain_cover:
		program = MobileSurface.OPEN_PROPS if walls.walls.is_empty() else MobileSurface.TOWN_PROPS
		if type == "tree" and walls.walls.is_empty():
			program = MobileSurface.TREES
	var mat := make_material(program)
	if SOLIDS.has(type):
		if program != MobileSurface.SCREEN:
			mat.set_shader_parameter("shape", SOLIDS[type])
	elif type != "throne":
		mat.set_shader_parameter("kind", MATERIALS[type])
	part.material = mat
	add_child(part)
	return part


func setup_items(area: Layout):
	# 节点随场景销毁，只共享图层与脚点，不把节点引用写回缓存。
	all_items.clear()
	for piece in area.pieces:
		var entry := piece.duplicate()
		all_items.append(entry)
		var sprites := []
		var separate := (
			walls.clip_walls and area.wall_plan != null and not area.terrain_cover and not area.indoor
		)
		if separate and not SOLIDS.has(entry.kind) and entry.kind != "throne" and not wildfire.count:
			entry["covered"] = []
			entry["plain"] = []
		for i in entry.layers.size():
			var data: Dictionary = entry.layers[i]
			var part := create_piece(data.tex, entry.kind)
			if SOLIDS.has(entry.kind):
				part.material.set_shader_parameter("bank", area.bank)
				if entry.kind in ["counter", "cabinet", "draped"]:
					part.material.set_shader_parameter("counter_art", data.tex)
				if entry.kind == "bed":
					part.material.set_shader_parameter("bed_height", Layout.BED_HEIGHT)
				if entry.kind == "fence":
					part.material.set_shader_parameter("post_x", float(entry.post))
				part.material.set_shader_parameter("art_rows", float(entry.art_rows))
				if entry.kind == "stair":
					var code := area.stairs[Vector2i(entry.at) - Vector2i.DOWN]
					var height := Layout.STAIR_UP if absi(code) == 1 else Layout.STAIR_DOWN
					part.material.set_shader_parameter("stair", code)
					part.material.set_shader_parameter("step_height", height)
			elif entry.kind != "throne":
				part.material.set_shader_parameter("board", data.sign)
				part.material.set_shader_parameter("dims", entry.size)
			if area.wall_plan != null and entry.kind != "throne":
				# 一面纵墙可能跨越多行物件。脚线排序只决定绘制顺序，像素遮挡与墙面共用格网。
				walls.bind_plan(part.material)
				part.material.set_shader_parameter("cover_kind", area.kind)
			if area.terrain_cover:
				# 洞窟、林地和山道的物件按地形逐像素遮挡。城墙等独立立面仍由脚线排序。
				part.material.set_shader_parameter("cover_kind", area.kind)
				for id in ["plan_grid", "layers", "slope_map", "world_size"]:
					part.material.set_shader_parameter(id, backdrop.material.get_shader_parameter(id))
			part.material.set_shader_parameter("foot", entry.at)
			if entry.has("plain"):
				var clear := make_material(
					MobileSurface.TREES if entry.kind == "tree" else MobileSurface.OPEN_PROPS
				)
				clear.set_shader_parameter("kind", MATERIALS[entry.kind])
				clear.set_shader_parameter("board", data.sign)
				clear.set_shader_parameter("dims", entry.size)
				entry.covered.append(part.material)
				entry.plain.append(clear)
			part.hide()
			sprites.append(part)
		entry["sprites"] = sprites
		if entry.has("foundation"):
			var shadow := Sprite2D.new()
			shadow.texture = entry.foundation
			shadow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			shadow.centered = false
			shadow.offset = Vector2(-.5 * shadow.texture.get_width(), -Layout.Footprints.BASELINE)
			shadow.z_index = backdrop.z_index + 1
			shadow.hide()
			if walls.clip_walls and entry.kind == "tree":
				# 树根的柔影是地面的一部分。随底图显隐，保持在调色之后、树冠与队伍之前。
				shadow.z_as_relative = false
				shadow.z_index = finish.z_index + 1
				backdrop.add_child(shadow)
			else:
				add_child(shadow)
			entry["base_shadow"] = shadow


func setup_post():
	var phone := MobileSurface.enabled()
	finish.material = make_material(MobileSurface.FINISH if phone else preload("finish.gdshader"), phone)
	finish.name = "景深与微光"
	finish.z_index = 3500
	add_child(finish)


func setup_party():
	var shadow := GradientTexture2D.new()
	shadow.gradient = Gradient.new()
	shadow.gradient.offsets = PackedFloat32Array([0., .42, 1.])
	shadow.gradient.colors = PackedColorArray(
		[Color(.047, .027, .098, .86), Color(.058, .019, .077, .58), Color(.063, .034, .09, 0.)]
	)
	shadow.fill = GradientTexture2D.FILL_RADIAL
	shadow.fill_from = Vector2(.5, .5)
	shadow.fill_to = Vector2(1, .5)
	for i in 3:
		var blob := Sprite2D.new()
		blob.texture = shadow
		blob.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		add_child(blob)
		feet.append(blob)
		var strip: Image = HEROES[i]
		var sheet := Outline.prepare(strip)
		frames.append(sheet)
		var actor := create_piece(sheet.outlined, "actor")
		actor.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		actor.name = ["LiuBei", "GuanYu", "ZhangFei"][i]
		actor.hframes = 6
		actor.material.set_shader_parameter("dims", Vector2(0, 1))
		actors.append(actor)
	spots.resize(3)
	goals.resize(3)
	facing.resize(3)


# 逐行透视，与地面着色器的逆变换严格配对。所有立面保持自身宽高比。
func ratio(at: Vector2) -> float:
	return zoom / maxf(.22, 1. - k * (at.y - eye.y))


func wall_height() -> float:
	if city.loft != Vector4.ZERO:
		return (LOFT_RISE + WALL_RISE) * stair_lift()
	return (HALL_RISE if city.court else WALL_RISE) * stair_lift()


func dais_height() -> float:
	if city.loft != Vector4.ZERO:
		return LOFT_RISE * stair_lift()
	return (DAIS if city.court else (.38 if city.temple else 0.)) * sqrt(maxf(0., 1. - squash * squash))


func elevation(at: Vector2) -> float:
	if city.platforms:
		return wall_height() * city.platform_level(at)
	if not city.tomb_steps.is_empty():
		var depth := city.tomb_depth(at)
		return Tomb.ROCK_RISE * stair_lift() * .25 * clampf(floorf(depth * 4.), 0., 4.)
	var loft := city.loft
	if loft != Vector4.ZERO and at.x >= loft.x and at.x < loft.y and at.y >= 2.:
		if at.y < loft.w:
			return dais_height()
		if at.x >= loft.z and at.x < loft.z + 1. and at.y < loft.w + 2.:
			return dais_height() * (1. - .125 * floorf((at.y - loft.w) * 4.))
		if at.y < loft.w + .25:
			return dais_height()
	if city.temple and at.x >= 5. and at.x < 11. and at.y >= 2. and at.y < 5.:
		return dais_height()
	if not city.court:
		return 0.
	at.x -= city.center - 7.5
	if not city.indoor or at.x < 3. or at.x >= 12. or at.y >= 9. or at.y < 3.:
		return 0.
	if at.x < 4. or at.x >= 11. or at.y < 7.:
		return dais_height()
	# 每半格一级。人物和香炉的脚点与实际踏面同高。
	return dais_height() * (1. - .25 * floorf((at.y - 7.) * 2.))


func throne_vertical() -> float:
	# 低视角为屏风和椅冠保留间距，立面在同一镜头下保持统一的纵向比例。
	return clampf(squash + .14, .68, .80)


func project(at: Vector2, descent := 0.) -> Vector2:
	var rel := at - eye
	return pivot + Vector2(rel.x + angle * rel.y, rel.y * squash + descent - elevation(at)) * ratio(at)


func water_weight(index: int) -> float:
	var dest := goals[index]
	var remain := spots[index].distance_to(dest)
	var wet := city.water(dest)
	if remain < .001:
		return wet
	return lerpf(wet, city.water(dest - facing[index]), remain)


func common(mat: ShaderMaterial):
	mat.set_shader_parameter("center", city.center)
	mat.set_shader_parameter("cave", city.cave)
	mat.set_shader_parameter("explorer", eye)
	mat.set_shader_parameter("indoor", city.indoor)
	mat.set_shader_parameter("time_s", elapsed)
	mat.set_shader_parameter("evening", evening)
	mat.set_shader_parameter("fx", float(light))
	mat.set_shader_parameter("room_shadows", city.indoor and depth_effects)
	interior_lights.bind(mat, city.indoor and depth_effects)


# 沿视线取坡脊的最高遮挡线，斜坡脚不能提前遮住队伍。
func ledge_cover(at: Vector2, foot: Vector2) -> Vector3:
	if not city.platforms:
		return Vector3.ZERO
	var level := city.platform_level(at)
	if level > .01:
		return Vector3.ZERO
	var cover := Vector3.ZERO
	for i in range(1, 33):
		var y := at.y + i * .125
		var dy := y - eye.y
		var s := ratio(Vector2(at.x, y))
		var base := pivot.y + dy * squash * s
		if base - wall_height() * s >= foot.y:
			break
		var x0 := pivot.x + (angle * dy - eye.x) * s
		var x := (foot.x - x0) / s
		var top := base - wall_height() * city.platform_level(Vector2(x, y)) * s
		if top >= foot.y or (cover != Vector3.ZERO and top >= cover.z):
			continue
		var left := x
		var right := x
		for j in 4:
			if city.platform_level(Vector2(left - .125, y)) > level + .1:
				left -= .125
			if city.platform_level(Vector2(right + .125, y)) > level + .1:
				right += .125
		cover = Vector3(x0 + left * s, x0 + right * s, top)
	return cover


# 楼梯仍按原格子进出。级差取自绘制用的同一组参数，队员只在自己踩到踏步时改变高度。
func stair_lift() -> float:
	return sqrt(maxf(0., 1. - squash * squash))


func stair_offset(at: Vector2) -> float:
	var cell := Vector2i(at.floor())
	var code: int = city.stairs.get(cell, 0)
	if code == 0:
		return 0.
	var uv := at - Vector2(cell)
	var u := uv.x if code > 0 else 1. - uv.x
	var step := clampf(floorf(u * 4.), 0., 3.)
	# 级与级间过渡一帧。前后进出也逐渐抬脚。
	if u > 0. and u < 1. and is_equal_approx(u * 4., step):
		step -= .5
	var h: float = Layout.STAIR_UP * (4. - step) if absi(code) == 1 else -Layout.STAIR_DOWN * (step + .5)
	var border := minf(minf(uv.x, 1. - uv.x), minf(uv.y, 1. - uv.y))
	return stair_lift() * h * smoothstep(0., .36, border) / 16.


func draw_party(host):
	for i in 3:
		actors[i].visible = host.party_member_visible(i)
		draw_actor(actors[i], feet[i], spots[i], facing[i], gait, water_weight(i))


# 镜头和人物必须使用同一套脚点修正，台阶、床铺和浅水都不能让领队偏离中心。
const ACTOR_CENTER := .493


func on_court_steps(at: Vector2) -> bool:
	return city.court and absf(at.x - city.center) < 3.5 and at.y >= 7. and at.y <= 9.


func on_loft_steps(at: Vector2) -> bool:
	var loft := city.loft
	return (
		loft != Vector4.ZERO
		and at.x >= loft.z
		and at.x < loft.z + 1.
		and at.y >= loft.w
		and at.y <= loft.w + 2.
	)


func half_step_at(at: Vector2) -> float:
	# 行走每帧前进 1/8 格，恰好跨过竖直阶沿时补一个抬脚中间帧。
	if not city.tomb_steps.is_empty():
		var depth := city.tomb_depth(at)
		if depth > 0. and depth <= 1. and is_equal_approx(depth * 4., roundf(depth * 4.)):
			return -Tomb.ROCK_RISE * stair_lift() * .125
	if on_court_steps(at) and at.y >= 7.5 and is_equal_approx(at.y * 2., roundf(at.y * 2.)):
		return dais_height() * .125
	if on_loft_steps(at) and at.y > city.loft.w and is_equal_approx(at.y * 4., roundf(at.y * 4.)):
		return dais_height() / 16.
	return 0.


func actor_descent(at: Vector2, submerge: float, step_height: float) -> float:
	return submerge * drop - step_height - city.bed_height(at) * stair_lift()


# 队员和居民使用同一套脚点、台阶、遮挡和光照。
func draw_actor(
	actor: Sprite2D,
	blob: Sprite2D,
	at: Vector2,
	dir: Vector2,
	step: int,
	submerge: float,
	resident := false,
	resting := false
):
	var cell := Vector2i(at.floor())
	var t := city.grid.get_pixelv(cell).r8 if city.inside(cell) else -1
	var in_front_of_throne := resident and city.court and t in [0x46, 0x47]
	# 人物站在室内座凳的可走格时，凳面不能遮住同格人物。
	var on_seat := city.indoor and t >= 0 and city.profile(t) in ["stool", "chair"]
	var sort_row := float(cell.y + 1) if on_seat else at.y
	if in_front_of_throne:
		# 46/47 是同一件陈设。站姿帧按相邻武将的地面脚线绘制，只把遮挡排序移到座前。
		sort_row = cell.y + (2. if t == 0x46 else 1.)
		if t == 0x46:
			at.y += 1.
	var s := ratio(at)
	var stair_height := stair_offset(at)
	var half_step := half_step_at(at)
	var depth := city.tomb_depth(at) if not city.tomb_steps.is_empty() else -1.
	var on_steps := (
		stair_height != 0. or on_court_steps(at) or on_loft_steps(at) or (depth >= 0. and depth <= 1.)
	)
	var p := project(at, actor_descent(at, submerge, stair_height + half_step))
	var cover := ledge_cover(at, p) if actor.visible else Vector3.ZERO
	actor.material.set_shader_parameter("ledge", cover)
	var rim := 0.
	if stair_height < 0.:
		rim = project(Vector2(at.x, floorf(at.y) + .875)).y
	actor.material.set_shader_parameter("stair_lip", rim)
	blob.visible = (
		actor.visible
		and not resting
		and not in_front_of_throne
		and not on_seat
		and depth_effects
		and (p.x < cover.x or p.x >= cover.y)
	)
	blob.modulate.a = .36 if half_step != 0. else 1. - submerge * .79
	# 卧姿贴合褥面，保留床铺高度，不使用站立的脚点和脚影。
	actor.position = p if resting else p + Vector2.UP * (s * ACTOR_CENTER)
	# 描边在帧外各占一像素，原来 16×16 的人物大小和脚点保持不变。
	actor.scale = Vector2.ONE * s / Outline.SIZE
	# 头部保持方形像素，中心对齐枕芯。身体与投影由被沿一起遮挡。
	actor.flip_h = dir.x > 0.
	actor.frame = (4 if dir.x != 0. else (2 if dir.y < 0. else 0)) + March.gait_frame(step)
	actor.z_index = order(sort_row) + 4
	if (city.kind == 1 and t in [0x09, 0x1a]) or (city.bank in [7, 8] and t == 0x4f):
		actor.z_index += 46
	var fire := cave_lights.incident(at, elapsed) if light and city.cave else Vector3.ZERO
	actor.material.set_shader_parameter("torch_light", fire)
	blob.position = p + (wildfire.cast_offset(at) - Vector2(fire.x, fire.y * squash) * .18) * s
	blob.scale = (
		Vector2(1.09, .225 if on_steps and (depth >= 0. or dais_height() > 0.) else .376) * s / shadow_width()
	)
	blob.z_index = actor.z_index - 2
	if resting:
		# 只有人物在褥面上的投影随床面缩短，使用卧姿本身的透明轮廓。
		blob.visible = actor.visible and depth_effects
		blob.modulate = Color(.08, .04, .07, .51)
		blob.scale = actor.scale * Vector2(1., squash)
		blob.position = p + Vector2(.035, .05) * s
	actor.material.set_shader_parameter("foot", at)
	common(actor.material)


func shadow_width() -> float:
	return feet[0].texture.get_width()


# 同一物件的所有图层同步进出画面。已隐藏时不再逐层设置可见性。
func hide_piece(entry: Dictionary):
	if not entry.sprites[0].visible:
		return
	for part in entry.sprites:
		part.hide()
	if entry.has("base_shadow"):
		entry.base_shadow.hide()


# 每次绘制只使用一个投影。先裁掉屏幕外的物件，剩下的图层共用同一脚点和遮挡关系。
class PieceProjection:
	var at: Vector2
	var bounds: Vector2
	var foot: Vector2
	var base: Vector2
	var extent: Vector2
	var scale: float
	var depth: float
	var layer_z: int
	var hidden: bool
	var stair_rise: float
	var wall_rise: float
	var hero: Vector2
	var hero_z: int


var _projection := PieceProjection.new()


func draw_objects(size: Vector2, occupied_beds: Dictionary = {}) -> void:
	buildings.clear()
	var top := -.7 * size.y / zoom / maxf(.09, squash - k * pivot.y / zoom) - 2.
	var bottom := size.y / zoom / squash
	var view := _projection
	view.hero = actors[0].position
	view.hero_z = actors[0].z_index
	view.stair_rise = stair_lift()
	view.wall_rise = wall_height()
	for entry in all_items:
		if entry.sprites.is_empty():
			continue
		var at: Vector2 = entry.at
		var bounds: Vector2 = entry.size
		if city.court and entry.kind == "screen":
			# 屏风靠后帷，贴台面落脚。王座另用独立投影。
			at.y = 3.
			bounds.y = 1.12 * view.stair_rise
		var dy := at.y - eye.y
		if dy < top or dy > bottom + bounds.y + 1.:
			hide_piece(entry)
			continue
		if not _project_piece(view, entry, at, bounds, size):
			hide_piece(entry)
			continue
		_draw_piece(entry, view, occupied_beds)


func _project_piece(
	view: PieceProjection, entry: Dictionary, at: Vector2, bounds: Vector2, size: Vector2
) -> bool:
	# 投影到最后一行实色像素，再把透明留白加回精灵的绘制边界。保持原格的遮挡顺序。
	var kind: String = entry.kind
	var margin_rows: int = entry.pad
	var foot := (
		at - Vector2.DOWN * float(Layout.shadow_inset(margin_rows)) / Layout.MASK if margin_rows > 0 else at
	)
	var pixel_scale := ratio(foot)
	var base := project(foot) + Vector2.DOWN * float(margin_rows) * pixel_scale / Layout.UNIT
	# 箱底正好贴着下一格。若下一格已是高台，取箱子本格地面的高度，
	# 不能把它和前方台面插值到半空。脚线仍在原格末端，开箱后也一样。
	if city.platforms and kind == "chest":
		base.y += (elevation(foot) - elevation(foot - Vector2(0., .5))) * pixel_scale
	var extent := bounds * pixel_scale
	var shown := (
		base.y > -.45 * pixel_scale
		and base.y - extent.y - .6 * pixel_scale < size.y
		and absf(base.x - pivot.x) < .5 * (size.x + extent.x) + pixel_scale * .6
	)
	if not shown:
		return false
	view.at = at
	view.bounds = bounds
	view.foot = foot
	view.base = base
	view.extent = extent
	view.scale = pixel_scale
	view.depth = at.y - eye.y
	# 宝箱始终踩在地面，床和台阶用独立的前后顺序，都不触发前景淡化。
	view.layer_z = backdrop.z_index + 2 if kind == "chest" else order(at.y)
	var hero := view.hero
	view.hidden = (
		kind not in ["bed", "stair"]
		and not fly
		and view.layer_z > view.hero_z
		and absf(hero.x - base.x) < extent.x * .5 + pixel_scale
		and hero.y > base.y - extent.y - pixel_scale
		and hero.y < base.y + pixel_scale * .5
	)
	return true


func _draw_piece(entry: Dictionary, view: PieceProjection, occupied_beds: Dictionary) -> void:
	var base := view.base
	var pixel_scale := view.scale
	var at := view.at
	var dy := view.depth
	if entry.has("base_shadow"):
		var shadow: Sprite2D = entry.base_shadow
		shadow.visible = light
		shadow.position = base
		shadow.scale = Vector2.ONE * (pixel_scale / Layout.UNIT)
		shadow.modulate = Color(.045, .037, .095, .92 - .23 * evening)
	if entry.kind in ["house", "palace"] and buildings.size() < 16:
		buildings.append(Vector4(base.x, base.y, pixel_scale, 1. if entry.kind == "palace" else 0.))
	var solid := SOLIDS.has(entry.kind)
	var throne: bool = entry.kind == "throne"
	var lod := 0.
	if not solid and not throne:
		lod = clampf(log(maxf(1., Layout.UNIT / pixel_scale)) / .693, 0., 2.8)
		if dof and depth_effects:
			if mobile_view:
				# 按建筑在屏幕上的位置对焦，避免屋脚刚进近景就把居中的招牌和房檐一起虚化。
				var screen_y := (base.y - view.extent.y * .38) / maxf(1., backdrop.size.y)
				lod += .72 * (1. - smoothstep(.015, .205, screen_y)) + .74 * smoothstep(.785, .99, screen_y)
			else:
				lod += .86 * smoothstep(4., 9., -dy) + .98 * smoothstep(3., 6., dy)
	var fire := Vector3.ZERO
	if light and city.cave and entry.kind != "brazier":
		fire = cave_lights.incident(at - Vector2.DOWN * .5, elapsed)
	var shift := (eye.x - at.x) * .0064 - angle * .43
	var parallax := Vector2(clampf(shift, -.123, .123), 0.) * pixel_scale
	for i in entry.sprites.size():
		var part: Sprite2D = entry.sprites[i]
		part.show()
		var data: Dictionary = entry.layers[i]
		if data.has("motion"):
			city.update_motion(data, phase)
		part.z_index = view.layer_z + i
		# 只对脚线前面确实有墙的图层运行墙体求交。保留两套材质，行军时不用重建。
		if entry.has("plain"):
			var rect := Rect2(
				base + parallax * float(data.depth) - view.extent * Vector2(.5, 1.), view.extent
			)
			var covered := walls.intersects(rect.grow(2.), view.foot.y)
			part.material = entry.covered[i] if covered else entry.plain[i]
		var material: ShaderMaterial = part.material
		if city.cave:
			material.set_shader_parameter("torch_light", fire)
		if city.wall_plan != null and not throne:
			material.set_shader_parameter("wall_rise", view.wall_rise)
		if solid:
			_draw_solid(part, material, entry.kind, view, occupied_beds)
		else:
			if not throne or not city.court:
				part.position = base + parallax * float(data.depth) - Vector2(0., view.extent.y * .5)
				part.scale = view.extent / Vector2(part.texture.get_size())
			if throne:
				_draw_throne(part, material, view)
			else:
				if mobile_view:
					part.texture_filter = (
						TEXTURE_FILTER_LINEAR if lod == 0. else TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
					)
				_shade_layer(material, view, lod)
		if (
			walls.clip_walls
			and city.wall_plan != null
			and not city.terrain_cover
			and not throne
			and not entry.has("plain")
		):
			var bounds: Rect2 = part.transform * part.get_rect()
			material.set_shader_parameter(
				"cover_kind", city.kind if walls.intersects(bounds.grow(2.)) else -1
			)
		if city.platforms:
			material.set_shader_parameter("stone_rise", view.wall_rise)
		material.set_shader_parameter("behind", view.hidden)
		if view.hidden:
			material.set_shader_parameter("hero_xy", view.hero)
			material.set_shader_parameter("hero_size", zoom)


func _draw_solid(
	part: Sprite2D, material: ShaderMaterial, kind: String, view: PieceProjection, occupied_beds: Dictionary
) -> void:
	set_projection(material)
	var screen_on_dais := kind == "screen" and city.court
	var lift := view.extent.y / view.scale if screen_on_dais else view.stair_rise
	if kind == "fence":
		# 纵、横栅共用同一张原立面，角落横栅压在纵栅端头之前。
		lift = 1.
		part.z_index = view.layer_z - 1
	var pad := .55 + .8 * absf(angle)
	# 留出侧面和台阶的投影区域。贴图只在着色器中按原图像素取样。
	var space := Vector2(view.bounds.x + 2. * pad, view.bounds.y + 1.35)
	part.position = view.base + Vector2.DOWN * (.45 - space.y * .5) * view.scale
	if kind == "winch":
		# 纵杆延伸到后方分屏，偏转镜头时也要包住杆顶。
		var tail := project(view.at + Vector2(1.28, .5 - view.bounds.y), -1.10 * lift)
		var bounds := Rect2(view.base - Vector2(3.1, 3.2) * view.scale, Vector2(6.2, 3.7) * view.scale)
		var box := bounds.expand(tail).grow(.18 * view.scale)
		part.position = box.get_center()
		space = box.size / view.scale
	elif walls.clip_walls and kind != "stair":
		var allowed := Rect2(part.position - space * view.scale * .5, space * view.scale)
		var clipped := _solid_bounds(kind, part, view, lift).intersection(allowed)
		if clipped.has_area():
			part.position = clipped.get_center()
			space = clipped.size / view.scale
	part.scale = space * view.scale / Vector2(part.texture.get_size())
	material.set_shader_parameter("base", view.base)
	material.set_shader_parameter("ratio", view.scale)
	material.set_shader_parameter("lift", lift)
	material.set_shader_parameter("eye_depth", view.depth)
	material.set_shader_parameter("on_dais", screen_on_dais)
	if kind == "bed":
		var head := Vector2i(view.at - Vector2(view.bounds.x * .5, view.bounds.y))
		material.set_shader_parameter("tucked", occupied_beds.has(head))
		part.z_index = order(view.at.y - view.bounds.y)
	if kind == "stair":
		part.z_index = order(view.at.y - 1.) - 1


# solids 在屏幕坐标取样。按原模型在图块中的范围投影包围盒，仅去掉精灵外围的透明边。
func _solid_bounds(kind: String, part: Sprite2D, view: PieceProjection, lift: float) -> Rect2:
	var width := float(part.texture.get_width())
	var left := 0.
	var right := width
	var rear := -16.
	var front := .5
	var high := 18.
	match kind:
		"fence":
			left = float(part.material.get_shader_parameter("post_x"))
			right = left + 5.
			high = 16.
		"jar":
			rear = -10.5
			front = 1.3
			high = 14.5
		"stool":
			right = 11.2
			rear = -7.8
			front = .8
			high = 10.
		"bed":
			rear = -32. if part.texture.get_height() > 16 else -16.
			high = Layout.BED_HEIGHT + 1.
		"screen":
			rear = -9.
			front = 4.
		"table", "desk", "tray":
			rear = -24. if part.texture.get_height() > 16 else -12.
			high = 15. if part.texture.get_height() > 16 else 8.5
	var px := view.scale / Layout.UNIT
	var ray := Vector2(angle, squash) + k * (view.base - pivot) / zoom
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for depth: float in [rear, front]:
		var scale_at := px / (1. - k * px * depth / zoom)
		var offset := ray * depth - Vector2(width * .5, 0.)
		lo = lo.min((offset + Vector2(left, -high * maxf(.05, lift))) * scale_at)
		hi = hi.max((offset + Vector2(right, 0.)) * scale_at)
	return Rect2(view.base + lo, hi - lo).grow(2.)


func _draw_throne(part: Sprite2D, material: ShaderMaterial, view: PieceProjection) -> void:
	set_projection(material)
	material.set_shader_parameter("high", dais_height())
	material.set_shader_parameter("upright", throne_vertical())
	if city.court:
		# 余量供坐垫在偏转视角时显露的侧面，像素取样始终按实际投影计算。
		part.position = view.base - Vector2.DOWN * view.scale
		part.scale = Vector2(2.4, 3.) * view.scale / Vector2(part.texture.get_size())


func _shade_layer(material: ShaderMaterial, view: PieceProjection, lod: float) -> void:
	if city.terrain_cover or city.wall_plan != null:
		set_projection(material)
		material.set_shader_parameter("lift", view.stair_rise)
	else:
		common(material)
	material.set_shader_parameter("foot", view.foot)
	material.set_shader_parameter("eye_depth", view.depth)
	material.set_shader_parameter("mip", lod)


func set_projection(mat: ShaderMaterial):
	common(mat)
	mat.set_shader_parameter("pivot", pivot)
	mat.set_shader_parameter("eye", eye)
	mat.set_shader_parameter("zoom", zoom)
	mat.set_shader_parameter("angle", angle)
	mat.set_shader_parameter("falloff", k)
	mat.set_shader_parameter("foreshorten", squash)


func set_outline(enabled: bool):
	outlined = enabled
	for i in actors.size():
		actors[i].texture = frames[i].outlined if outlined else frames[i].plain


func begin_lighting(host: Node2D, frame: int):
	elapsed = host.elapsed if host.capture_time < 0. else host.capture_time
	phase = maxi(frame, 0) if city.anim_count else 0
	wildfire.select(phase)
	# 真彩室内使用固定光源，室外日照、云影和时辰变化不进室内。
	depth_effects = not host.unlit
	light = depth_effects and not city.indoor
	var surface_light := depth_effects
	fly = host.fly
	hdr = host.hdr_enabled and surface_light


func draw_view(host: Node2D, size: Vector2, frame: int):
	MemoryMode.log_memory("P:draw_view start")
	begin_lighting(host, frame)
	# 输入仍用 FC 像素。每人独立查所在踏面，移动时不把队尾抬到队长的高度。
	facing = host.facing
	gait = host.gait
	for i in 3:
		spots[i] = host.actor_foot(host.spots[i]) / 16.
		goals[i] = host.actor_foot(host.goals[i]) / 16.
	eye = host.actor_foot(host.pos) / 16.
	angle = tilt
	squash = pitch
	zoom = Outline.SIZE * field_scale(size.y) * (DEFAULT_DISTANCE / distance)
	drop = BANK_HEIGHT * sqrt(maxf(0., 1. - squash * squash)) if not city.indoor else 0.
	# 与 FC 一样逐帧跟随领队。透视仍以落脚点为基准，房间边缘也不钳制镜头。
	pivot = size * .5
	if not fly:
		if host.fleet.visible or host.front.campaign.ferry.sailing:
			pivot.y += zoom * (.5 + elevation(eye))
		else:
			var descent := actor_descent(eye, water_weight(0), stair_offset(eye) + half_step_at(eye))
			pivot.y += zoom * (ACTOR_CENTER + elevation(eye) - descent)
	k = minf(LOW_FALLOFF, (squash - .15) * zoom / maxf(1., pivot.y))
	backdrop.size = size
	finish.size = size
	var ground: ShaderMaterial = backdrop.material
	set_projection(ground)
	ground.set_shader_parameter("water_drop", drop)
	ground.set_shader_parameter("cliff_rise", wall_height() if city.cliffs else 0.)
	ground.set_shader_parameter("high", dais_height())
	ground.set_shader_parameter("stone_rise", wall_height() if city.platforms else 0.)
	ground.set_shader_parameter("lift", sqrt(maxf(0., 1. - squash * squash)))
	ground.set_shader_parameter("phase", phase)
	ground.set_shader_parameter("dof", float(dof and depth_effects))
	if city.streamed and light:
		# 阴影只覆盖当前视锥。强透视最远端保留雾化，避免分配整张世界的缓冲。
		var north := minf(38., pivot.y / (squash * zoom - k * pivot.y))
		var south := (size.y - pivot.y) / (squash * zoom + k * (size.y - pivot.y))
		var width := size.x / zoom * (1. + k * north) + absf(angle) * (north + south)
		var middle := eye + Vector2(-angle, 1.) * (south - north) * .5
		var projection_grid: Texture2D = (
			plan.material.get_shader_parameter("grid") if city.platforms else null
		)
		host.map_shadows.sync_bounds(
			ground, middle * 16., Vector2(width, north + south) * 16., projection_grid
		)
	if host.fleet.visible:
		for actor in actors:
			actor.hide()
		for foot in feet:
			foot.hide()
	else:
		draw_party(host)
	var occupied_beds := {}
	if not city.bed_tiles.is_empty() and not host.front.wipe.hide_actors:
		for resident in host.people.active:
			if not resident.resting or resident.at != resident.home:
				continue
			var bed: Rect2 = city.bed_tiles.get(Vector2i(resident.at / 16.), Rect2())
			if bed.size == Vector2(2, 1):
				occupied_beds[Vector2i(bed.position)] = true
	walls.display(self, size)
	MemoryMode.log_memory("P:draw_view after_walls")
	draw_objects(size, occupied_beds)
	wildfire.display(self, size)
	finish_view(host, size, ground, finish.material)
	finish.visible = light or hdr or (depth_effects and dof)
	MemoryMode.log_memory("P:draw_view end")


# 两种投影只传不同的镜头参数。日照、灯位、倒影、曝光与色调映射共用。
func finish_view(host: Node2D, size: Vector2, ground: ShaderMaterial, effect: ShaderMaterial):
	var mirrors := PackedVector4Array()
	# 正俯视也用这些范围给原图窗纸照明，需覆盖最远缩放下的整座城。
	var flat: bool = ground == host.mat
	var limit := 24 if flat else 16
	if not city.streamed and not city.indoor:
		for item in all_items:
			if item.kind not in ["house", "palace"]:
				continue
			if !flat and (absf(item.at.y - eye.y) > 22. or absf(item.at.x - eye.x) > 24.):
				continue
			mirrors.append(Vector4(item.at.x, item.at.y, item.size.x * .5, item.size.y))
			if mirrors.size() == limit:
				break
	ground.set_shader_parameter("mirror_count", mirrors.size())
	mirrors.resize(limit)
	ground.set_shader_parameter("mirror_bounds", mirrors)
	lamps.clear()
	var lamp_view := Rect2(Vector2.ZERO, size).grow(2. * zoom)
	if city.bank == 19:
		host.tomb.append_halos(self, lamp_view, lamps)
	for at in city.lamps:
		var point := project(at) + Vector2.UP * .56 * ratio(at)
		if lamp_view.has_point(point):
			lamps.append(point)
		if lamps.size() == 24:
			break
	set_projection(effect)
	effect.set_shader_parameter("finite_map", host.finite_map)
	effect.set_shader_parameter("small_lamps", city.bank == 19)
	effect.set_shader_parameter("num", lamps.size() if light else 0)
	lamps.resize(24)
	effect.set_shader_parameter("lamps", lamps)
	effect.set_shader_parameter("window_count", buildings.size())
	buildings.resize(16)
	effect.set_shader_parameter("buildings", buildings)
	effect.set_shader_parameter("dof", float(dof and depth_effects))
	effect.set_shader_parameter("drift", eye * Vector2(.18, .12) + Vector2(angle * .39, 0.))
	effect.set_shader_parameter("zoom", zoom)
	effect.set_shader_parameter("hdr", hdr)
	effect.set_shader_parameter("room_rgb", city.indoor)


# 正俯视仍按原始图块、人物脚点和 16 像素格绘制，着色使用低透视的场景数据。
func flat_lighting(host: Node2D, size: Vector2, frame: int, focus: Vector2):
	begin_lighting(host, frame)
	eye = focus / 16.
	pivot = host.map_anchor(size)
	zoom = host.zoom * 16.
	angle = 0.
	squash = 1.
	k = 0.
	drop = 0.
	var ground: ShaderMaterial = host.mat
	set_projection(ground)
	ground.set_shader_parameter("explorer", host.actor_foot(host.pos, true) / 16.)
	ground.set_shader_parameter("dof", float(dof and depth_effects))
	# 岸线和反光仍取相同的岸脚深度。地图与人物的垂直位移始终为零。
	ground.set_shader_parameter("water_drop", BANK_HEIGHT * sqrt(1. - DEFAULT_PITCH * DEFAULT_PITCH))
	buildings.clear()
	for entry in all_items:
		if entry.kind not in ["house", "palace"]:
			continue
		var base := project(entry.at)
		if not Rect2(Vector2.ZERO, size).grow(4. * zoom).has_point(base):
			continue
		buildings.append(Vector4(base.x, base.y, zoom, 1. if entry.kind == "palace" else 0.))
		if buildings.size() >= 16:
			break
	var effect: ShaderMaterial = host.depth.material
	effect.set_shader_parameter("burning", wildfire.count > 0)
	effect.set_shader_parameter("mountain", host.on_mountain())
	finish_view(host, size, ground, effect)
	flat_fire(ground)


func flat_fire(material: ShaderMaterial):
	material.set_shader_parameter("fire_lit", wildfire.count > 0)
	if wildfire.count:
		material.set_shader_parameter("fire_field", wildfire.field.texture)
