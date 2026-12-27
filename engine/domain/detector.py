"""変化の検知（DSN-0019）。画像を受け取って判定を返すだけで、画面にもファイルにも触れない。"""

from collections import OrderedDict
from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum, auto

import cv2
import numpy as np
from numpy.typing import NDArray

Gray = NDArray[np.uint8]

SETTLED_READS = 3  # 続けてこの回数、動きがなければ「落ち着いた」とみなす
MOTION_SHRINK = 2  # 動きを見る縮小
SAME_SHRINK = 6  # 同じ画面かを見る縮小
SHARPER = 1.15  # 鮮明さがこの倍を超えたら「より鮮明」
CELL = 16  # 比べる区画の画素数（拡大率100%のとき）
RECENT = 64  # 動きを見る大きさの画像を、手元に残す枚数


@dataclass(frozen=True)
class Sensitivity:
    difference: int  # 変化とみなす明るさの差
    ignore: int  # つながった変化が、縦横ともこの区画数以内なら無視する


SENSITIVITIES = {
    # 控えめでも明るさの差は広げない。広げると、ゆっくりしたフェードの途中を「落ち着いた」と誤る
    "low": Sensitivity(difference=32, ignore=8),
    "standard": Sensitivity(difference=32, ignore=4),
    "high": Sensitivity(difference=24, ignore=3),
}
SAME_LIMIT = SENSITIVITIES["standard"]  # 同じ画面かどうかの比べ方は、感度では変えない。ぼやけた画面の見分けが崩れるため


class _Relation(Enum):
    DIFFERENT = auto()
    SHARPER = auto()
    BLURRED = auto()
    SAME = auto()


@dataclass
class _Look:
    """1枚の画面の見た目。大きい順に motion、same、cells。"""

    motion: Gray
    same: Gray
    cells: Gray
    sharpness: float


@dataclass(frozen=True)
class Found:
    """保存すべき画面。same_as は、すでに保存した同じ画面のページの番号。"""

    same_as: int | None
    sharper: bool
    _look: _Look


@dataclass
class _Kept:
    number: int
    same: Gray
    cells: Gray
    sharpness: float


