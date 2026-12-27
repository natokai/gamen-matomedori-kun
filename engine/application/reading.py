"""裏で文字を読み取る（FR-0098）。撮影中は行わない。"""

import threading
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Protocol

import cv2
import numpy as np
from numpy.typing import NDArray

from domain.text import Line
from infrastructure.log import record
from infrastructure.text_store import TextStore
from infrastructure.windows import work_quietly


class Reader(Protocol):
    def read(self, image: NDArray[np.uint8]) -> list[Line]: ...
    def cancel(self) -> None: ...


@dataclass(frozen=True)
class Image:
    path: Path
    name: str  # 撮影か、書き出したフォルダの名前


@dataclass(frozen=True)
class Images:
    """今ある画像。roots は、すべて見終えたフォルダ。使えなかった保存先は入れない。"""

    roots: list[Path]
    items: list[Image]  # 読み取る順


@dataclass
class _Run:
    """1回の動き。止めた後に古いスレッドが残っても、次の動きと混ざらないように分ける。"""

    stop: threading.Event = field(default_factory=threading.Event)
    again: bool = True  # 画像が増えたか減ったかもしれないので、数え直す
    reader: Reader | None = None


class Reading:
    def __init__(
        self,
        find_images: Callable[[], Images],
        texts: TextStore,
        open_reader: Callable[[], Reader],
        emit: Callable[..., None],
    ) -> None:
        self._find_images = find_images
        self._texts = texts
        self._open_reader = open_reader
        self._emit = emit
        self._changed = threading.Condition()  # 下のものを守る
        self._held = True
        self._run: _Run | None = None
        self._thread: threading.Thread | None = None
        self._first: set[str] = set()  # 先に読む画像の中身
        self._unreadable: set[str] = set()  # 壊れた画像。起動し直すまで、読み直さない
        self.left: int | None = None  # 残りの枚数。数え終えていなければ None

    def start(self) -> None:
        with self._changed:
            self._held = False
        self.refresh()

    def refresh(self) -> None:
        """画像が変わったかもしれないとき。止めている間は何もしない。"""
        with self._changed:
            if self._held:
                return
            if self._run is not None:
                self._run.again = True
                return
            self._run = run = _Run()
            self.left = None
            self._thread = threading.Thread(target=self._work, args=(run,), name="reading", daemon=True)
        work_quietly(True)
        self._thread.start()

    def stop(self) -> None:
        """撮影の前と、アプリを終えるとき。読んでいる途中の1枚はやめ、次に始めたときに読み直す。"""
        with self._changed:
            self._held = True
            run, self._run = self._run, None
            if run is not None:
                run.stop.set()
                if run.reader is not None:
                    run.reader.cancel()
            self._changed.notify_all()
        if self._thread is not None:
            self._thread.join(3)  # 遅い保存先を調べている間は、終わるのを待たない。次の画像には進まない
        work_quietly(False)

    def wait_for(self, images: list[Path], stop: threading.Event, on_progress: Callable[[int, int], None]) -> None:
        """images を先に読み、終わるまで待つ。stop が立つか、読み取りをやめたら、残りを待たずに戻る。"""
        keys: set[str] = set()
        for image in images:
            try:
                keys.add(self._texts.key(image))
            except OSError as error:
                record("reading", error)  # なくなった画像。書き出しの失敗として知らせる
        with self._changed:
            self._first = keys
        self.refresh()
        told = 0
        while not stop.is_set():
            left = sum(not self._texts.has(key) and key not in self._unreadable for key in keys)
            if left == 0:
                break
            if left != told:
                told = left
                on_progress(len(keys) - left, len(keys))
            with self._changed:
                if self._run is None:
                    break
                self._changed.wait(0.2)  # stop は、別のところで立つ
        with self._changed:
            self._first = set()

    def _work(self, run: _Run) -> None:
        try:
            self._read_all(run)
        except Exception as error:  # noqa: BLE001 - 読み取れなくても、撮影と保存は続けられる
            if not run.stop.is_set():
                record("reading", error)
                self._emit("error", error="text_reading_failed", detail={})
        finally:
            with self._changed:
                if self._run is run:
                    self._run = None
                    self._changed.notify_all()

    def _read_all(self, run: _Run) -> None:
        pending: dict[str, Path] = {}
        while not run.stop.is_set():
            with self._changed:
                again, run.again = run.again, False
            if again:
                pending = self._count(run)
                self._tell(run, len(pending))
            with self._changed:
                if run.again:
                    continue
                if not pending:
                    if self._run is run:
                        self._run = None  # この後の refresh は、新しく始める
                    return
                key = next((key for key in pending if key in self._first), next(iter(pending)))
            self._read_one(run, key, pending.pop(key))
            self._tell(run, len(pending))

    def _count(self, run: _Run) -> dict[str, Path]:
        """まだ読んでいない画像。同じ中身のものは1つにまとめる。"""
        images = self._find_images()
        pending: dict[str, Path] = {}
        paths = [image.path for image in images.items]
        for path in paths:
            if run.stop.is_set():
                return {}
            try:
                key = self._texts.key(path)
            except OSError as error:
                record("reading", error)
                continue
            if key not in self._unreadable and not self._texts.has(key):
                pending.setdefault(key, path)
        self._texts.tidy(images.roots, paths)
        return pending

    def _read_one(self, run: _Run, key: str, path: Path) -> None:
        if run.reader is None:
            reader = self._open_reader()
            with self._changed:
                run.reader = reader  # これより後の stop は、途中でもやめさせられる
        if run.stop.is_set():
            return
        try:
            image = cv2.imdecode(np.frombuffer(path.read_bytes(), np.uint8), cv2.IMREAD_COLOR)
        except (OSError, cv2.error) as error:
            record("reading", error)
            image = None
        if image is None:
            self._unreadable.add(key)
            return
        assert run.reader is not None  # noqa: S101 - 上で開いた
        self._texts.write(key, run.reader.read(np.asarray(image, np.uint8)))

    def _tell(self, run: _Run, left: int) -> None:
        with self._changed:
            if run.stop.is_set():
                return
            self.left = left
            self._changed.notify_all()
        self._emit("reading", left=left, unreadable=len(self._unreadable))
