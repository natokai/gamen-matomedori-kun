"""使う人が選ぶ設定と、選べる値。やり取りの確認と、保存したものの読み込みで、同じ決まりを使う。"""

from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from domain.detector import SENSITIVITIES

APPEARANCES = ("system", "light", "dark")
DIRECTIONS = ("right", "left", "up", "down")
MAX_PAGES = 10_000


@dataclass(frozen=True)
class Settings:
    automatic: bool = True  # 画面が切り替わったら撮る。False なら、手動だけで撮る
    sensitivity: str = "standard"
    turn_direction: str = "right"
    max_pages: int | None = None  # 自動でめくる上限。None は「なし」
    export_folder: str | None = None  # None は初期の場所
    appearance: str = "system"
    zoom: int = 100  # 画面の大きさ（%）
    window: dict[str, Any] | None = None  # 最後に使った大きな窓。None は、まだない


def one_of(*names: str) -> Callable[[Any], bool]:
    return lambda value: isinstance(value, str) and value in names


def _window(value: Any) -> bool:
    """大きな窓の位置と大きさ（画素）と、最大化しているか。画面に収まるかは、開くときに窓の側で確かめる。"""
    if value is None:
        return True
    if not isinstance(value, dict) or value.keys() != {"left", "top", "width", "height", "maximized"}:
        return False
    numbers = [value[name] for name in ("left", "top", "width", "height")]
    return (
        all(type(number) is int and abs(number) <= 100_000 for number in numbers)
        and min(numbers[2:]) > 0
        and type(value["maximized"]) is bool
    )


CHECKS: dict[str, Callable[[Any], bool]] = {
    "automatic": lambda value: type(value) is bool,
    "sensitivity": one_of(*SENSITIVITIES),
    "turn_direction": one_of(*DIRECTIONS),
    "max_pages": lambda value: value is None or (type(value) is int and 1 <= value <= MAX_PAGES),
    "export_folder": lambda value: value is None or (isinstance(value, str) and 0 < len(value) <= 1000),
    "appearance": one_of(*APPEARANCES),
    "zoom": lambda value: type(value) is int and 50 <= value <= 200,
    "window": _window,
}
