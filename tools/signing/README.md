# Android 构建签名

`android-fork-release.p12` 是本仓库 GitHub Actions 构建 Android APK 使用的自签名证书（PKCS12）。

- 别名：`release`
- 口令：`tunshitiandi2-fork`
- 该证书由本仓库公开保存，仅用于让 CI 生成可直接安装的 APK；与上游作者发布包的签名不同。
- 与上游原版AI版使用相同包名 `com.quantumlinks.tunshitiandi2`。如果要安装本仓库构建的 APK，而设备上已装有其他签名（包括上游正式版）的同包名应用，需要先卸载旧版（会清除应用数据，请先备份存档）。
- 后续本仓库发布的 APK 使用同一把密钥，可在本仓库版本之间直接覆盖升级。
