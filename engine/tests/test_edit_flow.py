"""本物の処理に指示を送り、前に撮ったものを開いてから書き出すまでを通す。"""

import json
import time
from collections.abc import Iterator
from datetime import datetime
from pathlib import Path
from unittest.mock import ANY

import numpy as np
import pikepdf
import pytest
from PIL import Image, ImageDraw, ImageFont

from infrastructure import saved, session_store
from infrastructure.saved import SavedStore
from infrastructure.session_store import SessionStore
from tests.fakes import PLACE, picture
from tests.process import RunningEngine

ANY_DAY = {"first": None, "last": None}
ALL = {"query": None, **ANY_DAY}


@pytest.fixture
def id(tmp_path: Path) -> str:
    """3枚撮ったところで落ちた撮影。3枚目は1枚目と同じ画面。"""
    store = SessionStore(tmp_path / "履歴")
    session = store.create(PLACE, datetime(2026, 12, 25, 10))
    for number, seed, same_as in ((1, 1, None), (2, 2, None), (3, 1, 1)):
        store.write_page(session.id, number, picture(seed)[:, :, :3])
        session.add_auto(number, same_as)
    store.save(session)
    return session.id


@pytest.fixture
def engine(tmp_path: Path, id: str) -> Iterator[RunningEngine]:
    running = RunningEngine(tmp_path)
    yield running
    running.kill()


def test_continue_an_interrupted_capture_and_export_it(engine: RunningEngine, tmp_path: Path, id: str) -> None:
    hello = engine.hello()
    assert hello["interrupted"] == {"session": id, "count": 3}
    assert engine.ask("list_sessions", **ALL)["data"]["sessions"] == [{"session": id, "count": 3, "pdf": None}]
    assert engine.ask("list_saved", **ALL)["data"] == {
        "folder": str(tmp_path / "正式版"),
        "total": 0,
        "saved": [],
        "left": ANY,
    }
    opened = engine.ask("open_session", session=id)["data"]
    assert [(p["number"], p["selected"], p["duplicate_of"]) for p in opened["pages"]] == [
        (1, True, None), (2, True, None), (3, False, 1),
    ]  # fmt: skip
    assert engine.ask("start", turn_pages=False)["error"] == "not_allowed_now"
    assert engine.ask("arrange", order=[1, 2], selected=[1])["error"] == "invalid_args"
    assert engine.ask("arrange", order=[2, 3, 1], selected=[2, 1])["ok"]

    folder = Path(engine.ask("export")["data"]["folder"])
    assert folder == tmp_path / "正式版" / id
    originals = tmp_path / "履歴" / id / "撮ったままの画像"
    assert [(folder / "画像" / f"00{n}.png").read_bytes() for n in (1, 2)] == [
        (originals / f"000{n}.png").read_bytes() for n in (2, 1)
    ]
    assert not (folder / "画像" / "003.png").exists()
    progress = [event["data"] for event in engine.events if event["event"] == "export_progress"]
    assert progress[-1] == {"done": 2, "total": 2}

    assert engine.ask("close_session")["ok"]
    listed = engine.ask("list_sessions", **ALL)["data"]
    assert listed["sessions"] == [{"session": id, "count": 3, "pdf": id}]
    assert (listed["folder"], listed["total"]) == (str(tmp_path / "正式版"), 1)
    assert engine.ask("list_saved", **ALL)["data"]["saved"] == [
        {"name": id, "count": 2, "cover": "001.png", "pdf": True}
    ]
    later = {"first": "2026-12-26", "last": None}
    assert engine.ask("list_sessions", query=None, **later)["data"] == {**listed, "sessions": [], "left": ANY}
    nothing = engine.ask("list_saved", query=None, **later)["data"]
    assert (nothing["saved"], nothing["total"]) == ([], 1)
    assert engine.ask("open_saved", saved=id)["data"] == {"images": ["001.png", "002.png"]}
    assert engine.ask("open_saved", saved="..")["error"] == "invalid_args"
    assert len(list(originals.iterdir())) == 3, "選ばなかったものも残す"


