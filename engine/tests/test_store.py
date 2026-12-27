import json
import os
from datetime import datetime
from pathlib import Path

import numpy as np
import pytest

from domain.failure import Failure
from domain.session import CaptureSession, State
from domain.settings import Settings
from infrastructure.session_store import SessionStore
from infrastructure.settings import SettingsStore
from tests.fakes import PLACE, picture

NOW = datetime(2026, 12, 25, 10)


def shot(store: SessionStore, session: CaptureSession, number: int, **same: object) -> None:
    store.write_page(session.id, number, picture(number)[:, :, :3])
    session.add_auto(number, **same)  # type: ignore[arg-type]
    store.save(session)


@pytest.fixture
def store(tmp_path: Path) -> SessionStore:
    return SessionStore(tmp_path)


def test_same_second_gets_another_name(store: SessionStore) -> None:
    assert [store.create(PLACE, NOW).id for _ in range(3)] == [
        "2026-12-25_100000", "2026-12-25_100000_2", "2026-12-25_100000_3",
    ]  # fmt: skip


def test_everything_comes_back(store: SessionStore) -> None:
    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    shot(store, session, 2, same_as=1, sharper=True)
    session.finish()
    session.arrange([2, 1], [2])
    store.save(session)
    opened = store.open(session.id)
    assert opened.unreadable == 0
    assert opened.session.pages == session.pages
    assert (opened.session.place, opened.session.state) == (PLACE, State.FINISHED)


@pytest.mark.parametrize("stop_at", range(1, 9))
def test_every_counted_page_survives_a_crash_at_any_point(
    store: SessionStore, tmp_path: Path, monkeypatch: pytest.MonkeyPatch, stop_at: int
) -> None:
    """2枚目を書く途中の、書く、確定する、名前を変える、のそれぞれの手前で落とす。"""
    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    steps = 0

    class Killed(BaseException):
        pass

    def killing(real: object) -> object:
        def run(*args: object, **kwargs: object) -> object:
            nonlocal steps
            steps += 1
            if steps == stop_at:
                raise Killed
            return real(*args, **kwargs)  # type: ignore[operator]

        return run

    with monkeypatch.context() as patch:
        patch.setattr("os.fsync", killing(os.fsync))
        patch.setattr(Path, "replace", killing(Path.replace))
        counted = 1
        try:
            shot(store, session, 2)
            counted = 2
        except Killed:
            pass
    fresh = SessionStore(tmp_path)
    fresh.clean()
    opened = fresh.open(session.id)
    assert opened.session.count >= counted
    assert opened.unreadable == 0
    assert not list(tmp_path.rglob("*.tmp"))
    for page in opened.session.pages:
        image = fresh.read_image(session.id, page.number)
        assert image is not None
        assert np.array_equal(image, picture(page.number)[:, :, :3])


def test_unlisted_images_are_added_and_cut_ones_are_counted(store: SessionStore) -> None:
    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    for number in (2, 3):
        store.write_page(session.id, number, picture(number)[:, :, :3])
    cut = store.image_path(session.id, 3)
    cut.write_bytes(cut.read_bytes()[:-200])
    opened = store.open(session.id)
    assert [(p.number, p.source.value, p.selected) for p in opened.session.pages] == [
        (1, "auto", True), (2, "recovered", True),
    ]  # fmt: skip
    assert opened.unreadable == 1
    assert cut.exists(), "読めないファイルも消さない"


def test_losing_the_chosen_page_chooses_another_from_the_same_screen(store: SessionStore) -> None:
    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    shot(store, session, 2, same_as=1, sharper=True)
    store.image_path(session.id, 2).write_bytes(b"")
    pages = store.open(session.id).session.pages
    assert [(p.number, p.selected, p.duplicate_of) for p in pages] == [(1, True, None)]

    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    shot(store, session, 2, same_as=1)
    shot(store, session, 3, same_as=1)
    store.image_path(session.id, 1).unlink()
    pages = store.open(session.id).session.pages
    assert [(p.number, p.selected, p.duplicate_of) for p in pages] == [(2, True, None), (3, False, 2)]


@pytest.mark.parametrize("text", ["", "{", "[]", '{"version":1}', '{"version":0,"pages":[]}'])
def test_broken_record_is_rebuilt_from_the_images(store: SessionStore, tmp_path: Path, text: str) -> None:
    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    shot(store, session, 2)
    (tmp_path / session.id / "session.json").write_text(text, "utf-8")
    opened = store.open(session.id).session
    assert [page.number for page in opened.pages] == [1, 2]
    assert opened.place is None


def test_newer_record_is_left_untouched(store: SessionStore, tmp_path: Path) -> None:
    session = store.create(PLACE, NOW)
    path = tmp_path / session.id / "session.json"
    path.write_text(json.dumps({"version": 2, "new": "形"}), "utf-8")
    before = path.read_bytes()
    with pytest.raises(Failure, match="session_too_new"):
        store.open(session.id)
    assert path.read_bytes() == before


@pytest.mark.parametrize("id", ["..", "../外", "C:/Windows", "2026-12-25_100000/..", ""])
def test_nothing_outside_the_workspace_can_be_named(store: SessionStore, id: str) -> None:
    with pytest.raises(Failure, match="invalid_args"):
        store.open(id)


def test_empty_session_is_removed_but_never_one_with_images(store: SessionStore, tmp_path: Path) -> None:
    empty, used = store.create(PLACE, NOW), store.create(PLACE, NOW)
    shot(store, used, 1)
    store.remove_if_empty(empty.id)
    store.remove_if_empty(used.id)
    assert [folder.name for folder in tmp_path.iterdir()] == [used.id]


def test_record_with_parts_left_out_of_the_judgement_can_be_opened(store: SessionStore, tmp_path: Path) -> None:
    session = store.create(PLACE, NOW)
    shot(store, session, 1)
    path = tmp_path / session.id / "session.json"
    data = json.loads(path.read_text("utf-8"))
    data["place"]["exclusions"] = [[0, 0, 100, 100]]
    path.write_text(json.dumps(data), "utf-8")
    opened = store.open(session.id)
    assert (opened.session.place, opened.session.pages) == (PLACE, session.pages)


def test_settings_come_back(tmp_path: Path) -> None:
    first = SettingsStore(tmp_path)
    first.load()
    assert first.current == Settings()
    first.change(
        automatic=False,
        sensitivity="high",
        turn_direction="down",
        max_pages=10000,
        export_folder="D:/講義",
        appearance="light",
        zoom=150,
        window={"left": -8, "top": 0, "width": 1500, "height": 1000, "maximized": True},
    )
    second = SettingsStore(tmp_path)
    second.load()
    assert second.current == first.current


def test_only_the_broken_items_go_back_to_the_first_value(tmp_path: Path) -> None:
    path = tmp_path / "settings.json"
    path.write_text('{"sensitivity":"最大","max_pages":0,"export_folder":"D:/講義","turn_limit":300}', "utf-8")
    store = SettingsStore(tmp_path)
    with pytest.raises(Failure, match="settings_unreadable"):
        store.load()
    assert store.current == Settings(export_folder="D:/講義")
    path.write_text('{"sensitivity":"high","turn_limit":300}', "utf-8")
    store.load()
    assert store.current == Settings(sensitivity="high"), "知らない項目は、使わない"
    path.write_text("[]", "utf-8")
    with pytest.raises(Failure, match="settings_unreadable"):
        store.load()
