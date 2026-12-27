"""設定の保存と読み込み。"""

import json
from dataclasses import asdict, replace
from pathlib import Path
from typing import Any

from domain.failure import Failure
from domain.settings import CHECKS, Settings
from infrastructure.files import write_file


class SettingsStore:
    def __init__(self, folder: Path) -> None:
        self._path = folder / "settings.json"
        self.current = Settings()

    def load(self) -> None:
        """書かれていない項目は、初めの値とする。読めない項目も初めの値に戻し、そのことを伝える。"""
        try:
            data = json.loads(self._path.read_text("utf-8"))
        except FileNotFoundError:
            return
        except (OSError, ValueError) as error:
            raise Failure("settings_unreadable") from error
        if not isinstance(data, dict):
            raise Failure("settings_unreadable")
        known = {name: data[name] for name in CHECKS if name in data}
        valid = {name: value for name, value in known.items() if CHECKS[name](value)}
        self.current = Settings(**valid)
        if valid.keys() != known.keys():
            raise Failure("settings_unreadable")

    def change(self, **values: Any) -> None:
        changed = replace(self.current, **values)
        write_file(self._path, json.dumps(asdict(changed), ensure_ascii=False).encode("utf-8"))
        self.current = changed
