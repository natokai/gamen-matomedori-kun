import time
from collections.abc import Callable, Iterator
from datetime import datetime
from pathlib import Path

import numpy as np
import pytest

from application import capture as module
from application.capture import Capture
from domain.failure import Failure
from domain.region import Place
from domain.session import CaptureSession, State
from infrastructure.session_store import SessionStore
from tests.fakes import PLACE, Events, FakeScreen, picture


class Book:
    """めくると、次のページを画面に出す本。"""

    def __init__(self, screen: FakeScreen, seeds: list[int]) -> None:
        self._screen = screen
        self._seeds = seeds
        self.turned = 0
        self.used = False  # 操作バーが使われている
        self.failure: Failure | None = None
        self.focused = 0
        screen.show(picture(seeds[0]))

    def turn(self) -> bool:
        if self.failure is not None:
            raise self.failure
        if self.used:
            return False
        self.turned += 1
        if self.turned < len(self._seeds):
            self._screen.show(picture(self._seeds[self.turned]))
        return True

    def focus(self) -> None:
        self.focused += 1
        if self.failure is not None:
            raise self.failure


class Desk:
    """撮影の一式。"""

    def __init__(self, folder: Path) -> None:
        self.store = SessionStore(folder)
        self.screen = FakeScreen(picture(1))
        self.events = Events()
        self.trouble: str | None = None
        self.session = self.store.create(PLACE, datetime(2026, 12, 25, 10))
        self.capture = self.make(self.session)

    def make(
        self,
        session: CaptureSession,
        book: Book | None = None,
        max_pages: int | None = None,
        automatic: bool = True,
    ) -> Capture:
        return Capture(
            session,
            self.store,
            lambda place: self.screen,
            self.check,
            "standard",
            self.events,
            retry_wait=0.01,
            turner=book,
            max_pages=max_pages,
            automatic=automatic,
        )

    def check(self, place: Place) -> None:
        if self.trouble is not None:
            raise Failure(self.trouble)

    def wait_reason(self, reason: str) -> None:
        self.events.wait(lambda items: items[-1][1].get("reason") == reason)

    def selected(self) -> list[int]:
        return [page.number for page in self.session.pages if page.selected]


