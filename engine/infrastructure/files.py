"""ファイルの書き方。途中で落ちても、前の内容か新しい内容のどちらかが必ず残る。"""

import os
from pathlib import Path

from domain.failure import Failure
from infrastructure.log import record


def write_file(path: Path, data: bytes) -> None:
    partial = path.with_name(path.name + ".tmp")
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        with partial.open("wb") as file:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        partial.replace(path)
    except OSError as error:
        record("write", error)
        try:
            partial.unlink(missing_ok=True)
        except OSError as leftover:
            record("discard", leftover)  # 次の起動時に消す
        raise Failure("disk_full") from error
