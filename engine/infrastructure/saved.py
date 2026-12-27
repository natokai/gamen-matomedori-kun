"""書き出し先にある、保存したもの（DSN-0093）。読むだけで、何も書かない。"""

import re
from dataclasses import dataclass
from pathlib import Path

from domain.failure import Failure
from infrastructure.trash import move_to_trash

# 撮影の番号と、同じ撮影を何度目に書き出したかの番号が付くことがある
_NAME = re.compile(r"\d{4}-\d{2}-\d{2}_\d{6}(_\d+){0,2}")
_IMAGE = re.compile(r"\d{3,}\.png")


@dataclass(frozen=True)
class Saved:
    name: str
    images: list[str]  # 並べた順のファイルの名前
    pdf: bool  # アプリが付けた名前のPDFがあるか


class SavedStore:
    """今の書き出し先。アプリが作った名前のものだけを見る。"""

    def __init__(self, root: Path, chosen: bool) -> None:
        self.root = root
        self._chosen = chosen

    def all(self) -> list[Saved]:
        """新しい順の一覧。"""
        try:
            names = [entry.name for entry in self.root.iterdir() if _NAME.fullmatch(entry.name) and entry.is_dir()]
        except FileNotFoundError:
            if not self._chosen:
                return []  # 初期の場所は、初めて書き出すときに作る
            raise Failure("export_folder_unavailable", folder=str(self.root)) from None
        except OSError as error:
            raise Failure("export_folder_unavailable", folder=str(self.root)) from error
        found = (self._read(name) for name in sorted(names, reverse=True))
        return [saved for saved in found if saved.images or saved.pdf]

    def open(self, name: str) -> Saved:
        # 書き出し先の外を指す指定は受け付けない（DSN-0159）
        if not _NAME.fullmatch(name):
            raise Failure("invalid_args")
        saved = self._read(name)
        if not saved.images and not saved.pdf:
            raise Failure("saved_missing")
        return saved

    def delete(self, name: str) -> None:
        """書き出しのフォルダを、ごみ箱に移す。完全には消さない（FR-0092）。"""
        self.open(name)
        move_to_trash(self.root / name)

    def named_image(self, name: str, image: str) -> Path:
        if not _NAME.fullmatch(name) or not _IMAGE.fullmatch(image):
            raise Failure("invalid_args")
        return self.root / name / "画像" / image

    def _read(self, name: str) -> Saved:
        return Saved(name, self._images(name), (self.root / name / f"{name}.pdf").is_file())

    def _images(self, name: str) -> list[str]:
        try:
            names = [file.name for file in (self.root / name / "画像").iterdir() if _IMAGE.fullmatch(file.name)]
        except OSError:
            return []
        return sorted(names, key=lambda image: int(image[:-4]))


def latest_pdf(session: str, saved: list[Saved]) -> str | None:
    """この撮影から書き出したうち、PDFのある、いちばん新しいフォルダの名前。"""

    def numbers(name: str) -> list[int]:
        return [int(number) for number in name.removeprefix(session).split("_") if number]

    names = [s.name for s in saved if s.pdf and (s.name == session or s.name.startswith(f"{session}_"))]
    return max(names, key=numbers, default=None)
