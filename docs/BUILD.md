# 构建与验证

使用 Godot 4.8 stable 标准版和同版本导出模板。示例命令均从仓库根目录执行。`godot` 指向 Godot 控制台程序，可换成实际路径。

## 导入和检查

```sh
godot --headless --editor --import --path .
godot --headless --path . --script res://tools/check_resources.gd
godot --headless --path . --script res://tools/check_system.gd
godot --headless --path . --script res://tools/ui/check_shop_repeat.gd
godot --headless --path . --script res://tools/story/check_story_party.gd
godot --headless --path . --script res://tools/battle/check_victory_pose.gd
godot --headless --path . --script res://tools/ui/check_save_overwrite.gd
godot --headless --path . --script res://tools/check_special_gear.gd
godot --headless --path . --script res://tools/check_chapter_two.gd
godot --headless --path . --script res://tools/check_march_assist.gd
godot --headless --path . --script res://tools/check_battle_drops.gd
godot --headless --path . --script res://tools/check_time_rift.gd -- --all-rosters
godot --headless --path . --script res://tools/check_time_rift.gd -- --hant
godot --headless --path . --script res://tools/check_wu_campaign.gd
```

无限信检查会从郑玄的信开始验证原件交接、各处回信、拒绝后重邀、队伍名额与存读档。`--all-rosters` 另测柴桑三人依次入队和其他十一人分别取舍的 8,192 种组合。`--hant` 用繁体界面复查。第四、五、六章脚本可加 `-- --rift` 验证相关主线分支。

建议使用独立测试用户目录运行检查，避免测试写入日常使用的设置和进度。章节脚本从 `check_chapter_one.gd` 到 `check_chapter_six.gd`，会设置剧情起点或队伍状态，适合回归验证。各检查包含交叉场景，不能将断言数视为独立的通关次数。

其余检查按用途放在 `tools/battle/`、`tools/world/`、`tools/story/`、`tools/audio/`、`tools/ui/` 和 `tools/rendering/`。例如，修改敌方决策后可以用日版的指令样本复测。

```sh
godot --headless --path . --script res://tools/battle/check_jp_orders.gd -- --jp-rev1
godot --headless --path . --script res://tools/battle/check_damage_chain.gd
godot --headless --path . --script res://tools/battle/check_battle_modifiers.gd
```

`tools/fixtures/` 里有战斗、阵法、行军和训练的输入与预期结果，打包时不带进游戏。部分逐帧对照脚本还会读本地的 `build/fc2-run/` 记录。仓库不附这些外部记录，运行游戏和上面的检查都用不到它们。

## 掌机画面检查

用图形窗口依次检查十组分辨率，覆盖 1∶1、4∶3、3∶2、16∶10 和 16∶9。脚本会核对行军和战斗人物原帧、对白、武将间距、满兵力条宽度，以及直接点选武将无效、用方向键和 A 键选将有效。加 `--output` 可保存原尺寸截图。

```sh
godot --path . --script res://tools/ui/check_handheld_view.gd -- --output=res://build/handheld/desktop
godot --path . --script res://tools/ui/check_handheld_view.gd -- --phone-view --output=res://build/handheld/mobile
godot --path . --rendering-driver opengl3_angle --script res://tools/ui/check_handheld_view.gd -- --output=res://build/handheld/angle
```

第二条命令在电脑上模拟移动端渲染。第三条用于 Windows 的 Direct3D 11 兼容模式，正俯视地图会根据场景选用分区材质，避免超过 16 个纹理单元。检查结束后，还要确认日志里没有着色器编译或链接错误。掌机上的显示缩放和触控手感需要在设备上另行确认。

## 修改资源

把源文件和同名的 `.import` 一起提交。脚本与着色器的 `.uid` 也要保留。`.godot/` 是本地导入缓存，在新机器上由编辑器生成。

- 在 `data/maps/index.json` 里按地图编号找图。一张图集可能供几座城使用。地形、遮挡和动画图按 `Image` 导入，部分通道存放格子编号，修改时保留透明像素的颜色值。
- 人物头像和行走图在 `assets/characters/`。战斗背景在 `assets/battle/`，沿用原文件的无损压缩和多级渐远纹理设置。
- 音乐按 `data/audio/bgm.json` 中的采样位置循环。替换 Ogg 后，在导入面板同步调整循环开关和起点。音效保留 WAV 原始采样。

运行 `check_resources.gd` 可以检查地图引用、图像像素、音频循环点和数据表。需要观察地图动画时运行带窗口的检查，例如 `godot --path . --script res://tools/world/check_map_motion.gd`。

## Windows x64

在 Godot 的“项目 → 导出”中选择 `Windows 1.0.3` 即可生成程序和同名 PCK。从命令行导出前，请先创建 `build/` 目录。

