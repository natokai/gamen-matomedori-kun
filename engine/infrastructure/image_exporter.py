"""連番の画像にする（FR-0066）。"""

import shutil
from collections.abc import Callable, Sequence
from pathlib import Path


class ImageExporter:
    def write(self, images: Sequence[Path], folder: Path, name: str, on_page: Callable[[], None]) -> None:
        target = folder / "画像"
        target.mkdir()
        digits = max(3, len(str(len(images))))  # 名前の順と、並べた順を一致させる
        for number, path in enumerate(images, 1):
            shutil.copyfile(path, target / f"{number:0{digits}}.png")
            on_page()
