《吞食天地 II · 诸葛孔明传》原版AI版（作者分支 original-fc-ai，基于 1.1.1 多平台构建）。

- 同步上游 1.1.0 / 1.1.1：计策提示与图鉴、战斗反馈、低透视城池修正等。

- 敌军指令：野战、剧情战、攻城战和最终战均使用 FC 日版决策表（默认「原版」）。
- 新增设置：游戏辅助 → 敌方AI，默认为「原版」，可切换到「强化」体验评分式协同 AI。
- Windows x64：解压 zip 后运行 exe，保留同名 .pck。
- macOS universal：解压 zip 得到 .app（ad-hoc 签名，首次运行需在“系统设置 → 隐私与安全性”中允许，或执行 `xattr -dr com.apple.quarantine 吞食天地*.app`）。
- Linux x86_64：AppImage（chmod +x 后运行；同目录放置同名 `.portable` 文件可启用便携模式）及 zip。
- Linux arm64：zip（glibc 2.34+，ARMv8.0-A）。
- PortMaster 掌机包：`TunShiTianDi2.zip`（aarch64，需 WestonPack 0.2 运行库，安装到 ports/tunshitiandi2）。
- Android ARM64：自签名 APK，与上游正式版签名不同，覆盖安装前需先卸载旧版；版本码 10006。
