import json
import threading
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

import numpy as np
import pytest
from numpy.typing import NDArray
from PIL import Image, ImageDraw, ImageFont

from application.reading import Image as Found
from application.reading import Images, Reading
from application.search import names_with, search
from domain.text import Line
from infrastructure.session_store import SessionStore
from infrastructure.text_store import TextStore
from main import MODELS
from tests.fakes import PLACE, Events, picture

BOX = ((0, 0), (9, 0), (9, 9), (0, 9))


class FakeReader:
    """読んだ画像の、左上の画素を文字にする。gate を閉じると、読んでいる途中で待つ。"""

    def __init__(self, gate: threading.Event | None = None) -> None:
        self.read_count = 0
        self.reading = threading.Event()
        self._gate = gate
        self._cancelled = threading.Event()

    def read(self, image: NDArray[np.uint8]) -> list[Line]:
        self.read_count += 1
        self.reading.set()
        while self._gate is not None and not self._gate.wait(0.01):
            if self._cancelled.is_set():
                raise RuntimeError("やめた")
        return [Line(f"文字{image.shape[1]}", BOX)]

    def cancel(self) -> None:
        self._cancelled.set()


class Desk:
    def __init__(self, home: Path) -> None:
        self.store = SessionStore(home / "履歴")
        self.saved = home / "正式版"
        self.saved_works = True
        self.texts = TextStore(home / "履歴" / "文字")
        self.events = Events()
        self.readers: list[FakeReader] = []
        self.gate: threading.Event | None = None
        self.reading = Reading(self._find, self.texts, self._open, self.events)

    def _open(self) -> FakeReader:
        self.readers.append(FakeReader(self.gate))
        return self.readers[-1]

    def _find(self) -> Images:
        items = [Found(path, id) for id in self.store.ids() for path in self.store.images(id)]
        roots = [self.saved.parent / "履歴"]
        if self.saved_works:
            items += [Found(path, path.parent.name) for path in sorted(self.saved.rglob("*.png"))]
            roots.append(self.saved)
        return Images(roots, items)

    def shoot(self, hour: int, *seeds: int) -> list[Path]:
        session = self.store.create(PLACE, datetime(2026, 12, 25, hour))
        for number, seed in enumerate(seeds, 1):
            self.store.write_page(session.id, number, picture(seed)[:, : 600 + seed, :3])
        return self.store.images(session.id)

    def wait_done(self) -> None:
        self.events.wait(lambda items: bool(items) and items[-1] == ("reading", {"left": 0, "unreadable": 0}))

    def read_again(self) -> None:
        self.reading.stop()
        self.events.items.clear()
        self.reading.start()
        self.wait_done()

    @property
    def read_count(self) -> int:
        return sum(reader.read_count for reader in self.readers)

    def text(self, path: Path) -> str | None:
        lines = self.texts.read(self.texts.key(path))
        return None if lines is None else "".join(line.text for line in lines)


@pytest.fixture
def desk(tmp_path: Path, caplog: pytest.LogCaptureFixture) -> Desk:
    caplog.set_level("INFO", "binder")  # 失敗したときに、起きた場所が分かるようにする
    return Desk(tmp_path)


def test_every_image_is_read_once_and_only_the_rest_after_a_restart(desk: Desk, tmp_path: Path) -> None:
    first, second = desk.shoot(9, 1, 2)
    desk.reading.start()
    desk.wait_done()
    assert [data["left"] for name, data in desk.events.items if name == "reading"] == [2, 1, 0]
    assert (desk.text(first), desk.text(second)) == ("文字601", "文字602")
    desk.reading.stop()

    again = Desk(tmp_path)
    again.shoot(10, 3)
    again.reading.start()
    again.wait_done()
    assert again.read_count == 1
    again.reading.stop()


def test_an_exported_copy_is_the_same_image_and_keeps_the_text_alive(desk: Desk) -> None:
    [image] = desk.shoot(9, 1)
    desk.saved.mkdir()
    copy = desk.saved / "001.png"
    copy.write_bytes(image.read_bytes())
    desk.reading.start()
    desk.wait_done()
    assert desk.read_count == 1
    key = desk.texts.key(image)
    image.unlink()
    desk.read_again()
    assert desk.text(copy) == "文字601"

    desk.saved_works = False
    desk.read_again()
    assert desk.texts.has(key), "取り外した保存先のものは、消さずに待つ"
    desk.saved_works = True
    copy.unlink()
    desk.read_again()
    assert not desk.texts.has(key), "どこにもない画像の文字は残さない"
    desk.reading.stop()


def test_stop_gives_up_the_current_image_at_once_and_start_reads_it_again(desk: Desk) -> None:
    desk.gate = threading.Event()
    [image] = desk.shoot(9, 1)
    desk.reading.start()
    desk.events.wait(lambda items: bool(items))
    while not desk.readers:
        pass
    assert desk.readers[0].reading.wait(5)
    desk.reading.stop()
    assert desk.text(image) is None
    desk.reading.refresh()
    assert len(desk.readers) == 1, "止めている間は始めない"
    desk.gate.set()
    desk.reading.start()
    desk.wait_done()
    assert desk.text(image) == "文字601"
    assert "error" not in desk.events.names(), "自分で止めたことを、失敗と知らせない"
    desk.reading.stop()


def test_images_added_while_reading_are_found(desk: Desk) -> None:
    desk.gate = threading.Event()
    desk.shoot(9, 1)
    desk.reading.start()
    desk.events.wait(lambda items: bool(items))
    [added] = desk.shoot(10, 2)
    desk.reading.refresh()
    desk.gate.set()
    desk.events.wait(lambda items: desk.text(added) is not None or len(items) > 50)
    desk.reading.stop()