class ChangeDetector:
    def __init__(
        self,
        scale: float,
        sensitivity: Sensitivity,
        load: Callable[[int], Gray | None],
    ) -> None:
        """load は、保存したページの元の画像を読む。読めなければ None。"""
        self._motion_limit = sensitivity
        self._load = load
        self._motion_cell = max(2, round(CELL * scale / MOTION_SHRINK))
        self._same_cell = max(2, round(CELL * scale / SAME_SHRINK))
        self._previous: tuple[Gray, Gray] | None = None  # 前の読み取り（元の大きさ、動きを見る大きさ）
        self._still = 0
        self._kept: list[_Kept] = []
        self._recent: OrderedDict[int, Gray] = OrderedDict()
        self._table: NDArray[np.uint8] | None = None

    @property
    def settled(self) -> bool:
        return self._still >= SETTLED_READS

    def restart(self) -> None:
        """再開したとき。前の画面とは比べず、落ち着くのを待つところから始める。"""
        self._previous = None
        self._still = 0

    def observe(self, image: Gray | None) -> Found | None:
        """1回の読み取り。None は、前の読み取りから1画素も変わっていないこと。"""
        if image is None:
            if self._previous is None:
                return None
            self._still += 1
            judge = self._still == SETTLED_READS  # 同じ画面を何度も比べ直さない
        else:
            motion = _shrink(image, MOTION_SHRINK)
            moved = self._previous is None or self._motion_changed(self._previous[1], motion)
            self._previous = image, motion
            self._still = 0 if moved else self._still + 1
            judge = self.settled
        return self._judge(*self._previous) if judge else None

    def keep(self, found: Found, number: int) -> None:
        """見つけた画面を、この番号で保存することにした。"""
        look = found._look
        self._kept.append(_Kept(number, look.same, look.cells, look.sharpness))
        self._table = None
        self._remember(number, look.motion)

    def forget(self, number: int) -> None:
        """保存できなかった。残っていない画面と比べて、重複と誤らないようにする。"""
        self._kept = [kept for kept in self._kept if kept.number != number]
        self._recent.pop(number, None)
        self._table = None

    def recall(self, image: Gray) -> Found:
        """落ちた後に続きを撮るとき、前に自動で撮ったページを keep に渡せる形にする。並べて呼んでもよい。"""
        return Found(None, False, self._look(image))

    def _judge(self, full: Gray, motion: Gray) -> Found | None:
        look = self._look(full, motion)
        if not self._kept:
            return Found(None, False, look)
        last = self._kept[-1]
        relation = self._relation(last, look)
        if relation in (_Relation.SAME, _Relation.BLURRED):
            return None
        if relation is _Relation.SHARPER:
            return Found(last.number, True, look)
        for index in self._candidates(look.cells):
            if self._relation(self._kept[index], look) is not _Relation.DIFFERENT:
                return Found(self._kept[index].number, False, look)
        return Found(None, False, look)

    def _relation(self, kept: _Kept, now: _Look) -> _Relation:
        """保存した画面から見た、今の画面。"""
        motion = self._recent.get(kept.number)
        if _changed(kept.same, now.same, self._same_cell, SAME_LIMIT):
            forgiving = self._motion_limit.ignore > SAME_LIMIT.ignore
            if not forgiving or motion is None or self._motion_changed(motion, now.motion):
                return _Relation.DIFFERENT
        if motion is None:
            image = self._load(kept.number)
            if image is None:
                return _Relation.DIFFERENT  # 確かめられないときは残す
            motion = _shrink(image, MOTION_SHRINK)
            self._remember(kept.number, motion)
        ratio = now.sharpness / max(kept.sharpness, 1e-6)
        if ratio > SHARPER:
            return _Relation.SHARPER
        if ratio < 1 / SHARPER:
            return _Relation.BLURRED
        return _Relation.DIFFERENT if self._motion_changed(motion, now.motion) else _Relation.SAME

    def _candidates(self, cells: Gray) -> list[int]:
        """同じ画面かもしれないものだけを、新しい順に返す。

        区画の平均の差は、最大の差を超えない。無視する大きさより長く差が続くものは、比べるまでもなく別の画面になる。
        """
        if self._table is None:
            self._table = np.stack([kept.cells for kept in self._kept])
        table = self._table
        distance = np.maximum(table, cells) - np.minimum(table, cells)
        apart = distance > SAME_LIMIT.difference + 1
        run = SAME_LIMIT.ignore + 1
        rows = columns = apart
        for _ in range(run - 1):
            rows = rows[:, :, 1:] & apart[:, :, : rows.shape[2] - 1]
            columns = columns[:, 1:, :] & apart[:, : columns.shape[1] - 1, :]
        different = rows.any(axis=(1, 2)) | columns.any(axis=(1, 2))
        return [int(index) for index in np.flatnonzero(~different)[::-1]]

    def _look(self, full: Gray, motion: Gray | None = None) -> _Look:
        same = _shrink(full, SAME_SHRINK)
        return _Look(
            _shrink(full, MOTION_SHRINK) if motion is None else motion, same, self._cells(same), _sharpness(full)
        )

    def _cells(self, same: Gray) -> Gray:
        padded = _pad(same, self._same_cell)
        size = (padded.shape[1] // self._same_cell, padded.shape[0] // self._same_cell)
        return np.asarray(cv2.resize(padded, size, interpolation=cv2.INTER_AREA), dtype=np.uint8)

    def _motion_changed(self, before: Gray, after: Gray) -> bool:
        return _changed(before, after, self._motion_cell, self._motion_limit)

    def _remember(self, number: int, motion: Gray) -> None:
        self._recent[number] = motion
        self._recent.move_to_end(number)
        while len(self._recent) > RECENT:
            self._recent.popitem(last=False)


def _changed(before: Gray, after: Gray, cell: int, limit: Sensitivity) -> bool:
    difference = cv2.absdiff(before, after)
    if int(difference.max()) <= limit.difference:
        return False
    padded = _pad(np.asarray(difference, dtype=np.uint8), cell)
    height, width = padded.shape
    largest = padded.reshape(height // cell, cell, width // cell, cell).max(axis=(1, 3))
    marks = (largest > limit.difference).astype(np.uint8)
    _, _, stats, _ = cv2.connectedComponentsWithStats(marks, connectivity=8)
    sizes = stats[1:, [cv2.CC_STAT_WIDTH, cv2.CC_STAT_HEIGHT]]
    return bool((sizes > limit.ignore).any())


def _shrink(image: Gray, factor: int) -> Gray:
    size = (max(1, image.shape[1] // factor), max(1, image.shape[0] // factor))
    return np.asarray(cv2.resize(image, size, interpolation=cv2.INTER_AREA), dtype=np.uint8)


def _pad(image: Gray, cell: int) -> Gray:
    """端の半端な画素も見落とさないよう、区画の倍数に広げる。"""
    bottom, right = -image.shape[0] % cell, -image.shape[1] % cell
    if not bottom and not right:
        return image
    return np.pad(image, ((0, bottom), (0, right)))


def _sharpness(image: Gray) -> float:
    return float(cv2.Laplacian(image, cv2.CV_32F).var())
