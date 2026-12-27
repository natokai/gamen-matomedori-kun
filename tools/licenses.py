"""同梱した部品のライセンスを、1つのファイルにまとめる（DSN-0170）。漏れがあれば失敗し、ビルドを止める。

止めるのは、調べていない部品か版が入ったとき、部品が示す文が見つからないとき、どの部品のものか分からない
ファイルが入ったときの3つ。
"""

import csv
import gzip
import platform
import re
import sys
import zipfile
from email.parser import HeaderParser
from html.parser import HTMLParser
from pathlib import Path

LINE = "=" * 78
ROOT = Path(__file__).parents[1]
EXTRA = ROOT / "licenses" / "bundled"  # 部品が文を示していないので、配布元から取ったもの

APP = "画面まとめ撮りクン"
BASED_ON = "画面まとめ撮りクンが元にしたコード"
PYTHON = "Python 3.14.11"
MODELS = "文字の認識用のデータ（PP-OCRv6 small）"
MICROSOFT = "Microsoft Visual C++ の実行用の部品"
FLUTTER = "Flutterと、その中の部品"
ICONS = "Material Icons（アイコンのフォント）"

# 調べ終えた部品と、その中に組み込まれていて、部品が文を示していないもの。
# 部品や版を変えるときは、組み込まれたものを調べ直してから、ここを直す
REVIEWED = {
    "comtypes 1.5.1": [],
    "dxcam 0.3.0": [],
    "numpy 2.5.5": [],
    "onnxruntime 1.32.0": [],
    "opencv-python-headless 5.1.0.95": [
        "OpenCV-Annoy.txt",
        "OpenCV-chi_table.txt",
        "OpenCV-DLPack.txt",
        "OpenCV-HarfBuzz.txt",
        "OpenCV-ITT.txt",
        "OpenCV-OpenCL.txt",
        "OpenCV-Rubik.txt",
        "OpenCV-SoftFloat.txt",
    ],
    "pikepdf 10.19.0": ["nanobind.txt", "robin-map.txt"],
}

# 組み込まれたもののうち、ソースの入手先を伝えるよう求めるもの（MPL-2.0）。
# 部品やFlutterの版を変えるときは、その版が使うソースに合わせて直す
SOURCES = {
    "onnxruntime 1.32.0": "Eigen（MPL-2.0）のソース: "
    "https://github.com/eigen-mirror/eigen/archive/bc3b39870ecb690a623a3f49149a358b95c5781d.zip",
    FLUTTER: "fallback_root_certificates（MPL-2.0）のソース: "
    "https://github.com/dart-lang/sdk/tree/3.11.1/third_party/fallback_root_certificates",
}

# 部品のフォルダ（site-packages）の外にあるファイルと、その利用条件を載せる節
FILES = {
    APP: ["screen_capture_binder.exe", "data/app.so", "はじめに.txt", "engine/**/*.py"],
    PYTHON: [
        *(f"python/{name}" for name in ("LICENSE.txt", "python.exe", "pythonw.exe", "python3.dll", "python314.dll")),
        *(
            f"python/DLLs/{name}.pyd"
            for name in (
                *("_asyncio", "_bz2", "_ctypes", "_decimal", "_elementtree", "_lzma", "_multiprocessing"),
                *("_overlapped", "_queue", "_remote_debugging", "_socket", "_tkinter", "_uuid", "_wmi", "_zoneinfo"),
                *("_zstd", "pyexpat", "select", "unicodedata", "winsound"),
            )
        ),
        "python/DLLs/libffi-8.dll",
        "python/DLLs/python.cat",
        "python/Lib/**/*",
    ],
    "Tcl 9.0": [f"python/DLLs/{name}" for name in ("tcl90.dll", "libtommath.dll", "zlib1.dll")],
    "Tk 9.0": ["python/DLLs/tcl9tk90.dll"],
    MODELS: ["models/PP-OCRv6_det_small.onnx", "models/PP-OCRv6_rec_small.onnx"],
    MICROSOFT: [
        *("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"),
        *(f"python/{name}.dll" for name in ("msvcp140", "msvcp140_1", "vcomp140", "vcruntime140", "vcruntime140_1")),
    ],
    FLUTTER: [
        "flutter_windows.dll",
        "data/icudtl.dat",
        *(
            f"data/flutter_assets/{name}"
            for name in ("AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json", "NOTICES.Z")
        ),
        "data/flutter_assets/shaders/*.frag",
    ],
    ICONS: ["data/flutter_assets/fonts/MaterialIcons-Regular.otf"],
}
PROGRAMS = {".dll", ".exe", ".pyd", ".so"}  # Pythonの標準のフォルダには、ないはずのもの


