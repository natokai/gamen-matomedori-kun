from collections.abc import Callable

import pytest

from domain.failure import Failure
from domain.region import Region
from domain.settings import DIRECTIONS
from infrastructure import page_turner
from infrastructure.page_turner import PageTurner
from infrastructure.windows import ShownWindow

BOOK, BAR, OTHER = 11, 22, 33


class Screen:
    """本物の窓とキーの代わり。"""

    def __init__(self) -> None:
        self.front = BOOK
        self.down: set[int] = set()
        self.sent = 0
        self.allowed = True  # 手前にする権利がある
        self.order: list[str] = []

    def bring(self, window: int) -> bool:
        self.order.append("front")
        assert not self.down, "押したキーを離す前に戻すと、相手に届く"
        if self.allowed:
            self.front = window
        return self.allowed


@pytest.fixture
def screen(monkeypatch: pytest.MonkeyPatch) -> Screen:
    screen = Screen()
    place = 0, 0, 100, 100
    # 範囲の中で、本がいちばん広く見えている
    seen = [ShownWindow(BOOK, place, False)] * 60 + [ShownWindow(OTHER, place, False)] * 30 + [None] * 10
    monkeypatch.setattr(page_turner, "seen_in", lambda region: seen)
    monkeypatch.setattr(page_turner, "_class_of", lambda window: "Book")
    monkeypatch.setattr(page_turner, "_front", lambda: screen.front)
    monkeypatch.setattr(page_turner, "_is_ours", lambda window: window == BAR)
    monkeypatch.setattr(page_turner, "_is_down", lambda key: key in screen.down)
    monkeypatch.setattr(page_turner, "bring_to_front", screen.bring)
    monkeypatch.setattr(PageTurner, "_send", lambda self: setattr(screen, "sent", screen.sent + 1))
    monkeypatch.setattr(page_turner, "FRONT_WAIT", 0.05)
    return screen


REGION = Region(0, 0, 100, 100)


def test_keys_go_only_to_the_book_in_front(screen: Screen) -> None:
    turner = PageTurner(REGION, "right")
    assert turner.turn()
    screen.front = BAR
    assert not turner.turn(), "操作バーを使っている間は待つ"
    screen.front = OTHER
    with pytest.raises(Failure, match="page_window_lost"):
        turner.turn()
    screen.front = 0
    with pytest.raises(Failure, match="page_window_lost"):
        turner.turn()
    assert screen.sent == 1


def test_waits_until_shortcut_keys_are_released(screen: Screen) -> None:
    turner = PageTurner(REGION, "left")
    for key in (0x10, 0x11, 0x12, 0x5B, 0x5C):
        screen.down = {key}
        assert not turner.turn()
    screen.down = set()
    assert turner.turn()
    assert screen.sent == 1


def test_the_book_comes_back_only_from_the_bar(screen: Screen, monkeypatch: pytest.MonkeyPatch) -> None:
    turner = PageTurner(REGION, "right")
    turner.focus()
    assert screen.order == [], "すでに手前なら、何もしない"
    screen.front = BAR
    turner.focus()
    assert screen.front == BOOK
    screen.front, screen.allowed = BAR, False
    with pytest.raises(Failure, match="page_window_lost"):
        turner.focus()
    screen.front, screen.order = OTHER, []
    with pytest.raises(Failure, match="page_window_lost"):
        turner.focus()
    assert screen.order == [], "ほかのアプリの作業は、じゃましない"


def test_the_pressed_key_is_released_before_the_book_comes_back(
    screen: Screen, monkeypatch: pytest.MonkeyPatch
) -> None:
    turner = PageTurner(REGION, "right")
    screen.front, screen.down = BAR, {0x0D}
    real: Callable[[Callable[[], bool], float], bool] = page_turner._wait_until

    def release(done: Callable[[], bool], seconds: float) -> bool:
        assert screen.front == BOOK or screen.down
        screen.down = set()
        return real(done, seconds)

    monkeypatch.setattr(page_turner, "_wait_until", release)
    turner.focus()
    assert screen.front == BOOK


def test_nothing_to_turn_is_told_before_starting(screen: Screen, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(page_turner, "_class_of", lambda window: "WorkerW")
    with pytest.raises(Failure, match="page_window_missing"):
        PageTurner(REGION, "right")
    monkeypatch.setattr(page_turner, "seen_in", lambda region: [None] * 100)
    with pytest.raises(Failure, match="page_window_missing"):
        PageTurner(REGION, "right")


def test_each_direction_sends_its_own_arrow_key() -> None:
    assert page_turner._KEYS == {"right": 0x27, "left": 0x25, "up": 0x26, "down": 0x28}
    assert set(page_turner._KEYS) == set(DIRECTIONS)
