"""Flutterとのやり取りの形（DSN-0187）。1行に1件のJSONで、形の違う指示は実行しない。"""

import json
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import date
from typing import Any

from domain.failure import Failure
from domain.settings import CHECKS, one_of

VERSION = 1
APP_VERSION = "1.0.0"

Check = Callable[[Any], bool]


def _text(value: Any) -> bool:
    return isinstance(value, str) and 0 < len(value) <= 1000


def _optional_text(value: Any) -> bool:
    return value is None or _text(value)


def _day(value: Any) -> bool:
    """2026-12-25 の形の、実際にある日付。限らないときは null。"""
    if value is None:
        return True
    try:
        return isinstance(value, str) and date.fromisoformat(value).isoformat() == value
    except ValueError:
        return False


def _numbers(value: Any) -> bool:
    return isinstance(value, list) and all(type(n) is int and n > 0 for n in value)


_PERIOD: dict[str, Check] = {"first": _day, "last": _day}

COMMANDS: dict[str, dict[str, Check]] = {
    "hello": {"app": _text},
    "ping": {},
    "set_settings": CHECKS,
    "select_region": {},
    "drop_region": {},
    "start": {"turn_pages": lambda value: isinstance(value, bool)},
    "focus_page": {},
    "snap": {},
    "pause": {},
    "resume": {},
    "finish": {},
    "list_sessions": {"query": _optional_text, **_PERIOD},
    "list_saved": {"query": _optional_text, **_PERIOD},
    "open_saved": {"saved": _text},
    "search": {"query": _text, **_PERIOD},
    "read_text": {"place": one_of("session", "saved"), "folder": _text, "image": _text},
    "open_session": {"session": _text},
    "reopen_capture": {"session": _text},
    "delete_session": {"session": _text},
    "delete_saved": {"saved": _text},
    "arrange": {"order": _numbers, "selected": _numbers},
    "export": {},
    "close_session": {},
}


@dataclass(frozen=True)
class Command:
    id: int
    name: str
    args: dict[str, Any] = field(default_factory=dict)


class BadLine(Exception):
    """指示として扱えない行。返事の番号が分かるときだけ、番号を持つ。"""

    def __init__(self, id: int | None, failure: Failure) -> None:
        super().__init__(failure.name)
        self.id = id
        self.failure = failure


def parse(line: str) -> Command:
    try:
        raw = json.loads(line)
    except ValueError as error:
        raise BadLine(None, Failure("invalid_args")) from error
    if not isinstance(raw, dict):
        raise BadLine(None, Failure("invalid_args"))
    id = raw.get("id")
    if type(id) is not int:
        raise BadLine(None, Failure("invalid_args"))
    if raw.get("v") != VERSION:
        raise BadLine(id, Failure("version_mismatch"))
    if raw.keys() != {"v", "id", "cmd", "args"}:
        raise BadLine(id, Failure("invalid_args"))
    name, args = raw["cmd"], raw["args"]
    if not isinstance(name, str) or name not in COMMANDS:
        raise BadLine(id, Failure("unknown_command"))
    checks = COMMANDS[name]
    if not isinstance(args, dict) or args.keys() != checks.keys():
        raise BadLine(id, Failure("invalid_args"))
    if not all(check(args[key]) for key, check in checks.items()):
        raise BadLine(id, Failure("invalid_args"))
    return Command(id, name, args)


def _line(message: dict[str, Any]) -> str:
    return json.dumps({"v": VERSION, **message}, ensure_ascii=False, separators=(",", ":"))


def done(id: int, data: dict[str, Any]) -> str:
    return _line({"id": id, "ok": True, "data": data})


def failed(id: int, failure: Failure) -> str:
    return _line({"id": id, "ok": False, "error": failure.name, "detail": failure.detail})


def event(name: str, data: dict[str, Any]) -> str:
    return _line({"event": name, "data": data})
