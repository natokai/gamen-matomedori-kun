"""本物の engine を別の処理として動かす。"""

import json
import subprocess
import sys
from pathlib import Path
from typing import Any

MAIN = Path(__file__).parents[1] / "main.py"


class RunningEngine:
    def __init__(self, home: Path) -> None:
        self.process = subprocess.Popen(
            [sys.executable, "-X", "utf8", str(MAIN), "--home", str(home)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            encoding="utf-8",
        )
        self.events: list[dict[str, Any]] = []
        self._next = 1

    def write(self, line: str) -> None:
        assert self.process.stdin
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()

    def read(self) -> dict[str, Any]:
        """次の1件。裏での読み取りの知らせは、いつ来るか決まっていないので、events に残して飛ばす。"""
        assert self.process.stdout
        while True:
            line = self.process.stdout.readline()
            assert line, "engine が終わった"
            message: dict[str, Any] = json.loads(line)
            if message.get("event") != "reading":
                return message
            self.events.append(message)

    def ask(self, name: str, **args: object) -> dict[str, Any]:
        """指示を送り、その番号の返事が来るまで読む。間に来た知らせは events に残す。"""
        id, self._next = self._next, self._next + 1
        self.write(json.dumps({"v": 1, "id": id, "cmd": name, "args": args}, ensure_ascii=False))
        while "event" in (message := self.read()):
            self.events.append(message)
        assert message["id"] == id
        return message

    def hello(self) -> dict[str, Any]:
        reply = self.ask("hello", app="1.0.0")
        assert reply["ok"], reply
        data: dict[str, Any] = reply["data"]
        return data

    def close(self) -> int:
        assert self.process.stdin
        self.process.stdin.close()
        return self.process.wait(30)  # 固まっていないことを見る。PCが混んでいると、終わるまで10秒を超えることがある

    def kill(self) -> None:
        self.process.kill()
        self.process.wait()
        for pipe in (self.process.stdin, self.process.stdout):
            assert pipe
            pipe.close()
