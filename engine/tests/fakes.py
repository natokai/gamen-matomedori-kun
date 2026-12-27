"""テスト用の画面と、知らせの受け皿。"""

import threading
import time
from collections.abc import Callable

import numpy as np
from numpy.typing import NDArray

from domain.region import Monitor, Place, Region

Pixels = NDArray[np.uint8]

MONITOR = Monitor("TEST", Region(0, 0, 640, 480), 1.0)
PLACE = Place(MONITOR, Region(0, 0, 640, 480))


def picture(seed: int) -> Pixels:
    """1枚ごとに、大きな模様の位置が違う画面。"""
    image = np.full((480, 640, 4), 255, np.uint8)
    random = np.random.default_rng(seed)
    for _ in range(6):
        x, y = int(random.integers(0, 480)), int(random.integers(0, 360))
        image[y : y + 100, x : x + 140, :3] = random.integers(0, 180, 3)
    return image


class FakeScreen:
    """show した画像を読ませる。変わっていなければ、本物と同じく None を返す。"""

    def __init__(self, image: Pixels) -> None:
        self._image: Pixels | None = image
        self.failure: Exception | None = None

    def show(self, image: Pixels) -> None:
        self._image = image

    def read(self) -> Pixels | None:
        if self.failure is not None:
            raise self.failure
        image, self._image = self._image, None
        return image

    def close(self) -> None:
        pass


class Events:
    def __init__(self) -> None:
        self.items: list[tuple[str, dict[str, object]]] = []
        self._changed = threading.Condition()

    def __call__(self, name: str, **data: object) -> None:
        with self._changed:
            self.items.append((name, data))
            self._changed.notify_all()

    def wait(self, found: Callable[[list[tuple[str, dict[str, object]]]], bool], seconds: float = 5) -> None:
        end = time.monotonic() + seconds
        with self._changed:
            while not found(self.items):
                if not self._changed.wait(max(0, end - time.monotonic())):
                    raise AssertionError(f"来なかった: {self.items}")

    def wait_pages(self, count: int) -> None:
        self.wait(lambda items: sum(name == "page_saved" for name, _ in items) >= count)

    def names(self) -> list[str]:
        return [name for name, _ in self.items]