```sh
godot --headless --path . --export-release "Windows 1.0.3" build/game.exe
```

要生成附带说明和许可文件的压缩包，使用 Python 3.11 或更高版本运行打包脚本。

```powershell
python tools/build_windows.py --godot godot
```

脚本按 `project.godot` 中的版本选择预设。导出后，它从独立目录挂载 PCK，对照工程源文件检查资源，最后校验 ZIP 中的每个文件。正式输出在 `build/发布/`，加 `--candidate` 可单独生成到 `build/candidate/`。分发时将 EXE 和同名 PCK 放在一起。

## 安卓 ARM64

使用 Windows、PowerShell、OpenJDK、Android SDK 和 Build Tools 36.1.0。在 Godot 编辑器设置里配置 Android SDK 和 Java SDK 路径，并安装相同版本的安卓导出模板。

```powershell
# 仅在首次构建自己的应用且还没有签名密钥时使用
./tools/build_android.ps1 -Godot godot -Sdk $env:ANDROID_HOME -Jdk $env:JAVA_HOME -CreateSigningKey

# 后续版本复用原密钥
./tools/build_android.ps1 -Godot godot -Sdk $env:ANDROID_HOME -Jdk $env:JAVA_HOME
```

脚本先导出未签名 APK，再用本地证书签名，验证 APK 签名、16 KB 对齐、包名、版本及 ARM64 架构。输出位于 `build/android/`。直接从编辑器导出的未签名文件不能安装。

签名材料保存在当前用户的 `.android/TunShiTianDi2/` 中，口令由 Windows DPAPI 保护。请单独安全备份密钥，确保有可恢复的口令。不要将密钥或解密后的口令提交到仓库。自行构建的 APK 使用自己的签名，不能直接覆盖安装其他签名的同包名应用。

## Linux 与掌机 PortMaster

Linux 包与掌机移植包共用同一份资源。需要 Godot 4.8 标准版和同版本导出模板，`export_presets.cfg` 里已提供 `Linux x86_64` 与 `Linux arm64` 预设。`arm64` 使用官方导出模板（要求 glibc 2.34 以上，面向 H700 等 ARMv8.0-A 掌机）；`x86_64` 使用自建的 SSE2 基线模板（要求 glibc 2.35 以上，不含 AVX/BMI/POPCNT/AES-NI，Haswell 之前的老 CPU 也能运行）。

```sh
godot --headless --path . --import

# arm64 与 PortMaster
./tools/export_linux.sh arm64 --versioned        # build/linux-arm64/ + 发行 zip
./tools/linux/ports/build_portmaster.sh          # build/TunShiTianDi2.zip + .sha256

# x86_64 基线模板（只需首次重建，或用容器在 Ubuntu 22.04 里构建）
./tools/build_linux_template.sh --install --container
./tools/export_linux.sh x86_64 --versioned       # build/linux-x86_64/ + 发行 zip
./tools/build_appimage.sh                        # build/TunShiTianDi2-HD2D-v*-Linux-x86_64.AppImage + .sha256
```

`export_linux.sh` 每次导出都会用 `tools/check_linux_abi.py` 校验指令集和 glibc 下限，不通过就中断。`build_appimage.sh` 生成的 AppImage 默认沿用系统 XDG 数据目录（`~/.local/share/godot/app_userdata/...`）；在 AppImage 同目录放一个同名 `.portable` 空文件（如 `TunShiTianDi2-HD2D-v1.0.3-Linux-x86_64.AppImage.portable`）即可把存档和配置改存到旁边的 `data/` 与 `config/`。

PortMaster 包面向无 X 显示的掌机固件（muOS / Knulli / Batocera / ROCKNIX / ZyperOS 等），通过 PortMaster 的 WestonPack 0.2 运行库显示，移植脚本和运行时说明见 `tools/linux/ports/README.md`。

GitHub Actions 拆成两个工作流，都支持手动 `workflow_dispatch` 和推送 `v*` tag 触发：

- `.github/workflows/linux-arm64.yml`：安装 Godot 4.8 与导出模板，导出 arm64 并打 PortMaster zip
- `.github/workflows/linux-x86_64.yml`：缓存或重建 SSE2 基线模板，导出 x86_64 并打 AppImage

产物上传到 Actions artifact，tag 触发时附加到对应的 GitHub Release。

## 文件校验

发布页为每个安装包附有同名 `.sha256` 文件。Windows 可用 `Get-FileHash -Algorithm SHA256 文件名`，Linux 可在下载目录使用 `sha256sum -c 文件名.sha256`。核对结果与对应文件第一列的 64 位十六进制值。
