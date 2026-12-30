extends TextureRect
## 手机按窗口像素显示人物、立面、战斗单位、菜单与按键。只有远景和地面投影进离屏层。
## 主画面以设备短边等比缩放。正俯视逐像素取原图，透视投影用独立的采样步长。
# 按原图已有的地形分开编译，避免手机在同一个片元里处理所有地图的求交循环。
const PLAIN := preload("res://game/paper/phone_plain.gdshader")
const SIMPLE_PLAN := preload("res://game/paper/phone_plan.gdshader")
const SCREEN := preload("res://game/paper/folding_screen.gdshader")
const WORLD := preload("res://game/paper/phone_world.gdshader")
const CAVE := preload("res://game/paper/phone_cave.gdshader")
const GROVE := preload("res://game/paper/phone_grove.gdshader")
const CLIFF := preload("res://game/paper/phone_cliff.gdshader")
const FLAT := preload("phone_land.gdshader")
const OUTDOOR := preload("phone_outdoor.gdshader")
const RIDGE := preload("phone_ridge.gdshader")
const FINISH := preload("res://game/paper/phone_finish.gdshader")
const OPEN_PROPS := preload("res://game/paper/phone_open_props.gdshader")
const TOWN_PROPS := preload("res://game/paper/phone_props.gdshader")
const TREES := preload("res://game/paper/phone_trees.gdshader")
# 与墙面材质一起在主线程读取。后台解析场景时不再创建楼阁着色器。
const LOFT := preload("res://game/paper/phone_loft.gdshader")
var buffer := SubViewport.new()
var native := Node2D.new()
var battle := false
var sample_step := Vector2.ONE
var _source_pitch := 0.


# 只对真正的手机/触屏设备启用分区渲染路径。低内存掌机（如 PortMaster）不需要
# 16 纹理单元限制与低分辨率缓冲，强制启用反而在首次见到每种地形时编译一批
# 着色器造成卡顿，并多一次离屏缓冲往返。低内存的内存节省由 memory_mode 的
# 缓存上限（map_textures / map_library）承担，与渲染路径无关。
static func enabled() -> bool:
	return preload("res://game/ui/touch_layout.gd").phone_view()


# Windows 的 ANGLE 路径只有 16 个片元纹理单元。俯视图沿用同一套分区材质，
# 不切换手机视口，桌面分辨率、触控大小与低视角渲染保持原样。
static func split_flat() -> bool:
	return enabled() or RenderingServer.get_current_rendering_driver_name() == "opengl3_angle"


static func ground_shader(area) -> Shader:
	if area.kind == 0:
		return WORLD
	if area.cliffs:
		return CLIFF
	if area.kind == 5:
		return GROVE
	if area.streamed:
		return CAVE
	return PLAIN


# 每行最多四个岸角，每个占四位，分别记录从外沿到首个实色像素的距离。
# 直接读取原始 FC 岸角，保留外沿以内的所有黑色纹理。
static func bank_insets(atlas: Image, kind: int, bank: int) -> PackedInt32Array:
	var tiles := []
	if kind == 1:
		tiles = [89, 91, 148]
	elif kind == 5:
		tiles = [46, 47]
	elif kind == 4 and bank == 16:
		tiles = [62, 63, 60, 61]
	elif bank in [7, 8, 15]:
		tiles = [111, 123]
	var rows := PackedInt32Array()
	rows.resize(8)
	for slot in tiles.size():
		var id: int = tiles[slot]
		var left := id in [89, 46, 60, 62, 111]
		var origin := Vector2i((id & 15) * 16, (id >> 4) * 16 + (0 if id in [60, 61] else 8))
		for y in 8:
			var inset := 0
			while inset < 8:
				var c := atlas.get_pixelv(origin + Vector2i(inset if left else 15 - inset, y))
				if c.r8 & 2:
					break
				inset += 1
			rows[y] |= inset << (slot * 4)
	return rows


func _ready() -> void:
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	buffer.disable_3d = true
	buffer.gui_disable_input = true
	buffer.gui_snap_controls_to_pixels = false
	buffer.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	buffer.size_2d_override_stretch = true
	add_child(buffer)
	texture = buffer.get_texture()
	# 底图置于所有立面之后。前景仍按世界脚线排序，负数的层也要画在地面之上。
	if not battle:
		z_index = RenderingServer.CANVAS_ITEM_Z_MIN
	native.z_as_relative = false
	add_child(native)
	get_viewport().size_changed.connect(_fit_window)
	_fit_window()


func _fit_window() -> void:
	size = get_viewport().get_visible_rect().size
	if size.x < 2 or size.y < 2:
		return
	_update_pixels()


func set_source_pitch(value: float) -> void:
	if not is_equal_approx(_source_pitch, value):
		_source_pitch = value
		_update_pixels()


func _update_pixels() -> void:
	# 正俯视没有透视压缩。用地图自身的像素倍率，避免在五倍画面中把同样的窗格取成四或八像素宽。
	var step := maxf(1., _source_pitch if _source_pitch > 0. else floorf(size.y / (480. if battle else 240.)))
	var pixels := Vector2i((size / step).round())
	sample_step = size / Vector2(pixels)
	buffer.size_2d_override = Vector2i(size)
	buffer.size = pixels


func bind_pixels(material: ShaderMaterial) -> void:
	material.set_shader_parameter("scene_pixel", sample_step)