class _Text(HTMLParser):
    """説明書のページから、見出しより後の文章だけを取り出す。"""

    def __init__(self) -> None:
        super().__init__()
        self.parts: list[str] = []
        self._started = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if ("id", "licenses-and-acknowledgements-for-incorporated-software") in attrs:
            self._started = True

    def handle_data(self, data: str) -> None:
        if self._started:
            self.parts.append(data)


def _read(path: Path) -> str:
    return path.read_text("utf-8", errors="replace").strip()


def packages(original: Path, bundled: Path) -> list[tuple[str, str]]:
    """部品ごとの文。コピーで欠けることがあるので、文は元のフォルダから読む。"""
    found = []
    for info in sorted(bundled.glob("*.dist-info")):
        meta = HeaderParser().parsestr(_read(info / "METADATA"))
        name = f"{meta['Name']} {meta['Version']}"
        if name not in REVIEWED:
            raise SystemExit(
                f"{name} の利用条件は、まだ調べていません。使うなら、調べてから tools/licenses.py に加えてください。"
                "前の部品が残っているなら、取得した部品をすべて消して、tools/setup.ps1 からやり直してください"
            )
        source = original / info.name
        files = {
            path
            for path in source.rglob("*")
            if path.is_file() and (path.is_relative_to(source / "licenses") or "LICENSE" in path.name.upper())
        }
        for listed in meta.get_all("License-File", []):
            places = [path for path in (source / "licenses" / listed, source / listed) if path.is_file()]
            if not places:
                raise SystemExit(f"{name} が示す {listed} が見つかりません")
            files.add(places[0])
        if not files:  # 部品のフォルダの中に置くものもある（onnxruntime）
            inside = original / meta["Name"]
            files = {inside / "LICENSE", inside / "ThirdPartyNotices.txt"}
            if not all(path.is_file() for path in files):
                raise SystemExit(f"{name} のライセンスが見つかりません")
        kind = meta["License-Expression"] or meta["License"]
        links = [link.split(",", 1)[1].strip() for link in meta.get_all("Project-URL", [])]
        page = f"元のプログラム: https://pypi.org/project/{meta['Name']}/{meta['Version']}/"
        related = ["関連する場所: " + "、".join(links)] if links else []
        source_page = [SOURCES[name]] if name in SOURCES else []
        head = "\n".join([f"利用条件: {kind}", page, *related, *source_page])
        texts = [
            f"--- {path.relative_to(source if path.is_relative_to(source) else original).as_posix()}\n\n{_read(path)}"
            for path in sorted(files)
        ]
        texts += [f"--- 中に組み込まれたもの: {Path(extra).stem}\n\n{_read(EXTRA / extra)}" for extra in REVIEWED[name]]
        found.append((name, "\n\n".join([head, *texts])))
    if missing := REVIEWED.keys() - {name for name, _ in found}:
        raise SystemExit(f"同梱するはずの部品がありません: {'、'.join(sorted(missing))}")
    return found


def check_files(app: Path, target: Path) -> None:
    """同梱したファイルが、どれも、利用条件を載せる部品のものだと確かめる。"""
    site = app / "python" / "Lib" / "site-packages"
    known = {site / "README.txt"}  # Pythonに付くもの
    for record in site.glob("*.dist-info/RECORD"):
        known |= {site / row[0] for row in csv.reader(_read(record).splitlines())}
    for patterns in FILES.values():
        for pattern in patterns:
            found = {path for path in app.glob(pattern) if path.is_file() and not path.is_relative_to(site)}
            if not found:
                raise SystemExit(f"同梱するはずのファイルがありません: {pattern}")
            if pattern == "python/Lib/**/*":
                found = {path for path in found if path.suffix.lower() not in PROGRAMS}
            known |= found
    unknown = {path for path in app.rglob("*") if path.is_file()} - known - {target}
    if unknown:
        names = "\n".join(sorted(path.relative_to(app).as_posix() for path in unknown)[:20])
        raise SystemExit(f"どの部品のものか分からないファイルが {len(unknown)} 個あります。\n{names}")


