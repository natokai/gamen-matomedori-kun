"""失敗の記録。画面の内容や文字は書かず、種類と起きた場所だけを残す（DSN-0155）。"""

import logging
import traceback
from logging.handlers import RotatingFileHandler
from pathlib import Path

from domain.failure import Failure

_log = logging.getLogger("binder")


def open_log(folder: Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    # Flutter側の記録と合わせて10MBまで（DSN-0154）
    handler = RotatingFileHandler(folder / "engine.log", maxBytes=1_000_000, backupCount=4, encoding="utf-8")
    handler.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
    _log.addHandler(handler)
    _log.setLevel(logging.INFO)
    _log.propagate = False


def record(where: str, error: BaseException, page: int | None = None) -> None:
    """例外の文言には画面やファイルの内容が入りうるため、型と場所だけを書く。"""
    name = error.name if isinstance(error, Failure) else type(error).__name__
    code = f" winerror={error.winerror}" if isinstance(error, OSError) and error.winerror else ""
    places = " < ".join(
        f"{Path(f.filename).name}:{f.lineno}" for f in reversed(traceback.extract_tb(error.__traceback__))
    )
    target = f" page={page}" if page is not None else ""
    _log.info("%s %s%s%s at %s", where, name, code, target, places or "-")
