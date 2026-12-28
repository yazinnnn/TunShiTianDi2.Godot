"""按工程版本构建 Windows 包，保留历史发行包和玩家存档。"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]


def project_version() -> str:
    config = (ROOT / "project.godot").read_text(encoding="utf-8")
    value = re.search(r'^config/version="([0-9]+(?:\.[0-9]+)+(?:beta[0-9]+)?)"$', config, re.M)
    if not value:
        raise ValueError("未找到有效的工程版本号")
    return value[1]


VERSION = project_version()
PRESET = f"Windows {VERSION}"
STEM = f"吞食天地2诸葛孔明传-{VERSION}"
TAG = VERSION + (".0" if VERSION.count(".") == 1 and "beta" not in VERSION else "")
ARCHIVE = f"TunShiTianDi2-HD2D-v{TAG}-Windows-x64.zip"
CONTENTS = (STEM + ".exe", STEM + ".pck", "说明.txt", "字体许可.txt", "第三方声明.txt")

README = f"""吞食天地 II · 诸葛孔明传    {VERSION}
Windows 64 位

解压整个文件夹后，运行 {STEM}.exe。
请将同名的 .pck 文件与程序放在一起。
在“设置 → 画面设置”中关闭全屏后，拖动窗口边框或四角可调整大小，双击标题栏可最大化或还原。

方向键或 W A S D 移动，Z 或回车确认，X 返回。
在“设置 → 游戏辅助 → 行军加速”开关双倍行军，默认关闭。F1 隐藏或恢复触控按键。
在“设置 → 画面设置 → 虚拟摇杆样式”选择隐藏、圆盘或十字键。
触屏上隐藏后可用双指同时触屏恢复。
在“设置 → 画面设置 → 虚拟按键布局”分别拖动方向键、A 键和 B 键。
拖动选中框的角、双指缩放或使用滑杆和加减键调整大小，点“保存”后生效。
对白和选项出现时按键保持原位。要恢复原布局，点“恢复默认”后再保存。
默认使用简体中文和像素字体。进入“设置 → 常用设置 → 语言”可切换正體中文。
画面、字体、音量和按键可在“设置”里调整。

正常战速下，双方普攻在受击动作结束后就显示兵损。长按确认键或触屏 A 键可连续阅读对白。
商店卖出同一格物品时，左右调整数量，长按快调。数量为 1 时按左可以选到最多。
编成所和东征营地调回武将时，装备与背包道具会放回辎重。归队时自动穿戴最强装备。
战斗中选“部将”，再选敌人，可以查看全歼获胜时的掉落物品和概率。
胜利后直接进入剧情的战斗没有掉落预览。限时收兵不发放普通战利品。
左右切换同队部将。前排有掉落后，后排就不再判定，页面数值已经计入这一点。
北伐全队掉落只在全员普通掉落落空时判定，整场随机掉落最多一件。
传国玉玺收在“重要物品”中，拿到后全队生效，无须装备。
部将页标有“玉玺×2”时，各项概率已经翻倍，包括北伐的全队额外掉落。

通关后，先保存记录，再从“读取记录”读入通关档。
刘备会在洛阳大殿交代后续剧情。如暂不出发，可找殿东军士再领军令。
灭吴之战从洛阳步行出发。打开行军菜单可查看地点和方向，走到渡口自动乘船。
行军菜单可“记录”或“回朝”。下次读入同一通关档，可从上次记录处继续。

