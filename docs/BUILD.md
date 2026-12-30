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
```

无限信检查会从郑玄的信开始验证原件交接、各处回信、拒绝后重邀、队伍名额与存读档。`--all-rosters` 另测柴桑三人依次入队和其他十一人分别取舍的 8,192 种组合。`--hant` 用繁体界面复查。第四、五、六章脚本可加 `-- --rift` 验证相关主线分支。

建议使用独立测试用户目录运行检查，避免测试写入日常使用的设置和进度。章节脚本从 `check_chapter_one.gd` 到 `check_chapter_six.gd`，会设置剧情起点或队伍状态，适合回归验证。各检查包含交叉场景，不能将断言数视为独立的通关次数。

其余检查按用途放在 `tools/battle/`、`tools/world/`、`tools/story/`、`tools/audio/`、`tools/ui/` 和 `tools/rendering/`。例如，修改敌方决策后可以用日版的指令样本复测。

```sh
godot --headless --path . --script res://tools/battle/check_jp_orders.gd
godot --headless --path . --script res://tools/battle/check_enemy_ai.gd
godot --headless --path . --script res://tools/battle/check_battle_pacing.gd
godot --headless --path . --script res://tools/battle/check_damage_chain.gd
godot --headless --path . --script res://tools/battle/check_battle_modifiers.gd
```

`tools/fixtures/` 里有战斗、阵法、行军和训练的输入与预期结果，打包时不带进游戏。部分逐帧对照脚本还会读本地的 `build/fc2-run/` 记录。仓库不附这些外部记录，运行游戏和上面的检查都用不到它们。

## 原版AI版

默认启动即使用 FC 日版的敌军指令；设置 → 游戏辅助 → 敌方AI 可在「原版 / 强化」之间切换，默认「原版」。核对敌方出招无需附加参数。`--jp-rev1` 还会切换战报时序和北伐掉落规则，测试实际发行设置时请省略。

`check_chapter_four.gd` 覆盖赤壁会审、江夏出城、战败重试与旧档切换。`check_ending.gd` 验证在洛阳结束主线，通关档读入后不再出现出征选项。

```sh
godot --headless --path . --script res://tools/check_chapter_four.gd
godot --headless --path . --script res://tools/story/check_ending.gd
godot --headless --path . --script res://tools/audio/check_save_audio.gd
```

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

在 Godot 的“项目 → 导出”中选择 `Windows 1.1.1` 即可生成程序和同名 PCK。从命令行导出前，请先创建 `build/` 目录。

```sh
godot --headless --path . --export-release "Windows 1.1.1" build/game.exe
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

## 多平台自动构建（fork 分支）

本分支基于上游 `original-fc-ai`（1.1.1 原版AI版），在 `.github/workflows/` 中提供 6 个独立工作流，推送 `v*` tag 或手动 `workflow_dispatch` 触发。打包产物同时上传到 Actions artifact，tag 触发时附加到对应 GitHub Release。

| 工作流 | 平台 | 脚本 / 产物 |
| --- | --- | --- |
| `windows.yml` | Windows x64 | `python3 tools/build_windows.py --godot godot` → `build/dist/TunShiTianDi2-OriginalAI-v*-Windows-x64.zip` |
| `macos.yml` | macOS（universal） | `godot --headless --path . --export-release "macOS" ...zip` → `build/TunShiTianDi2-OriginalAI-v*-macOS-universal.zip`（ad-hoc 签名） |
| `linux-x86_64.yml` | Linux x86_64 | `tools/export_linux.sh x86_64 --versioned` + `tools/build_appimage.sh` → AppImage 和 zip（SSE2 基线模板，glibc 2.35） |
| `linux-arm64.yml` | Linux arm64 | `tools/export_linux.sh arm64 --versioned` → zip（glibc 2.34） |
| `portmaster.yml` | Linux arm64 掌机 | `tools/export_linux.sh arm64 --versioned` + `tools/linux/ports/build_portmaster.sh` → `build/TunShiTianDi2.zip` |
| `android.yml` | Android arm64 | 安装 OpenJDK 17、Android SDK 与 Build Tools 36.1.0，运行 `tools/build_android.sh` → 已签名 APK 与 `.sha256` |

Android 构建使用 `tools/signing/android-fork-release.p12` 自签名（与上游正式版签名不同，同包名覆盖安装前需先卸载旧版），详见 `tools/signing/README.md`。Linux/PortMaster 相关脚本见 `tools/linux/ports/README.md`。

## 文件校验

用 PowerShell 的 `Get-FileHash -Algorithm SHA256 文件名` 核对安装包。Windows 构建目录中附有资源校验 JSON，安卓构建目录中附有同名的 `.sha256` 文件。

## 行军与战斗界面回归

运行 `godot --headless --path . --script res://tools/ui/check_strategy_ui.gd` 核对连续回复、招魂、施计成功率、策返与群体落空。真实菜单按键在独立测试目录中执行。
