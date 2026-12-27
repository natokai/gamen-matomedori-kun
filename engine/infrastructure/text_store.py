"""読み取った文字の保存（DSN-0106）。画像の中身ごとに1つ。同じ画像なら、どこにあっても同じものを使う。"""

import hashlib
import json
import re
import threading
from collections.abc import Iterable
from pathlib import Path
from typing import Any

from domain.text import Line, Searchable
from infrastructure.files import write_file
from infrastructure.log import record

VERSION = 1  # 読み取り方を変えたら増やす。古いものは読み直す
INDEX = "索引.json"
_NAME = re.compile(r"[0-9a-f]{64}\.json")


class TextStore:
    """索引は、画像のファイルと中身の対応。変わっていない画像を、毎回読み直さないために持つ。"""

    def __init__(self, folder: Path) -> None:
        self._folder = folder
        self._lock = threading.Lock()
        self._index: dict[str, tuple[int, int, str]] | None = None  # 画像の場所 → 大きさ、更新した時刻、中身
        self._searchable: dict[str, Searchable] = {}
        self._written = ""  # 最後に書いた索引。変わらなければ書かない

    def key(self, image: Path) -> str:
        """画像の中身を表す名前。読めなければ OSError。"""
        stat = image.stat()
        with self._lock:
            known = self._load_index().get(str(image))
        if known is not None and known[:2] == (stat.st_size, stat.st_mtime_ns):
            return known[2]
        with image.open("rb") as file:
            key = hashlib.file_digest(file, "sha256").hexdigest()
        with self._lock:
            self._load_index()[str(image)] = (stat.st_size, stat.st_mtime_ns, key)
        return key

    def known_key(self, image: Path) -> str | None:
        """索引にあれば返す。画像は読まない。"""
        with self._lock:
            known = self._load_index().get(str(image))
        return None if known is None else known[2]

    def has(self, key: str) -> bool:
        return self._path(key).is_file()

    def write(self, key: str, lines: list[Line]) -> None:
        data = {
            "version": VERSION,
            "lines": [{"text": line.text, "corners": line.corners, "vertical": line.vertical} for line in lines],
        }
        write_file(self._path(key), json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))

    def read(self, key: str) -> list[Line] | None:
        """まだ読み取っていなければ None。壊れたものと古いものは消し、読み取り直す。"""
        path = self._path(key)
        try:
            data = json.loads(path.read_text("utf-8"))
            if data["version"] != VERSION:
                raise ValueError("version")
            return [_line(line) for line in data["lines"]]
        except FileNotFoundError:
            return None
        except (OSError, ValueError, KeyError, TypeError) as error:
            record("read_text", error)
            path.unlink(missing_ok=True)
            return None

    def searchable(self, key: str) -> Searchable | None:
        if key not in self._searchable:
            lines = self.read(key)
            if lines is None:
                return None
            self._searchable[key] = Searchable(lines)
        return self._searchable[key]

    def tidy(self, roots: Iterable[Path], images: Iterable[Path]) -> None:
        """roots の中で、もうない画像を索引から除く。どの画像のものでもなくなった文字は消す。

        roots の外（前の保存先など）は、今あるかどうかを確かめられないので残す。
        """
        now = {str(image) for image in images}
        folders = [str(root) + "\\" for root in roots]
        with self._lock:
            index = self._load_index()
            for path in [path for path in index if path not in now and path.startswith(tuple(folders))]:
                del index[path]
            used = {key for _, _, key in index.values()}
            data = {"version": VERSION, "images": index}
            text = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        if text != self._written:
            write_file(self._folder / INDEX, text.encode("utf-8"))
            self._written = text
        for file in self._folder.iterdir():
            if file.suffix == ".tmp" or (_NAME.fullmatch(file.name) and file.stem not in used):
                self._searchable.pop(file.stem, None)
                try:
                    file.unlink(missing_ok=True)
                except OSError as error:
                    record("tidy_text", error)  # ほかのプログラムが開いている。次に片付けるときに消す

    def _path(self, key: str) -> Path:
        return self._folder / f"{key}.json"

    def _load_index(self) -> dict[str, tuple[int, int, str]]:
        if self._index is None:
            self._index = {}
            try:
                data = json.loads((self._folder / INDEX).read_text("utf-8"))
                if data["version"] == VERSION:
                    self._index = {path: (int(a), int(b), str(key)) for path, (a, b, key) in data["images"].items()}
            except FileNotFoundError:
                pass
            except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
                record("text_index", error)  # 作り直せるので、空から始める
        return self._index


def _line(data: dict[str, Any]) -> Line:
    a, b, c, d = ((int(x), int(y)) for x, y in data["corners"])
    return Line(str(data["text"]), (a, b, c, d), bool(data["vertical"]))