覆盖记录时默认选中“取消”，向下选“确定”再按确认键即可覆盖。
有存档时，主菜单第三项显示“删除存档”。删除会同时清除该槽位的备份。
更新游戏时，请保留整个 fc2 文件夹，包括 records 里的 .sav、.bak 和 .wu.a、.wu.b 文件。若程序旁没有该文件夹，
原存档通常在 %APPDATA%\\Godot\\app_userdata\\诸葛孔明传 · 地图预览\\fc2\\records。
"""


def sha256(path: Path) -> str:
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def build(godot: str, work: Path) -> Path:
    if f'config/version="{VERSION}"' not in (ROOT / "project.godot").read_text(encoding="utf-8"):
        raise ValueError("工程版本与 Windows 发行版本不一致")
    executable = work / (STEM + ".exe")
    log = work.parent / (f"{VERSION}-export.log" if work.parent.name == "发布" else "export.log")
    with log.open("wb") as output:
        result = subprocess.run(
            [godot, "--headless", "--path", str(ROOT), "--export-release", PRESET, str(executable)],
            cwd=ROOT, stdout=output, stderr=subprocess.STDOUT, check=False,
        )
    messages = log.read_text(encoding="utf-8", errors="replace")
    if result.returncode or "ERROR:" in messages or not executable.is_file():
        raise RuntimeError(f"Godot 导出失败，请检查 {log}")
    return executable


def verify_pack(godot: str, pack: Path) -> None:
    # 只在导出目录运行，避免 FileAccess 从工程目录补读漏打的文件。
    script = ROOT / "tools/check_resources.gd"
    command = [
        godot, "--headless", "--path", str(pack.parent), "--main-pack", str(pack),
        "--script", str(script), "--", f"--source={ROOT}",
    ]
    result = subprocess.run(command, cwd=pack.parent, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = result.stdout.decode("utf-8", errors="replace")
    print(output, end="")
    if result.returncode or "ERROR:" in output or "RESOURCES " not in output:
        raise RuntimeError("导出包资源检查失败")


def archive_version(folder: Path, target: Path):
    with ZipFile(target, "x", ZIP_DEFLATED, compresslevel=6) as archive:
        for filename in CONTENTS:
            archive.write(folder / filename, STEM + "/" + filename)
    with ZipFile(target, "r") as archive:
        if archive.testzip() is not None or len(archive.infolist()) != len(CONTENTS):
            raise ValueError("压缩包完整性校验失败")
        for name in CONTENTS:
            with archive.open(STEM + "/" + name) as file:
                if hashlib.file_digest(file, "sha256").hexdigest() != sha256(folder / name):
                    raise ValueError(f"解压复核失败 {name}")


def package(godot: str, destination: Path):
    destination.mkdir(exist_ok=True, parents=True)
    product = destination / VERSION
    product.mkdir(exist_ok=True)
    if product.resolve().parent != destination.resolve():
        raise ValueError(f"目标文件夹指向了其他路径 {product}")
    # 每次都从干净的临时目录开始。验证成功前不动在用的发行文件。
    with tempfile.TemporaryDirectory(dir=destination, prefix=".pack-") as scratch:
        work = Path(scratch).resolve()
        if work.parent != destination.resolve():
            raise ValueError("临时目录不在输出目录中")
        source = build(godot, work)
        result = work / "ready"
        result.mkdir()
        pack = source.with_suffix(".pck")
        verify_pack(godot, pack)
        shutil.copyfile(pack, result / pack.name)
        shutil.copyfile(source, result / source.name)
        shutil.copyfile(ROOT / "assets/fonts/pixel-sources.txt", result / "字体许可.txt")
        (result / "说明.txt").write_text(README, encoding="utf-8-sig")
        notes = [
            ROOT / "THIRD_PARTY.md",
            ROOT / "LICENSE",
            ROOT / "licenses/Godot-LICENSE.txt",
            ROOT / "licenses/Godot-COPYRIGHT.txt",
            ROOT / "licenses/OpenCC-LICENSE.txt",
            ROOT / "licenses/Fusion-Pixel-LICENSE.txt",
        ]
        (result / "第三方声明.txt").write_text("\n\n".join(p.read_text(encoding="utf-8") for p in notes), encoding="utf-8-sig")
        archive = work / ARCHIVE
        archive_version(result, archive)
        report = {"version": VERSION}
        report["sha256"] = {name: sha256(result / name) for name in CONTENTS}
        report["sha256"][ARCHIVE] = sha256(archive)
        audit = work / (f"{VERSION}-资源校验.json" if destination.name == "发布" else "资源校验.json")
        audit.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
        # 逐一替换白名单内的发行文件，绝不遍历或删除玩家目录。
        for name in CONTENTS:
            (result / name).replace(product / name)
        audit.replace(destination / audit.name)
        archive.replace(destination / ARCHIVE)
    print(destination / ARCHIVE)
    print(f"SHA-256 {report['sha256'][ARCHIVE]}")


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--godot", default="godot", help="Godot 4.8 控制台程序的路径")
    args.add_argument("--candidate", action="store_true", help="只生成待验收版本")
    options = args.parse_args()
    executable = shutil.which(options.godot)
    if not executable:
        args.error(f"找不到 Godot 程序 {options.godot}")
    package(str(Path(executable).resolve()), ROOT / "build" / ("candidate" if options.candidate else "发布"))
