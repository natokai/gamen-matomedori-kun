"""撮影の保存と読み込み（DSN-0034）。画像も記録も、書き終えてから正しい名前に変える。"""

import json
import os
import re
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any

import cv2
import numpy as np
from numpy.typing import NDArray

from domain.failure import Failure
from domain.region import Monitor, Place, Region
from domain.session import CaptureSession, Page, Source, State
from infrastructure.files import write_file
from infrastructure.log import record
from infrastructure.trash import move_to_trash

VERSION = 1
THUMBNAIL_WIDTH = 480

Pixels = NDArray[np.uint8]

_ID = re.compile(r"\d{4}-\d{2}-\d{2}_\d{6}(_\d+)?")
_IMAGE = re.compile(r"(\d{4,})\.png")
_PNG_HEAD = b"\x89PNG\r\n\x1a\n"
_PNG_TAIL = b"\x00\x00\x00\x00IEND\xaeB`\x82"


@dataclass(frozen=True)
class Opened:
    session: CaptureSession
    unreadable: int  # 読めなかった画像の枚数。ファイルは消さない


class SessionStore:
    def __init__(self, folder: Path) -> None:
        self._folder = folder

    def create(self, place: Place, now: datetime) -> CaptureSession:
        base = now.strftime("%Y-%m-%d_%H%M%S")
        for attempt in range(1, 100):
            id = base if attempt == 1 else f"{base}_{attempt}"
            try:
                (self._folder / id).mkdir(parents=True)
            except FileExistsError:
                continue
            except OSError as error:
                raise Failure("disk_full", saved=0) from error
            session = CaptureSession(id, place)
            self.save(session)
            return session
        raise Failure("internal_error")

    def image_path(self, id: str, number: int) -> Path:
        return self._session_folder(id) / "撮ったままの画像" / f"{number:04}.png"

    def images(self, id: str) -> list[Path]:
        """撮ったままの画像。撮った順。"""
        return [path for _, path in sorted(self._images(id).items())]

    def named_image(self, id: str, name: str) -> Path:
        match = _IMAGE.fullmatch(name)
        if match is None:
            raise Failure("invalid_args")
        return self.image_path(id, int(match[1]))

    def write_page(self, id: str, number: int, image: Pixels) -> None:
        """撮ったままの画像と、一覧で使う縮小した画像を書く。"""
        ok, png = cv2.imencode(".png", image)
        if not ok:
            raise Failure("internal_error")
        write_file(self.image_path(id, number), png.tobytes())
        self._write_thumbnail(id, number, image)

    def save(self, session: CaptureSession) -> None:
        data = {
            "version": VERSION,
            "state": session.state.value,
            "place": None if session.place is None else place_to_json(session.place),
            "order": [page.number for page in session.pages],
            "pages": [
                {
                    "number": page.number,
                    "source": page.source.value,
                    "selected": page.selected,
                    "duplicate_of": page.duplicate_of,
                }
                for page in sorted(session.pages, key=lambda page: page.number)
            ],
        }
        text = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        write_file(self._session_folder(session.id) / "session.json", text.encode("utf-8"))

    def ids(self) -> list[str]:
        """新しい順の一覧。"""
        if not self._folder.is_dir():
            return []
        return sorted((f.name for f in self._folder.iterdir() if f.is_dir() and _ID.fullmatch(f.name)), reverse=True)

    def summary(self, id: str) -> tuple[State, int]:
        """一覧に出す状態と枚数。中身は確かめず、記録だけを読む。"""
        try:
            session = self._read(id)
        except Failure:
            if self._is_too_new(id):
                raise
            return State.PAUSED, len(self._images(id))
        return session.state, session.count

    def open(self, id: str) -> Opened:
        """読める画像だけで開く。記録にない画像は、末尾に加える（FR-0046）。"""
        if self._is_too_new(id):
            raise Failure("session_too_new")
        try:
            session: CaptureSession | None = self._read(id)
        except Failure as failure:
            record("open_session", failure)
            session = None  # 残っている画像から作り直す
        images = self._images(id)
        pages = session.pages if session else []
        listed = {page.number for page in pages}
        lost = {number for number in listed if not self._is_complete(images.get(number))}
        unreadable = len(lost)
        opened = CaptureSession(
            id,
            session.place if session else None,
            session.state if session else State.FINISHED,
            _without(pages, lost),
        )
        for number in sorted(images.keys() - listed):
            image = self.read_image(id, number)
            if image is None:
                unreadable += 1
                continue
            self._write_thumbnail(id, number, image)
            opened.add_recovered(number)
        return Opened(opened, unreadable)

    def read_image(self, id: str, number: int) -> Pixels | None:
        """最後まで読めた画像だけを返す。途中で切れたものは None。"""
        path = self.image_path(id, number)
        try:
            if not self._is_complete(path):
                return None
            image = cv2.imdecode(np.frombuffer(path.read_bytes(), np.uint8), cv2.IMREAD_COLOR)
        except (OSError, cv2.error) as error:
            record("read_image", error, page=number)
            return None
        return None if image is None else np.asarray(image, dtype=np.uint8)

    def remove_if_empty(self, id: str) -> None:
        """1枚も撮らずに終わった撮影の、空のフォルダだけを消す。"""
        folder = self._session_folder(id)
        if self._images(id):
            return
        (folder / "session.json").unlink(missing_ok=True)
        for child in folder.iterdir():
            child.rmdir()
        folder.rmdir()

    def delete(self, id: str) -> None:
        """撮影のフォルダを、ごみ箱に移す。完全には消さない（FR-0092）。"""
        move_to_trash(self._session_folder(id))

    def clean(self) -> None:
        """前に落ちたときの、書きかけの別名のファイルを消す。"""
        for id in self.ids():
            for file in self._session_folder(id).rglob("*.tmp"):
                file.unlink(missing_ok=True)

    def _session_folder(self, id: str) -> Path:
        # 履歴の外を指す指定は受け付けない（DSN-0159）
        if not _ID.fullmatch(id):
            raise Failure("invalid_args")
        return self._folder / id

    def _images(self, id: str) -> dict[int, Path]:
        folder = self._session_folder(id) / "撮ったままの画像"
        if not folder.is_dir():
            return {}
        return {int(match[1]): file for file in folder.iterdir() if (match := _IMAGE.fullmatch(file.name))}

    def _is_complete(self, path: Path | None) -> bool:
        """先頭と末尾だけを見る。1000枚を開くときに、全部を読まずに途中で切れたものを見つけるため。"""
        if path is None:
            return False
        try:
            with path.open("rb") as file:
                head = file.read(len(_PNG_HEAD))
                file.seek(-len(_PNG_TAIL), os.SEEK_END)
                return head == _PNG_HEAD and file.read() == _PNG_TAIL
        except OSError:
            return False

    def _write_thumbnail(self, id: str, number: int, image: Pixels) -> None:
        """作り直せるものなので、書けなくても撮影は止めない。一覧では元の画像を使う。"""
        width = min(THUMBNAIL_WIDTH, image.shape[1])
        size = (width, max(1, round(image.shape[0] * width / image.shape[1])))
        ok, jpeg = cv2.imencode(".jpg", cv2.resize(image, size, interpolation=cv2.INTER_AREA))
        path = self._session_folder(id) / "縮小した画像" / f"{number:04}.jpg"
        try:
            if ok:
                write_file(path, jpeg.tobytes())
        except Failure as failure:
            record("thumbnail", failure, page=number)

    def _load(self, id: str) -> dict[str, Any]:
        path = self._session_folder(id) / "session.json"
        try:
            data = json.loads(path.read_text("utf-8"))
        except (OSError, ValueError) as error:
            raise Failure("invalid_session") from error
        if not isinstance(data, dict) or type(data.get("version")) is not int:
            raise Failure("invalid_session")
        return data

    def _is_too_new(self, id: str) -> bool:
        try:
            return bool(self._load(id)["version"] > VERSION)
        except Failure:
            return False

    def _read(self, id: str) -> CaptureSession:
        data = self._load(id)
        if data["version"] != VERSION:
            raise Failure("session_too_new" if data["version"] > VERSION else "invalid_session")
        try:
            pages = [
                Page(int(p["number"]), Source(p["source"]), bool(p["selected"]), p["duplicate_of"])
                for p in data["pages"]
            ]
            place = None if data["place"] is None else place_from_json(data["place"])
            return CaptureSession(id, place, State(data["state"]), pages, data["order"])
        except (KeyError, TypeError, ValueError) as error:
            raise Failure("invalid_session") from error


