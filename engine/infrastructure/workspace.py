"""履歴のフォルダ。使う処理は同時に1つだけにする（DSN-0005）。"""

import msvcrt
import time
from pathlib import Path
from typing import BinaryIO

from domain.failure import Failure


class Workspace:
    def __init__(self, home: Path) -> None:
        self.folder = home / "履歴"
        self.default_export = home / "正式版"
        self.log = self.folder / "ログ"
        self._lock: BinaryIO | None = None

    def occupy(self, wait: float = 10) -> None:
        """前の処理が終わりきるのを待つ。待っても空かなければ、何も書かずに伝える。"""
        self.folder.mkdir(parents=True, exist_ok=True)
        file = (self.folder / "使用中.lock").open("ab")  # 終わるまで開いたままにする
        end = time.monotonic() + wait
        while True:
            try:
                file.seek(0)
                msvcrt.locking(file.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError as error:
                if time.monotonic() >= end:
                    file.close()
                    raise Failure("workspace_in_use") from error
                time.sleep(0.1)
            else:
                self._lock = file
                return

    def release(self) -> None:
        if self._lock is not None:
            self._lock.close()
            self._lock = None
