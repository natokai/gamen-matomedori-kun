"""画像から読み取った文字と、その探し方（DSN-0113）。"""

import re
import unicodedata
from collections.abc import Sequence
from dataclasses import dataclass

Point = tuple[int, int]


@dataclass(frozen=True)
class Line:
    text: str
    corners: tuple[Point, Point, Point, Point]  # 左上、右上、右下、左下。画像の画素
    vertical: bool = False

    @property
    def left(self) -> int:
        return min(x for x, _ in self.corners)

    @property
    def right(self) -> int:
        return max(x for x, _ in self.corners)

    @property
    def top(self) -> int:
        return min(y for _, y in self.corners)

    @property
    def bottom(self) -> int:
        return max(y for _, y in self.corners)


def in_reading_order(lines: list[Line]) -> list[Line]:
    """横書きは上から下、左から右。縦書きは、段ごとに右の列から並べる。"""
    ordered: list[Line] = []
    rest = sorted((line for line in lines if not line.vertical), key=lambda line: line.top)
    while rest:
        first = rest[0]
        row = [line for line in rest if line.top <= (first.top + first.bottom) / 2]
        ordered += sorted(row, key=lambda line: line.left)
        rest = [line for line in rest if line not in row]
    columns = [line for line in lines if line.vertical]
    blocks: list[list[Line]] = []
    while columns:
        longest = max(columns, key=lambda line: line.bottom - line.top)
        block = [line for line in columns if longest.top <= (line.top + line.bottom) / 2 <= longest.bottom]
        blocks.append(sorted(block, key=lambda line: -line.right))
        columns = [line for line in columns if line not in block]
    for block in sorted(blocks, key=lambda block: min(line.top for line in block)):
        ordered += block
    return ordered


def plain(text: str) -> str:
    """全角と半角、大文字と小文字、空白の違いをなくす。"""
    return re.sub(r"\s", "", unicodedata.normalize("NFKC", text).casefold())


def words_of(query: str) -> list[str]:
    return [word for word in map(plain, query.split()) if word]


class Searchable:
    """1枚の文字。行をまたぐ言葉も見つける。"""

    def __init__(self, lines: list[Line]) -> None:
        self._lines = [line.text for line in lines]
        self._plain = [plain(text) for text in self._lines]
        self._all = "".join(self._plain)

    def find(self, words: Sequence[str]) -> list[str] | None:
        """すべての言葉があれば、その言葉のある行を返す。1つでもなければ None。"""
        found: set[int] = set()
        for word in words:
            at = self._all.find(word)
            if at < 0:
                return None
            while at >= 0:
                found |= self._rows(at, at + len(word))
                at = self._all.find(word, at + 1)
        return [self._lines[index] for index in sorted(found)]

    def _rows(self, start: int, end: int) -> set[int]:
        rows, position = set(), 0
        for index, text in enumerate(self._plain):
            if position < end and start < position + len(text):
                rows.add(index)
            position += len(text)
        return rows
