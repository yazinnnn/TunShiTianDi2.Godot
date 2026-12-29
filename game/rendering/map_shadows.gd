extends SubViewport
const MemoryMode = preload("res://game/state/memory_mode.gd")
## 可见范围的地形投影。格子和太阳方向不变时复用缓冲，人物脚影和火光仍逐帧更新。
const STRIDE := 32
const BORDER := STRIDE / 2 + 8
const BLUR := preload("res://game/rendering/shadow_blur.gdshader")
const MobileSurface = preload("mobile_surface.gd")
const PHONE_BORDER := 36
const PHONE_STEP := 16
const RADIUS := 6
const FILTER_GUARD := 8
var reuse_area := MobileSurface.enabled()
var cast := ShaderMaterial.new()
var passes: Array[ColorRect] = []
var origin := Vector2.ZERO
var dirty := true
var original_grid: Texture2D
var _sheet: SubViewport
var _merge: ColorRect
var _pending := false


func _init():
	name = "MapShadows"
	disable_3d = true
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	_sheet = self
	if reuse_area:
		render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		_sheet = SubViewport.new()
		_sheet.disable_3d = true
		_sheet.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(_sheet)
		_merge = ColorRect.new()
		_merge.material = ShaderMaterial.new()
		_merge.material.shader = preload("res://game/rendering/shadow_scroll.gdshader")
		_merge.material.set_shader_parameter("fresh", _sheet.get_texture())
		add_child(_merge)
	cast.shader = preload("res://game/rendering/shadow_mask.gdshader")
	add_pass(cast)
	for axis: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
		var copy := BackBufferCopy.new()
		copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
		_sheet.add_child(copy)
		var blur := ShaderMaterial.new()
		blur.shader = BLUR
		blur.set_shader_parameter("axis", axis)
		add_pass(blur)


func add_pass(shader: ShaderMaterial):
	var rect := ColorRect.new()
	rect.material = shader
	_sheet.add_child(rect)
	passes.append(rect)


func set_map(land: ShaderMaterial):
	for key in [
		"grid",
		"atlas",
		"map_rim",
		"show_rim",
		"loop_columns",
		"finite_map",
		"shadow_atlas",
		"kind",
		"city",
		"bank_id",
		"empty_region",
		"backdrop_tile",
		"mountain_relief"
	]:
		cast.set_shader_parameter(key, land.get_shader_parameter(key))
	original_grid = land.get_shader_parameter("grid")
	var kind := int(land.get_shader_parameter("kind"))
	var softness := 1.85 if kind in [1, 5, 6, 9] else 1.30
	for i in [1, 2]:
		passes[i].material.set_shader_parameter("softness", softness)
	dirty = true


func sync_view(land: ShaderMaterial, focus: Vector2, extent: Vector2, lens: Vector4):
	# 与 map_floor 相同的逆透视。最远一行最宽，额外留出半步移动和滤波边界。
	var north := .57 / (lens.y - .57 * lens.z)
	var south := .43 / (lens.y + .43 * lens.z)
	var width := extent.x * (1. + lens.z * north) / lens.x
	sync_bounds(land, focus, Vector2(width, extent.y * (north + south)))


func sync_bounds(land: ShaderMaterial, focus: Vector2, bounds: Vector2, projected_grid: Texture2D = null):
	if bounds.x > 4000 or bounds.y > 4000 or bounds.x < 0 or bounds.y < 0:
		MemoryMode.log_memory("P:shadows bounds=%s size=%s" % [str(bounds), str(size)])
	# 立体石台已经单独投影，只让台上的宝箱等物件在台面落影。切回俯视时恢复原始格网。
	var source := projected_grid if projected_grid else original_grid
	if source != cast.get_shader_parameter("grid"):
		cast.set_shader_parameter("grid", source)
		dirty = true
	var border := PHONE_BORDER if reuse_area else BORDER
	var span := Vector2i(bounds.ceil()) + Vector2i.ONE * (2 * border)
	var pitch := PHONE_STEP if reuse_area else STRIDE
	# 走上岸或下坡时视锥会逐像素伸缩。两侧各借用至多一格，仍留有
	# 36 - 16 = 20 像素，足够容纳半格对齐和滤波边缘。大幅缩放仍重建。
	if reuse_area and not dirty:
		var change := (span - size).abs()
		if maxi(change.x, change.y) <= 2 * PHONE_STEP:
			span = size
	var corner := focus.snapped(Vector2.ONE * pitch) - (Vector2(span) * .5).ceil()
	# 只沿将要超出缓存的轴前移，避免直走或在格线附近折返时反复更新另一轴。
	if reuse_area and not dirty and span == size:
		var visible_area := Rect2(focus - bounds * .5, bounds).grow(FILTER_GUARD)
		for axis in 2:
			if (
				visible_area.position[axis] >= origin[axis]
				and visible_area.end[axis] <= origin[axis] + span[axis]
			):
				corner[axis] = origin[axis]
	land.set_shader_parameter("shadow_origin", corner)
	if not dirty and corner == origin and span == size:
		return
	if reuse_area:
		_update_strip(span, Vector2i(corner - origin))
	elif span != size:
		for rect in passes:
			rect.size = Vector2(span)
	if span != size:
		size = span
	origin = corner
	cast.set_shader_parameter("shadow_origin", origin)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	dirty = false


func _update_strip(span: Vector2i, delta: Vector2i) -> void:
	var whole := Rect2i(Vector2i.ZERO, span)
	var strip := whole
	# 切地图、换视锥、斜向跳转或一帧内多次改变相机时，不能拿尚未绘完的纹理作上一帧。
	if not dirty and not _pending and span == size and (delta.x == 0) != (delta.y == 0):
		var axis := 0 if delta.x else 1
		var width := absi(delta[axis]) + RADIUS
		if width < span[axis]:
			strip.size[axis] = width
			if delta[axis] > 0:
				strip.position[axis] = span[axis] - width
	# 拼合处要替换旧投影被边缘截断的六个像素，投影自身再留六个像素给两趟滤波。
	var area := strip.grow(RADIUS).intersection(whole)
	if _sheet.size != span:
		_sheet.size = span
	_merge.size = Vector2(span)
	for rect in passes:
		rect.position = Vector2(area.position)
		rect.size = Vector2(area.size)
	_merge.material.set_shader_parameter("displacement", Vector2(delta))
	_merge.material.set_shader_parameter(
		"strip", Vector4(strip.position.x, strip.position.y, strip.end.x, strip.end.y)
	)
	_sheet.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not _pending:
		_pending = true
		RenderingServer.frame_post_draw.connect(_finish_update, CONNECT_ONE_SHOT)


func _finish_update() -> void:
	_pending = false
