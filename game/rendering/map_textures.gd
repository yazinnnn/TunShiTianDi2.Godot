extends RefCounted
## 大图的显存缓存。以不可变 Image 为键，重复访问提升优先级，超预算先释放最久未用的一项。
## 活动材质仍持有自己的引用。会被宝箱和剧情修改的格网纹理不进入此表。

const MemoryMode = preload("res://game/state/memory_mode.gd")
const BUDGET := 128 * 1024 * 1024
const LOW_BUDGET := 32 * 1024 * 1024
var budget := LOW_BUDGET if MemoryMode.low_memory() else BUDGET
var _recent: Dictionary[Image, ImageTexture] = {}
var bytes := 0


func release(image: Image):
	if image != null and _recent.erase(image):
		bytes -= image.get_data_size()


func texture(image: Image) -> ImageTexture:
	if image == null:
		return null
	var existing: ImageTexture = _recent.get(image)
	if existing != null:
		_recent.erase(image)
		_recent[image] = existing
		return existing
	var size := image.get_data_size()
	while bytes + size > budget and not _recent.is_empty():
		var oldest: Image = _recent.keys().front()
		bytes -= oldest.get_data_size()
		_recent.erase(oldest)
	var result := ImageTexture.create_from_image(image)
	if size <= budget:
		_recent[image] = result
		bytes += size
	return result


# 建筑和脚影由布局持有。这里只按共享图像的实例号查找已经上传的纹理，
# 不让缓存自己保活源图或玩家切换配色后已经不用的显存。
var _details: Dictionary[int, WeakRef] = {}
var _sweep_at := 2048


func detail(image: Image) -> ImageTexture:
	var key := image.get_instance_id()
	var ref: WeakRef = _details.get(key)
	var existing: ImageTexture = ref.get_ref() if ref else null
	if existing != null:
		return existing
	if _details.size() >= _sweep_at:
		for id in _details.keys():
			if _details[id].get_ref() == null:
				_details.erase(id)
		_sweep_at = _details.size() + 2048
	var result := ImageTexture.create_from_image(image)
	_details[key] = weakref(result)
	return result