@pytest.fixture
def desk(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[Desk]:
    monkeypatch.setattr(module, "INTERVAL", 0.01)
    made = Desk(tmp_path)
    yield made
    made.capture.close()


def test_saves_each_settled_screen_exactly_as_shown(desk: Desk) -> None:
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.screen.show(picture(2))
    desk.events.wait_pages(2)
    desk.screen.show(picture(1))
    desk.events.wait_pages(3)
    desk.capture.finish()
    for number, seed in ((1, 1), (2, 2), (3, 1)):
        image = desk.store.read_image(desk.session.id, number)
        assert image is not None
        assert np.array_equal(image, picture(seed)[:, :, :3])
    assert desk.selected() == [1, 2]
    assert [data for name, data in desk.events.items if name == "page_saved"][-1] == {"page": 3, "count": 3}


def test_manual_works_while_unchanged_and_while_paused(desk: Desk) -> None:
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.capture.snap()
    desk.events.wait_pages(2)
    desk.capture.pause()
    desk.screen.show(picture(2))
    time.sleep(0.1)
    assert desk.session.count == 2, "一時停止中は、自動では増えない"
    desk.capture.snap()
    desk.events.wait_pages(3)
    image = desk.store.read_image(desk.session.id, 3)
    assert image is not None
    assert np.array_equal(image, picture(2)[:, :, :3])
    desk.capture.resume()
    desk.events.wait_pages(4)
    desk.capture.finish()
    assert desk.selected() == [1, 2, 3, 4]


def test_manual_only_saves_the_screen_at_each_request(desk: Desk) -> None:
    desk.capture = desk.make(desk.session, automatic=False)
    desk.capture.start()
    time.sleep(0.2)
    desk.screen.show(picture(2))
    time.sleep(0.2)
    assert desk.session.count == 0, "画面が変わっても、頼まれるまで撮らない"
    for count, seed in ((1, 2), (2, 2), (3, 3)):
        desk.screen.show(picture(seed))
        desk.capture.snap()
        desk.events.wait_pages(count)
        image = desk.store.read_image(desk.session.id, count)
        assert image is not None
        assert np.array_equal(image, picture(seed)[:, :, :3])
    desk.capture.finish()
    assert desk.selected() == [1, 2, 3], "同じ画面でも、選んだ状態で残す"


def test_manual_only_does_not_save_what_must_not_be_captured(desk: Desk) -> None:
    desk.capture = desk.make(desk.session, automatic=False)
    desk.capture.start()
    time.sleep(0.2)
    desk.trouble = "capture_protected"
    desk.capture.snap()
    desk.wait_reason("capture_protected")
    desk.trouble = None
    desk.screen.show(picture(1))
    desk.capture.resume()
    desk.capture.snap()
    desk.events.wait_pages(1)
    desk.capture.finish()
    assert desk.session.count == 1


def test_resuming_on_the_same_screen_adds_nothing(desk: Desk) -> None:
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.capture.pause()
    desk.screen.show(picture(1))
    desk.capture.resume()
    time.sleep(0.2)
    desk.capture.finish()
    assert desk.session.count == 1


def test_disk_failure_pauses_and_resuming_saves_the_same_screen(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    real = desk.store.write_page
    broken = True

    def write(id: str, number: int, image: object) -> None:
        if broken:
            raise Failure("disk_full")
        real(id, number, image)  # type: ignore[arg-type]

    monkeypatch.setattr(desk.store, "write_page", write)
    desk.capture.start()
    desk.events.wait(lambda items: items[-1][1].get("reason") == "disk_full")
    assert desk.events.items[-1][1] == {
        "state": "paused", "reason": "disk_full", "detail": {"saved": 0}, "session": desk.session.id, "count": 0,
    }  # fmt: skip
    broken = False
    desk.screen.show(picture(1))
    desk.capture.resume()
    desk.events.wait_pages(1)
    desk.capture.finish()
    assert desk.selected() == [2]


def test_unreadable_screen_pauses_after_retries_and_can_be_resumed(desk: Desk) -> None:
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.screen.failure = OSError("読めない")
    desk.events.wait(lambda items: items[-1][1].get("reason") == "screen_unreadable")
    desk.screen.failure = None
    desk.screen.show(picture(2))
    desk.capture.resume()
    desk.events.wait_pages(2)


def test_unexpected_error_pauses_instead_of_pretending(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    def broken(image: object) -> None:
        raise ZeroDivisionError

    desk.capture.start()
    desk.events.wait_pages(1)
    monkeypatch.setattr(desk.capture._detector, "observe", broken)
    desk.screen.show(picture(2))
    desk.events.wait(lambda items: items[-1][1].get("reason") == "internal_error")


def test_moving_part_is_reported_once_and_the_end_of_it_is_told(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(module, "UNSETTLED_AFTER", 0.2)
    slide = picture(5)
    playing = True

    def read() -> object:
        frame = slide.copy()
        frame[200:400, 300:500] = np.random.default_rng().integers(0, 255, (200, 200, 4))
        return frame if playing else None

    monkeypatch.setattr(desk.screen, "read", read)
    desk.capture.start()
    desk.events.wait(lambda items: items[-1][0] == "unsettled")
    time.sleep(0.4)
    assert desk.events.names().count("unsettled") == 1
    assert desk.session.count == 0
    playing = False
    desk.events.wait_pages(1)
    assert "settled" in desk.events.names()


def test_continues_after_a_crash_and_still_knows_old_screens(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    desk.capture.start()
    for seed in (1, 2):
        desk.screen.show(picture(seed))
        desk.events.wait_pages(seed)
    desk.capture.close()  # 「完了」を押さずに止まった
    again = desk.store.open(desk.session.id).session
    again.state = State.PAUSED
    desk.screen = FakeScreen(picture(1))
    desk.capture = desk.make(again)
    real = desk.store.read_image

    def slow(id: str, number: int) -> object:
        time.sleep(0.3)
        return real(id, number)

    monkeypatch.setattr(desk.store, "read_image", slow)
    desk.capture.start()
    before = time.monotonic()
    desk.capture.resume()
    assert time.monotonic() - before > 0.2, "思い出し終えるまで、撮影中にしない"
    desk.events.wait_pages(3)
    desk.capture.finish()
    assert [(p.number, p.selected, p.duplicate_of) for p in again.pages] == [
        (1, True, None), (2, True, None), (3, False, 1),
    ]  # fmt: skip


def test_slow_saving_holds_automatic_capture_but_not_manual(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    real: Callable[..., None] = desk.store.write_page
    open_gate = False

    def slow(*args: object) -> None:
        while not open_gate:
            time.sleep(0.005)
        real(*args)

    monkeypatch.setattr(desk.store, "write_page", slow)
    desk.capture.start()
    for seed in range(1, 8):
        desk.screen.show(picture(seed))
        time.sleep(0.12)
    assert desk.capture._pending == module.WAITING_SAVES
    desk.capture.snap()
    time.sleep(0.1)
    assert desk.capture._pending == module.WAITING_SAVES + 1
    open_gate = True
    desk.events.wait_pages(5)


@pytest.mark.parametrize("trouble", ["screen_changed", "pc_locked", "capture_protected"])
def test_trouble_pauses_and_not_one_wrong_picture_is_kept(desk: Desk, trouble: str) -> None:
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.trouble = trouble
    desk.screen.show(picture(2))  # 違う場所の画像
    desk.wait_reason(trouble)
    desk.capture.snap()
    desk.events.wait(lambda items: items[-1] == ("error", {"error": trouble, "detail": {}}))
    with pytest.raises(Failure, match=trouble):
        desk.capture.resume()
    assert desk.session.state is State.PAUSED
    assert desk.session.count == 1

    desk.trouble = None
    desk.screen.show(picture(3))
    desk.capture.resume()
    desk.events.wait_pages(2)
    desk.capture.finish()
    image = desk.store.read_image(desk.session.id, 2)
    assert image is not None
    assert np.array_equal(image, picture(3)[:, :, :3])


def test_trouble_right_after_reading_discards_that_picture(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    """読んでいる間に画面の構成が変わった場合。"""
    desk.capture.start()
    desk.events.wait_pages(1)

    def read() -> object:
        desk.trouble = "screen_changed"
        return picture(2)

    monkeypatch.setattr(desk.screen, "read", read)
    desk.capture.snap()
    desk.wait_reason("screen_changed")
    desk.capture.finish()
    assert desk.session.count == 1


def test_unreadable_screen_tells_the_real_reason(desk: Desk) -> None:
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.trouble = "pc_locked"
    desk.screen.failure = OSError("読めない")
    desk.wait_reason("pc_locked")


def test_black_screen_is_told_but_capture_goes_on(desk: Desk) -> None:
    black = np.zeros((480, 640, 4), np.uint8)
    black[:, :, 3] = 255  # 透明度の値は、明るさではない
    desk.screen.show(black)
    desk.capture.start()
    desk.events.wait_pages(1)
    desk.events.wait(lambda items: ("black_screen", {}) in items)
    assert desk.session.state is State.CAPTURING

    almost = black.copy()
    almost[100:160, 100:300] = 200  # 小さな文字だけの黒い画面
    desk.screen.show(almost)
    desk.events.wait(lambda items: ("black_screen_gone", {}) in items)
    desk.events.wait_pages(2)
    desk.capture.pause()
    desk.screen.show(black)
    desk.capture.resume()
    desk.events.wait(lambda items: items.count(("black_screen", {})) == 2)
    desk.capture.pause()
    desk.capture.resume()
    desk.events.wait(lambda items: items.count(("black_screen", {})) == 3)
    assert desk.events.names().count("black_screen_gone") == 1


def test_pc_stays_awake_only_while_capturing(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[bool] = []
    monkeypatch.setattr(module, "keep_awake", calls.append)
    desk.capture.start()
    desk.events.wait_pages(1)
    assert calls == [True]
    desk.capture.pause()
    time.sleep(0.1)
    assert calls == [True, False]
    desk.capture.resume()
    time.sleep(0.1)
    desk.capture.finish()
    assert calls == [True, False, True, False]


def test_turns_every_page_and_stops_at_the_last(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(module, "TURN_WAIT", 0.3)
    book = Book(desk.screen, list(range(1, 13)))
    desk.capture = desk.make(desk.session, book)
    desk.capture.start()
    desk.wait_reason("last_page")
    assert desk.events.items[-1][1]["detail"] == {"saved": 12}
    assert book.turned == 12, "最後のページで1回だけ試す"
    desk.capture.finish()
    assert desk.selected() == list(range(1, 13))
    for number in range(1, 13):
        image = desk.store.read_image(desk.session.id, number)
        assert image is not None
        assert np.array_equal(image, picture(number)[:, :, :3])


def test_resuming_goes_past_pages_that_look_the_same(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(module, "TURN_WAIT", 0.3)
    book = Book(desk.screen, [1, 2, 2, 3])  # 同じ見た目のページが続く
    desk.capture = desk.make(desk.session, book)
    desk.capture.start()
    desk.wait_reason("last_page")
    assert desk.session.count == 2
    desk.capture.resume()
    desk.events.wait_pages(3)
    desk.wait_reason("last_page")
    assert desk.session.count == 3


def test_stops_at_the_limit_and_counts_again_after_resuming(desk: Desk) -> None:
    book = Book(desk.screen, list(range(1, 20)))
    desk.capture = desk.make(desk.session, book, max_pages=3)
    desk.capture.start()
    desk.wait_reason("page_limit")
    assert desk.events.items[-1][1]["detail"] == {"saved": 3, "limit": 3}
    assert book.turned == 2
    time.sleep(0.2)
    assert desk.session.count == 3
    desk.capture.resume()
    desk.events.wait_pages(6)
    desk.wait_reason("page_limit")
    assert desk.session.count == 6


def test_never_turns_before_the_page_is_saved_or_while_paused(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    real: Callable[..., None] = desk.store.write_page
    open_gate = False

    def slow(*args: object) -> None:
        while not open_gate:
            time.sleep(0.005)
        real(*args)

    monkeypatch.setattr(desk.store, "write_page", slow)
    book = Book(desk.screen, list(range(1, 50)))
    desk.capture = desk.make(desk.session, book)
    desk.capture.start()
    time.sleep(0.3)
    assert book.turned == 0
    open_gate = True
    desk.events.wait_pages(3)
    desk.capture.pause()
    time.sleep(0.1)
    turned = book.turned
    desk.capture.snap()
    time.sleep(0.2)
    assert book.turned == turned


def test_waits_while_the_bar_is_used_and_stops_for_another_app(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    book = Book(desk.screen, list(range(1, 99)))
    book.used = True
    desk.capture = desk.make(desk.session, book)
    desk.capture.start()
    desk.events.wait_pages(1)
    time.sleep(0.2)
    assert (desk.session.count, desk.session.state) == (1, State.CAPTURING)
    book.used = False
    desk.events.wait_pages(3)
    book.failure = Failure("page_window_lost")
    desk.wait_reason("page_window_lost")
    desk.capture.resume()
    desk.capture.focus_page()  # 手前に戻せない
    desk.wait_reason("page_window_lost")

    book.failure = None
    monkeypatch.setattr(module, "BAR_WAIT", 0.2)
    book.used = True
    desk.capture.resume()
    desk.events.wait(lambda items: items[-1][1].get("state") == "capturing")
    desk.wait_reason("page_window_lost")


def test_a_snap_does_not_hide_the_new_screen_from_the_automatic_capture(desk: Desk) -> None:
    capture = desk.capture
    capture.start()
    desk.screen.show(picture(1))
    desk.events.wait_pages(1)

    def change_and_snap() -> None:
        desk.screen.show(picture(2))
        capture._snap()  # 画面が変わった直後に、手動のほうが先に読む

    capture._requests.put(change_and_snap)
    desk.events.wait_pages(3)
    assert [page.source.value for page in desk.session.pages] == ["auto", "manual", "auto"]


def test_the_bar_stays_usable_while_paused(desk: Desk) -> None:
    book = Book(desk.screen, list(range(1, 99)))
    desk.capture = desk.make(desk.session, book)
    desk.capture.start()
    desk.capture.focus_page()
    desk.capture.pause()
    desk.capture.focus_page()  # 一時停止を押した直後に届いても、本を手前に出さない
    assert book.focused == 1
    desk.capture.resume()
    desk.capture.focus_page()
    assert book.focused == 2


def test_the_limit_counts_across_a_pause(desk: Desk) -> None:
    desk.capture = desk.make(desk.session, Book(desk.screen, list(range(1, 99))), max_pages=8)
    desk.capture.start()
    desk.events.wait_pages(3)
    desk.capture.pause()
    desk.capture.resume()
    desk.wait_reason("page_limit")
    assert desk.session.count == 8
