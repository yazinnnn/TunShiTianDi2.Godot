#!/usr/bin/env bash
# Linux/CI 构建并签名 Android ARM64 安装包（对应 tools/build_android.ps1）。
#
# 需要：Godot 4.8 + 同版本导出模板、OpenJDK（JAVA_HOME）、Android SDK（ANDROID_HOME）
# 以及 Build Tools 36.1.0。签名密钥默认读取 tools/signing/android-fork-release.p12。
set -euo pipefail

GODOT="${GODOT:-godot}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(sed -n 's/^config\/version="\([0-9.]*\)".*/\1/p' "$ROOT/project.godot" | head -1)"
TAG="$VERSION"
case "$VERSION" in
    *.*.*) ;;
    *) TAG="$VERSION.0" ;;
esac
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
JDK="${JAVA_HOME:-}"
BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-$SDK/build-tools/36.1.0}"
KEYSTORE="${ANDROID_KEYSTORE:-$ROOT/tools/signing/android-fork-release.p12}"
KEYSTORE_PASS="${ANDROID_KEYSTORE_PASS:-tunshitiandi2-fork}"
KEY_ALIAS="${ANDROID_KEY_ALIAS:-release}"

[ -n "$SDK" ] || { echo "缺少 ANDROID_HOME" >&2; exit 1; }
JAVA_BIN="$JDK/bin/java"
[ -x "$JAVA_BIN" ] || JAVA_BIN="$(command -v java || true)"
[ -n "$JAVA_BIN" ] || { echo "缺少 java（请设置 JAVA_HOME）" >&2; exit 1; }
SIGNER="$BUILD_TOOLS/lib/apksigner.jar"
ALIGN="$BUILD_TOOLS/zipalign"
AAPT="$BUILD_TOOLS/aapt"
for f in "$SIGNER" "$ALIGN" "$AAPT" "$KEYSTORE"; do
    [ -f "$f" ] || { echo "缺少构建依赖：$f" >&2; exit 1; }
done

OUT="$ROOT/build/android"
PACKAGE="TunShiTianDi2-OriginalAI-v${TAG}-Android-arm64.apk"
mkdir -p "$OUT"
cd "$OUT"
rm -f unsigned.apk aligned.apk signed.apk "$PACKAGE" "$PACKAGE.sha256" export.log verify.log badging.txt

echo "==> 导出 Android $VERSION arm64"
if ! "$GODOT" --headless --path "$ROOT" --export-release "Android $VERSION arm64" "$OUT/unsigned.apk" > export.log 2>&1; then
    cat export.log >&2
    echo "Godot 导出失败，请检查 export.log、Android SDK 路径和 4.8 模板。" >&2
    exit 1
fi
if [ ! -f unsigned.apk ] || grep -q "ERROR:" export.log; then
    cat export.log >&2
    echo "Godot 导出失败，请检查 export.log、Android SDK 路径和 4.8 模板。" >&2
    exit 1
fi

echo "==> 对齐并签名"
"$ALIGN" -P 16 -f 4 unsigned.apk aligned.apk
"$JAVA_BIN" -jar "$SIGNER" sign --ks "$KEYSTORE" --ks-key-alias "$KEY_ALIAS" \
    --ks-pass "pass:$KEYSTORE_PASS" --v4-signing-enabled false \
    --out signed.apk aligned.apk

echo "==> 校验签名、对齐与包信息"
"$JAVA_BIN" -jar "$SIGNER" verify --verbose --print-certs signed.apk > verify.log
"$ALIGN" -c -P 16 4 signed.apk
"$AAPT" dump badging signed.apk > badging.txt
if grep -q '^application-debuggable' badging.txt; then
    echo "APK 不应为 debuggable" >&2
    exit 1
fi
if ! grep -Eq "^package: name='com\.quantumlinks\.tunshitiandi2'.*versionName='$VERSION'" badging.txt; then
    echo "Android 包名或版本不符：$(grep '^package:' badging.txt)" >&2
    exit 1
fi
native_code="$(grep '^native-code:' badging.txt || true)"
if ! printf '%s\n' "$native_code" | grep -Eq "native-code:[[:space:]]+'arm64-v8a'[[:space:]]*$"; then
    echo "期望仅含 arm64-v8a 的 APK，aapt 报告：$native_code" >&2
    exit 1
fi

cp signed.apk "$PACKAGE"
rm -f unsigned.apk aligned.apk signed.apk
sha256sum "$PACKAGE" > "$PACKAGE.sha256"
echo "Verified $OUT/$PACKAGE"
cat "$PACKAGE.sha256"