def test_export_folder_is_remembered_and_never_replaced_silently(
    engine: RunningEngine, tmp_path: Path, id: str
) -> None:
    engine.hello()
    engine.ask("open_session", session=id)
    missing = tmp_path / "抜いたUSB"
    chosen = {
        "automatic": True,
        "sensitivity": "high",
        "turn_direction": "up",
        "max_pages": 50,
        "appearance": "dark",
        "zoom": 100,
        "window": None,
    }
    assert engine.ask("set_settings", export_folder=str(missing), **chosen)["ok"]
    assert engine.ask("list_saved", **ALL)["error"] == "export_folder_unavailable"
    listed = engine.ask("list_sessions", **ALL)["data"]
    assert (listed["folder"], listed["sessions"][0]["pdf"]) == (None, None)
    reply = engine.ask("export")
    assert (reply["error"], reply["detail"]) == ("export_folder_unavailable", {"folder": str(missing)})
    assert not (tmp_path / "正式版" / id).exists()
    missing.mkdir()
    assert engine.ask("export")["data"]["folder"] == str(missing / id)
    engine.close()
    engine.kill()
    again = RunningEngine(tmp_path)
    try:
        hello = again.hello()
        assert {name: hello[name] for name in ("export_folder", *chosen)} == {"export_folder": str(missing), **chosen}
    finally:
        again.kill()


def test_export_is_completed_when_the_app_is_gone(engine: RunningEngine, tmp_path: Path, id: str) -> None:
    engine.hello()
    engine.ask("open_session", session=id)
    engine.write(json.dumps({"v": 1, "id": 99, "cmd": "export", "args": {}}))
    assert engine.close() == 0
    assert (tmp_path / "正式版" / id / f"{id}.pdf").is_file()


def test_words_are_found_in_the_export_folder_and_in_captures(tmp_path: Path) -> None:
    """本物の読み取りと検索を、画像1枚で通す。"""
    page = Image.new("RGB", (900, 200), "white")
    font = ImageFont.truetype("C:/Windows/Fonts/meiryo.ttc", 40)
    ImageDraw.Draw(page).text((40, 60), "認証の基礎 OAuth", "black", font)
    store = SessionStore(tmp_path / "履歴")
    session = store.create(PLACE, datetime(2026, 12, 25, 10))
    store.write_page(session.id, 1, np.asarray(page, np.uint8))
    session.add_auto(1)
    store.save(session)
    engine = RunningEngine(tmp_path)
    try:
        engine.hello()
        engine.ask("open_session", session=session.id)
        exported_reply = engine.ask("export")["data"]
        assert exported_reply["without_text"] == 0, "撮り終えてすぐでも、読み取りを待って保存する"
        with pikepdf.open(next((tmp_path / "正式版").rglob("*.pdf"))) as pdf:
            commands = pikepdf.parse_content_stream(pdf.pages[0])
            texts = [bytes(i.operands[0]).decode("utf-16-be") for i in commands if str(i.operator) == "Tj"]
        assert "認証の基礎" in "".join(texts)
        for _ in range(300):
            found = engine.ask("search", query="認証 oauth", **ANY_DAY)["data"]
            if found["left"] == 0:
                break
            time.sleep(0.05)
        [hit] = found["hits"]
        assert (hit["folder"], hit["image"], found["left"]) == (session.id, "001.png", 0), "保存先の画像だけを出す"
        assert found["folder"] == str(tmp_path / "正式版")
        assert engine.ask("search", query="認可", **ANY_DAY)["data"]["hits"] == []
        assert engine.ask("search", query="認証", first=None, last="2026-12-24")["data"]["hits"] == []
        for word, count in (("認証", 1), ("認可", 0)):
            for command, items in (("list_sessions", "sessions"), ("list_saved", "saved")):
                listed = engine.ask(command, query=word, **ANY_DAY)["data"]
                assert (len(listed[items]), listed["total"], listed["left"]) == (count, 1, 0)
        for place, image in (("session", "0001.png"), ("saved", "001.png")):
            reply = engine.ask("read_text", place=place, folder=session.id, image=image)
            assert "OAuth" in "".join(reply["data"]["lines"])
        assert engine.ask("read_text", place="session", folder="..", image="0001.png")["error"] == "invalid_args"
        assert engine.ask("read_text", place="saved", folder=session.id, image="../x.png")["error"] == "invalid_args"
    finally:
        engine.close()
        engine.kill()
    exported = [p.name for p in (tmp_path / "正式版").rglob("*") if p.is_file()]
    assert sorted(exported) == ["001.png", f"{session.id}.pdf"], "保存先には、PDFと画像だけを置く"
    log = (tmp_path / "履歴" / "ログ" / "engine.log").read_text("utf-8")
    assert not any(word in log for word in ("認証", "認可", "oauth", "OAuth"))


