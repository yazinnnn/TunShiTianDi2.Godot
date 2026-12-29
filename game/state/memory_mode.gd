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
	print("MemoryMode low_memory=", _cached == 1, " MemTotal=", total_kb, "kB")
	return _cached == 1