def _without(pages: list[Page], lost: set[int]) -> list[Page]:
    """読めない画像を除く。代表が読めないときは、同じ画面の残りから代表を選び直す。"""
    kept = [page for page in pages if page.number not in lost]
    groups: dict[int, list[Page]] = {}
    for page in kept:
        if page.source is Source.AUTO:
            groups.setdefault(page.duplicate_of or page.number, []).append(page)
    for page in pages:
        if page.number in lost and page.selected and page.source is Source.AUTO:
            rest = groups.get(page.duplicate_of or page.number)
            if rest:
                min(rest, key=lambda p: p.number).selected = True
    for group, rest in groups.items():
        if group in lost:
            first = min(rest, key=lambda p: p.number)
            for page in rest:
                page.duplicate_of = None if page is first else first.number
    return kept


def _region_to_json(region: Region) -> list[int]:
    return [region.left, region.top, region.width, region.height]


def place_to_json(place: Place) -> dict[str, Any]:
    monitor = place.monitor
    return {
        "monitor": {"name": monitor.name, "area": _region_to_json(monitor.area), "scale": monitor.scale},
        "region": _region_to_json(place.region),
    }


def place_from_json(data: dict[str, Any]) -> Place:
    """形が違えば KeyError、TypeError、ValueError、値が正しくなければ Failure。"""
    monitor = data["monitor"]
    return Place(
        Monitor(str(monitor["name"]), Region(*monitor["area"]), float(monitor["scale"])),
        Region(*data["region"]),
    )
