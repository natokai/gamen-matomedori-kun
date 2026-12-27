"""撮影した日付の範囲（FR-0099）。"""

from dataclasses import dataclass


@dataclass(frozen=True)
class Period:
    """始まりと終わりの日付（2026-12-25 の形）。どちらの日も含む。None の側は限らない。"""

    first: str | None = None
    last: str | None = None

    def has(self, name: str) -> bool:
        """撮影か、書き出したフォルダの名前が、この範囲の日付で始まるか。"""
        day = name[:10]
        return (self.first is None or self.first <= day) and (self.last is None or day <= self.last)
