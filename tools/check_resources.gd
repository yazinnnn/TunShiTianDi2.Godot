extends SceneTree
## 在编辑器和导出的 PCK 上运行同一套检查。传入 --source=工程目录时，以磁盘原件为准。
const MAPS := "res://assets/maps/"
const FOLDERS := ["assets", "data"]
const RAW_FILES := ["chr", "fire", "scenery", "scroll", "slope", "tactics", "tags", "txt"]

var source: String
var packed := false
var failures := 0
var files := 0
var map_files := {}


func _initialize() -> void:
	source = ProjectSettings.globalize_path("res://")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--source="):
			source = arg.trim_prefix("--source=")
			packed = true

	if not FileAccess.file_exists(source.path_join("project.godot")):
		printerr("找不到工程目录 ", source)
		quit(1)
		return

	if packed:
		check(FileAccess.file_exists("res://project.binary"), "未挂载导出包")
		for name in ["tools", "docs", "build", "fc2"]:
			check(not DirAccess.dir_exists_absolute("res://" + name), "包内多余目录 " + name)
	# 也检查导出的 PCK 与安卓资源包，防止旧缓存把分支外的内容带回。
	for path in ["game/wu/wu_runtime.gd", "data/story/wu_campaign.json"]:
		check(not ResourceLoader.exists("res://" + path), "原版AI版多余资源 " + path)
	for folder in FOLDERS:
		visit(folder)
	check_maps()
	check_audio()
	print("RESOURCES ", files, " files, ", map_files.size(), " map images, ", failures, " failures")
	quit(0 if failures == 0 else 1)


func check(valid: bool, message: String) -> void:
	if not valid:
		printerr("FAIL ", message)
		failures += 1


func visit(folder: String) -> void:
	var dir := source.path_join(folder)
	for name in DirAccess.get_directories_at(dir):
		visit(folder.path_join(name))
	for name in DirAccess.get_files_at(dir):
		if name.get_extension() not in ["import", "uid"] and not name.begins_with("."):
			verify(folder.path_join(name))


func verify(relative: String) -> void:
	files += 1
	var path := "res://" + relative
	var original := source.path_join(relative)
	var extension := relative.get_extension()
	if extension in RAW_FILES:
		check(
			FileAccess.file_exists(path) and FileAccess.get_sha256(path) == FileAccess.get_sha256(original),
			relative
		)
		return
	var asset := load(path)
	if asset == null:
		check(false, "无法加载 " + path)
		return
	match extension:
		"png":
			var image: Image = asset if asset is Image else asset.get_image()
			var raw := Image.load_from_file(original)
			if image.has_mipmaps():
				raw.generate_mipmaps()
			check(
				(
					image.get_size() == raw.get_size()
					and image.get_format() == raw.get_format()
					and image.get_data() == raw.get_data()
				),
				"导入像素不一致 " + relative
			)
			if path.begins_with(MAPS):
				map_files[path.trim_prefix(MAPS)] = asset is Image
		"json":
			var raw = JSON.parse_string(FileAccess.get_file_as_string(original))
			check(asset is JSON and raw != null and asset.data == raw, relative)
		"ttf":
			check(asset is FontFile and asset.data == FileAccess.get_file_as_bytes(original), relative)
		"wav":
			var raw := AudioStreamWAV.load_from_file(original)
			check(
				(
					asset is AudioStreamWAV
					and asset.mix_rate == raw.mix_rate
					and asset.stereo == raw.stereo
					and asset.format == raw.format
					and asset.data == raw.data
				),
				relative
			)


func check_maps() -> void:
	var index := load("res://data/maps/index.json") as JSON
	if index == null:
		check(false, "地图索引缺失")
		return
	var used := {}
	for row: Dictionary in index.data:
		for field in ["grid", "tiles", "layers"]:
			used[row[field]] = true
		if not row.cycle.is_empty():
			used[row.cycle[0]] = true
	for key in preload("res://game/world/map_view.gd").RIMS:
		used["rims/%s.png" % key] = true
	for path: String in used:
		check(map_files.get(path, false), "地图缺少 Image 资源 " + path)
	for path: String in map_files:
		check(used.has(path) or path.begins_with("overrides/"), "地图索引未引用 " + path)


func check_audio() -> void:
	var music := load("res://data/audio/bgm.json") as JSON
	var effects := load("res://data/audio/sfx.json") as JSON
	if music == null or effects == null:
		check(false, "音频索引缺失")
		return
	var rate: float = music.data.rate
	for bank in ["", "enhanced/"]:
		for id in music.data.tracks.size():
			var entry: Dictionary = music.data.tracks[id]
			var path := "res://assets/audio/bgm/%s%02x.ogg" % [bank, id]
			var song := load(path) as AudioStreamOggVorbis
			check(
				(
					song != null
					and song.loop == (entry.loop >= 0)
					and absf(song.loop_offset * rate - maxf(0, entry.loop)) < 0.5
					and absf(song.get_length() * rate - entry.samples) < 2
				),
				"曲长或循环点 " + path
			)
		for row: Dictionary in effects.data.effects:
			var path := "res://assets/audio/sfx/%s%02x.wav" % [bank, int(row.id)]
			check(ResourceLoader.exists(path, "AudioStreamWAV"), path)
