"""読み取った文字を探す（FR-0100）。"""

from collections.abc import Sequence
from dataclasses import dataclass

from application.reading import Image
from domain.text import words_of
from infrastructure.text_store import TextStore

SHOWN_LINES = 3


@dataclass(frozen=True)
class Hit:
    image: Image
    lines: list[str]


def _lines(words: Sequence[str], key: str, texts: TextStore) -> list[str] | None:
    """すべての言葉を含む画像なら、その言葉のある行。含まないか、まだ読み取っていなければ None。"""
    text = texts.searchable(key)
    return text.find(words) if text is not None and words else None


def search(query: str, images: Sequence[Image], texts: TextStore) -> list[Hit]:
    """すべての言葉を含む画像。同じ画像は、images で先にある1件だけにする。"""
    words = words_of(query)
    hits: dict[str, Hit | None] = {}
    for image in images:
        key = texts.known_key(image.path)
        if key is None or key in hits:
            continue
        lines = _lines(words, key, texts)
        hits[key] = None if lines is None else Hit(image, lines[:SHOWN_LINES])
    return [hit for hit in hits.values() if hit is not None]


def names_with(query: str, images: Sequence[Image], texts: TextStore) -> set[str]:
    """すべての言葉を含む画像が、1枚でもあるフォルダの名前。"""
    words = words_of(query)
    found: set[str] = set()
    for image in images:
        if image.name in found:
            continue
        key = texts.known_key(image.path)
        if key is not None and _lines(words, key, texts) is not None:
            found.add(image.name)
    return found
