extends RefCounted
## 1GB 内存掌机（如 RG35XX-H）的运行时内存保护。
## 可用环境变量 TUNSHI2_LOW_MEM=1/0 强制开启或关闭；未设置时按物理内存与
## 内存 cgroup 限额（取更紧的一个）判断。两者都读不到时保守按低内存处理，
## 避免静默回落到无界地图缓存导致长时间游戏后 OOM。

static var _cached := -1
const THRESHOLD_KB := 1500000  # 1.5GB 以下视为低内存设备（RG35XX-H 为 1GB）。
const UNLIMITED_KB := 9000000000000  # cgroup 的“无限制”哨兵值，大于它视为无上限。


static func low_memory() -> bool:
	if _cached != -1:
		return _cached == 1
	var env := OS.get_environment("TUNSHI2_LOW_MEM")
	if env == "1" or env == "true":
		_cached = 1
		return true
	if env == "0" or env == "false":
		_cached = 0
		return false
	var total_kb := mem_total_kb()
	if total_kb > 0:
		_cached = 1 if total_kb < THRESHOLD_KB else 0
	else:
		# 读不到 MemTotal 时，Linux 掌机/容器保守按低内存处理；桌面系统按高内存。
		var os := OS.get_name()
		_cached = 1 if os == "Linux" or os == "FreeBSD" or os == "Android" or os == "iOS" else 0
		print("MemoryMode: cannot read memory total, defaulting low_memory=", _cached == 1)
	return _cached == 1


# 物理内存与 cgroup 限额取更紧的一个（cgroup 往往比物理内存更能反映真实可用量）。
static func mem_total_kb() -> int:
	var total := _meminfo_kb("MemTotal:")
	var cgroup := _cgroup_limit_kb()
	if cgroup > 0 and (total == 0 or cgroup < total):
		total = cgroup
	return total


static func _meminfo_kb(key: String) -> int:
	var file := FileAccess.open("/proc/meminfo", FileAccess.READ)
	if file == null:
		return 0
	var result := 0
	while not file.eof_reached():
		var line := file.get_line()
		if line.begins_with(key):
			var parts := line.split(" ", false)
			if parts.size() >= 2:
				result = int(parts[1])
			break
	return result


# 遍历 v1/v2 两种 cgroup 内存上限，取非“无限制”的最小值（字节→KB）。
static func _cgroup_limit_kb() -> int:
	var limit := 0
	for path in ["/sys/fs/cgroup/memory.max", "/sys/fs/cgroup/memory/memory.limit_in_bytes"]:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		var text := file.get_as_text().strip_edges()
		var kb := 0
		if text != "max" and text != "":
			kb = int(text) / 1024
		if kb > 0 and kb < UNLIMITED_KB and (limit == 0 or kb < limit):
			limit = kb
	return limit


static func log_memory(tag: String) -> void:
	var file := FileAccess.open("user://mem.log", FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open("user://mem.log", FileAccess.WRITE)
	else:
		file.seek_end()
	if file == null:
		return
	var rss := "-"
	var swap := "-"
	var status := FileAccess.open("/proc/%d/status" % OS.get_process_id(), FileAccess.READ)
	if status != null:
		while not status.eof_reached():
			var line := status.get_line()
			if line.begins_with("VmRSS:"):
				rss = line.strip_edges()
			elif line.begins_with("VmSwap:"):
				swap = line.strip_edges()
	file.store_line("%s %s static=%d peak=%d tex=%d vid=%d objs=%d %s %s" % [
		Time.get_time_string_from_system(), tag,
		Performance.get_monitor(Performance.MEMORY_STATIC),
		Performance.get_monitor(Performance.MEMORY_STATIC_MAX),
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED),
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		Performance.get_monitor(Performance.OBJECT_COUNT),
		rss, swap,
	])
