#!/bin/sh
# 打通用 PortMaster 移植包：build/TunShiTianDi2.zip + build/TunShiTianDi2.zip.sha256。
# 布局符合 Harbourmaster 安装约定：zip 根放入口脚本和元数据，tunshitiandi2/ 是数据目录。
# 用法：tools/linux/ports/build_portmaster.sh
set -eu

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="$ROOT/build/linux-arm64"
PORTSRC="$ROOT/tools/linux/ports"
STAGE="$ROOT/build/_portmaster"
OUT="$ROOT/build/TunShiTianDi2.zip"

[ -x "$SRC/TunShiTianDi2.arm64" ] || { echo "缺少 $SRC/TunShiTianDi2.arm64，先运行 tools/export_linux.sh arm64" >&2; exit 1; }
[ -f "$SRC/TunShiTianDi2.pck" ] || { echo "缺少 $SRC/TunShiTianDi2.pck，先运行 tools/export_linux.sh arm64" >&2; exit 1; }
command -v zip >/dev/null 2>&1 || { echo "缺少 zip" >&2; exit 1; }

rm -rf "$STAGE" "$OUT" "$OUT.sha256"
mkdir -p "$STAGE/tunshitiandi2/licenses"

cp "$PORTSRC/TunShiTianDi2.sh" "$STAGE/TunShiTianDi2.sh"
cp "$PORTSRC/port.json" "$STAGE/port.json"
cp "$PORTSRC/gameinfo.xml" "$STAGE/gameinfo.xml"
cp "$PORTSRC/README.md" "$STAGE/README.md"
cp "$PORTSRC/run_game.sh" "$STAGE/tunshitiandi2/run_game.sh"
cp "$PORTSRC/exit_hotkey.py" "$STAGE/tunshitiandi2/exit_hotkey.py"
cp "$PORTSRC/screenshot.jpg" "$STAGE/tunshitiandi2/screenshot.jpg"

# 引擎按「可执行文件同 basename 的 .pck」自动找包；PortMaster 规范要求二进制带 .aarch64 后缀。
cp "$SRC/TunShiTianDi2.arm64" "$STAGE/tunshitiandi2/tunshitiandi2.aarch64"
cp "$SRC/TunShiTianDi2.pck" "$STAGE/tunshitiandi2/tunshitiandi2.pck"

cp "$ROOT/LICENSE" "$STAGE/tunshitiandi2/licenses/LICENSE.txt"
cp "$ROOT/THIRD_PARTY.md" "$STAGE/tunshitiandi2/licenses/THIRD_PARTY.md"
if [ -d "$ROOT/licenses" ]; then
  for f in "$ROOT"/licenses/*; do
    [ -f "$f" ] && cp "$f" "$STAGE/tunshitiandi2/licenses/"
  done
fi

chmod 755 "$STAGE/TunShiTianDi2.sh" "$STAGE/tunshitiandi2/run_game.sh" "$STAGE/tunshitiandi2/tunshitiandi2.aarch64"

echo "==> 生成 $OUT"
( cd "$STAGE" && zip -qr9 "$OUT" . )
( cd "$ROOT/build" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" )
rm -rf "$STAGE"
ls -lh "$OUT" "$OUT.sha256"