def _python(runtime: Path) -> list[tuple[str, str]]:
    page = _Text()
    page.feed(_read(runtime / "Doc" / "html" / "license.html"))
    inside = re.sub(r"\n{3,}", "\n\n", "".join(page.parts)).strip()
    if "expat" not in inside:
        raise SystemExit("Pythonの中の部品のライセンスを読み取れません")
    if f"Python {platform.python_version()}" != PYTHON:
        raise SystemExit("Pythonの版が変わりました。中の部品の利用条件を調べ直してください")
    note = "XZ Utils（liblzma）は、著作権が放棄されています（パブリックドメイン）。"
    hacl = f"--- 中に組み込まれたもの: HACL*\n\n{_read(EXTRA / 'HACL.txt')}"
    found = [(PYTHON, _read(runtime / "LICENSE.txt")), ("Pythonの中の部品", f"{note}\n\n{inside}\n\n{hacl}")]
    for name, member in (("Tcl", "tcl90.dll"), ("Tk", "tcl9tk90.dll")):
        with zipfile.ZipFile(runtime / "DLLs" / member) as archive:
            text = archive.read(f"{name.lower()}_library/license.terms").decode("utf-8")
        if name == "Tcl":
            text += "\nLibTomMathは、著作権が放棄されています（Unlicense）。zlibの文は「Pythonの中の部品」です。"
        found.append((f"{name} 9.0", text.strip()))
    return found


def _models(folder: Path) -> tuple[str, str]:
    names = "、".join(path.name for path in sorted(folder.glob("*.onnx")))
    head = (
        f"{names}\n利用条件: Apache-2.0。中身は変えていません。\n"
        "PaddleOCRのPP-OCRv6の認識用のデータを、RapidOCRがONNXの形にしたものです。\n"
        "元: https://pypi.org/project/rapidocr/3.10.1/"
    )
    texts = [f"--- {name}\n\n{_read(folder / name)}" for name in ("LICENSE", "MODEL_LICENSES.md")]
    return MODELS, "\n\n".join([head, *texts])


def _app() -> list[tuple[str, str]]:
    ocr = (
        "engine/infrastructure/ocr.py の、文字の場所を探す、切り出す、文字に直す処理は、\n"
        "PaddleOCR と RapidOCR の処理を元に、変更したものです（Apache-2.0）。\n"
        "Copyright (c) 2020 PaddlePaddle Authors. All Rights Reserved.\n"
        "Copyright (c) 2021 RapidOCR Authors. All rights reserved.\n"
        "元: https://github.com/PaddlePaddle/PaddleOCR 、https://github.com/RapidAI/RapidOCR"
    )
    window = (
        "screen_capture_binder.exe は、Flutterのプロジェクトのひな形を元に、変更したものです（BSD-3-Clause）。\n"
        "元: https://github.com/flutter/flutter"
    )
    licenses = ROOT / "licenses"
    based_on = [ocr, _read(licenses / "RapidOCR.txt"), window, _read(licenses / "Flutter.txt")]
    return [(APP, _read(ROOT / "LICENSE")), (BASED_ON, "\n\n".join(based_on))]


def microsoft(app: Path) -> tuple[str, str]:
    """NumPyとpikepdfの配布物は、名前を変えたものを自分用に持つので、配る形にあるものをすべて挙げる。"""
    names = sorted({path.name for kind in ("msvcp", "vcruntime", "vcomp") for path in app.rglob(f"{kind}*.dll")})
    return MICROSOFT, (
        f"{'、'.join(names)}\n"
        "Copyright (C) Microsoft Corporation.\n"
        "Visual Studioの利用条件が認める、再配布できる部品として同梱しています。\n"
        "名前に「-」と英数字が続くものは、NumPyとpikepdfの配布物に入っているものです。"
    )


def _icons() -> tuple[str, str]:
    head = (
        "Copyright 2019 Google LLC. All Rights Reserved.\n"
        "元: https://github.com/google/material-design-icons\n"
        "Flutter 3.41.4に付くフォントから、使うアイコンだけを残したものです。Flutterが示す利用条件は、次のとおりです。"
    )
    return ICONS, f"{head}\n\n{_read(EXTRA / 'MaterialIcons.txt')}"


def main(runtime: Path, models: Path, app: Path, target: Path) -> None:
    check_files(app, target)
    site = Path("Lib") / "site-packages"
    notices = gzip.decompress((app / "data" / "flutter_assets" / "NOTICES.Z").read_bytes()).decode("utf-8")
    parts = [
        *_app(),
        *_python(runtime),
        *packages(runtime / site, app / "python" / site),
        _models(models),
        microsoft(app),
        _icons(),
        (FLUTTER, f"{SOURCES[FLUTTER]}\n\n{notices.strip()}"),
    ]
    if missing := FILES.keys() - {name for name, _ in parts}:
        raise SystemExit(f"利用条件を載せていません: {'、'.join(sorted(missing))}")
    names = "\n".join(f"- {name}" for name, _ in parts)
    text = f"画面まとめ撮りクン が使っている部品と、その利用条件\n\n{names}\n"
    text += "".join(f"\n{LINE}\n{name}\n{LINE}\n\n{body}\n" for name, body in parts)
    target.write_text(text, "utf-8-sig", newline="\r\n")


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))
