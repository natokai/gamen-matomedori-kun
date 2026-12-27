"""検知の決まり（DSN-0057）。文字と図形のある画面を作って確かめる。"""

import cv2
import numpy as np
import pytest
from numpy.typing import NDArray
from PIL import Image, ImageDraw, ImageFont

from domain.detector import SENSITIVITIES, SETTLED_READS, ChangeDetector, Found

Gray = NDArray[np.uint8]
SIZES = [(1280, 720, 1.0), (3840, 2160, 1.5), (417, 333, 1.25)]
LINES = ["画面の変化を検知する", "同じ画面は1枚だけ残す", "設計と要求を見直す", "Python と Flutter", "結果を記録する"]


def page(width: int, height: int, *lines: int, title: str = "見出し", dark: bool = False) -> Gray:
    back, ink = (28, 235) if dark else (250, 25)
    image = Image.new("L", (width, height), back)
    draw = ImageDraw.Draw(image)
    step = height // 8
    font = ImageFont.truetype("C:/Windows/Fonts/meiryo.ttc", step // 2)
    draw.text((width // 12, step // 3), title, font=font, fill=ink)
    for row, line in enumerate(lines):
        draw.text((width // 12, step * (row + 2)), LINES[line], font=font, fill=ink)
    return np.array(image)


class Watch:
    def __init__(self, width: int, height: int, scale: float, sensitivity: str = "standard") -> None:
        self.images: dict[int, Gray] = {}
        self.detector = ChangeDetector(scale, SENSITIVITIES[sensitivity], lambda number: self.images[number].copy())

    def show(self, image: Gray) -> Found | None:
        """映して、落ち着くまで待つ。"""
        found = self.detector.observe(image)
        for _ in range(SETTLED_READS):
            found = found or self.detector.observe(None)
        if found is not None:
            number = len(self.images) + 1
            self.images[number] = image
            self.detector.keep(found, number)
        return found


@pytest.mark.parametrize("size", SIZES)
def test_finds_new_screens_added_lines_and_returns(size: tuple[int, int, float]) -> None:
    width, height, _ = size
    watch = Watch(*size)
    first = page(width, height, 0)
    shown = [
        first,
        page(width, height, 0, 1),
        page(width, height, 2, 3, title="別の画面"),
        page(width, height, 2, 3, title="別の画面", dark=True),
    ]
    for image in shown:
        found = watch.show(image)
        assert found is not None
        assert (found.same_as, found.sharper) == (None, False)
    back = watch.show(first)
    assert back is not None
    assert (back.same_as, back.sharper) == (1, False)


@pytest.mark.parametrize("size", SIZES)
def test_sharper_version_replaces_and_blurred_one_is_ignored(size: tuple[int, int, float]) -> None:
    width, height, _ = size
    watch = Watch(*size)
    sharp = page(width, height, 0, 1, 2)
    # ビデオ通話で、最初に低い解像度で届いたとき
    small = cv2.resize(sharp, (width // 2, height // 2), interpolation=cv2.INTER_AREA)
    blur = np.asarray(cv2.resize(small, (width, height), interpolation=cv2.INTER_LINEAR), dtype=np.uint8)
    assert watch.show(blur) is not None
    found = watch.show(sharp)
    assert found is not None
    assert (found.same_as, found.sharper) == (1, True)
    assert watch.show(blur) is None


def test_ignores_a_cursor_but_not_while_something_bigger_moves() -> None:
    watch = Watch(1280, 720, 1.0)
    slide = page(1280, 720, 0, 1)
    assert watch.show(slide) is not None
    pointed = slide.copy()
    cv2.fillPoly(pointed, [np.array([(900, 400), (900, 430), (908, 423), (920, 422)], np.int32)], [0])
    assert watch.show(pointed) is None
    for step in range(8):
        moving = slide.copy()
        moving[300:500, 100 * step : 100 * step + 300] = 90
        assert watch.detector.observe(moving) is None
        assert not watch.detector.settled


def test_a_page_that_was_not_saved_is_not_taken_as_a_duplicate() -> None:
    watch = Watch(1280, 720, 1.0)
    first, second = page(1280, 720, 0), page(1280, 720, 1, 2, title="次")
    watch.show(first)
    watch.show(second)
    watch.detector.forget(1)
    found = watch.show(first)
    assert found is not None
    assert found.same_as is None


def test_more_pages_than_kept_in_memory_are_compared_with_their_files() -> None:
    watch = Watch(640, 360, 1.0)
    for number in range(80):
        image = page(640, 360, number % 5, (number // 5) % 5, (number // 25) % 5, title=f"第{number}章")
        assert watch.show(image) is not None
    found = watch.show(watch.images[3])
    assert found is not None
    assert found.same_as == 3


def test_sensitivity_changes_what_is_ignored() -> None:
    def notices(sensitivity: str, size: int, difference: int) -> bool:
        watch = Watch(1280, 720, 1.0, sensitivity)
        slide = page(1280, 720, 0, 1)
        watch.show(slide)
        changed = slide.copy()
        changed[400 : 400 + size, 800 : 800 + size] -= np.uint8(difference)
        return watch.show(changed) is not None

    marks = {"うすい印": (160, 28), "小さい印": (58, 120), "中くらいの印": (90, 120), "大きい印": (200, 120)}
    seen = {name: [mark for mark, change in marks.items() if notices(name, *change)] for name in SENSITIVITIES}
    assert seen == {
        "low": ["大きい印"],
        "standard": ["中くらいの印", "大きい印"],
        "high": ["うすい印", "小さい印", "中くらいの印", "大きい印"],
    }