def test_newer_capture_is_listed_but_not_opened(engine: RunningEngine, tmp_path: Path, id: str) -> None:
    record = tmp_path / "履歴" / id / "session.json"
    record.write_text('{"version":2}', "utf-8")
    assert engine.hello()["interrupted"] is None
    assert engine.ask("list_sessions", **ALL)["data"]["sessions"][0]["count"] is None
    assert engine.ask("open_session", session=id)["error"] == "session_too_new"
    assert record.read_text("utf-8") == '{"version":2}'


def test_deleting_moves_the_whole_capture_to_the_trash(
    tmp_path: Path, id: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    """本物のごみ箱は使わない。実際に移して戻す確認は、実機で行う。"""
    trash = tmp_path / "ごみ箱"
    trash.mkdir()
    monkeypatch.setattr(session_store, "move_to_trash", lambda path: path.rename(trash / path.name))
    store = SessionStore(tmp_path / "履歴")
    exported = tmp_path / "正式版" / id
    exported.mkdir(parents=True)
    store.delete(id)
    assert store.ids() == []
    assert exported.is_dir()
    (trash / id).rename(tmp_path / "履歴" / id)
    assert store.ids() == [id]
    assert store.open(id).session.count == 3


def test_deleting_an_export_leaves_the_capture(tmp_path: Path, id: str, monkeypatch: pytest.MonkeyPatch) -> None:
    trash = tmp_path / "ごみ箱"
    trash.mkdir()
    monkeypatch.setattr(saved, "move_to_trash", lambda path: path.rename(trash / path.name))
    root = tmp_path / "正式版"
    for name in (id, f"{id}_2"):
        (root / name / "画像").mkdir(parents=True)
        (root / name / "画像" / "001.png").write_bytes(b"png")
    store = SavedStore(root, chosen=True)
    store.delete(id)
    assert [item.name for item in store.all()] == [f"{id}_2"]
    assert (trash / id / "画像" / "001.png").is_file()
    assert SessionStore(tmp_path / "履歴").ids() == [id]


def test_what_is_open_or_outside_cannot_be_deleted(engine: RunningEngine, tmp_path: Path, id: str) -> None:
    engine.hello()
    engine.ask("open_session", session=id)
    assert engine.ask("delete_session", session=id)["error"] == "not_allowed_now"
    assert engine.ask("delete_saved", saved=id)["error"] == "not_allowed_now"
    engine.ask("close_session")
    for outside in ("..", "ログ", f"{id}/..", str(tmp_path)):
        assert engine.ask("delete_session", session=outside)["error"] == "invalid_args"
        assert engine.ask("delete_saved", saved=outside)["error"] == "invalid_args"
    assert engine.ask("delete_saved", saved=id)["error"] == "saved_missing"
    assert engine.ask("delete_session", session="2020-01-01_000000")["error"] == "trash_failed"
    assert (tmp_path / "履歴" / id / "session.json").is_file()