def test_export_gets_its_images_first_and_can_stop_waiting(desk: Desk) -> None:
    desk.gate = threading.Event()
    old = desk.shoot(9, 1, 2)
    desk.shoot(10, 3, 4, 5)
    desk.reading.start()
    stop = threading.Event()
    seen: list[tuple[int, int]] = []

    def on_progress(done: int, total: int) -> None:
        seen.append((done, total))
        desk.gate.set()  # type: ignore[union-attr]

    desk.reading.wait_for(old, stop, on_progress)
    assert seen[0] == (0, 2)
    assert [desk.text(path) for path in old] == ["文字601", "文字602"]
    desk.wait_done()
    desk.reading.stop()

    [never] = desk.shoot(11, 6)
    stop.set()
    desk.reading.wait_for([never], stop, on_progress)
    stop.clear()
    desk.reading.wait_for([never], stop, on_progress)
    assert desk.text(never) is None, "読み取りを止めているなら、待ち続けない"


def test_a_damaged_image_is_counted_and_the_rest_is_read(desk: Desk) -> None:
    bad, good = desk.shoot(9, 1, 2)
    bad.write_bytes(bad.read_bytes()[:100])
    desk.reading.start()
    desk.events.wait(lambda items: bool(items) and items[-1] == ("reading", {"left": 0, "unreadable": 1}))
    assert desk.text(good) == "文字602"
    desk.reading.stop()


def test_a_broken_reader_is_told(desk: Desk, monkeypatch: pytest.MonkeyPatch) -> None:
    def broken() -> FakeReader:
        raise OSError("データがない")

    monkeypatch.setattr(desk.reading, "_open_reader", broken)
    desk.shoot(9, 1)
    desk.reading.start()
    desk.events.wait(lambda items: ("error", {"error": "text_reading_failed", "detail": {}}) in items)
    desk.reading.stop()


@pytest.mark.parametrize("damage", [lambda text: "壊れた", lambda text: text.replace('"version":1', '"version":0')])
def test_damaged_or_old_text_is_read_again(desk: Desk, damage: Callable[[str], str]) -> None:
    [image] = desk.shoot(9, 1)
    desk.reading.start()
    desk.wait_done()
    file = desk.texts._path(desk.texts.key(image))
    file.write_text(damage(file.read_text("utf-8")), "utf-8")
    assert desk.text(image) is None
    desk.read_again()
    assert desk.text(image) == "文字601"
    desk.reading.stop()


def test_search_shows_the_same_image_once(desk: Desk) -> None:
    old, _ = desk.shoot(9, 1, 2)
    [new] = desk.shoot(10, 1)
    copy = desk.saved / "2026-12-25_090000_2" / "001.png"
    copy.parent.mkdir(parents=True)
    copy.write_bytes(old.read_bytes())
    assert search("文字", desk._find().items, desk.texts) == [], "読み取る前は、見つからない"
    desk.reading.start()
    desk.wait_done()
    desk.reading.stop()
    hits = search("文字", desk._find().items, desk.texts)
    assert [(hit.image.name, hit.image.path.name) for hit in hits] == [
        ("2026-12-25_100000", "0001.png"),
        ("2026-12-25_090000", "0002.png"),
    ]
    assert new.read_bytes() == old.read_bytes()
    [only] = search("６０２", desk._find().items, desk.texts)
    assert only.lines == ["文字602"]
    assert search("602 601", desk._find().items, desk.texts) == []
    assert names_with("602 601", desk._find().items, desk.texts) == set()
    assert search("　", desk._find().items, desk.texts) == []


def test_a_text_file_in_use_does_not_stop_the_reading(desk: Desk) -> None:
    gone, kept = desk.shoot(9, 1, 2)
    desk.reading.start()
    desk.wait_done()
    key = desk.texts.key(gone)
    gone.unlink()
    with desk.texts._path(key).open("rb"):
        desk.read_again()
        assert desk.texts.has(key)
    desk.read_again()
    assert not desk.texts.has(key), "次に片付けるときに消す"
    assert desk.text(kept) == "文字602"
    desk.reading.stop()


def test_index_holds_places_only(desk: Desk) -> None:
    [image] = desk.shoot(9, 1)
    desk.reading.start()
    desk.wait_done()
    desk.reading.stop()
    index = json.loads((image.parents[2] / "文字" / "索引.json").read_text("utf-8"))
    assert list(index["images"]) == [str(image)]


def test_real_reader_reads_japanese_and_english_sideways_columns_too() -> None:
    """同梱する本物のデータで、1枚だけ読む。"""
    from infrastructure.ocr import TextReader

    page = Image.new("RGB", (900, 700), "white")
    draw = ImageDraw.Draw(page)
    font = ImageFont.truetype("C:/Windows/Fonts/meiryo.ttc", 32)
    draw.text((40, 30), "認証の基礎 OAuth 2.0 Guide", "black", font)
    for x, column in ((800, "古い町並みの奥に"), (720, "小さな書店がある")):
        for row, letter in enumerate(column):
            draw.text((x, 150 + row * 40), letter, "black", font)
    lines = TextReader(MODELS).read(np.asarray(page, np.uint8)[:, :, ::-1])
    texts = [line.text.replace(" ", "") for line in lines]
    assert "認証の基礎" in texts[0]
    assert "OAuth" in "".join(texts)
    assert texts[-2:] == ["古い町並みの奥に", "小さな書店がある"]
    assert [line.vertical for line in lines][-2:] == [True, True]
    assert abs(lines[0].left - 40) < 15
