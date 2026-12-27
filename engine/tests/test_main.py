import io
import json
from collections.abc import Callable, Iterator
from pathlib import Path
from typing import cast
from unittest.mock import MagicMock

import pytest

import main
from domain.region import Place
from infrastructure.workspace import Workspace
from tests.fakes import MONITOR, PLACE
from tests.process import RunningEngine


@pytest.fixture
def engine(tmp_path: Path) -> Iterator[RunningEngine]:
    running = RunningEngine(tmp_path)
    yield running
    running.kill()


def test_bad_lines_get_an_error_and_the_engine_keeps_working(engine: RunningEngine) -> None:
    engine.hello()
    engine.write("壊れた行")
    assert engine.read() == {"v": 1, "event": "error", "data": {"error": "invalid_args", "detail": {}}}
    engine.write('{"v":1,"id":90,"cmd":"format_disk","args":{}}')
    assert engine.read() == {"v": 1, "id": 90, "ok": False, "error": "unknown_command", "detail": {}}
    assert engine.ask("ping")["ok"]


def test_nothing_works_before_hello(engine: RunningEngine) -> None:
    assert engine.ask("start", turn_pages=False)["error"] == "not_allowed_now"
    assert engine.ask("hello", app="9.9.9")["error"] == "version_mismatch"


def test_ends_by_itself_when_the_app_is_gone(engine: RunningEngine) -> None:
    engine.hello()
    assert engine.close() == 0


def test_failures_are_logged_without_their_text(engine: RunningEngine, tmp_path: Path) -> None:
    engine.hello()
    engine.write('{"v":1,"id":90,"cmd":"秘密の文","args":{}}')
    engine.read()
    log = (tmp_path / "履歴" / "ログ" / "engine.log").read_text("utf-8")
    assert "unknown_command" in log
    assert "秘密の文" not in log


def test_second_engine_waits_for_the_first(engine: RunningEngine, tmp_path: Path) -> None:
    waiting = Workspace(tmp_path)
    engine.hello()
    with pytest.raises(Exception, match="workspace_in_use"):
        waiting.occupy(wait=0.3)
    engine.close()
    waiting.occupy(wait=5)
    waiting.release()


def test_nothing_starts_before_a_region_is_picked(engine: RunningEngine) -> None:
    engine.hello()
    assert engine.ask("start", turn_pages=False)["error"] == "not_allowed_now"
    assert engine.ask("drop_region")["ok"]


def test_the_former_region_stays_when_choosing_again_is_cancelled(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    """範囲を選ぶ窓と枠だけを偽物にして、選び直しの決まりを確かめる。"""
    answers: list[Place | Exception | None] = []

    def pick(root: object, monitors: object, done: Callable[[Place | None], None], blocked: object) -> None:
        answer = answers.pop(0)
        if isinstance(answer, Exception):
            raise answer
        done(answer)

    frame = MagicMock()
    monkeypatch.setattr(main, "RegionPicker", pick)
    monkeypatch.setattr(main, "Frame", lambda root: frame)
    monkeypatch.setattr(main, "monitors", lambda: [MONITOR])
    monkeypatch.setattr(main, "allow_foreground", lambda pid: None)
    sent = io.StringIO()
    engine = main.Engine(main.Channel(sent), Workspace(tmp_path), MagicMock(), lambda work: work())
    engine._ready = True

    def choose(answer: Place | Exception | None) -> object:
        answers.append(answer)
        engine.handle('{"v":1,"id":1,"cmd":"select_region","args":{}}')
        reply = cast("dict[str, object]", json.loads(sent.getvalue().splitlines()[-1]))
        return reply["data"] if reply["ok"] else reply["error"]

    assert choose(None) == {"selected": False}
    frame.show.assert_not_called()
    assert choose(PLACE) == {"selected": True}
    assert choose(None) == {"selected": True}
    assert choose(OSError()) == "internal_error"
    assert frame.show.call_args_list == [((PLACE,),)] * 3, "やめても失敗しても、前の範囲の枠を出し直す"
    engine.handle('{"v":1,"id":2,"cmd":"drop_region","args":{}}')
    assert choose(None) == {"selected": False}
