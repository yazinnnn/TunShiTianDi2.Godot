#!/usr/bin/env bash
# 导出 Linux 构建（x86_64 + arm64）并打成发行 zip。
#
#   ./tools/export_linux.sh                    # 两个架构
#   ./tools/export_linux.sh x86_64             # 只导出一个架构
#   ./tools/export_linux.sh arm64 --versioned
#
# GODOT 可指向任意 Godot 4.8 标准版编辑器，需要安装同版本导出模板。
set -euo pipefail

GODOT="${GODOT:-godot}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(sed -n 's/^config\/version="\([0-9.]*\)".*/\1/p' "$ROOT/project.godot" | head -1)"
VERSIONED=0
ARCHES=()

for arg in "$@"; do
    case "$arg" in
        --versioned | -Versioned) VERSIONED=1 ;;
        x86_64 | arm64) ARCHES+=("$arg") ;;
        *) echo "未知参数：$arg（可用：x86_64 arm64 --versioned）" >&2; exit 2 ;;
    esac
done
[ ${#ARCHES[@]} -gt 0 ] || ARCHES=(x86_64 arm64)

preset_for() { [ "$1" = "x86_64" ] && echo "Linux x86_64" || echo "Linux arm64"; }
ext_for() { [ "$1" = "x86_64" ] && echo "x86_64" || echo "arm64"; }
# glibc 下限由构建模板的 glibc 决定：x86_64 模板在 Ubuntu 22.04 容器里编（glibc 2.35），
# arm64 用官方模板（2.34）。要支持更老的发行版，换更老的容器重编模板再覆盖这个值。
glibc_for() { [ "$1" = "x86_64" ] && echo "${MAX_GLIBC_X86_64:-2.35}" || echo "${MAX_GLIBC_ARM64:-2.34}"; }

for arch in "${ARCHES[@]}"; do
    preset="$(preset_for "$arch")"
    ext="$(ext_for "$arch")"
    folder="$ROOT/build/linux-$arch"
    binary="$folder/TunShiTianDi2.$ext"
    pack="$folder/TunShiTianDi2.pck"
    launcher="$folder/play-tunshitiandi2.sh"
    rm -rf "$folder"
    mkdir -p "$folder"

    echo "==> 导出 $preset"
    "$GODOT" --headless --path "$ROOT" --export-release "$preset" "$binary"
    if [ ! -f "$pack" ] || [ ! -f "$binary" ]; then
        echo "导出失败：$binary 或 $pack 缺失" >&2
        exit 1
    fi
    chmod +x "$binary"

    cat > "$launcher" <<EOF
#!/bin/sh
# 吞食天地 II · 诸葛孔明传 原版AI版 HD-2D · Linux $arch 启动脚本
cd "\$(dirname "\$0")" || exit 1
exec ./TunShiTianDi2.$ext "\$@"
EOF
    chmod +x "$launcher"

    # 校验目标 CPU 基线，避免把 x86-64-v3/v4 或 ARMv8.1+ 指令带进发行包。
    python3 "$ROOT/tools/check_linux_abi.py" "$binary" --arch "$arch" --max-glibc "$(glibc_for "$arch")"

    # 说明文档与许可随包分发，和 Windows 版保持一致；存档、截图和旧产物不进包。
    docs=(
        README.md LICENSE THIRD_PARTY.md
        docs/BUILD.md
    )
    if [ "$VERSIONED" = 1 ]; then
        archive="$ROOT/build/TunShiTianDi2-HD2D-v$VERSION-Linux-$arch.zip"
    else
        archive="$ROOT/build/TunShiTianDi2-HD2D-Linux-$arch.zip"
    fi
    rm -f "$archive"
    ( cd "$folder" && zip -q -9 "$archive" "$(basename "$binary")" "$(basename "$pack")" "$(basename "$launcher")" )
    for entry in "${docs[@]}"; do
        [ -f "$ROOT/$entry" ] || continue
        ( cd "$ROOT" && zip -q -9 "$archive" "$entry" )
    done
    if [ -d "$ROOT/licenses" ]; then
        for f in "$ROOT"/licenses/*; do
            [ -f "$f" ] || continue
            ( cd "$ROOT" && zip -q -9 "$archive" "${f#"$ROOT"/}" )
        done
    fi
    if [ "$VERSIONED" = 1 ]; then
        ( cd "$ROOT/build" && sha256sum "$(basename "$archive")" > "$(basename "$archive").sha256" )
    fi
    ls -l "$binary" "$pack" "$archive"
done
