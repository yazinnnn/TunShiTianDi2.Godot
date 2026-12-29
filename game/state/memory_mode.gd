extends RefCounted
## 1GB 内存掌机（如 RG35XX-H）的运行时内存保护。
## 可用环境变量 TUNSHI2_LOW_MEM=1/0 强制开启或关闭；未设置时按 /proc/meminfo 的总内存判断。

static var _cached := -1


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
	var total_kb := 0
	var file := FileAccess.open("/proc/meminfo", FileAccess.READ)
	if file != null:
		while not file.eof_reached():
			var line := file.get_line()
			if line.begins_with("MemTotal:"):
				var parts := line.split(" ", false)
				if parts.size() >= 2:
					total_kb = int(parts[1])
				break
	# 1.5GB 以下视为低内存设备（RG35XX-H 为 1GB）。
	_cached = 1 if total_kb > 0 and total_kb < 1500000 else 0
	return _cached == 1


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
